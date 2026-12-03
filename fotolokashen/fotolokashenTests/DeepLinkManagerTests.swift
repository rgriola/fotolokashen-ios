@testable import fotolokashen
import Observation
import XCTest

@MainActor
final class DeepLinkManagerTests: XCTestCase {

    private let sut = DeepLinkManager.shared

    override func setUp() async throws {
        try await super.setUp()
        sut.clearPendingNavigation()
        sut.clearPendingShare()
        sut.autoLoginToken = nil
        sut.emailVerified = false
        sut.passwordResetComplete = false
    }

    override func tearDown() async throws {
        sut.clearPendingNavigation()
        sut.clearPendingShare()
        sut.autoLoginToken = nil
        sut.emailVerified = false
        sut.passwordResetComplete = false
        try await super.tearDown()
    }

    func testLocationNavigationIsObservable() {
        let changed = expectation(description: "Pending deep-link navigation is observed")
        withObservationTracking {
            _ = sut.pendingLocationId
        } onChange: {
            changed.fulfill()
        }

        XCTAssertTrue(sut.handleURL(URL(string: "fotolokashen://location/123")!))

        wait(for: [changed], timeout: 0)
        XCTAssertEqual(sut.pendingLocationId, 123)
    }

    func testClearingNavigationAndLoadingAndErrorIsObservable() {
        sut.navigateToLocation(id: 123)
        sut.isLoadingDeepLink = true
        sut.deepLinkError = "Location not found"
        let navigationChanged = expectation(description: "Cleared navigation is observed")
        let loadingChanged = expectation(description: "Cleared loading state is observed")
        let errorChanged = expectation(description: "Cleared error is observed")
        withObservationTracking {
            _ = sut.pendingLocationId
        } onChange: {
            navigationChanged.fulfill()
        }
        withObservationTracking {
            _ = sut.isLoadingDeepLink
        } onChange: {
            loadingChanged.fulfill()
        }
        withObservationTracking {
            _ = sut.deepLinkError
        } onChange: {
            errorChanged.fulfill()
        }

        sut.clearPendingNavigation()

        wait(for: [navigationChanged, loadingChanged, errorChanged], timeout: 0)
        XCTAssertNil(sut.pendingLocationId)
        XCTAssertFalse(sut.isLoadingDeepLink)
        XCTAssertNil(sut.deepLinkError)
    }

    func testEmailVerificationAndAutoLoginTokenAreObservable() {
        let verifiedChanged = expectation(description: "Email verification is observed")
        let tokenChanged = expectation(description: "Auto-login token is observed")
        withObservationTracking {
            _ = sut.emailVerified
        } onChange: {
            verifiedChanged.fulfill()
        }
        withObservationTracking {
            _ = sut.autoLoginToken
        } onChange: {
            tokenChanged.fulfill()
        }

        XCTAssertTrue(sut.handleURL(URL(string: "fotolokashen://email-verified?token=test-token")!))

        wait(for: [verifiedChanged, tokenChanged], timeout: 0)
        XCTAssertTrue(sut.emailVerified)
        XCTAssertEqual(sut.autoLoginToken, "test-token")
    }

    func testPasswordResetCompletionIsObservable() {
        let changed = expectation(description: "Password-reset completion is observed")
        withObservationTracking {
            _ = sut.passwordResetComplete
        } onChange: {
            changed.fulfill()
        }

        XCTAssertTrue(sut.handleURL(URL(string: "fotolokashen://password-reset-complete")!))

        wait(for: [changed], timeout: 0)
        XCTAssertTrue(sut.passwordResetComplete)
    }

    func testLocationCustomURLNavigatesToLocation() {
        let handled = sut.handleURL(URL(string: "fotolokashen://location/123")!)

        XCTAssertTrue(handled)
        XCTAssertEqual(sut.pendingLocationId, 123)
    }

    func testNonNumericLocationCustomURLIsNotHandled() {
        let handled = sut.handleURL(URL(string: "fotolokashen://location/not-a-number")!)

        XCTAssertFalse(handled)
        XCTAssertNil(sut.pendingLocationId)
    }

    func testEmailVerifiedURLWithTokenStoresTokenAndMarksVerified() {
        let handled = sut.handleURL(
            URL(string: "fotolokashen://email-verified?token=one-time-token")!
        )

        XCTAssertTrue(handled)
        XCTAssertTrue(sut.emailVerified)
        XCTAssertEqual(sut.autoLoginToken, "one-time-token")
    }

    func testEmailVerifiedURLWithoutTokenStillMarksVerified() {
        let handled = sut.handleURL(URL(string: "fotolokashen://email-verified")!)

        XCTAssertTrue(handled)
        XCTAssertTrue(sut.emailVerified)
        XCTAssertNil(sut.autoLoginToken)
    }

    func testUniversalShareLinkStoresTransientTokenWithoutLocationNavigation() {
        let handled = sut.handleURL(URL(string: "https://fotolokashen.com/s/abc_123-token")!)

        XCTAssertTrue(handled)
        XCTAssertEqual(sut.pendingShareToken, "abc_123-token")
        XCTAssertNil(sut.pendingLocationId)
    }

