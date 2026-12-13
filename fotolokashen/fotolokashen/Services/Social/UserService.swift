import Foundation
import Observation
import UIKit

/// Service for user profile management
/// Handles profile updates, privacy settings, and avatar/banner uploads
@Observable
@MainActor
final class UserService {

    // MARK: - Singleton

    static let shared = UserService()

    // MARK: - Observable Properties

    var isLoading = false
    var isUploading = false
    var uploadProgress: Double = 0.0

    // MARK: - Properties

    private let apiClient: APIClient
    private let config = ConfigLoader.shared
    private let session: URLSession

    init(apiClient: APIClient = .shared, session: URLSession = .shared) {
        self.apiClient = apiClient
        self.session = session
    }

    // MARK: - Profile

    /// Update user profile fields via PATCH /api/v1/users/me
    func updateProfile(_ request: ProfileUpdateRequest) async throws -> User {
        isLoading = true
        defer { isLoading = false }

        do {
            let response: V1MeResponse = try await apiClient.patch(
                "/api/v1/users/me",
                body: request
            )

            #if DEBUG
            if config.enableDebugLogging {
                dlog("UserService", "Profile updated")
            }
            #endif

            return response.user
        } catch {
            #if DEBUG
            if config.enableDebugLogging {
                dlog("UserService", "Profile update failed")
            }
            #endif
            throw error
        }
    }

    // MARK: - Privacy

    /// Update privacy settings via PATCH /api/v1/users/me
    func updatePrivacy(_ request: PrivacyUpdateRequest) async throws -> User {
        isLoading = true
        defer { isLoading = false }

        do {
            let response: V1MeResponse = try await apiClient.patch(
                "/api/v1/users/me",
                body: request
            )

            #if DEBUG
            if config.enableDebugLogging {
                dlog("UserService", "Privacy settings updated")
            }
            #endif

            return response.user
        } catch {
            #if DEBUG
            if config.enableDebugLogging {
                dlog("UserService", "Privacy update failed")
            }
            #endif
            throw error
        }
    }

    // MARK: - Avatar Upload

    /// Upload avatar image via POST /api/auth/avatar (FormData)
    /// Server performs virus scanning, validation, and CDN upload
    func uploadAvatar(image: UIImage) async throws -> String {
        let context = try uploadRequestContext()
        isUploading = true
        uploadProgress = 0.0
        defer {
            isUploading = false
            uploadProgress = 0.0
        }

        guard let imageData = ImageCompressor.compress(image) else {
            throw UserServiceError.compressionFailed
        }

        uploadProgress = 0.3

        let response = try await uploadImage(
            data: imageData,
            endpoint: "/api/auth/avatar",
            fieldName: "avatar",
            filename: "avatar_\(Int(Date().timeIntervalSince1970)).jpg",
            context: context
        )

        try validateUploadContext(context)
        uploadProgress = 1.0

        guard let url = response.avatarUrl else {
            throw UserServiceError.noUrlInResponse
        }

        #if DEBUG
        if config.enableDebugLogging {
            dlog("UserService", "Avatar upload completed")
        }
        #endif

        return url
    }

    /// Delete avatar via DELETE /api/auth/avatar
    func deleteAvatar() async throws {
        isLoading = true
        defer { isLoading = false }

        let _: SuccessResponse = try await apiClient.delete("/api/auth/avatar")

        #if DEBUG
        if config.enableDebugLogging {
            dlog("UserService", "Avatar deleted")
        }
        #endif
    }

    // MARK: - Account Deletion

    /// Permanently delete the authenticated user's account via DELETE /api/auth/delete-account
    /// Server deletes all user data (locations, photos, follows, sessions)
    func deleteAccount(context: AuthRequestContext? = nil) async throws {
        isLoading = true
        defer { isLoading = false }

        do {
            if let context {
                // A stale destructive action must never refresh or retry with a
                // replacement session. A 401 requires signing in again.
                let _: SuccessResponse = try await APIClient.$originatingRequestContext.withValue(context) {
                    try await apiClient.request(
                        path: "/api/auth/delete-account", method: "DELETE",
                        body: nil as String?, allowRetry: false
                    )
                }
            } else {
                let _: SuccessResponse = try await apiClient.delete("/api/auth/delete-account")
            }

            #if DEBUG
            if config.enableDebugLogging {
                dlog("UserService", "Account deletion completed")
            }
            #endif
        } catch {
            #if DEBUG
            if config.enableDebugLogging {
                dlog("UserService", "Account deletion failed")
            }
            #endif
            throw error
        }
    }

    // MARK: - Banner Upload

