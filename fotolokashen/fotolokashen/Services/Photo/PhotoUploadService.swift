import CoreLocation
import Foundation
import Observation
import OSLog
import UIKit

private struct SecureUploadAttempt {
    let data: Data
    let filename: String
    let uploadType: String
    let metadata: [String: Any]?
    let accessToken: String
    let context: AuthRequestContext?
    let allowRetry: Bool
}

/// Service for secure photo uploads via server-mediated endpoint
/// All uploads go through /api/photos/upload for virus scanning,
/// format validation, and compression before reaching CDN
///
// REVIEW: uploadSecurely() has inconsistent response handling — tries both wrapped { data: ... } and
//    direct SecureUploadResponse formats. Pick one canonical format matching the backend.
@MainActor
@Observable
final class PhotoUploadService: PhotoUploadServicing {
    
    // MARK: - Observable Properties
    
    var isUploading = false
    var uploadProgress = 0.0
    
    // MARK: - Properties
    
    private let apiClient = APIClient.shared
    private let imageCompressor = ImageCompressor()
    private let config = ConfigLoader.shared
    private let uploadSession: URLSession
    private let accessTokenProvider: () throws -> String?

    init(
        uploadSession: URLSession = .shared,
        accessTokenProvider: @escaping () throws -> String? = {
            try KeychainService.shared.getAccessToken()
        }
    ) {
        self.uploadSession = uploadSession
        self.accessTokenProvider = accessTokenProvider
    }
    
    // MARK: - Upload Photo
    
    /// Upload photo to a location via secure server endpoint
    /// Server performs: virus scanning, format validation, HEIC/TIFF conversion, compression
    func uploadPhoto(
        image: UIImage,
        locationId: Int,
        location: CLLocation?,
        caption: String? = nil
    ) async throws -> Photo {
        // Delegate to the EXIF-aware overload with nil metadata
        try await uploadPhoto(
            image: image,
            locationId: locationId,
            location: location,
            caption: caption,
            exifMetadata: nil
        )
    }

    /// Upload photo with extracted EXIF metadata to a location via secure server endpoint.
    /// When exifMetadata is provided, its GPS and camera data are forwarded to the server.
    func uploadPhoto(
        image: UIImage,
        locationId: Int,
        location: CLLocation?,
        caption: String? = nil,
        exifMetadata: EXIFMetadata?
    ) async throws -> Photo {
        // Compress and delegate to the data-based path so both entry points
        // share a single network/association implementation.
        guard let compressedData = ImageCompressor.compress(image) else {
            Log.photos.error("Photo compression failed")
            throw PhotoUploadError.compressionFailed
        }
        return try await uploadCompressedPhoto(
            data: compressedData,
            locationId: locationId,
            location: location,
            caption: caption,
            exifMetadata: exifMetadata
        )
    }

