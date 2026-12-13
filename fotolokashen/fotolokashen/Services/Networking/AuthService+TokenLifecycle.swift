import Foundation
import OSLog
import UIKit

extension AuthService {
    /// Called by `APIClient` when an authenticated request is rejected with 401.
    /// Shares the same single-flight refresh as every other caller, so a burst of
    /// concurrent 401s produces exactly one token exchange.
    func refreshAccessTokenForRetry(staleAccessToken: String?) async throws {
        if let origin = Self.profileRequestGeneration, origin != sessionGeneration {
            throw CancellationError()
        }
        // The in-flight dedup in `refreshToken()` only covers overlapping calls. A request
        // that 401s just after a refresh completed would otherwise start a second exchange,
        // superseding the session again. If the Keychain already holds a different token,
        // the 401 was caused by the caller's stale token — nothing to refresh.
        if let staleAccessToken, try keychainService.getAccessToken() != staleAccessToken {
            #if DEBUG
            if config.enableDebugLogging {
                dlog("AuthService", "Token already rotated; retrying without refresh")
            }
            #endif
            return
        }

        try await refreshToken()
    }

    /// Refresh access token using refresh token.
    func refreshTokenIfNeeded() async throws {
        guard try keychainService.needsRefresh() else {
            #if DEBUG
            if config.enableDebugLogging {
                dlog("AuthService", "Token is valid; refresh not needed")
            }
            #endif
            return
        }

        #if DEBUG
        if config.enableDebugLogging {
            dlog("AuthService", "Refreshing access token")
        }
        #endif

        try await refreshToken()
    }

    /// Concurrent callers share one request because the server supersedes the previous
    /// `ios` session on every refresh.
    func refreshToken() async throws {
        guard !isLoggingOut else { throw CancellationError() }
        let generation = sessionGeneration
        let task: Task<Void, Error>
        if let existing = refreshTask {
            task = existing
        } else {
            task = Task {
                defer {
                    if generation == sessionGeneration { refreshTask = nil }
                }
                try await performTokenRefresh(generation: generation)
            }
            refreshTask = task
        }

        do {
            try await task.value
        } catch {
            guard generation == sessionGeneration else { throw CancellationError() }
            throw error
        }
        guard generation == sessionGeneration else { throw CancellationError() }
    }

    private func performTokenRefresh(generation: UUID) async throws {
        guard generation == sessionGeneration else { throw CancellationError() }
        guard let refreshToken = try keychainService.getRefreshToken() else {
            throw AuthError.noRefreshToken
        }

        let deviceName = UIDevice.current.name
        let systemVersion = UIDevice.current.systemVersion
        let model = UIDevice.current.model
        let userAgent = "fotolokashen-ios/1.0 (iOS \(systemVersion); \(model))"

        let refreshRequest = RefreshTokenRequest(
            grantType: "refresh_token",
            refreshToken: refreshToken,
            clientId: config.oauthClientId,
            deviceName: deviceName,
            userAgent: userAgent,
            ipAddress: nil,
            country: Locale.current.region?.identifier
        )

        let refreshResponse: RefreshTokenResponse = try await apiClient.post(
            "/api/auth/oauth/token",
            body: refreshRequest,
            authenticated: false
        )
        guard generation == sessionGeneration else { throw CancellationError() }

        #if DEBUG
        if config.enableDebugLogging {
            dlog("AuthService", "Access token refreshed")
        }
        #endif

        let newExpiresAt = Date().addingTimeInterval(TimeInterval(refreshResponse.expiresIn))
        try keychainService.updateAccessToken(refreshResponse.accessToken, expiresAt: newExpiresAt)
    }

    /// Logout user. A generation-bound consent action must still own the session
    /// before any mutation or credential access on the main actor.
    /// Returns the logout generation, including when credential access preserves
    /// that session; nil means the action was skipped or its session was replaced.
    @discardableResult
    func logout(expectedGeneration: UUID? = nil) async -> UUID? {
        guard !isLoggingOut else { return nil }
        if let expectedGeneration {
            guard expectedGeneration == sessionGeneration, isAuthenticated else { return nil }
            // Preserve consent-only clearing, even if credential access later fails.
            LocationStore.shared.clear()
        }
        advanceSessionGeneration()
        let generation = sessionGeneration
        isLoggingOut = true
        retireInteractiveAuth()
        isLoading = true
        defer {
            if generation == sessionGeneration {
                isLoggingOut = false
                isLoading = false
            }
        }

        do {
            if let refreshToken = try keychainService.getRefreshToken() {
                let revokeRequest = RevokeRequest(
                    token: refreshToken,
                    clientId: config.oauthClientId
                )

                let _: RevokeTokenResponse = try await apiClient.post(
                    "/api/auth/oauth/revoke",
                    body: revokeRequest,
                    authenticated: false
                )
                guard generation == sessionGeneration else { return nil }

                #if DEBUG
                if config.enableDebugLogging {
                    dlog("AuthService", "Server token revocation completed")
                }
                #endif
            }

            try keychainService.clearTokens()
            isAuthenticated = false
            currentUser = nil
        } catch {
            guard generation == sessionGeneration else { return nil }
            if error is KeychainAccessFailure {
                errorMessage = "Unable to access saved credentials. Your session has been preserved."
                return generation
            }
            #if DEBUG
            if config.enableDebugLogging {
                dlog("AuthService", "Logout failed")
            }
            #endif
            try? keychainService.clearTokens()
            isAuthenticated = false
            currentUser = nil
        }
        return generation
    }
}