    func testCustomSchemeShareIsObservableAndReplacesLocationNavigation() {
        sut.navigateToLocation(id: 123)
        sut.deepLinkError = "Location not found"
        let changed = expectation(description: "Bearer share navigation is observed")
        withObservationTracking {
            _ = sut.pendingShareToken
        } onChange: {
            changed.fulfill()
        }

        XCTAssertTrue(sut.handleURL(URL(string: "fotolokashen://share/abc_123-token")!))

        wait(for: [changed], timeout: 0)
        XCTAssertEqual(sut.pendingShareToken, "abc_123-token")
        XCTAssertNil(sut.pendingLocationId)
        XCTAssertNil(sut.deepLinkError)
        XCTAssertFalse(sut.isLoadingDeepLink)
        XCTAssertFalse(sut.emailVerified)
        XCTAssertNil(sut.autoLoginToken)

        sut.clearPendingShare()
        XCTAssertNil(sut.pendingShareToken)
    }

    func testMalformedCustomSchemeShareUsesOnlyUnavailableShareFlow() {
        for (value, token) in [
            ("fotolokashen://share/", ""),
            ("fotolokashen://share/a%2Fb", "a%2Fb")
        ] {
            sut.clearPendingShare()
            XCTAssertTrue(sut.handleURL(URL(string: value)!))
            XCTAssertEqual(sut.pendingShareToken, token)
            XCTAssertFalse(ShareLinkURLValidator.isValidToken(token))
            XCTAssertNil(sut.pendingLocationId)
        }
    }

    func testNonCanonicalCustomShareURLsAreRejectedWithoutNavigation() {
        for value in [
            "fotolokashen://share/a/b",
            "fotolokashen://share/a?token=other",
            "fotolokashen://share/a#fragment",
            "fotolokashen://share:443/a",
            "fotolokashen://user@share/a",
            "fotolokashen://share.attacker.test/a",
            "fotolokashen://shared/123",
            "fotolokashen://someone/locations/123",
            "fotolokashen://share/" + String(repeating: "a", count: 513)
        ] {
            XCTAssertFalse(sut.handleURL(URL(string: value)!))
            XCTAssertNil(sut.pendingShareToken)
            XCTAssertNil(sut.pendingLocationId)
        }
    }

    func testSpoofedUniversalLinkHostIsRejected() {
        let handled = sut.handleURL(
            URL(string: "https://fotolokashen.com.attacker.test/s/valid-token")!
        )

        XCTAssertFalse(handled)
        XCTAssertNil(sut.pendingLocationId)
        XCTAssertNil(sut.pendingShareToken)
    }

    func testUnapprovedUniversalLinkHostAndNonHTTPSURLAreRejected() {
        let subdomain = sut.handleURL(URL(string: "https://www.fotolokashen.com/s/token")!)
        let insecure = sut.handleURL(URL(string: "http://fotolokashen.com/s/token")!)

        XCTAssertFalse(subdomain)
        XCTAssertFalse(insecure)
        XCTAssertNil(sut.pendingLocationId)
        XCTAssertNil(sut.pendingShareToken)
    }

    func testLegacyUniversalLocationURLsAreRejectedWithoutNavigation() {
        let numeric = sut.handleURL(URL(string: "https://fotolokashen.com/shared/123")!)
        let username = sut.handleURL(URL(string: "https://fotolokashen.com/someone/locations/123")!)

        XCTAssertFalse(numeric)
        XCTAssertFalse(username)
        XCTAssertNil(sut.pendingLocationId)
        XCTAssertNil(sut.pendingShareToken)
    }

    func testMalformedShareTokensEnterTheUnavailableShareFlowWithoutLocationNavigation() {
        let emptyToken = sut.handleURL(URL(string: "https://fotolokashen.com/s/")!)
        XCTAssertTrue(emptyToken)
        XCTAssertEqual(sut.pendingShareToken, "")
        XCTAssertFalse(ShareLinkURLValidator.isValidToken(sut.pendingShareToken!))
        XCTAssertNil(sut.pendingLocationId)

        sut.clearPendingShare()
        let encodedSlash = sut.handleURL(URL(string: "https://fotolokashen.com/s/a%2Fb")!)
        XCTAssertTrue(encodedSlash)
        XCTAssertEqual(sut.pendingShareToken, "a%2Fb")
        XCTAssertFalse(ShareLinkURLValidator.isValidToken(sut.pendingShareToken!))
        XCTAssertNil(sut.pendingLocationId)
    }

    func testNonCanonicalShareURLsAreRejected() {
        let malformed = [
            "https://fotolokashen.com/s/a/b",
            "https://fotolokashen.com/s/a?source=app",
            "https://fotolokashen.com/s/a#section",
            "https://fotolokashen.com:444/s/a",
            "https://user@fotolokashen.com/s/a"
        ]

        for value in malformed {
            guard let url = URL(string: value) else {
                XCTFail("Malformed test URL")
                continue
            }
            XCTAssertFalse(sut.handleURL(url))
        }
        XCTAssertNil(sut.pendingLocationId)
        XCTAssertNil(sut.pendingShareToken)
    }

    func testOAuthCustomSchemeCallbackRemainsUnhandledForAuthService() {
        let handled = sut.handleURL(
            URL(string: "fotolokashen://oauth-callback?code=authorization-code")!
        )

        XCTAssertFalse(handled)
        XCTAssertNil(sut.pendingLocationId)
    }
}
