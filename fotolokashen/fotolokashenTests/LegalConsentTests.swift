@testable import fotolokashen
import Foundation
import SwiftUI
import Synchronization
import XCTest

// These tests share the app's keychain and APIClient's registered refresher,
// just like the existing AuthService XCTest suites. Run without parallel workers.
@MainActor
final class LegalConsentTests: XCTestCase {
    private var sut: AuthService!
    private var client: APIClient!

    override func setUp() async throws {
        try await super.setUp()
        try KeychainService.shared.clearTokens()
        ConsentURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConsentURLProtocol.self]
        client = APIClient(session: URLSession(configuration: configuration),
                           baseURL: URL(string: "https://consent.example.test")!)
    }

    override func tearDown() async throws {
        sut?.advanceSessionGeneration()
        sut?.isAuthenticated = false
        APIClient.setTokenRefresher(nil)
        sut = nil
        client = nil
        ConsentURLProtocol.reset()
        try KeychainService.shared.clearTokens()
        try await super.tearDown()
    }

    private func makeSignedInService(postConsentSync: @escaping @MainActor () async -> Void = {}) async {
        sut = AuthService(apiClient: client, postConsentSync: postConsentSync)
        await waitForRestore()
        sut.isAuthenticated = true
    }

    private func waitForRestore() async {
        guard sut.isRestoringInitialSession else { return }
        let done = expectation(description: "Initial session restore completed")
        let waiter = ObservationWaiter(sut, \.isRestoringInitialSession, fulfilling: done) { !$0 }
        defer { waiter.cancel() }
        await fulfillment(of: [done], timeout: 2)
    }

    private func waitForConsent(_ state: LegalConsentState) async {
        guard sut.legalConsentState != state else { return }
        let done = expectation(description: "Consent reached \(state)")
        let waiter = ObservationWaiter(sut, \.legalConsentState, fulfilling: done) { $0 == state }
        defer { waiter.cancel() }
        await fulfillment(of: [done], timeout: 2)
    }

    private func saveCredentials() throws {
        let response = try JSONDecoder().decode(TokenResponse.self, from: Data(ConsentURLProtocol.token.utf8))
        try KeychainService.shared.saveToken(OAuthToken(from: response))
    }

    private func saveExpiredCredentials() throws {
        let response = try JSONDecoder().decode(TokenResponse.self, from: Data(ConsentURLProtocol.token.utf8))
        try KeychainService.shared.saveToken(OAuthToken(
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            tokenType: response.tokenType,
            expiresIn: response.expiresIn,
            scope: response.scope,
            user: response.user,
            expiresAt: Date(timeIntervalSince1970: 1)
        ))
    }

    private func assertCredentialsPreserved(file: StaticString = #filePath, line: UInt = #line) throws {
        XCTAssertTrue(sut.isAuthenticated, file: file, line: line)
        XCTAssertEqual(try KeychainService.shared.getAccessToken(), "stub-access-token", file: file, line: line)
        XCTAssertEqual(try KeychainService.shared.getRefreshToken(), "stub-refresh-token", file: file, line: line)
    }

    // This exercises the same pure routing decision used by LegalConsentView.
    private func assertRestoredCheckResolves(to expected: LegalConsentState, probes: Bool) async throws {
        try saveCredentials()
        let started = expectation(description: "Initial consent profile request started")
        let release = ConsentURLProtocol.holdNext("/api/v1/users/me", started: started)
        defer { release.release() }
        sut = AuthService(apiClient: client, postConsentSync: {})

        await fulfillment(of: [started], timeout: 2)
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertFalse(sut.isRestoringInitialSession)
        XCTAssertEqual(sut.legalConsentState, .checking)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertFalse(ConsentURLProtocol.paths.contains("/api/locations"))
        XCTAssertEqual(
            LegalConsentView.presentation(
                for: sut.legalConsentState,
                operationInProgress: false,
                operationStartedFromRequired: false
            ),
            .loading
        )
        try assertCredentialsPreserved()

        release.release()
        await waitForConsent(expected)
        XCTAssertEqual(sut.legalConsentState, expected)
        XCTAssertEqual(
            LegalConsentView.presentation(
                for: sut.legalConsentState,
                operationInProgress: false,
                operationStartedFromRequired: false
            ),
            expected == .required ? .legalContent : .accountStatus
        )
        // Allowed consent reopens protected access, so the app root replaces this view.
        XCTAssertEqual(sut.isProtectedWorkAllowed(sut.requestContext()), expected == .allowed)
        XCTAssertEqual(ConsentURLProtocol.paths.contains("/api/locations"), probes)
        try assertCredentialsPreserved()
    }

    func testPresentationDuringOperationPreservesRequiredLegalContentOnlyWhenAppropriate() {
        XCTAssertEqual(
            LegalConsentView.presentation(
                for: .checking,
                operationInProgress: true,
                operationStartedFromRequired: true
            ),
            .legalContent
        )
        XCTAssertEqual(
            LegalConsentView.presentation(
                for: .checking,
                operationInProgress: true,
                operationStartedFromRequired: false
            ),
            .accountStatus
        )
        XCTAssertEqual(
            LegalConsentView.presentation(
                for: .checking,
                operationInProgress: false,
                operationStartedFromRequired: true
            ),
            .loading
        )
    }

    func testRestoredPendingConsentResolvesToAllowed() async throws {
        try await assertRestoredCheckResolves(to: .allowed, probes: true)
    }

    func testRestoredPendingConsentResolvesToRequired() async throws {
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile)
        try await assertRestoredCheckResolves(to: .required, probes: false)
    }

    func testRestoredPendingConsentResolvesToUnavailable() async throws {
        ConsentURLProtocol.configure(profileResponse: .init(status: 503, body: "{}"))
        try await assertRestoredCheckResolves(to: .unavailable, probes: false)
    }

    func testRestoredSessionChecksConsentBeforeProtectedWorkIsAllowed() async throws {
        try saveCredentials()
        sut = AuthService(apiClient: client, postConsentSync: {})
        XCTAssertEqual(sut.legalConsentState, .checking)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))

        await waitForConsent(.allowed)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertEqual(sut.currentUser?.id, 1)
        try assertCredentialsPreserved()
        XCTAssertTrue(ConsentURLProtocol.paths.contains("/api/locations"))
    }

    func testVerificationLoginStartsConsentCheckAndKeepsCredentialsWhenRequired() async throws {
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile, probe: .required)
        sut = AuthService(apiClient: client, postConsentSync: {})
        await waitForRestore()

        await sut.autoLoginWithToken("verification")
        await waitForConsent(.required)

        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertEqual(sut.currentUser?.id, 1)
        try assertCredentialsPreserved()
        XCTAssertTrue(ConsentURLProtocol.paths.contains("/api/auth/auto-login"))
    }

    func testNullConsentRequiresAcceptanceWithoutProbing() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile)

        await sut.refreshLegalConsent()

        XCTAssertEqual(sut.legalConsentState, .required)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertFalse(ConsentURLProtocol.paths.contains("/api/locations"))
        try assertCredentialsPreserved()
    }

    func testEmptyConsentValuesRequireAcceptanceWithoutProbing() async throws {
        await makeSignedInService()
        try saveCredentials()
        let fields = [
            (#""termsAcceptedAt":"2026-01-01""#, #""termsAcceptedAt":"""#),
            (#""termsVersion":"1""#, #""termsVersion":" ""#),
            (#""privacyAcceptedAt":"2026-01-01""#, #""privacyAcceptedAt":"""#),
            (#""privacyVersion":"1""#, #""privacyVersion":" ""#)
        ]

        for (accepted, empty) in fields {
            let emptyProfile = ConsentURLProtocol.acceptedProfile.replacingOccurrences(
                of: accepted, with: empty
            )
            _ = try JSONSerialization.jsonObject(with: Data(emptyProfile.utf8))
            ConsentURLProtocol.configure(profile: emptyProfile)

            await sut.refreshLegalConsent()

            XCTAssertEqual(sut.legalConsentState, .required)
            XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
            XCTAssertFalse(ConsentURLProtocol.paths.contains("/api/locations"))
        }
        try assertCredentialsPreserved()
    }

    func testMissingConsentFieldsFailClosedWithoutProbing() async throws {
        await makeSignedInService()
        try saveCredentials()
        let fields = [
            #""termsAcceptedAt":"2026-01-01""#, #""termsVersion":"1""#,
            #""privacyAcceptedAt":"2026-01-01""#, #""privacyVersion":"1""#
        ]
        for missing in fields.indices {
            let remaining = fields.enumerated().filter { $0.offset != missing }.map(\.element)
            let profile = #"{"user":{"id":1,"email":"user@example.com","username":"user","# +
                remaining.joined(separator: ",") + "}}"
            ConsentURLProtocol.configure(profile: profile)
            await sut.refreshLegalConsent()
            XCTAssertEqual(sut.legalConsentState, .unavailable, "Missing \(fields[missing])")
            XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        }
        XCTAssertFalse(ConsentURLProtocol.paths.contains("/api/locations"))
        try assertCredentialsPreserved()
    }

    func testOrdinaryProtectedRequestIsBlockedLocallyWhileConsentIsRequired() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile)
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .required)

        do {
            let _: ConsentEmptyResponse = try await client.get("/api/locations")
            XCTFail("Protected work must be rejected before reaching the server")
        } catch LegalConsentError.unavailable {
            // Local gate rejected the request.
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertFalse(ConsentURLProtocol.paths.contains("/api/locations"))
        try assertCredentialsPreserved()
    }

    func testDeleteAccountRemainsAvailableWhileConsentIsRequired() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile)
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .required)

        let _: ConsentEmptyResponse = try await client.delete("/api/auth/delete-account")

        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/auth/delete-account" }.count, 1)
        XCTAssertEqual(ConsentURLProtocol.methods.last, "DELETE")
        XCTAssertEqual(sut.legalConsentState, .required)
        try assertCredentialsPreserved()
    }

    func testExpiredTokenAndTransientRefreshFailurePreserveCredentials() async throws {
        try saveExpiredCredentials()
        ConsentURLProtocol.configure(refresh: .init(status: 503, body: "{}"))
        sut = AuthService(apiClient: client, postConsentSync: {})

        await waitForConsent(.allowed)

        XCTAssertTrue(ConsentURLProtocol.paths.contains("/api/auth/oauth/token"))
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(try KeychainService.shared.getAccessToken(), "stub-access-token")
        XCTAssertEqual(try KeychainService.shared.getRefreshToken(), "stub-refresh-token")
        XCTAssertLessThan(try XCTUnwrap(KeychainService.shared.getTokenExpiry()), Date())
    }

    func testTransient401AndRefreshFailurePreserveCredentials() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(
            profileResponse: .init(status: 401, body: "{}"),
            refresh: .init(status: 503, body: "{}")
        )

        await sut.refreshLegalConsent()

        XCTAssertEqual(sut.legalConsentState, .unavailable)
        XCTAssertTrue(ConsentURLProtocol.paths.contains("/api/auth/oauth/token"))
        try assertCredentialsPreserved()
    }

    func testProfileFailurePreservesSessionAndClosesGate() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profileResponse: .init(status: 503, body: "{}"))

        await sut.refreshLegalConsent()

        XCTAssertEqual(sut.legalConsentState, .unavailable)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()
    }

    func testRepeatedProfile401AfterRefreshClearsExpiredSession() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profileResponse: .init(status: 401, body: "{}"))
        let originalGeneration = sut.sessionGeneration

        await sut.refreshLegalConsent()

        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/auth/oauth/token" }.count, 1)
        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/v1/users/me" }.count, 2)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNotEqual(sut.sessionGeneration, originalGeneration)
        XCTAssertNil(try KeychainService.shared.getAccessToken())
        XCTAssertNil(try KeychainService.shared.getRefreshToken())
        XCTAssertNil(sut.currentUser)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertEqual(sut.errorMessage, "Your session has expired. Please log in again.")
    }

    func testRepeatedConsentProbe401AfterRefreshClearsExpiredSession() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(probe: .init(status: 401, body: "{}"))
        let originalGeneration = sut.sessionGeneration

        await sut.refreshLegalConsent()

        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/auth/oauth/token" }.count, 1)
        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/v1/users/me" }.count, 1)
        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/locations" }.count, 2)
        XCTAssertFalse(sut.isAuthenticated)
        XCTAssertNotEqual(sut.sessionGeneration, originalGeneration)
        XCTAssertNil(try KeychainService.shared.getAccessToken())
        XCTAssertNil(try KeychainService.shared.getRefreshToken())
        XCTAssertNil(sut.currentUser)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertEqual(sut.errorMessage, "Your session has expired. Please log in again.")
    }

    func testMalformedProfileResponseKeepsCredentialsAndCanBeRetried() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profileResponse: .init(status: 200, body: "{}"))

        await sut.refreshLegalConsent()

        XCTAssertEqual(sut.legalConsentState, .unavailable)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()

        ConsentURLProtocol.configure(profile: ConsentURLProtocol.acceptedProfile)
        await sut.refreshLegalConsent()

        XCTAssertEqual(sut.legalConsentState, .allowed)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()
    }

    func testFinalUnauthorizedResponseCannotClearReplacementSession() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profileResponse: .init(status: 401, body: "{}"))

        let refreshStarted = expectation(description: "Token refresh started")
        let refreshRelease = ConsentURLProtocol.holdNext(
            "/api/auth/oauth/token",
            started: refreshStarted
        )
        defer { refreshRelease.release() }
        let check = Task { await self.sut.refreshLegalConsent() }
        await fulfillment(of: [refreshStarted], timeout: 2)

        let retryStarted = expectation(description: "Profile retry started")
        let retryRelease = ConsentURLProtocol.holdNext(
            "/api/v1/users/me",
            started: retryStarted
        )
        defer { retryRelease.release() }
        refreshRelease.release()
        await fulfillment(of: [retryStarted], timeout: 2)

        let replacementJSON = """
            {"access_token":"replacement-access","refresh_token":"replacement-refresh",
             "token_type":"Bearer","expires_in":604800,"scope":"read",
             "user":{"id":2,"email":"replacement@example.com","username":"replacement"}}
            """
        let replacementResponse = try JSONDecoder().decode(
            TokenResponse.self,
            from: Data(replacementJSON.utf8)
        )
        try KeychainService.shared.saveToken(OAuthToken(from: replacementResponse))
        sut.advanceSessionGeneration()
        sut.isAuthenticated = true
        let replacementGeneration = sut.sessionGeneration

        retryRelease.release()
        await check.value

        XCTAssertEqual(sut.sessionGeneration, replacementGeneration)
        XCTAssertTrue(sut.isAuthenticated)
        XCTAssertEqual(try KeychainService.shared.getAccessToken(), "replacement-access")
        XCTAssertEqual(try KeychainService.shared.getRefreshToken(), "replacement-refresh")
        XCTAssertNotEqual(sut.errorMessage, "Your session has expired. Please log in again.")
    }

    func testCurrentContextConsent403RevokesPreviouslyAllowedConsentButOther403DoesNot() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .allowed)
        let oldContext = sut.requestContext()

        ConsentURLProtocol.configure(other: .init(status: 403, body: #"{"code":"OTHER"}"#))
        do {
            let _: ConsentEmptyResponse = try await client.get("/api/test")
            XCTFail("Expected forbidden")
        } catch APIError.forbidden {
            XCTAssertEqual(sut.legalConsentState, .allowed)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        ConsentURLProtocol.configure(other: .required)
        do {
            let _: ConsentEmptyResponse = try await client.get("/api/test")
            XCTFail("Expected consent required")
        } catch LegalConsentError.required {
            XCTAssertEqual(sut.legalConsentState, .required)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertFalse(sut.isProtectedWorkAllowed(oldContext))
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()
    }

    func testStaleSameSessionConsent403DoesNotRevokeNewerVerification() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .allowed)
        ConsentURLProtocol.configure(other: .required)
        let started = expectation(description: "Protected request started")
        let release = ConsentURLProtocol.holdNext("/api/test", started: started)
        defer { release.release() }
        let request = Task {
            let _: ConsentEmptyResponse = try await self.client.get("/api/test")
        }
        await fulfillment(of: [started], timeout: 2)

        // A newer check succeeds for this same session while the older response is in flight.
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .allowed)
        release.release()

        do {
            try await request.value
            XCTFail("Expected consent-required response")
        } catch LegalConsentError.required {
            XCTAssertEqual(sut.legalConsentState, .allowed)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()
    }

}

