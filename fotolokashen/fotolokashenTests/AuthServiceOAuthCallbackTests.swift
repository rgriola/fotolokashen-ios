import XCTest
import Synchronization
import AuthenticationServices
@testable import fotolokashen

/// Regression coverage for the iOS "Token Exchange Failed" bug (Oct 2026):
/// `ASWebAuthenticationSession`'s completion handler and the app's
/// `.onOpenURL` fallback can both fire `AuthService.handleCallback(url:)`
/// for the *same* OAuth redirect. Before the fix, this sent two concurrent
/// `POST /api/auth/oauth/token` requests for the same single-use
/// authorization code, racing the server and surfacing as a login failure.
@MainActor
final class AuthServiceOAuthCallbackTests: XCTestCase {

    private let callbackURL = URL(string: "fotolokashen://oauth-callback?code=test-auth-code&state=test-oauth-state")!
    private let baseURL = URL(string: "https://test.fotolokashen.com")!

    override func setUp() async throws {
        try await super.setUp()
        CountingTokenExchangeStub.reset()
        // Defensive: a stale refresh token left in the real Keychain by an
        // unrelated test would make AuthService.init()'s checkAuthStatus()
        // fire its own background network request, polluting the request
        // count this suite asserts on.
        try KeychainService.shared.clearTokens()
    }

    override func tearDown() async throws {
        try KeychainService.shared.clearTokens()
        try await super.tearDown()
    }

