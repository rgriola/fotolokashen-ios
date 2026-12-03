import Foundation
import OSLog

// MARK: - Bounded Async Timeout

/// Thrown by `withTimeout` when `operation` doesn't complete within `seconds`.
struct TaskTimeoutError: LocalizedError {
    var errorDescription: String? { "The request timed out. Please check your connection and try again." }
}

/// Races `operation` against a timer so a hung await (e.g. a `URLSession` task
/// left dangling by the OS after app suspension, which never fires its own
/// `timeoutIntervalForRequest`/`timeoutIntervalForResource`) can never block
/// the caller forever. Callers should still reset their own loading flags in
/// a `defer` — this only guarantees that defer eventually runs.
func withTimeout<T: Sendable>(
    seconds: TimeInterval,
    operation: @escaping @Sendable () async throws -> T
) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await operation() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw TaskTimeoutError()
        }
        defer { group.cancelAll() }
        guard let result = try await group.next() else { throw TaskTimeoutError() }
        return result
    }
}

// MARK: - Notification Names

extension Notification.Name {
    /// Posted when a request is rejected with 401 and a token refresh could not recover it,
    /// indicating the auth session is genuinely invalid
    static let authSessionInvalidated = Notification.Name("authSessionInvalidated")
}

// MARK: - Token Refresh Hook

/// Supplies a fresh access token when a request is rejected with 401.
/// Implemented by `AuthService` and registered at launch so `APIClient` can recover
/// from a stale token without depending on `AuthService` directly.
@MainActor
protocol TokenRefreshing: AnyObject {
    /// - Parameter staleAccessToken: the token the failed request actually sent, or nil if
    ///   unknown. Lets the refresher skip the exchange when the token has already been
    ///   rotated by someone else.
    func refreshAccessTokenForRetry(staleAccessToken: String?) async throws
}