@MainActor
extension LegalConsentTests {
    func testPostConsentSyncWaitsForAccountActionToEndAndRecheck() async throws {
        let synced = expectation(description: "Sync after account action recheck")
        var syncCount = 0
        await makeSignedInService {
            syncCount += 1
            synced.fulfill()
        }
        try saveCredentials()
        let action = try XCTUnwrap(sut.beginConsentAccountAction())

        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .allowed)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        sut.endConsentAccountAction(action)
        await fulfillment(of: [synced], timeout: 2)

        XCTAssertEqual(syncCount, 1)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
    }

    func testPostConsentSyncSkipsReplacedSession() async throws {
        let synced = expectation(description: "Sync after replacement session check")
        var syncCount = 0
        await makeSignedInService {
            syncCount += 1
            synced.fulfill()
        }
        try saveCredentials()

        await sut.refreshLegalConsent()
        let oldContext = sut.requestContext()
        sut.advanceSessionGeneration()
        sut.isAuthenticated = true
        XCTAssertFalse(sut.isProtectedWorkAllowed(oldContext))
        await sut.refreshLegalConsent()
        await fulfillment(of: [synced], timeout: 2)

        XCTAssertEqual(syncCount, 1)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
    }

    func testOnlyAReturnFromBackgroundRequiresRecheck() {
        var gate = ForegroundRecheckGate()

        XCTAssertFalse(gate.shouldRecheck(on: .active))
        XCTAssertFalse(gate.shouldRecheck(on: .inactive))
        XCTAssertFalse(gate.shouldRecheck(on: .active))
        XCTAssertFalse(gate.shouldRecheck(on: .inactive))
        XCTAssertFalse(gate.shouldRecheck(on: .background))
        XCTAssertFalse(gate.shouldRecheck(on: .inactive))
        XCTAssertTrue(gate.shouldRecheck(on: .active))
        XCTAssertFalse(gate.shouldRecheck(on: .active))
    }

    func testRecheckKeepsOnlyAnAdmittedSessionOnScreen() {
        var admission = ProtectedContentAdmission()
        let session = UUID()
        XCTAssertFalse(admission.showsContent(allowed: false, state: .checking, session: session))

        admission.update(allowed: true, state: .allowed, session: session)
        admission.update(allowed: false, state: .checking, session: session)
        XCTAssertTrue(admission.showsContent(allowed: false, state: .checking, session: session))
        XCTAssertFalse(admission.showsContent(allowed: false, state: .checking, session: UUID()))

        // No signal: the screens stay until consent is actually refused.
        admission.update(allowed: false, state: .unavailable, session: session)
        XCTAssertTrue(admission.showsContent(allowed: false, state: .unavailable, session: session))
        XCTAssertFalse(admission.showsContent(allowed: false, state: .unavailable, session: UUID()))

        XCTAssertFalse(admission.showsContent(allowed: false, state: .required, session: session))
        admission.update(allowed: false, state: .required, session: session)
        admission.update(allowed: false, state: .unavailable, session: session)
        XCTAssertFalse(admission.showsContent(allowed: false, state: .unavailable, session: session))
    }

    func testForegroundPreparationSynchronouslyRevokesPriorContext() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        let prior = sut.requestContext()
        XCTAssertTrue(sut.isProtectedWorkAllowed(prior))

        sut.prepareForForegroundConsentCheck()

        XCTAssertEqual(sut.legalConsentState, .checking)
        XCTAssertFalse(sut.isProtectedWorkAllowed(prior))
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        await sut.refreshLegalConsent()
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertFalse(sut.isProtectedWorkAllowed(prior))
    }

    func testAccountActionBlocksServiceAndInvalidatesInflightServiceWork() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        let prior = sut.requestContext()
        let service = LocationShareService(client: client)
        let path = "/api/locations/42/share"
        ConsentURLProtocol.configure(other: .init(status: 200, body: #"{"shares":[]}"#))
        let started = expectation(description: "Service request started")
        let release = ConsentURLProtocol.holdNext(path, started: started)
        defer { release.release() }
        let request = Task { try await service.list(locationID: 42) }
        await fulfillment(of: [started], timeout: 2)

        let action = try XCTUnwrap(sut.beginConsentAccountAction())
        XCTAssertFalse(sut.isProtectedWorkAllowed(prior))
        XCTAssertTrue(sut.accountActionInProgress)
        do {
            _ = try await service.list(locationID: 42)
            XCTFail("Account action must block service work")
        } catch LegalConsentError.unavailable {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == path }.count, 1)
        release.release()
        do {
            _ = try await request.value
            XCTFail("In-flight service response must not be used")
        } catch LegalConsentError.unavailable {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        sut.endConsentAccountAction(action)
        XCTAssertEqual(sut.legalConsentState, .checking)
        XCTAssertFalse(sut.isProtectedWorkAllowed(prior))
        await waitForConsent(.allowed)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertFalse(sut.isProtectedWorkAllowed(prior))
    }

    func testCheckDuringAccountActionCannotReopenGateAndEndRechecks() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        let action = try XCTUnwrap(sut.beginConsentAccountAction())
        let started = expectation(description: "Check during account action started")
        let release = ConsentURLProtocol.holdNext("/api/v1/users/me", started: started)
        defer { release.release() }
        let check = Task { await self.sut.refreshLegalConsent() }
        await fulfillment(of: [started], timeout: 2)
        release.release()
        await check.value
        XCTAssertEqual(sut.legalConsentState, .allowed)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        let checkedDuringAction = sut.requestContext()

        sut.endConsentAccountAction(action)
        XCTAssertEqual(sut.legalConsentState, .checking)
        XCTAssertFalse(sut.isProtectedWorkAllowed(checkedDuringAction))
        await waitForConsent(.allowed)
        XCTAssertFalse(sut.isProtectedWorkAllowed(checkedDuringAction))
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
    }

    func testEndingAccountActionInvalidatesInflightConsentCheck() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        let action = try XCTUnwrap(sut.beginConsentAccountAction())
        let oldStarted = expectation(description: "Old account-action check started")
        let oldRelease = ConsentURLProtocol.holdNext("/api/v1/users/me", started: oldStarted)
        defer { oldRelease.release() }
        let oldCheck = Task { await self.sut.refreshLegalConsent() }
        await fulfillment(of: [oldStarted], timeout: 2)

        let newStarted = expectation(description: "Post-action check started")
        let newRelease = ConsentURLProtocol.holdNext("/api/v1/users/me", started: newStarted)
        defer { newRelease.release() }
        sut.endConsentAccountAction(action)
        await fulfillment(of: [newStarted], timeout: 2)
        oldRelease.release()
        await oldCheck.value
        XCTAssertEqual(sut.legalConsentState, .checking)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        newRelease.release()
        await waitForConsent(.allowed)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
    }

    func testOldAccountActionCannotEndReplacementSessionAction() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        let service = LocationShareService(client: client)
        let path = "/api/locations/42/share"
        ConsentURLProtocol.configure(other: .init(status: 200, body: #"{"shares":[]}"#))
        let started = expectation(description: "Old session service request started")
        let release = ConsentURLProtocol.holdNext(path, started: started)
        defer { release.release() }
        let request = Task { try await service.list(locationID: 42) }
        await fulfillment(of: [started], timeout: 2)
        let oldAction = try XCTUnwrap(sut.beginConsentAccountAction())
        let oldContext = sut.requestContext()
        sut.advanceSessionGeneration()
        sut.isAuthenticated = true
        let newAction = try XCTUnwrap(sut.beginConsentAccountAction())

        sut.endConsentAccountAction(oldAction)

        XCTAssertTrue(sut.accountActionInProgress)
        XCTAssertFalse(sut.isProtectedWorkAllowed(oldContext))
        release.release()
        do {
            _ = try await request.value
            XCTFail("Old session service response must not be used")
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        do {
            _ = try await service.list(locationID: 42)
            XCTFail("Replacement action must still block service work")
        } catch LegalConsentError.unavailable {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == path }.count, 1)
        sut.endConsentAccountAction(newAction)
        await waitForConsent(.allowed)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
    }

    func testResetCancelsHeldRequestAndReleaseIsIdempotent() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConsentURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let started = expectation(description: "Held request started")
        let release = ConsentURLProtocol.holdNext("/held", started: started)
        defer { release.release() }
        let task = Task { try await session.data(from: URL(string: "https://consent.example.test/held")!) }
        await fulfillment(of: [started], timeout: 2)
        ConsentURLProtocol.reset()
        release.release()
        release.release()
        do {
            _ = try await task.value
            XCTFail("Reset must cancel a held request")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testCancelledHeldRequestCanBeReleasedAndResetSafely() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ConsentURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let started = expectation(description: "Held request started")
        let release = ConsentURLProtocol.holdNext("/held", started: started)
        defer { release.release() }
        let task = Task { try await session.data(from: URL(string: "https://consent.example.test/held")!) }
        await fulfillment(of: [started], timeout: 2)
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .cancelled)
        } catch is CancellationError {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        release.release()
        ConsentURLProtocol.reset()
    }

    func testSuccessfulAcceptanceRechecksProfileAndProbe() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile, probe: .required)
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .required)

        ConsentURLProtocol.configure(profile: ConsentURLProtocol.acceptedProfile, probe: .ok)
        try await sut.acceptLegalConsent()

        XCTAssertEqual(sut.legalConsentState, .allowed)
        XCTAssertTrue(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertEqual(Array(ConsentURLProtocol.paths.suffix(3)),
                       ["/api/onboarding/accept-terms", "/api/v1/users/me", "/api/locations"])
        XCTAssertTrue(ConsentURLProtocol.paths.contains("/api/locations"))
        try assertCredentialsPreserved()
    }

    func testFailedAcceptanceRechecksAndThrowsWithoutSigningOut() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile, probe: .required,
                                     acceptance: .init(status: 503, body: "{}"))
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .required)

        do {
            try await sut.acceptLegalConsent()
            XCTFail("Expected acceptance failure")
        } catch APIError.unknownError(let status) {
            XCTAssertEqual(status, 503)
            XCTAssertEqual(sut.legalConsentState, .required)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(Array(ConsentURLProtocol.paths.suffix(2)),
                       ["/api/onboarding/accept-terms", "/api/v1/users/me"])
        XCTAssertFalse(ConsentURLProtocol.paths.contains("/api/locations"))
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()
    }

    func testFailedPostCanStillSucceedWhenRecheckShowsCommittedAcceptance() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile, probe: .required)
        await sut.refreshLegalConsent()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.acceptedProfile, probe: .ok,
                                     acceptance: .init(status: 503, body: "{}"))

        try await sut.acceptLegalConsent()

        XCTAssertEqual(sut.legalConsentState, .allowed)
        try assertCredentialsPreserved()
    }

    func testSuccessfulPostDoesNotOpenGateWhenServerStillRequiresConsent() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile, probe: .required)
        await sut.refreshLegalConsent()

        do {
            try await sut.acceptLegalConsent()
            XCTFail("Expected consent required")
        } catch LegalConsentError.required {
            XCTAssertEqual(sut.legalConsentState, .required)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()
    }

    func testConcurrentAcceptanceIsRejectedWithoutSendingAnotherPost() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile, probe: .required)
        await sut.refreshLegalConsent()
        let started = expectation(description: "Acceptance request started")
        let release = ConsentURLProtocol.holdNext("/api/onboarding/accept-terms", started: started)
        defer { release.release() }
        let submission = Task { try await self.sut.acceptLegalConsent() }
        await fulfillment(of: [started], timeout: 2)

        do {
            try await sut.acceptLegalConsent()
            XCTFail("Expected submission in progress")
        } catch LegalConsentError.submissionInProgress {
            XCTAssertEqual(sut.legalConsentState, .checking)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        release.release()
        do {
            try await submission.value
            XCTFail("Expected server to continue requiring consent")
        } catch LegalConsentError.required {
            XCTAssertEqual(sut.legalConsentState, .required)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/onboarding/accept-terms" }.count, 1)
        try assertCredentialsPreserved()
    }

    func testLateSuccessfulProbeCannotOverrideNewConsentRequired() async throws {
        await makeSignedInService()
        try saveCredentials()
        let started = expectation(description: "Old probe started")
        let release = ConsentURLProtocol.holdNext("/api/locations", started: started)
        defer { release.release() }
        let check = Task { await self.sut.refreshLegalConsent() }
        await fulfillment(of: [started], timeout: 2)
        XCTAssertEqual(sut.legalConsentState, .checking)
        sut.requireLegalConsent(for: sut.requestContext())
        release.release()
        await check.value

        XCTAssertEqual(sut.legalConsentState, .required)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        try assertCredentialsPreserved()
    }

    func testLateProfileCannotRestoreConsentOrUserAfterSessionChanges() async throws {
        await makeSignedInService()
        try saveCredentials()
        let started = expectation(description: "Old profile request started")
        let release = ConsentURLProtocol.holdNext("/api/v1/users/me", started: started)
        defer { release.release() }
        let check = Task { await self.sut.refreshLegalConsent() }
        await fulfillment(of: [started], timeout: 2)
        sut.advanceSessionGeneration()
        sut.isAuthenticated = false
        sut.currentUser = nil
        release.release()
        await check.value

        XCTAssertEqual(sut.legalConsentState, .checking)
        XCTAssertNil(sut.currentUser)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
        XCTAssertFalse(ConsentURLProtocol.paths.contains("/api/locations"))
    }

    func testLate403FromPreviousSessionDoesNotRequireConsentForNewSession() async throws {
        await makeSignedInService()
        try saveCredentials()
        await sut.refreshLegalConsent()
        XCTAssertEqual(sut.legalConsentState, .allowed)
        ConsentURLProtocol.configure(other: .required)
        let started = expectation(description: "Old protected request started")
        let release = ConsentURLProtocol.holdNext("/api/test", started: started)
        defer { release.release() }
        let request = Task {
            let _: ConsentEmptyResponse = try await self.client.get("/api/test")
        }
        await fulfillment(of: [started], timeout: 2)
        sut.advanceSessionGeneration()
        // Model replacement by another authenticated session.
        sut.isAuthenticated = true
        release.release()
        do {
            try await request.value
            XCTFail("Expected consent error")
        } catch is CancellationError {
            XCTAssertEqual(sut.legalConsentState, .checking)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        try assertCredentialsPreserved()
    }

    func testLateAcceptanceCannotOpenGateAfterSessionChanges() async throws {
        await makeSignedInService()
        try saveCredentials()
        ConsentURLProtocol.configure(profile: ConsentURLProtocol.nullProfile, probe: .required)
        await sut.refreshLegalConsent()
        let previousProfileCount = ConsentURLProtocol.paths.filter { $0 == "/api/v1/users/me" }.count
        let started = expectation(description: "Old acceptance request started")
        let release = ConsentURLProtocol.holdNext("/api/onboarding/accept-terms", started: started)
        defer { release.release() }
        let submission = Task { try await self.sut.acceptLegalConsent() }
        await fulfillment(of: [started], timeout: 2)
        sut.advanceSessionGeneration()
        sut.isAuthenticated = false
        release.release()
        do {
            try await submission.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            XCTAssertEqual(sut.legalConsentState, .checking)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(ConsentURLProtocol.paths.filter { $0 == "/api/v1/users/me" }.count,
                       previousProfileCount)
        XCTAssertFalse(sut.isProtectedWorkAllowed(sut.requestContext()))
    }
}

private nonisolated struct ConsentEmptyResponse: Decodable, Sendable {}

// URLProtocol invokes start/stop on arbitrary threads. Instance lifecycle and
// callbacks are serialized on deliveryQueue; shared fixtures are mutex-protected.
private final class ConsentURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        let status: Int
        let body: String
        static let ok = Response(status: 200, body: "{}")
        static let required = Response(status: 403, body: #"{"code":"TERMS_ACCEPTANCE_REQUIRED"}"#)
    }

    private struct Gate: Sendable {
        let id: UUID
        let path: String
        let started: XCTestExpectation
    }

    struct Release: Sendable {
        fileprivate let id: UUID
        func release() { ConsentURLProtocol.release(id) }
    }

    private struct Held: @unchecked Sendable {
        let loader: ConsentURLProtocol
        let response: Response
    }

    private struct State: Sendable {
        var profile = Response(status: 200, body: ConsentURLProtocol.acceptedProfile)
        var probe = Response.ok
        var acceptance = Response(status: 200, body: #"{"success":true,"termsAcceptedAt":"2026-01-01"}"#)
        var refresh = Response(status: 200, body: #"{"access_token":"refreshed-access-token","token_type":"Bearer","expires_in":604800,"scope":"read write"}"#)
        var other = Response.ok
        var paths: [String] = []
        var methods: [String] = []
        var gate: Gate?
        var held: [UUID: Held] = [:]
    }

    private static let state = Mutex(State())
    private let deliveryQueue = DispatchQueue(label: "consent.test.protocol.delivery")
    private let queueKey = DispatchSpecificKey<Bool>()
    // Accessed only on deliveryQueue.
    private var stopped = false
    private var finished = false
    private var heldID: UUID?
    static let token = """
        {"access_token":"stub-access-token","refresh_token":"stub-refresh-token",
         "token_type":"Bearer","expires_in":604800,"scope":"read write",
         "user":{"id":1,"email":"user@example.com","username":"user"}}
        """
    static let acceptedProfile = """
        {"user":{"id":1,"email":"user@example.com","username":"user",
         "termsAcceptedAt":"2026-01-01","termsVersion":"1",
         "privacyAcceptedAt":"2026-01-01","privacyVersion":"1"}}
        """
    static let nullProfile = """
        {"user":{"id":1,"email":"user@example.com","username":"user",
         "termsAcceptedAt":null,"termsVersion":null,"privacyAcceptedAt":null,"privacyVersion":null}}
        """
    static var paths: [String] { state.withLock { $0.paths } }
    static var methods: [String] { state.withLock { $0.methods } }

    static func reset() {
        let held = state.withLock { state in
            let held = Array(state.held.values)
            state = State()
            return held
        }
        // Never call URLProtocolClient under the fixture mutex.
        for request in held { request.loader.cancelHeld() }
    }

    static func configure(
        profile: String? = nil,
        profileResponse: Response? = nil,
        probe: Response? = nil,
        acceptance: Response? = nil,
        refresh: Response? = nil,
        other: Response? = nil
    ) {
        state.withLock {
            if let profile { $0.profile = Response(status: 200, body: profile) }
            if let profileResponse { $0.profile = profileResponse }
            if let probe { $0.probe = probe }
            if let acceptance { $0.acceptance = acceptance }
            if let refresh { $0.refresh = refresh }
            if let other { $0.other = other }
        }
    }

    static func holdNext(_ path: String, started: XCTestExpectation) -> Release {
        let gate = Gate(id: UUID(), path: path, started: started)
        state.withLock {
            precondition($0.gate == nil, "Only one unclaimed hold may be installed")
            $0.gate = gate
        }
        return Release(id: gate.id)
    }

    private static func release(_ id: UUID) {
        let held = state.withLock { state -> Held? in
            if state.gate?.id == id { state.gate = nil }
            return state.held[id]
        }
        if let held { held.loader.deliver(held.response) }
    }

    private func serialized(_ operation: () -> Void) {
        deliveryQueue.setSpecific(key: queueKey, value: true)
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            operation()
        } else {
            deliveryQueue.sync(execute: operation)
        }
    }

    private func removeHeld() {
        guard let id = heldID else { return }
        heldID = nil
        Self.state.withLock { _ = $0.held.removeValue(forKey: id) }
    }

    private func cancelHeld() {
        serialized {
            guard !stopped, !finished else { return }
            defer { removeHeld() }
            finished = true
            client?.urlProtocol(self, didFailWithError: URLError(.cancelled))
        }
    }

    private func deliver(_ response: Response) {
        serialized {
            guard !stopped, !finished else { return }
            defer { removeHeld() }
            guard let url = request.url,
                  let http = HTTPURLResponse(
                    url: url, statusCode: response.status, httpVersion: "HTTP/1.1", headerFields: nil
                  ) else {
                finished = true
                client?.urlProtocol(self, didFailWithError: URLError(.badURL))
                return
            }
            client?.urlProtocol(self, didReceive: http, cacheStoragePolicy: .notAllowed)
            guard !stopped else { return }
            client?.urlProtocol(self, didLoad: Data(response.body.utf8))
            guard !stopped else { return }
            finished = true
            client?.urlProtocolDidFinishLoading(self)
        }
    }

    // URLProtocol requires class overrides; static_over_final_class does not apply.
    // swiftlint:disable:next static_over_final_class
    override class func canInit(with request: URLRequest) -> Bool { true }

    // swiftlint:disable:next static_over_final_class
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        serialized {
            guard !stopped, !finished else { return }
            let path = request.url?.path ?? ""
            let (response, gate) = Self.state.withLock { state -> (Response, Gate?) in
                state.paths.append(path)
                state.methods.append(request.httpMethod ?? "")
                let gate = state.gate?.path == path ? state.gate : nil
                if gate != nil { state.gate = nil }
                let response: Response
                switch path {
                case "/api/auth/auto-login": response = Response(status: 200, body: Self.token)
                case "/api/v1/users/me": response = state.profile
                case "/api/locations": response = state.probe
                case "/api/onboarding/accept-terms": response = state.acceptance
                case "/api/auth/oauth/token": response = state.refresh
                default: response = state.other
                }
                if let gate {
                    heldID = gate.id
                    state.held[gate.id] = Held(loader: self, response: response)
                }
                return (response, gate)
            }
            if let gate {
                gate.started.fulfill()
            } else {
                deliver(response)
            }
        }
    }

    override func stopLoading() {
        serialized {
            stopped = true
            removeHeld()
        }
    }
}