    /// Phase 1d — Upload an already-compressed photo (skip-recompression path).
    ///
    /// `PhotoUploadQueue` calls this directly so it doesn't have to decode
    /// `Data → UIImage → re-compress` for every job. The compressed bytes
    /// are sent verbatim through the secure multipart endpoint.
    func uploadCompressedPhoto(
        data compressedData: Data,
        filename: String? = nil,
        locationId: Int,
        location: CLLocation?,
        caption: String? = nil,
        exifMetadata: EXIFMetadata?
    ) async throws -> Photo {
        let context = try authorizedRequestContext()
        isUploading = true
        uploadProgress = 0.0

        do {
            uploadProgress = 0.2

            #if DEBUG
            if config.enableDebugLogging {
                dlog("PhotoUpload", "Uploading pre-compressed photo")
            }
            #endif

            // Step 2: Build metadata for GPS/EXIF data
            let metadata = buildUploadMetadata(location: location, exif: exifMetadata)
            
            uploadProgress = 0.3
            
            // Step 3: Upload via secure server endpoint
            // Server performs: virus scan, format validation, additional compression
            #if DEBUG
            if config.enableDebugLogging {
                dlog("PhotoUpload", "Starting secure upload")
            }
            #endif
            
            let secureResponse = try await uploadSecurely(
                data: compressedData,
                filename: filename ?? "photo_\(Int(Date().timeIntervalSince1970)).jpg",
                uploadType: "location",
                metadata: metadata,
                context: context
            )
            guard APIClient.protectedWorkAllowed(context) else { throw CancellationError() }
            
            uploadProgress = 0.9
            
            #if DEBUG
            if config.enableDebugLogging {
                dlog("PhotoUpload", "Secure upload completed")
            }
            #endif
            
            // Step 4: Associate photo with location
            #if DEBUG
            if config.enableDebugLogging {
                dlog("PhotoUpload", "Associating uploaded photo")
            }
            #endif
            
            let associateRequest = AssociatePhotoRequest.make(
                upload: secureResponse.upload,
                caption: caption,
                location: location,
                exif: exifMetadata
            )
            
            let photo: Photo = try await APIClient.$originatingRequestContext.withValue(context) {
                try await apiClient.post(
                    "/api/locations/\(locationId)/photos",
                    body: associateRequest
                )
            }
            guard APIClient.protectedWorkAllowed(context) else { throw CancellationError() }
            
            uploadProgress = 1.0
            
            #if DEBUG
            if config.enableDebugLogging {
                dlog("PhotoUpload", "Photo association completed")
            }
            #endif
            
            isUploading = false
            Log.photos.notice("Photo upload and association completed")
            return photo
            
        } catch {
            isUploading = false
            Log.photos.error("Photo upload failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            
            #if DEBUG
            if config.enableDebugLogging {
                dlog("PhotoUpload", "Photo upload failed")
            }
            #endif
            
            throw error
        }
    }

    /// Upload without associating, so an editor can retain the server's receipt
    /// if the subsequent association has an uncertain outcome.
    func stageEditorPhoto(
        data: Data,
        filename: String,
        exif: EXIFMetadata?,
        context: AuthRequestContext,
        location: CLLocation? = nil
    ) async throws -> SecureUploadDetails {
        try Task.checkCancellation()
        guard APIClient.protectedWorkAllowed(context) else { throw LegalConsentError.unavailable }
        let response = try await uploadSecurely(
            data: data,
            filename: filename,
            uploadType: "location",
            metadata: buildUploadMetadata(location: location, exif: exif),
            context: context
        )
        return response.upload
    }

    /// Associate a previously staged upload under the same authorization context.
    func associateEditorPhoto(
        _ upload: SecureUploadDetails,
        locationId: Int,
        caption: String?,
        exif: EXIFMetadata?,
        context: AuthRequestContext,
        location: CLLocation? = nil
    ) async throws -> Photo {
        try Task.checkCancellation()
        guard APIClient.protectedWorkAllowed(context) else { throw LegalConsentError.unavailable }
        let request = AssociatePhotoRequest.make(upload: upload, caption: caption, location: location, exif: exif)
        return try await APIClient.$originatingRequestContext.withValue(context) {
            try await apiClient.post("/api/locations/\(locationId)/photos", body: request)
        }
    }
}

private extension PhotoUploadService {
    func authorizedRequestContext() throws -> AuthRequestContext? {
        let context = APIClient.originatingRequestContext ?? APIClient.currentRequestContext()
        if let origin = APIClient.originatingSession, context?.session != origin {
            throw CancellationError()
        }
        guard APIClient.protectedWorkAllowed(context) else { throw LegalConsentError.unavailable }
        return context
    }
    
    // MARK: - Secure Upload
    
    /// Upload photo via secure server endpoint with virus scanning
    /// - Parameters:
    ///   - data: Image data (JPEG)
    ///   - filename: Original filename
    ///   - uploadType: Type of upload (location, avatar, banner)
    ///   - metadata: Optional GPS/EXIF metadata
    /// - Returns: SecureUploadResponse with CDN URL and file details
    private func uploadSecurely(
        data: Data,
        filename: String,
        uploadType: String,
        metadata: [String: Any]?,
        context: AuthRequestContext?,
        allowRetry: Bool = true
    ) async throws -> SecureUploadResponse {
        
        // Get auth token
        guard let accessToken = try accessTokenProvider() else {
            throw PhotoUploadError.unauthorized
        }
        
        let request = makeSecureUploadRequest(
            data: data,
            filename: filename,
            uploadType: uploadType,
            metadata: metadata,
            accessToken: accessToken
        )
        
        #if DEBUG
        if config.enableDebugLogging {
            dlog("PhotoUpload", "Sending secure upload request")
        }
        #endif
        
        // Send request
        guard APIClient.protectedWorkAllowed(context) else { throw LegalConsentError.unavailable }
        let (responseData, response) = try await uploadSession.data(for: request)
        try Task.checkCancellation()
        guard APIClient.sessionIsCurrent(context) else { throw CancellationError() }
        
        guard let httpResponse = response as? HTTPURLResponse else {
            throw PhotoUploadError.invalidResponse
        }
        
        #if DEBUG
        if config.enableDebugLogging {
            dlog("PhotoUpload", "Received secure upload response")
        }
        #endif
        
        return try await handleSecureUploadResponse(
            httpResponse,
            data: responseData,
            attempt: SecureUploadAttempt(
                data: data,
                filename: filename,
                uploadType: uploadType,
                metadata: metadata,
                accessToken: accessToken,
                context: context,
                allowRetry: allowRetry
            )
        )
    }