/// Network client for making API requests to fotolokashen backend.
/// Nonisolated and immutable so requests and JSON decoding run off the main actor.
nonisolated final class APIClient: Sendable {
    
    // MARK: - Singleton
    
    static let shared = APIClient()

    // MARK: - Token Refresh Registration

    /// Registered by `AuthService` at launch. Weak so the client never keeps the
    /// auth service alive. MainActor-isolated because `AuthService` is.
    @MainActor private static weak var tokenRefresher: TokenRefreshing?

    /// Wire up the token refresher. Call once during app startup.
    @MainActor
    static func setTokenRefresher(_ refresher: TokenRefreshing?) {
        tokenRefresher = refresher
    }

    /// Attempt one token refresh. Returns false when there is no refresher registered
    /// or the refresh failed, in which case the 401 stands.
    @MainActor
    private static func attemptTokenRefresh(staleAccessToken: String?) async -> Bool {
        guard let refresher = tokenRefresher else { return false }
        do {
            try await refresher.refreshAccessTokenForRetry(staleAccessToken: staleAccessToken)
            return true
        } catch {
            #if DEBUG
            dlog("APIClient", "Token refresh for retry failed")
            #endif
            return false
        }
    }

    /// Posted on the main actor: observers drive UI (logout) off this notification.
    private static func notifySessionInvalidated() async {
        await MainActor.run {
            NotificationCenter.default.post(name: .authSessionInvalidated, object: nil)
        }
    }
    
    // MARK: - Properties
    
    private let baseURL: URL
    private let session: URLSession
    private let transientSession: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let accessTokenProvider: (@Sendable () async throws -> String?)?
    
    // MARK: - Initialization
    
    private init() {
        self.baseURL = ConfigLoader.shared.backendURL

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        self.session = URLSession(configuration: config)

        self.transientSession = Self.makeTransientSession()

        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601

        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.accessTokenProvider = nil
    }

    /// Test-only initializer that accepts an injected session and base URL.
    /// Used by `APIClientTests` to wire a `URLProtocol` stub. Not intended for
    /// production callers — use `APIClient.shared` instead.
    internal init(
        session: URLSession,
        baseURL: URL,
        accessTokenProvider: (@Sendable () async throws -> String?)? = nil
    ) {
        self.baseURL = baseURL
        self.session = session
        // Exercise the production privacy configuration while retaining the URLProtocol fixture.
        self.transientSession = Self.makeTransientSession(protocolClasses: session.configuration.protocolClasses)
        self.decoder = JSONDecoder()
        self.decoder.dateDecodingStrategy = .iso8601
        self.encoder = JSONEncoder()
        self.encoder.dateEncodingStrategy = .iso8601
        self.accessTokenProvider = accessTokenProvider
    }

    private static func makeTransientSession(protocolClasses: [AnyClass]? = nil) -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = protocolClasses
        config.timeoutIntervalForRequest = 30
        config.timeoutIntervalForResource = 60
        config.urlCache = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpCookieStorage = nil
        config.httpShouldSetCookies = false
        config.urlCredentialStorage = nil
        return URLSession(configuration: config, delegate: TransientSessionDelegate(), delegateQueue: nil)
    }

    deinit {
        transientSession.invalidateAndCancel()
    }
    
    // MARK: - Request Methods
    
    /// Make a POST request
    func post<T: Decodable & Sendable, B: Encodable & Sendable>(
        _ path: String,
        body: B,
        authenticated: Bool = true
    ) async throws -> T {
        try await request(path: path, method: "POST", body: body, authenticated: authenticated)
    }

    /// Make a POST request without a JSON body.
    func post<T: Decodable & Sendable>(
        _ path: String,
        authenticated: Bool = true
    ) async throws -> T {
        try await request(path: path, method: "POST", body: nil as String?, authenticated: authenticated)
    }
    
    /// Make a GET request
    func get<T: Decodable & Sendable>(
        _ path: String,
        authenticated: Bool = true
    ) async throws -> T {
        try await request(path: path, method: "GET", body: nil as String?, authenticated: authenticated)
    }

    /// Make an anonymous GET without cookies, credentials, redirects or a local cache.
    func getTransient<T: Decodable & Sendable>(
        _ path: String
    ) async throws -> T {
        try await request(
            path: path,
            method: "GET",
            body: nil as String?,
            authenticated: false,
            useTransientSession: true
        )
    }
    
    /// Make a PATCH request
    func patch<T: Decodable & Sendable, B: Encodable & Sendable>(
        _ path: String,
        body: B,
        authenticated: Bool = true
    ) async throws -> T {
        try await request(path: path, method: "PATCH", body: body, authenticated: authenticated)
    }

    /// Make a PUT request
    func put<T: Decodable & Sendable, B: Encodable & Sendable>(
        _ path: String,
        body: B,
        authenticated: Bool = true
    ) async throws -> T {
        try await request(path: path, method: "PUT", body: body, authenticated: authenticated)
    }

    /// Make a DELETE request
    func delete<T: Decodable & Sendable>(
        _ path: String,
        authenticated: Bool = true
    ) async throws -> T {
        try await request(path: path, method: "DELETE", body: nil as String?, authenticated: authenticated)
    }

    /// DELETE with request body
    func delete<T: Decodable & Sendable, B: Encodable & Sendable>(
        _ path: String,
        body: B,
        authenticated: Bool = true
    ) async throws -> T {
        try await request(path: path, method: "DELETE", body: body, authenticated: authenticated)
    }

    // MARK: - User API

    /// Get the current authenticated user via /api/v1/users/me
    func getCurrentUser() async throws -> User {
        let response: V1MeResponse = try await get("/api/v1/users/me", authenticated: true)
        return response.user
    }
    
    // MARK: - Core Request Method
    
    @concurrent
    private func request<T: Decodable & Sendable, B: Encodable & Sendable>(
        path: String,
        method: String,
        body: B? = nil as String?,
        authenticated: Bool = true,
        allowRetry: Bool = true,
        useTransientSession: Bool = false
    ) async throws -> T {
        // Build URL using string concatenation to preserve query parameters
        // (appendingPathComponent percent-encodes ? and & characters, breaking query strings)
        let baseString = baseURL.absoluteString.hasSuffix("/")
            ? String(baseURL.absoluteString.dropLast())
            : baseURL.absoluteString
        let fullPath = path.hasPrefix("/") ? path : "/\(path)"
        guard let url = URL(string: baseString + fullPath) else {
            throw URLError(.badURL)
        }
        if useTransientSession {
            guard url.scheme?.lowercased() == "https",
                  url.host != nil, url.user == nil, url.password == nil else {
                throw URLError(.badURL)
            }
        }
        
        // Encode body if present
        let bodyData: Data? = try body.map { try encoder.encode($0) }
        
        // Prepare request with headers and authentication
        let accessToken: String?
        if authenticated, let accessTokenProvider {
            guard let token = try await accessTokenProvider() else {
                throw APIError.unauthorized
            }
            accessToken = token
        } else {
            accessToken = authenticated ? try await Self.readAccessToken() : nil
        }
        var request = prepareRequest(
            url: url,
            method: method,
            body: bodyData,
            accessToken: accessToken
        )
        if useTransientSession {
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.httpShouldHandleCookies = false
            request.setValue("no-store, no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        }
        
        // Make request
        #if DEBUG
        let started = ContinuousClock.now
        #endif
        var data: Data
        let response: URLResponse
        do {
            let requestSession = useTransientSession ? transientSession : session
            (data, response) = try await requestSession.data(for: request)
        } catch {
            if Log.failure(error) == .cancelled {
                Log.debug("Request cancelled", logger: Log.network)
            } else {
                Log.network.error("Request transport failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            }
            if useTransientSession {
                if error is CancellationError { throw CancellationError() }
                // URLError.userInfo may contain the bearer URL; never propagate it.
                throw URLError((error as? URLError)?.code ?? .unknown)
            }
            throw error
        }
        defer {
            // Best-effort clearing of the raw response buffer; decoded DTOs remain transient.
            if useTransientSession {
                data.resetBytes(in: data.startIndex..<data.endIndex)
            }
        }

        // Validate response
        let httpResponse = try validateResponse(response)
        #if DEBUG
        if Log.debugEnabled {
            let elapsed = started.duration(to: .now)
            Log.network.debug("Request completed; status=\(httpResponse.statusCode, privacy: .public); duration=\(elapsed, privacy: .public)")
        }
        #endif
        if httpResponse.statusCode >= 400 {
            Log.network.error("HTTP request rejected; status=\(httpResponse.statusCode, privacy: .public)")
        }

        // A 401 on an authenticated request is far more often a stale access token than a
        // dead session. Refresh once and retry before tearing the user's session down —
        // logging out on the first 401 turns any transient server-side auth blip into a logout.
        if httpResponse.statusCode == 401 && authenticated {
            // Which token this attempt actually sent. If it has since been rotated by another
            // request, the refresher skips the exchange and we just retry with the current one —
            // otherwise N staggered 401s would trigger N sequential refreshes.
            let sentAccessToken = request.value(forHTTPHeaderField: "Authorization")
                .flatMap { $0.hasPrefix("Bearer ") ? String($0.dropFirst(7)) : nil }

            if allowRetry, await Self.attemptTokenRefresh(staleAccessToken: sentAccessToken) {
                return try await self.request(
                    path: path,
                    method: method,
                    body: body,
                    authenticated: authenticated,
                    allowRetry: false,
                    useTransientSession: useTransientSession
                )
            }
            await Self.notifySessionInvalidated()
            Log.auth.notice("Session invalidated after unauthorized request")
            throw APIError.unauthorized
        }

        // Handle status code and decode
        return try handleStatusCode(
            httpResponse.statusCode,
            data: data,
            retryAfter: httpResponse.value(forHTTPHeaderField: "Retry-After"),
            redactErrorDetails: useTransientSession
        )
    }
    
    // MARK: - Private Helpers
    
    /// Prepare URLRequest with method and headers
    private func prepareRequest(
        url: URL,
        method: String,
        body: Data?,
        accessToken: String?
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")

        if let accessToken {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }

        if let body = body {
            request.httpBody = body
        }

        return request
    }

    /// Read the access token for an authenticated request.
    /// `KeychainService` is main-actor isolated, so the read hops to the main actor.
    @MainActor
    private static func readAccessToken() throws -> String {
        guard let accessToken = try KeychainService.shared.getAccessToken() else {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("APIClient", "No access token available in Keychain")
            }
            #endif
            throw APIError.unauthorized
        }

        #if DEBUG
        if ConfigLoader.shared.enableDebugLogging {
            dlog("APIClient", "Authenticated request prepared")
        }
        #endif

        return accessToken
    }
    
    /// Validate and extract HTTPURLResponse
    private func validateResponse(_ response: URLResponse) throws -> HTTPURLResponse {
        guard let httpResponse = response as? HTTPURLResponse else {
            Log.network.error("Non-HTTP response rejected")
            throw APIError.invalidResponse
        }
        
        #if DEBUG
        if ConfigLoader.shared.enableDebugLogging {
            dlog("APIClient", "Received HTTP response")
        }
        #endif
        
        return httpResponse
    }
    
    /// Handle HTTP status codes and decode response
    private func handleStatusCode<T: Decodable>(
        _ statusCode: Int,
        data: Data,
        retryAfter: String?,
        redactErrorDetails: Bool = false
    ) throws -> T {
        switch statusCode {
        case 200...299:
            do {
                return try decoder.decode(T.self, from: data)
            } catch {
                Log.network.error("Response decoding failed")
                if redactErrorDetails {
                    throw APIError.decodingFailed(DecodingError.dataCorrupted(.init(
                        codingPath: [],
                        debugDescription: "Invalid public share response"
                    )))
                }
                throw APIError.decodingFailed(error)
            }
            
        case 401:
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("APIClient", "Unauthenticated request returned 401")
            }
            #endif
            // Reached only for unauthenticated requests (e.g. login). Authenticated 401s are
            // handled in `request(...)`, which refreshes and retries before invalidating.
            throw APIError.unauthorized
            
        case 403:
            throw APIError.forbidden
            
        case 404:
            throw APIError.notFound

        case 429:
            throw APIError.rateLimited(
                retryNotBefore: APIError.retryNotBefore(from: retryAfter)
            )
            
        default:
            if !redactErrorDetails, let errorResponse = try? decoder.decode(ErrorResponse.self, from: data) {
                throw APIError.apiError(errorResponse.error, errorResponse.code)
            }
            throw APIError.unknownError(statusCode)
        }
    }
}

/// Bearer paths must not be forwarded to redirect destinations or used with session credentials.
private nonisolated final class TransientSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        // Preserve normal TLS trust validation; refuse HTTP credential challenges.
        completionHandler(
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                ? .performDefaultHandling : .cancelAuthenticationChallenge,
            nil
        )
    }
}

