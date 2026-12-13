@testable import fotolokashen
import Foundation
import XCTest

// Shares APIClient's global refresher and the app keychain; run without parallel workers.
@MainActor
final class ConsentAccountSessionBindingTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        try KeychainService.shared.clearTokens()
        URLProtocolStub.reset()
    }

    override func tearDown() async throws {
        APIClient.setTokenRefresher(nil)
        URLProtocolStub.reset()
        try KeychainService.shared.clearTokens()
        try await super.tearDown()
    }

    private func client(
        token: @escaping @Sendable () async throws -> String?
    ) -> APIClient {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        return APIClient(session: URLSession(configuration: configuration),
                         baseURL: URL(string: "https://binding.example.test")!,
                         accessTokenProvider: token)
    }

    func testBoundDeleteUsesOriginalToken() async throws {
        let refresher = BindingTokenRefresher()
        APIClient.setTokenRefresher(refresher)
        URLProtocolStub.stub(json: #"{"success":true}"#, statusCode: 200)
        let service = UserService(apiClient: client { "original-token" })

        try await service.deleteAccount(context: refresher.requestContext())

        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(URLProtocolStub.lastRequest?.url?.path, "/api/auth/delete-account")
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer original-token")
    }

    func testStaleDeleteDoesNotResolveReplacementContext() async throws {
        let refresher = BindingTokenRefresher()
        APIClient.setTokenRefresher(refresher)
        let original = refresher.requestContext()
        refresher.replaceSession()
        let service = UserService(apiClient: client { "replacement-token" })

        do {
            try await service.deleteAccount(context: original)
            XCTFail("Stale deletion must be cancelled")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
    }

    func testReplacementDuringTokenReadIsNotSent() async throws {
        let refresher = BindingTokenRefresher()
        APIClient.setTokenRefresher(refresher)
        let original = refresher.requestContext()
        let gate = BindingTokenGate()
        let service = UserService(apiClient: client { await gate.readToken() })
        let deletion = Task { try await service.deleteAccount(context: original) }

        await gate.waitForRead()
        refresher.replaceSession()
        await gate.release()
        do {
            try await deletion.value
            XCTFail("Stale deletion must be cancelled")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
    }

    func testBoundDeleteDoesNotRefreshOrRetryOn401() async throws {
        let refresher = BindingTokenRefresher()
        APIClient.setTokenRefresher(refresher)
        URLProtocolStub.stub(json: "{}", statusCode: 401)
        let service = UserService(apiClient: client { "original-token" })

        do {
            try await service.deleteAccount(context: refresher.requestContext())
            XCTFail("Expected unauthorized")
        } catch APIError.unauthorized {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        XCTAssertEqual(refresher.refreshCount, 0)
    }

    func testStaleLogoutPreservesReplacementCredentials() async throws {
        let service = AuthService()
        if service.isRestoringInitialSession {
            let done = expectation(description: "Initial restore completed")
            let waiter = ObservationWaiter(service, \.isRestoringInitialSession, fulfilling: done) { !$0 }
            await fulfillment(of: [done], timeout: 2)
            waiter.cancel()
        }
        service.isAuthenticated = true
        let original = service.sessionGeneration
        service.advanceSessionGeneration()
        let replacement = service.sessionGeneration
        let json = """
            {"access_token":"replacement-access","refresh_token":"replacement-refresh",
             "token_type":"Bearer","expires_in":604800,"scope":"read",
             "user":{"id":1,"email":"user@example.com","username":"user"}}
            """
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data(json.utf8))
        try KeychainService.shared.saveToken(OAuthToken(from: token))

        let result = await service.logoutConsentAccountAction(generation: original)

        XCTAssertNil(result)
        XCTAssertEqual(service.sessionGeneration, replacement)
        XCTAssertTrue(service.isAuthenticated)
        XCTAssertEqual(try KeychainService.shared.getAccessToken(), "replacement-access")
        XCTAssertEqual(try KeychainService.shared.getRefreshToken(), "replacement-refresh")
    }

    func testCurrentLogoutRevokesAndClearsItsSession() async throws {
        URLProtocolStub.stub(json: #"{"success":true}"#, statusCode: 200)
        let service = AuthService(apiClient: client { nil })
        if service.isRestoringInitialSession {
            let done = expectation(description: "Initial restore completed")
            let waiter = ObservationWaiter(service, \.isRestoringInitialSession, fulfilling: done) { !$0 }
            await fulfillment(of: [done], timeout: 2)
            waiter.cancel()
        }
        let json = """
            {"access_token":"original-access","refresh_token":"original-refresh",
             "token_type":"Bearer","expires_in":604800,"scope":"read",
             "user":{"id":1,"email":"user@example.com","username":"user"}}
            """
        let token = try JSONDecoder().decode(TokenResponse.self, from: Data(json.utf8))
        try KeychainService.shared.saveToken(OAuthToken(from: token))
        service.isAuthenticated = true
        let original = service.sessionGeneration

        let result = await service.logoutConsentAccountAction(generation: original)

        XCTAssertNotNil(result)
        XCTAssertNotEqual(service.sessionGeneration, original)
        XCTAssertFalse(service.isAuthenticated)
        XCTAssertEqual(URLProtocolStub.lastRequest?.url?.path, "/api/auth/oauth/revoke")
        XCTAssertNil(try KeychainService.shared.getAccessToken())
        XCTAssertNil(try KeychainService.shared.getRefreshToken())
    }

    func testDeletionFailureSurvivesSignOutButNotNewAuthentication() async throws {
        let service = AuthService()
        if service.isRestoringInitialSession {
            let done = expectation(description: "Initial restore completed")
            let waiter = ObservationWaiter(service, \.isRestoringInitialSession, fulfilling: done) { !$0 }
            await fulfillment(of: [done], timeout: 2)
            waiter.cancel()
        }
        service.isAuthenticated = true
        let identity = service.authenticationIdentity
        let failure = ConsentDeletionFailure(kind: .failed, authenticationIdentity: identity)

        service.advanceSessionGeneration()
        service.isAuthenticated = false
        XCTAssertTrue(failure.applies(to: service.authenticationIdentity))

        service.isAuthenticated = true
        XCTAssertNotEqual(service.authenticationIdentity, identity)
        XCTAssertFalse(failure.applies(to: service.authenticationIdentity))
        service.isAuthenticated = false
        XCTAssertFalse(failure.applies(to: service.authenticationIdentity))
    }
}

@MainActor
private final class BindingTokenRefresher: TokenRefreshing {
    private var context = AuthRequestContext(session: UUID(), consentRevision: UUID())
    private(set) var refreshCount = 0

    func replaceSession() { context = AuthRequestContext(session: UUID(), consentRevision: UUID()) }
    func requestContext() -> AuthRequestContext { context }
    func isCurrentSession(_ context: AuthRequestContext) -> Bool { context.session == self.context.session }
    func refreshAccessTokenForRetry(staleAccessToken: String?) async throws { refreshCount += 1 }
    func requireLegalConsent(for context: AuthRequestContext) {}
    func isProtectedWorkAllowed(_ context: AuthRequestContext) -> Bool { isCurrentSession(context) }
    func handleRejectedRefresh(_ error: Error, context: AuthRequestContext, staleAccessToken: String?) {}
}

private actor BindingTokenGate {
    private var started = false
    private var waitingForRead: CheckedContinuation<Void, Never>?
    private var waitingForRelease: CheckedContinuation<Void, Never>?

    func readToken() async -> String? {
        started = true
        waitingForRead?.resume()
        waitingForRead = nil
        await withCheckedContinuation { waitingForRelease = $0 }
        return "replacement-token"
    }

    func waitForRead() async {
        if started { return }
        await withCheckedContinuation { waitingForRead = $0 }
    }

    func release() {
        waitingForRelease?.resume()
        waitingForRelease = nil
    }
}
