import Foundation
import Observation

/// Manages deep link navigation state for the app.
/// Handles the app's custom URL scheme and transient bearer-share links.
@Observable
@MainActor
final class DeepLinkManager {
    static let shared = DeepLinkManager()
    private static let universalLinkHosts: Set<String> = ["fotolokashen.com"]

    /// When set, the app should present a location detail view for this location ID.
    var pendingLocationId: Int?

    /// Ephemeral bearer token for the dedicated public-share flow.
    var pendingShareToken: String?

    /// Whether a deep link location is currently being loaded.
    var isLoadingDeepLink = false

    /// Error message if deep link resolution fails.
    var deepLinkError: String?

    /// Set when the user verified their email from the iOS registration flow.
    /// Observe this to auto-login after email verification.
    var emailVerified = false

    /// One-time auto-login token received from the email verification deep link.
    /// Used by AuthService to exchange for proper OAuth tokens without manual login.
    var autoLoginToken: String?

    /// Set when the user completed a password reset in Safari.
    /// Observe this to prompt the user to log in with their new password.
    var passwordResetComplete = false

    private init() {}

    // MARK: - URL Handling

    /// Process an incoming URL and extract navigation intent.
    /// Returns `true` if the URL was handled as a deep link (not OAuth).
    func handleURL(_ url: URL) -> Bool {
        #if DEBUG
        if ConfigLoader.shared.enableDebugLogging {
            dlog("DeepLink", "Received incoming URL")
        }
        #endif

        // Custom scheme: fotolokashen://location/123
        if url.scheme == "fotolokashen" {
            if url.host == "location", let idString = url.pathComponents.last, let id = Int(idString) {
                navigateToLocation(id: id)
                return true
            }
            // Email verification redirect from web → app
            // URL format: fotolokashen://email-verified?token=xxxxx
            if url.host == "email-verified" {
                // Extract auto-login token if present
                let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
                let token = components?.queryItems?.first(where: { $0.name == "token" })?.value

                #if DEBUG
                if ConfigLoader.shared.enableDebugLogging {
                    dlog("DeepLink", "Email verification callback received")
                }
                #endif

                autoLoginToken = token
                emailVerified = true
                return true
            }
            // Password reset completed in Safari → return to app
            // URL format: fotolokashen://password-reset-complete
            if url.host == "password-reset-complete" {
                #if DEBUG
                if ConfigLoader.shared.enableDebugLogging {
                    dlog("DeepLink", "Password reset callback received")
                }
                #endif
                passwordResetComplete = true
                return true
            }
            // OAuth callback — not a deep link
            if url.host == "oauth-callback" {
                return false
            }
        }

        return handleShareLink(url)
    }

    private func handleShareLink(_ url: URL) -> Bool {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            return false
        }

        let prefix: String
        if scheme == "https", Self.universalLinkHosts.contains(host),
           components.port == nil || components.port == 443 {
            prefix = "/s/"
        } else if scheme == "fotolokashen", host == "share", components.port == nil {
            prefix = "/"
        } else {
            return false
        }
        guard let token = shareToken(inPercentEncodedPath: components.percentEncodedPath, prefix: prefix) else {
            return false
        }

        // Never resolve bearer shares via LocationStore or the authenticated location flow.
        deepLinkError = nil
        pendingLocationId = nil
        pendingShareToken = token
        return true
    }

    private func shareToken(inPercentEncodedPath path: String, prefix: String) -> String? {
        // Keep bounded malformed tokens verbatim for the unavailable-share UI.
        // LocationShareService validates them locally before making any request.
        let emptyPath = String(prefix.dropLast())
        guard path == emptyPath || path.hasPrefix(prefix) else { return nil }
        guard path != emptyPath else { return "" }
        let token = String(path.dropFirst(prefix.count))
        guard token.utf8.count <= 512, !token.contains("/") else { return nil }
        return token
    }

    // MARK: - Navigation

    /// Set the pending location ID to trigger navigation.
    func navigateToLocation(id: Int) {
        #if DEBUG
        if ConfigLoader.shared.enableDebugLogging {
            dlog("DeepLink", "Navigating to location")
        }
        #endif

        deepLinkError = nil
        pendingLocationId = id
    }

    /// Clear the pending navigation after it has been handled.
    func clearPendingNavigation() {
        pendingLocationId = nil
        isLoadingDeepLink = false
        deepLinkError = nil
    }

    func clearPendingShare() {
        pendingShareToken = nil
    }

    /// Resolve a location ID to a Location object.
    /// First checks the local store, then fetches from API if needed.
    func resolveLocation(id: Int) async -> Location? {
        isLoadingDeepLink = true
        deepLinkError = nil

        // Check local store first
        if let local = LocationStore.shared.locations.first(where: { $0.id == id }) {
            isLoadingDeepLink = false
            return local
        }

        // Not in local store — fetch all locations and search
        do {
            await LocationStore.shared.fetchLocations()
            if let found = LocationStore.shared.locations.first(where: { $0.id == id }) {
                isLoadingDeepLink = false
                return found
            } else {
                deepLinkError = "Location not found"
                isLoadingDeepLink = false
                return nil
            }
        }
    }
}