// MARK: - Error Response

nonisolated struct ErrorResponse: Codable {
    let error: String
    let code: String?
}

// MARK: - Me Response (legacy /api/auth/me)

nonisolated struct MeResponse: Codable {
    let user: User
}

// MARK: - Success Response

/// Generic success response for delete/update operations
nonisolated struct SuccessResponse: Codable {
    let success: Bool?
    let message: String?
}

// MARK: - API Errors

enum APIError: Error, LocalizedError {
    case invalidResponse
    case unauthorized
    case forbidden
    case notFound
    case rateLimited(retryNotBefore: Date)
    case decodingFailed(Error)
    case apiError(String, String?)
    case unknownError(Int)
    
    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid response from server"
        case .unauthorized:
            return "Authentication required. Please log in again."
        case .forbidden:
            return "You don't have permission to access this resource"
        case .notFound:
            return "Resource not found"
        case .rateLimited(let retryNotBefore):
            let seconds = max(1, Int(ceil(retryNotBefore.timeIntervalSinceNow)))
            if seconds >= 60 {
                let minutes = Int(ceil(Double(seconds) / 60))
                return "Too many requests. Try again in \(minutes) minute\(minutes == 1 ? "" : "s")."
            }
            return "Too many requests. Try again in \(seconds) second\(seconds == 1 ? "" : "s")."
        case .decodingFailed(let error):
            return "Failed to decode response: \(error.localizedDescription)"
        case .apiError(let message, _):
            return message
        case .unknownError(let code):
            return "Unknown error (\(code))"
        }
    }

    static func retryNotBefore(from header: String?, now: Date = Date()) -> Date {
        let fallback = now.addingTimeInterval(60)
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines),
              !header.isEmpty else {
            return fallback
        }

        if let seconds = TimeInterval(header), seconds >= 0 {
            return now.addingTimeInterval(min(seconds, 7 * 24 * 60 * 60))
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: header), date > now else {
            return fallback
        }
        return min(date, now.addingTimeInterval(7 * 24 * 60 * 60))
    }
}