    private func makeSecureUploadRequest(
        data: Data,
        filename: String,
        uploadType: String,
        metadata: [String: Any]?,
        accessToken: String
    ) -> URLRequest {
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"photo\"; filename=\"\(filename)\"\r\n".data(using: .utf8)!)
        body.append("Content-Type: image/jpeg\r\n\r\n".data(using: .utf8)!)
        body.append(data)
        body.append("\r\n".data(using: .utf8)!)
        body.append("--\(boundary)\r\n".data(using: .utf8)!)
        body.append("Content-Disposition: form-data; name=\"uploadType\"\r\n\r\n".data(using: .utf8)!)
        body.append("\(uploadType)\r\n".data(using: .utf8)!)
        if let metadata, let metadataJson = try? JSONSerialization.data(withJSONObject: metadata) {
            body.append("--\(boundary)\r\n".data(using: .utf8)!)
            body.append("Content-Disposition: form-data; name=\"metadata\"\r\n\r\n".data(using: .utf8)!)
            body.append(metadataJson)
            body.append("\r\n".data(using: .utf8)!)
        }
        body.append("--\(boundary)--\r\n".data(using: .utf8)!)

        var request = URLRequest(url: config.backendURL.appendingPathComponent("/api/photos/upload"))
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        request.httpBody = body
        return request
    }

    private func handleSecureUploadResponse(
        _ httpResponse: HTTPURLResponse,
        data responseData: Data,
        attempt: SecureUploadAttempt
    ) async throws -> SecureUploadResponse {
        switch httpResponse.statusCode {
        case 200, 201:
            guard APIClient.protectedWorkAllowed(attempt.context) else { throw CancellationError() }
            // Parse response - backend wraps in { data: ... }
            let decoder = JSONDecoder()
            
            // Try to decode wrapped response first
            if let wrapped = try? decoder.decode(WrappedSecureUploadResponse.self, from: responseData) {
                return wrapped.data
            }
            
            // Fallback to direct response
            return try decoder.decode(SecureUploadResponse.self, from: responseData)
            
        case 400:
            // Parse error message
            if let errorResponse = try? JSONDecoder().decode(UploadErrorResponse.self, from: responseData) {
                switch errorResponse.code {
                case "SECURITY_VIOLATION":
                    throw PhotoUploadError.virusScanFailed(errorResponse.error)
                case "INVALID_FILE_TYPE":
                    throw PhotoUploadError.invalidFileType(errorResponse.error)
                case "FILE_TOO_LARGE":
                    throw PhotoUploadError.fileTooLarge(errorResponse.error)
                default:
                    throw PhotoUploadError.serverError(errorResponse.error)
                }
            }
            throw PhotoUploadError.serverError("Bad request (\(httpResponse.statusCode))")
            
        case 401:
            guard APIClient.protectedWorkAllowed(attempt.context) else { throw CancellationError() }
            if attempt.allowRetry {
                try await APIClient.refreshForRetry(
                    staleAccessToken: attempt.accessToken, context: attempt.context
                )
                guard APIClient.protectedWorkAllowed(attempt.context) else { throw CancellationError() }
                return try await uploadSecurely(
                    data: attempt.data,
                    filename: attempt.filename,
                    uploadType: attempt.uploadType,
                    metadata: attempt.metadata,
                    context: attempt.context,
                    allowRetry: false
                )
            }
            throw PhotoUploadError.unauthorized

        case 403:
            if APIClient.isConsentRequiredResponse(responseData) {
                APIClient.reportConsentRequired(attempt.context)
                throw LegalConsentError.required
            }
            throw APIError.forbidden

        case 413:
            throw PhotoUploadError.fileTooLarge("Try a smaller photo.")

        case 429:
            throw APIError.rateLimited(
                retryNotBefore: APIError.retryNotBefore(
                    from: httpResponse.value(forHTTPHeaderField: "Retry-After")
                )
            )
            
        default:
            if let errorResponse = try? JSONDecoder().decode(UploadErrorResponse.self, from: responseData) {
                throw PhotoUploadError.serverError(errorResponse.error)
            }
            throw PhotoUploadError.serverError("Server error (\(httpResponse.statusCode))")
        }
    }
    
