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
    func requestContext() -> AuthRequestContext
    func isCurrentSession(_ context: AuthRequestContext) -> Bool
    func requireLegalConsent(for context: AuthRequestContext)
    func isProtectedWorkAllowed(_ context: AuthRequestContext) -> Bool
    func handleRejectedRefresh(_ error: Error, context: AuthRequestContext, staleAccessToken: String?)
}

/// Network client for making API requests to fotolokashen backend.
/// Nonisolated and immutable so requests and JSON decoding run off the main actor.
nonisolated final class APIClient: Sendable {
    @TaskLocal static var originatingSession: UUID?
    @TaskLocal static var originatingRequestContext: AuthRequestContext?
    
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

    @MainActor
    static func isRegisteredTokenRefresher(_ refresher: TokenRefreshing) -> Bool {
        tokenRefresher === refresher
    }

    /// Attempt one token refresh, propagating transient failures to the caller.
    @MainActor
    static func refreshForRetry(staleAccessToken: String?, context: AuthRequestContext?) async throws {
        guard let context, let refresher = tokenRefresher,
              refresher.isCurrentSession(context) else { throw CancellationError() }
        do {
            try await refresher.refreshAccessTokenForRetry(staleAccessToken: staleAccessToken)
        } catch {
            refresher.handleRejectedRefresh(error, context: context, staleAccessToken: staleAccessToken)
            guard refresher.isCurrentSession(context) else { throw CancellationError() }
            throw error
        }
        guard refresher.isCurrentSession(context) else { throw CancellationError() }
    }

    @MainActor static func currentRequestContext() -> AuthRequestContext? {
        tokenRefresher?.requestContext()
    }

    @MainActor static func protectedWorkAllowed(_ context: AuthRequestContext?) -> Bool {
        guard let context, let refresher = tokenRefresher else { return false }
        return refresher.isProtectedWorkAllowed(context)
    }

    @MainActor static func reportConsentRequired(_ context: AuthRequestContext?) {
        guard let context else { return }
        tokenRefresher?.requireLegalConsent(for: context)
    }

    @MainActor static func reportFinalUnauthorized(_ context: AuthRequestContext?, sentAccessToken: String?) {
        guard let context, let refresher = tokenRefresher else { return }
        refresher.handleRejectedRefresh(
            APIError.unauthorized,
            context: context,
            staleAccessToken: sentAccessToken
        )
    }

    @MainActor static func sessionIsCurrent(_ context: AuthRequestContext?) -> Bool {
        guard let context else { return false }
        guard let refresher = tokenRefresher else { return false }
        return refresher.isCurrentSession(context)
    }

    // MARK: - Properties
    
    private let baseURL: URL
    private let session: URLSession
    private let transientSession: URLSession
    private let decoder: JSONDecoder
    private let encoder: JSONEncoder
    private let accessTokenProvider: (@Sendable () async throws -> String?)?
    #if DEBUG && PHASE5_ISOLATED_TESTS
    private let isIsolatedTestSession: Bool
    #endif
    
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
        #if DEBUG && PHASE5_ISOLATED_TESTS
        self.isIsolatedTestSession = false
        #endif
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
        #if DEBUG && PHASE5_ISOLATED_TESTS
        let config = session.configuration
        let systemProtocols = URLSessionConfiguration.ephemeral.protocolClasses ?? []
        let testProtocols = (config.protocolClasses ?? []).filter { candidate in
            !systemProtocols.contains { ObjectIdentifier($0) == ObjectIdentifier(candidate) }
        }
        config.protocolClasses = testProtocols + [IsolatedNetworkBlocker.self]
        self.session = URLSession(configuration: config)
        self.transientSession = Self.makeTransientSession(protocolClasses: config.protocolClasses)
        self.isIsolatedTestSession = true
        #else
        self.session = session
        // Exercise the production privacy configuration while retaining the URLProtocol fixture.
        self.transientSession = Self.makeTransientSession(protocolClasses: session.configuration.protocolClasses)
        #endif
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
        authenticated: Bool = true,
        headers: [String: String] = [:]
    ) async throws -> T {
        try await request(path: path, method: "POST", body: body, authenticated: authenticated, headers: headers)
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

    /// Make a GET without cookies, credential storage, redirects or a local cache.
    func getTransient<T: Decodable & Sendable>(
        _ path: String,
        authenticated: Bool = false
    ) async throws -> T {
        try await request(
            path: path,
            method: "GET",
            body: nil as String?,
            authenticated: authenticated,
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

    // MARK: - Core Request Method
    
    @concurrent
    func request<T: Decodable & Sendable, B: Encodable & Sendable>(
        path: String,
        method: String,
        body: B? = nil as String?,
        authenticated: Bool = true,
        allowRetry: Bool = true,
        retryingAfterRefresh: Bool = false,
        useTransientSession: Bool = false,
        requestContext: AuthRequestContext? = nil,
        isConsentProbe: Bool = false,
        headers: [String: String] = [:]
    ) async throws -> T {
        #if DEBUG && PHASE5_ISOLATED_TESTS
        guard isIsolatedTestSession else { throw URLError(.notConnectedToInternet) }
        #endif
        let context = await Self.resolveRequestContext(
            authenticated: authenticated,
            explicit: requestContext,
            originating: Self.originatingRequestContext
        )
        try await Self.validateSession(
            authenticated: authenticated,
            originatingSession: Self.originatingSession,
            context: context
        )
        let requiresConsent = Self.requiresConsent(
            authenticated: authenticated,
            method: method,
            path: path,
            isConsentProbe: isConsentProbe
        )
        try await Self.validateConsent(requiresConsent, context: context)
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
        try await Self.validateSession(authenticated: authenticated, originatingSession: nil, context: context)
        try await Self.validateConsent(requiresConsent, context: context)
        var request = prepareRequest(
            url: url,
            method: method,
            body: bodyData,
            accessToken: accessToken
        )
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if useTransientSession {
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.httpShouldHandleCookies = false
            request.setValue("no-store, no-cache", forHTTPHeaderField: "Cache-Control")
            request.setValue("no-cache", forHTTPHeaderField: "Pragma")
        }
        if authenticated {
            // A cached profile/probe must never authorize protected work.
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue("no-cache, no-store", forHTTPHeaderField: "Cache-Control")
        }
        
        let startedAt: ContinuousClock.Instant?
        #if DEBUG
        startedAt = ContinuousClock.now
        #else
        startedAt = nil
        #endif
        let (data, response) = try await sendRequest(request, useTransientSession: useTransientSession)
        let options = APIRequestOptions(
            path: path,
            method: method,
            body: body,
            authenticated: authenticated,
            allowRetry: allowRetry,
            retryingAfterRefresh: retryingAfterRefresh,
            useTransientSession: useTransientSession,
            requestContext: context,
            isConsentProbe: isConsentProbe,
            requiresConsent: requiresConsent,
            headers: headers
        )
        return try await handleResponse(
            data: data,
            response: response,
            request: request,
            startedAt: startedAt,
            options: options
        )
    }

    @concurrent
    private func sendRequest(
        _ request: URLRequest,
        useTransientSession: Bool
    ) async throws -> (Data, URLResponse) {
        do {
            let requestSession = useTransientSession ? transientSession : session
            return try await requestSession.data(for: request)
        } catch {
            if Log.failure(error) == .cancelled {
                Log.debug("Request cancelled", logger: Log.network)
            } else {
                Log.network.error("Request transport failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            }
            if useTransientSession {
                if error is CancellationError { throw CancellationError() }
                throw URLError((error as? URLError)?.code ?? .unknown)
            }
            throw error
        }
    }

    @MainActor
    private static func resolveRequestContext(
        authenticated: Bool,
        explicit: AuthRequestContext?,
        originating: AuthRequestContext?
    ) -> AuthRequestContext? {
        guard authenticated else { return nil }
        return explicit ?? originating ?? tokenRefresher?.requestContext()
    }

    private static func requiresConsent(
        authenticated: Bool,
        method: String,
        path: String,
        isConsentProbe: Bool
    ) -> Bool {
        guard authenticated, !isConsentProbe else { return false }
        let normalizedPath = path.hasPrefix("/") ? path : "/\(path)"
        return !(method == "GET" && normalizedPath == "/api/v1/users/me")
            && !(method == "POST" && normalizedPath == "/api/onboarding/accept-terms")
            && !(method == "DELETE" && normalizedPath == "/api/auth/delete-account")
    }

    @MainActor
    static func validateSession(
        authenticated: Bool,
        originatingSession: UUID?,
        context: AuthRequestContext?
    ) throws {
        guard authenticated else { return }
        if let originatingSession, context?.session != originatingSession {
            throw CancellationError()
        }
        guard sessionIsCurrent(context) else { throw CancellationError() }
    }

    @MainActor
    static func validateConsent(_ required: Bool, context: AuthRequestContext?) throws {
        guard !required || protectedWorkAllowed(context) else {
            throw LegalConsentError.unavailable
        }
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
    func validateResponse(_ response: URLResponse) throws -> HTTPURLResponse {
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
    func handleStatusCode<T: Decodable>(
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
            // A server failure must never masquerade as an invalid OAuth grant.
            if !(500...599).contains(statusCode), !redactErrorDetails,
               let errorResponse = try? decoder.decode(ErrorResponse.self, from: data) {
                throw APIError.apiError(errorResponse.error, errorResponse.code)
            }
            throw APIError.unknownError(statusCode)
        }
    }
}

#if DEBUG && PHASE5_ISOLATED_TESTS
private nonisolated final class IsolatedNetworkBlocker: URLProtocol {
    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
    }
    override func stopLoading() {}
}
#endif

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