    /// Upload banner image via POST /api/auth/banner (FormData)
    /// Server performs virus scanning, validation, and CDN upload
    func uploadBanner(image: UIImage) async throws -> String {
        let context = try uploadRequestContext()
        isUploading = true
        uploadProgress = 0.0
        defer {
            isUploading = false
            uploadProgress = 0.0
        }

        guard let imageData = ImageCompressor.compress(image) else {
            throw UserServiceError.compressionFailed
        }

        uploadProgress = 0.3

        let response = try await uploadImage(
            data: imageData,
            endpoint: "/api/auth/banner",
            fieldName: "banner",
            filename: "banner_\(Int(Date().timeIntervalSince1970)).jpg",
            context: context
        )

        try validateUploadContext(context)
        uploadProgress = 1.0

        guard let url = response.bannerUrl else {
            throw UserServiceError.noUrlInResponse
        }

        #if DEBUG
        if config.enableDebugLogging {
            dlog("UserService", "Banner upload completed")
        }
        #endif

        return url
    }

    /// Delete banner via DELETE /api/auth/banner
    func deleteBanner() async throws {
        isLoading = true
        defer { isLoading = false }

        let _: SuccessResponse = try await apiClient.delete("/api/auth/banner")

        #if DEBUG
        if config.enableDebugLogging {
            dlog("UserService", "Banner deleted")
        }
        #endif
    }

    // MARK: - Private Helpers

    private func uploadRequestContext() throws -> AuthRequestContext? {
        let context = APIClient.originatingRequestContext ?? APIClient.currentRequestContext()
        try Task.checkCancellation()
        try APIClient.validateSession(
            authenticated: true, originatingSession: APIClient.originatingSession, context: context
        )
        try APIClient.validateConsent(true, context: context)
        return context
    }

    private func validateUploadContext(_ context: AuthRequestContext?) throws {
        try Task.checkCancellation()
        try APIClient.validateSession(authenticated: true, originatingSession: nil, context: context)
        try APIClient.validateConsent(true, context: context)
    }

    /// Generic multipart image upload for avatar/banner
    private func uploadImage(
        data: Data,
        endpoint: String,
        fieldName: String,
        filename: String,
        context: AuthRequestContext?
    ) async throws -> ImageUploadResponse {

        guard let accessToken = try KeychainService.shared.getAccessToken() else {
            throw UserServiceError.unauthorized
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()

        // Add image file
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append(
            "Content-Disposition: form-data; name=\"\(fieldName)\"; filename=\"\(filename)\"\r\n"
                .data(using: .utf8)!
        )
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n".data(using: .utf8)!)

        // Close boundary
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        // Build request
        let url = config.backendURL.appendingPathComponent(endpoint)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = body

        uploadProgress = 0.5

        #if DEBUG
        if config.enableDebugLogging {
            dlog("UserService", "Sending profile media request")
        }
        #endif

        try validateUploadContext(context)
        let responseData: Data
        let response: URLResponse
        do {
            (responseData, response) = try await session.data(for: request)
        } catch {
            try validateUploadContext(context)
            throw error
        }

        try Task.checkCancellation()
        try APIClient.validateSession(authenticated: true, originatingSession: nil, context: context)

        guard let httpResponse = response as? HTTPURLResponse else {
            throw UserServiceError.invalidResponse
        }

        if httpResponse.statusCode == 403, APIClient.isConsentRequiredResponse(responseData) {
            APIClient.reportConsentRequired(context)
            throw LegalConsentError.required
        }
        try APIClient.validateConsent(true, context: context)

        uploadProgress = 0.9

        #if DEBUG
        if config.enableDebugLogging {
            dlog("UserService", "Received profile media response")
        }
        #endif

        switch httpResponse.statusCode {
        case 200, 201:
            // The backend wraps in { data: { success, avatarUrl/bannerUrl } }
            // Try wrapped first, then direct
            let decoder = JSONDecoder()
            if let wrapped = try? decoder.decode(WrappedImageUploadResponse.self, from: responseData) {
                return wrapped.data
            }
            return try decoder.decode(ImageUploadResponse.self, from: responseData)

        case 400:
            if let errorResponse = try? JSONDecoder().decode(UploadErrorResponse.self, from: responseData) {
                throw UserServiceError.serverError(errorResponse.error)
            }
            throw UserServiceError.serverError("Bad request")

        case 401:
            throw UserServiceError.unauthorized

        default:
            throw UserServiceError.serverError("Server error (\(httpResponse.statusCode))")
        }
    }
}

// MARK: - Wrapped Response

private nonisolated struct WrappedImageUploadResponse: Codable {
    let data: ImageUploadResponse
}

// MARK: - Errors

enum UserServiceError: Error, LocalizedError {
    case compressionFailed
    case unauthorized
    case invalidResponse
    case noUrlInResponse
    case serverError(String)

    var errorDescription: String? {
        switch self {
        case .compressionFailed:
            return "Failed to compress image"
        case .unauthorized:
            return "Authentication required. Please log in again."
        case .invalidResponse:
            return "Invalid response from server"
        case .noUrlInResponse:
            return "Server did not return an image URL"
        case .serverError(let message):
            return message
        }
    }
}