    /// Builds an `APIClient` whose session routes every request through
    /// `CountingTokenExchangeStub` instead of the real network, mirroring
    /// the injection pattern already used by `APIClientTests`.
    private func makeStubbedAPIClient() -> APIClient {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CountingTokenExchangeStub.self]
        let session = URLSession(configuration: config)
        return APIClient(session: session, baseURL: baseURL)
    }

    private func waitForInitialRestore(_ sut: AuthService) async {
        guard sut.isRestoringInitialSession else { return }
        let finished = expectation(description: "Initial credential check finished")
        let waiter = ObservationWaiter(sut, \.isRestoringInitialSession, fulfilling: finished) { !$0 }
        defer { waiter.cancel() }
        await fulfillment(of: [finished], timeout: 2)
    }

    func testInteractiveAuthBecomesAvailableOnlyAfterEmptyKeychainRestore() async {
        // Inspect both gates in the same main-actor turn as init, before the
        // scheduled credential check can run.
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        XCTAssertTrue(sut.isRestoringInitialSession)
        XCTAssertFalse(sut.canStartInteractiveAuth)

        // No suspension between init and any of these calls. Starting a
        // browser would either set loading or report a presentation failure.
        sut.startLogin()
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
        sut.startRegistration()
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
        sut.startForgotPassword()
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)

        await waitForInitialRestore(sut)

        XCTAssertFalse(sut.isRestoringInitialSession)
        XCTAssertTrue(sut.canStartInteractiveAuth)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
    }

    func testVerifiedEmailTokenSignsInWithoutAnOAuthAttempt() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)

        await sut.autoLoginWithToken("stub-verification-token")

        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/auto-login", "/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertEqual(sut.currentUser?.dateOfBirth, "1990-07-14T00:00:00.000Z")
        XCTAssertEqual(sut.currentUser?.createdAt, "2024-03-05T12:34:56.789Z")
        XCTAssertFalse(sut.canStartInteractiveAuth)
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
    }

    func testVerificationTokenIsIgnoredWhenAlreadySignedIn() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        await sut.autoLoginWithToken("first-verification")
        XCTAssertTrue(sut.isAuthenticated)

        await sut.autoLoginWithToken("another-verification")

        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/auto-login", "/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
    }

    func testVerificationProfileHydrationFailureRetainsMinimalAuthenticatedUser() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        CountingTokenExchangeStub.failProfileRequests()

        await sut.autoLoginWithToken("stub-verification-token")

        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/auto-login", "/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertNil(sut.currentUser?.dateOfBirth)
        XCTAssertNil(sut.currentUser?.createdAt)
        XCTAssertNil(sut.errorMessage)
        XCTAssertFalse(sut.isLoading)
    }

    func testLateVerificationHydrationCannotRestoreSignedOutUser() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        let started = expectation(description: "Login hydration received")
        let release = CountingTokenExchangeStub.holdNextResponse(for: "/api/v1/users/me", started: started)
        async let login: Void = sut.autoLoginWithToken("stub-verification-token")
        await fulfillment(of: [started], timeout: 2)

        do {
            defer { release.signal() }
            XCTAssertTrue(sut.isAuthenticated)
            XCTAssertNil(sut.currentUser?.dateOfBirth)
            try KeychainService.shared.clearTokens()
            let signedOut = expectation(description: "Missing credentials signed the user out")
            let waiter = ObservationWaiter(sut, \.isAuthenticated, fulfilling: signedOut) { !$0 }
            defer { waiter.cancel() }
            sut.checkAuthStatus()
            await fulfillment(of: [signedOut], timeout: 2)
        }

        await login
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/auto-login", "/api/v1/users/me"])
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNil(sut.currentUser)
    }

    func testSameUserPartialReplacementKeepsJoinedButHonorsExplicitNilBirthday() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        let full = try JSONDecoder().decode(V1MeResponse.self, from: Data(CountingTokenExchangeStub.profileJSON.utf8)).user
        sut.currentUser = full

        let partial = #"{"id":1,"email":"user@example.com","username":"updated","dateOfBirth":null}"#
        sut.currentUser = try JSONDecoder().decode(User.self, from: Data(partial.utf8))

        XCTAssertEqual(sut.currentUser?.createdAt, full.createdAt)
        XCTAssertNil(sut.currentUser?.dateOfBirth)
        XCTAssertEqual(sut.currentUser?.username, "updated")

        let newDate = #"{"id":1,"email":"user@example.com","username":"updated","createdAt":"2024-03-06T00:00:00Z"}"#
        sut.currentUser = try JSONDecoder().decode(User.self, from: Data(newDate.utf8))
        XCTAssertEqual(sut.currentUser?.createdAt, "2024-03-06T00:00:00Z")
    }

    func testJoinedDateIsNotCopiedBetweenUsersOrAcrossNil() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        let full = try JSONDecoder().decode(V1MeResponse.self, from: Data(CountingTokenExchangeStub.profileJSON.utf8)).user
        sut.currentUser = full
        let differentUser = #"{"id":2,"email":"other@example.com","username":"other"}"#
        sut.currentUser = try JSONDecoder().decode(User.self, from: Data(differentUser.utf8))
        XCTAssertNil(sut.currentUser?.createdAt)

        sut.currentUser = full
        sut.currentUser = nil
        XCTAssertNil(sut.currentUser)
        let sameIDWithoutDates = try JSONDecoder().decode(TokenResponse.self, from: Data(CountingTokenExchangeStub.tokenJSON.utf8)).user
        sut.currentUser = sameIDWithoutDates
        XCTAssertNil(sut.currentUser?.createdAt)
    }

    func testLateProfileResponseCannotRepopulateUserAfterCredentialsDisappear() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        await sut.autoLoginWithToken("first-verification")

        let started = expectation(description: "Profile request received")
        let release = CountingTokenExchangeStub.holdNextResponse(for: "/api/v1/users/me", started: started)
        async let profile: Void = sut.fetchCurrentUser()
        await fulfillment(of: [started], timeout: 2)

        // A credential check can sign out locally without any network I/O.
        // Hold the old successful profile response until that transition ends.
        do {
            defer { release.signal() }
            try KeychainService.shared.clearTokens()
            let signedOut = expectation(description: "Missing credentials signed the user out")
            let waiter = ObservationWaiter(sut, \.isAuthenticated, fulfilling: signedOut) { !$0 }
            defer { waiter.cancel() }
            sut.checkAuthStatus()
            await fulfillment(of: [signedOut], timeout: 2)
            XCTAssertNil(sut.currentUser)
        }

        await profile
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/auto-login", "/api/v1/users/me", "/api/v1/users/me"])
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNil(sut.currentUser)
    }

    #if DEBUG
    func testOAuthProfileHydrationFailureRetainsMinimalAuthenticatedUser() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")
        CountingTokenExchangeStub.failProfileRequests()

        await sut.handleExternalCallback(url: callbackURL)

        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/oauth/token", "/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertNil(sut.currentUser?.dateOfBirth)
        XCTAssertNil(sut.currentUser?.createdAt)
        XCTAssertNil(sut.errorMessage)
        XCTAssertFalse(sut.isLoading)
    }

    func testRestoredSessionDismissesOwnedBrowserAndKeepsInteractiveAuthClosed() async throws {
        let response = try JSONDecoder().decode(TokenResponse.self, from: Data(CountingTokenExchangeStub.tokenJSON.utf8))
        try KeychainService.shared.saveToken(OAuthToken(from: response))
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        var dismissals = 0
        sut.debugSeedCodeVerifierForTesting("restore-verifier", onCancel: { dismissals += 1 })

        // The restore gate opens before /me returns. Observe both milestones
        // independently, installing the profile waiter before either can fire.
        let profile = expectation(description: "Restored profile loaded")
        let waiter = ObservationWaiter(sut, \.currentUser, fulfilling: profile) { $0?.id == 1 }
        defer { waiter.cancel() }
        await waitForInitialRestore(sut)
        await sut.handleExternalCallback(url: callbackURL)
        await fulfillment(of: [profile], timeout: 2)

        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertFalse(sut.canStartInteractiveAuth)
        XCTAssertNil(sut.errorMessage)
    }

    func testNativeCancellationDuringAcceptedExternalExchangeLeavesItInControl() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        var dismissals = 0
        let id = sut.debugSeedCodeVerifierForTesting("verifier", onCancel: { dismissals += 1 })
        let started = expectation(description: "Token exchange received")
        let release = CountingTokenExchangeStub.holdNextResponse(for: "/api/auth/oauth/token", started: started)
        let url = callbackURL
        async let exchange: Void = sut.handleExternalCallback(url: url)
        await fulfillment(of: [started], timeout: 2)

        await sut.handleWebAuthSessionCompletion(attemptID: id, callbackURL: nil,
                                                 error: ASWebAuthenticationSessionError(.canceledLogin))
        XCTAssertTrue(sut.isLoading)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertFalse(sut.canStartInteractiveAuth)
        XCTAssertNil(sut.errorMessage)

        release.signal()
        await exchange
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/oauth/token", "/api/v1/users/me"])
        XCTAssertEqual(dismissals, 0, "The system already dismissed the browser")
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
    }

    func testInvalidExternalCallbackDismissesBrowserAndAllowsFreshAttempt() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        var dismissals = 0
        sut.debugSeedCodeVerifierForTesting("first-verifier", state: "first-state", onCancel: { dismissals += 1 })
        await sut.handleExternalCallback(url: callbackURL) // Wrong state for the first browser.

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertEqual(dismissals, 1)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertTrue(sut.canStartInteractiveAuth)
        XCTAssertEqual(sut.errorMessage, "Unable to verify this sign-in attempt. Please try logging in again.")

        sut.debugSeedCodeVerifierForTesting("fresh-verifier", onCancel: { dismissals += 1 })
        await sut.handleExternalCallback(url: callbackURL)
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/oauth/token", "/api/v1/users/me"])
        XCTAssertEqual(dismissals, 2)
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
    }

    func testExternalOAuthSuccessDismissesOwnedBrowserOnce() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        var dismissals = 0
        let id = sut.debugSeedCodeVerifierForTesting("test-code-verifier", onCancel: { dismissals += 1 })

        await sut.handleExternalCallback(url: callbackURL)
        XCTAssertEqual(dismissals, 1)
        await sut.handleWebAuthSessionCompletion(attemptID: id, callbackURL: nil,
                                                 error: ASWebAuthenticationSessionError(.canceledLogin))

        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/oauth/token", "/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertEqual(sut.currentUser?.dateOfBirth, "1990-07-14T00:00:00.000Z")
        XCTAssertEqual(sut.currentUser?.createdAt, "2024-03-05T12:34:56.789Z")
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
    }

    func testVerificationSuccessDismissesOwnedBrowserAndRetiresOAuthAttempt() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        var dismissals = 0
        sut.debugSeedCodeVerifierForTesting("test-code-verifier", onCancel: { dismissals += 1 })

        await sut.autoLoginWithToken("stub-verification-token")
        await sut.handleExternalCallback(url: callbackURL)

        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/auto-login", "/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
    }

    func testRetiredBrowserCannotCancelOrCompleteNewLogin() async {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        await waitForInitialRestore(sut)
        var oldDismissals = 0
        let oldID = sut.debugSeedCodeVerifierForTesting("old-verifier", state: "old-state",
                                                       onCancel: { oldDismissals += 1 })
        let cancelled = ASWebAuthenticationSessionError(.canceledLogin)
        // cancel() requests dismissal; its queued OS completion can arrive after the next presentation.
        sut.retireInteractiveAuth()
        XCTAssertEqual(oldDismissals, 1)
        XCTAssertTrue(sut.canStartInteractiveAuth)

        var dismissals = 0
        let newID = sut.debugSeedCodeVerifierForTesting("new-verifier", onCancel: { dismissals += 1 })
        sut.isLoading = true // Browser is presented; the DEBUG hook only installs ownership and PKCE.
        await sut.handleWebAuthSessionCompletion(attemptID: oldID, callbackURL: nil, error: cancelled)
        XCTAssertTrue(sut.isLoading)
        // Even a URL valid for the current attempt cannot be delivered by its predecessor.
        await sut.handleWebAuthSessionCompletion(attemptID: oldID, callbackURL: callbackURL, error: nil)

        XCTAssertTrue(sut.isLoading)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertNil(sut.errorMessage)
        await sut.handleWebAuthSessionCompletion(attemptID: newID, callbackURL: callbackURL, error: nil)

        XCTAssertEqual(dismissals, 0, "A native browser completion is already dismissed by the system")
        XCTAssertEqual(CountingTokenExchangeStub.requestPaths, ["/api/auth/oauth/token", "/api/v1/users/me"])
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertFalse(sut.isLoading)
        XCTAssertNil(sut.errorMessage)
    }

    func testDuplicateCallbackForSameCodeSendsOnlyOneTokenRequest() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")

        // Simulate the real-world race: both delivery paths invoke
        // handleCallback for the same redirect at roughly the same time.
        let callbackURL = self.callbackURL
        async let first: Void = sut.handleCallback(url: callbackURL)
        async let second: Void = sut.handleCallback(url: callbackURL)
        _ = await (first, second)

        XCTAssertEqual(
            CountingTokenExchangeStub.requestCount, 2,
            "A duplicate OAuth callback must produce only one token request and one profile hydration"
        )
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(sut.currentUser?.id, 1)
        XCTAssertNil(sut.errorMessage)
    }

    /// The in-flight guard alone does not cover a duplicate that arrives
    /// *after* the first exchange finished (e.g. `onOpenURL` firing once the
    /// token round trip already completed). Without the completed-code memo
    /// this re-entered the exchange, failed on the cleared PKCE verifier, and
    /// showed a login error to an already-authenticated user.
    func testLateDuplicateCallbackForSameCodeIsIgnored() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")

        await sut.handleCallback(url: callbackURL)
        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 2)
        XCTAssertNil(sut.errorMessage)

        // Second delivery path for the same redirect, now that the first
        // exchange has fully completed.
        await sut.handleCallback(url: callbackURL)

        XCTAssertEqual(
            CountingTokenExchangeStub.requestCount, 2,
            "A late duplicate OAuth callback must not trigger another token request or hydration"
        )
        XCTAssertNil(
            sut.errorMessage,
            "A late duplicate OAuth callback must not surface an error to a signed-in user"
        )
        XCTAssertTrue(sut.isAuthenticated)
    }

    func testSequentialCallbacksForDifferentCodesEachSendARequest() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")

        await sut.handleCallback(url: callbackURL)
        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 2)

        // A later, independent login (new code, new verifier) must not be
        // suppressed by the earlier call's now-finished in-flight guard.
        sut.debugSeedCodeVerifierForTesting("another-code-verifier", state: "another-state")
        let secondURL = URL(string: "fotolokashen://oauth-callback?code=another-auth-code&state=another-state")!
        await sut.handleCallback(url: secondURL)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 4)
    }

    func testAuthorizationURLContainsOAuthState() throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        let state = PKCEGenerator.generateOAuthState()
        let challenge = PKCEGenerator.generate().challenge

        let loginURL = try XCTUnwrap(
            sut.debugLoginAuthorizationURLForTesting(state: state, challenge: challenge)
        )
        let queryItems = try XCTUnwrap(URLComponents(url: loginURL, resolvingAgainstBaseURL: false)?.queryItems)

        XCTAssertEqual(loginURL.path, "/login")
        XCTAssertEqual(queryItems.first(where: { $0.name == "state" })?.value, state)
        XCTAssertEqual(queryItems.first(where: { $0.name == "code_challenge" })?.value, challenge)
    }

    func testMatchingOAuthStateExchangesCode() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier", state: "expected-state")
        let callback = URL(string: "fotolokashen://oauth-callback?code=test-auth-code&state=expected-state")!

        await sut.handleCallback(url: callback)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 2)
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertNil(sut.errorMessage)
    }

    func testMismatchingOAuthStateMakesNoTokenRequest() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier", state: "expected-state")
        let callback = URL(string: "fotolokashen://oauth-callback?code=test-auth-code&state=attacker-state")!

        await sut.handleCallback(url: callback)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertEqual(
            sut.errorMessage,
            "Unable to verify this sign-in attempt. Please try logging in again."
        )
    }

    func testUnexpectedOAuthStateWithNoExpectedStateMakesNoTokenRequest() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier", state: nil)

        await sut.handleCallback(url: URL(string: "fotolokashen://oauth-callback?code=test-auth-code&state=unexpected")!)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNotNil(sut.errorMessage)
    }

    func testInvalidOAuthStateMakesNoTokenRequestAndClearsLoginAttempt() async throws {
        let invalidStates = [
            "",
            "&state",
            "&state=",
            "&state=expected-state&state=expected-state",
            "&state=expected-state&state=attacker-state"
        ]
        for query in invalidStates {
            let sut = AuthService(apiClient: makeStubbedAPIClient())
            sut.debugSeedCodeVerifierForTesting("test-code-verifier", state: "expected-state")
            let callback = try XCTUnwrap(
                URL(string: "fotolokashen://oauth-callback?code=test-auth-code\(query)")
            )

            await sut.handleCallback(url: callback)

            XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
            XCTAssertFalse(sut.isAuthenticated)
            XCTAssertFalse(sut.isLoading)
            XCTAssertEqual(
                sut.errorMessage,
                "Unable to verify this sign-in attempt. Please try logging in again."
            )

            // A valid external callback cannot revive the rejected login attempt.
            let validCallback = URL(string: "fotolokashen://oauth-callback?code=test-auth-code&state=expected-state")!
            await sut.handleExternalCallback(url: validCallback)
            XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        }
    }

    func testEmptyExpectedOAuthStateMakesNoTokenRequest() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier", state: "")
        let callback = URL(string: "fotolokashen://oauth-callback?code=test-auth-code&state=")!

        await sut.handleCallback(url: callback)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNotNil(sut.errorMessage)
    }
    #endif

    func testMissingCodeVerifierSurfacesAnErrorWithoutCrashing() async throws {
        // No debugSeedCodeVerifierForTesting call — simulates a callback
        // arriving with no PKCE state (e.g. after a process relaunch).
        let sut = AuthService(apiClient: makeStubbedAPIClient())

        await sut.handleCallback(url: callbackURL)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNotNil(sut.errorMessage)
    }

    // MARK: - S-2: externally delivered OAuth callbacks

    #if DEBUG
    func testExternalCallbackAfterCancelledLoginMakesNoNetworkCall() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")

        await sut.handleWebAuthSessionCompletion(
            callbackURL: nil,
            error: ASWebAuthenticationSessionError(.canceledLogin)
        )
        let crafted = URL(string: "fotolokashen://oauth-callback?code=attacker-code")!
        await sut.handleExternalCallback(url: crafted)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNil(sut.errorMessage, "A dropped external callback must not surface UI")
    }

    func testExternalCallbackAfterFailedSessionMakesNoNetworkCall() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")

        await sut.handleWebAuthSessionCompletion(
            callbackURL: nil,
            error: ASWebAuthenticationSessionError(.presentationContextInvalid)
        )
        await sut.handleExternalCallback(url: callbackURL)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertFalse(sut.isAuthenticated)
    }
    #endif

    func testExternalCallbackWithNoLoginInProgressIsIgnored() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())

        await sut.handleExternalCallback(url: callbackURL)
        let universalLink = URL(string: "https://fotolokashen.com/app/auth-callback?code=attacker-code")!
        await sut.handleExternalCallback(url: universalLink)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 0)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNil(sut.errorMessage)
    }

    #if DEBUG
    func testExternalCallbackAfterCompletedLoginIsIgnored() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")

        await sut.handleWebAuthSessionCompletion(callbackURL: callbackURL, error: nil)
        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 2)

        let crafted = URL(string: "fotolokashen://oauth-callback?code=attacker-code")!
        await sut.handleExternalCallback(url: crafted)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 2)
        XCTAssertNil(sut.errorMessage)
    }

    /// The `.onOpenURL` fallback must keep working while a login is active.
    func testExternalCallbackDuringActiveLoginIsExchangedOnce() async throws {
        let sut = AuthService(apiClient: makeStubbedAPIClient())
        sut.debugSeedCodeVerifierForTesting("test-code-verifier")

        let callbackURL = self.callbackURL
        async let external: Void = sut.handleExternalCallback(url: callbackURL)
        async let session: Void = sut.handleWebAuthSessionCompletion(callbackURL: callbackURL, error: nil)
        _ = await (external, session)

        XCTAssertEqual(CountingTokenExchangeStub.requestCount, 2)
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertNil(sut.errorMessage)
    }
    #endif
}