    /// Build metadata dictionary for upload.
    /// When EXIF metadata is available, its values take priority (richer data from photo).
    /// Falls back to CLLocation GPS and generic device info when EXIF is absent.
    private func buildUploadMetadata(location: CLLocation?, exif: EXIFMetadata? = nil) -> [String: Any] {
        // If we have extracted EXIF metadata, use it as the primary source
        if let exif = exif {
            var metadata = exif.toUploadMetadata()
            // If EXIF has no GPS but we have CLLocation, supplement it
            if !exif.hasGPS, let loc = location {
                metadata["hasGPS"] = true
                metadata["lat"] = loc.coordinate.latitude
                metadata["lng"] = loc.coordinate.longitude
                metadata["altitude"] = loc.altitude
            }
            return metadata
        }

        // Fallback: CLLocation only (legacy camera-capture path)
        var metadata: [String: Any] = [:]
        
        if let loc = location {
            metadata["hasGPS"] = true
            metadata["lat"] = loc.coordinate.latitude
            metadata["lng"] = loc.coordinate.longitude
            metadata["altitude"] = loc.altitude
        } else {
            metadata["hasGPS"] = false
        }
        
        // Add device info (will be sanitized server-side)
        metadata["camera"] = [
            "make": "Apple",
            "model": UIDevice.current.model
        ]
        
        return metadata
    }
    
}

// MARK: - Request/Response Models

/// Request to associate uploaded photo with a location.
/// Optional EXIF fields are omitted from the JSON body when nil.
nonisolated struct AssociatePhotoRequest: Codable {
    let fileId: String
    let filePath: String
    let url: String
    let thumbnailUrl: String?
    let width: Int?
    let height: Int?
    let caption: String?
    let gpsLatitude: Double?
    let gpsLongitude: Double?
    let gpsAltitude: Double?
    var dateTaken: String?
    var cameraMake: String?
    var cameraModel: String?
    var lensMake: String?
    var lensModel: String?
    var iso: Int?
    var focalLength: String?
    var aperture: String?
    var shutterSpeed: String?
    var exposureMode: String?
    var whiteBalance: String?
    var flash: String?
    var orientation: Int?
    var colorSpace: String?

    /// Builds the association payload. GPS prefers the CLLocation and falls back to EXIF GPS;
    /// camera/exposure fields come from EXIF.
    static func make(
        upload: SecureUploadDetails,
        caption: String?,
        location: CLLocation?,
        exif: EXIFMetadata?
    ) -> AssociatePhotoRequest {
        AssociatePhotoRequest(
            fileId: upload.fileId,
            filePath: upload.filePath,
            url: upload.url,
            thumbnailUrl: upload.thumbnailUrl,
            width: upload.width,
            height: upload.height,
            caption: caption,
            gpsLatitude: location?.coordinate.latitude ?? exif?.latitude,
            gpsLongitude: location?.coordinate.longitude ?? exif?.longitude,
            gpsAltitude: location?.altitude ?? exif?.altitude,
            dateTaken: exif?.dateTaken.map { ISO8601DateFormatter().string(from: $0) },
            cameraMake: exif?.cameraMake,
            cameraModel: exif?.cameraModel,
            lensMake: exif?.lensMake,
            lensModel: exif?.lensModel,
            iso: exif?.iso,
            focalLength: exif?.focalLength,
            aperture: exif?.aperture,
            shutterSpeed: exif?.shutterSpeed,
            exposureMode: exif?.exposureMode,
            whiteBalance: exif?.whiteBalance,
            flash: exif?.flash,
            orientation: exif?.orientation,
            colorSpace: exif?.colorSpace
        )
    }
}

/// Wrapped response from /api/photos/upload
nonisolated struct WrappedSecureUploadResponse: Codable {
    let data: SecureUploadResponse
}

/// Error response from upload endpoint
nonisolated struct UploadErrorResponse: Codable {
    let error: String
    let code: String?
}

// MARK: - Errors

enum PhotoUploadError: Error, LocalizedError {
    case compressionFailed
    case unauthorized
    case invalidResponse
    case virusScanFailed(String)
    case invalidFileType(String)
    case fileTooLarge(String)
    case serverError(String)
    // Legacy errors (for backwards compatibility)
    case imagekitUploadFailed
    case invalidImageKitResponse(String)
    
    var errorDescription: String? {
        switch self {
        case .compressionFailed:
            return "Failed to compress image"
        case .unauthorized:
            return "Authentication required. Please log in again."
        case .invalidResponse:
            return "Invalid response from server"
        case .virusScanFailed(let message):
            return "Security check failed: \(message)"
        case .invalidFileType(let message):
            return "Invalid file type: \(message)"
        case .fileTooLarge(let message):
            return "File too large: \(message)"
        case .serverError(let message):
            return "Upload failed: \(message)"
        case .imagekitUploadFailed:
            return "Failed to upload image"
        case .invalidImageKitResponse(let message):
            return "Upload error: \(message)"
        }
    }
}