// MARK: - CountingTokenExchangeStub

/// In-memory `URLProtocol` stub that serves token and current-user fixtures
/// and records which endpoints were requested. Injected into a dedicated
/// `URLSession` per test via `APIClient(session:baseURL:)` — no global
/// `URLProtocol.registerClass` needed.
final class CountingTokenExchangeStub: URLProtocol {

    private struct ResponseGate: Sendable {
        let path: String
        let started: XCTestExpectation
        let release = DispatchSemaphore(value: 0)
    }

    private static let nextGate = Mutex<ResponseGate?>(nil)
    private static let paths = Mutex<[String]>([])
    private static let profileStatus = Mutex<Int>(200)

    static func failProfileRequests() {
        profileStatus.withLock { $0 = 503 }
    }

    static func holdNextResponse(for path: String, started: XCTestExpectation) -> DispatchSemaphore {
        let gate = ResponseGate(path: path, started: started)
        nextGate.withLock { $0 = gate }
        return gate.release
    }

    static var requestPaths: [String] {
        paths.withLock { $0 }
    }

    static var requestCount: Int {
        paths.withLock { $0.count }
    }

    static func reset() {
        paths.withLock { $0.removeAll() }
        nextGate.withLock { $0 = nil }
        profileStatus.withLock { $0 = 200 }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    static let tokenJSON = """
        {
          "access_token": "stub-access-token",
          "refresh_token": "stub-refresh-token",
          "token_type": "Bearer",
          "expires_in": 604800,
          "scope": "read write",
          "user": { "id": 1, "email": "user@example.com", "username": "testuser" }
        }
        """

    static let profileJSON = """
        {"user":{"id":1,"email":"user@example.com","username":"testuser",
        "dateOfBirth":"1990-07-14T00:00:00.000Z","createdAt":"2024-03-05T12:34:56.789Z"}}
        """

    override func startLoading() {
        let path = request.url?.path ?? ""
        Self.paths.withLock { $0.append(path) }
        let gate = Self.nextGate.withLock { pending -> ResponseGate? in
            guard pending?.path == path else { return nil }
            defer { pending = nil }
            return pending
        }
        if let gate {
            // Only the protocol's loading thread waits. The test drives local
            // main-actor work (no second request) before releasing the response.
            gate.started.fulfill()
            guard gate.release.wait(timeout: .now() + 8) == .success else {
                XCTFail("Test did not release held response for \(path)")
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
        }
        let json: String
        switch path {
        case "/api/auth/oauth/token", "/api/auth/auto-login":
            json = Self.tokenJSON
        case "/api/v1/users/me":
            json = Self.profileJSON
        default:
            client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL))
            return
        }

        let httpResponse = HTTPURLResponse(
            url: request.url!,
            statusCode: path == "/api/v1/users/me" ? Self.profileStatus.withLock { $0 } : 200,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!

        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
