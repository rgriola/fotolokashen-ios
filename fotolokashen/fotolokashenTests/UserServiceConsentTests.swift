// Exercises profile media authorization without making external requests.
@testable import fotolokashen
import Synchronization
import UIKit
import XCTest

// These tests share the Keychain and APIClient refresher; run serially.
@MainActor
final class UserServiceConsentTests: XCTestCase {
    private var refresher: ProfileMediaRefresher!
    private var session: URLSession!
    private var service: UserService!

    override func setUp() async throws {
        try await super.setUp()
        try KeychainService.shared.clearTokens()
        let token = """
            {"access_token":"test-access","refresh_token":"test-refresh",
             "token_type":"Bearer","expires_in":604800,"scope":"read write",
             "user":{"id":1,"email":"user@example.com","username":"user"}}
            """
        let response = try JSONDecoder().decode(TokenResponse.self, from: Data(token.utf8))
        try KeychainService.shared.saveToken(OAuthToken(from: response))
        refresher = ProfileMediaRefresher()
        APIClient.setTokenRefresher(refresher)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProfileMediaURLProtocol.self]
        session = URLSession(configuration: configuration)
        service = UserService(session: session)
        ProfileMediaURLProtocol.reset()
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        ProfileMediaURLProtocol.reset()
        APIClient.setTokenRefresher(nil)
        service = nil
        session = nil
        refresher = nil
        try KeychainService.shared.clearTokens()
        try await super.tearDown()
    }

    private enum Media: CaseIterable {
        case avatar, banner

        var path: String { self == .avatar ? "/api/auth/avatar" : "/api/auth/banner" }
        var key: String { self == .avatar ? "avatarUrl" : "bannerUrl" }

        @MainActor
        func upload(_ service: UserService, image: UIImage) async throws -> String {
            switch self {
            case .avatar: try await service.uploadAvatar(image: image)
            case .banner: try await service.uploadBanner(image: image)
            }
        }
    }

    private func image() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
    }

    func testBothUploadsAreBlockedBeforeSendingWhenConsentUnavailable() async {
        refresher.allowed = false
        for media in Media.allCases {
            do {
                _ = try await media.upload(service, image: image())
                XCTFail("Expected local consent block for \(media)")
            } catch LegalConsentError.unavailable {
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
            XCTAssertEqual(ProfileMediaURLProtocol.count, 0)
            XCTAssertFalse(service.isUploading)
        }
    }

    func testBothCoded403sRequireConsentAndPreserveCredentials() async throws {
        for media in Media.allCases {
            refresher.allowNewRevision()
            ProfileMediaURLProtocol.configure(status: 403, body: #"{"code":"TERMS_ACCEPTANCE_REQUIRED"}"#)
            do {
                _ = try await media.upload(service, image: image())
                XCTFail("Expected consent requirement for \(media)")
            } catch LegalConsentError.required {
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
            XCTAssertFalse(refresher.allowed)
            XCTAssertEqual(refresher.requiredCount, 1)
            XCTAssertEqual(ProfileMediaURLProtocol.lastRequest?.url?.path, media.path)
            XCTAssertEqual(try KeychainService.shared.getAccessToken(), "test-access")
            XCTAssertEqual(try KeychainService.shared.getRefreshToken(), "test-refresh")
            XCTAssertFalse(service.isUploading)
        }
    }

    func testStale403DoesNotRevokeNewerConsentForEitherUpload() async {
        for media in Media.allCases {
            refresher.allowNewRevision()
            let started = expectation(description: "\(media) request started")
            let release = ProfileMediaURLProtocol.configureHeld(
                status: 403, body: #"{"code":"TERMS_ACCEPTANCE_REQUIRED"}"#, started: started
            )
            let request = Task { try await media.upload(service, image: self.image()) }
            await fulfillment(of: [started], timeout: 5)
            refresher.allowNewRevision()
            release.signal()
            do {
                _ = try await request.value
                XCTFail("Expected consent-required response for \(media)")
            } catch LegalConsentError.required {
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(refresher.allowed)
            XCTAssertEqual(refresher.requiredCount, 0)
            XCTAssertEqual(ProfileMediaURLProtocol.lastRequest?.url?.path, media.path)
        }
    }

    func testSuccessfulUploadsReturnURLsAndUseAuthenticatedMultipart() async throws {
        for media in Media.allCases {
            ProfileMediaURLProtocol.configure(
                status: 200, body: #"{"data":{"success":true,"\#(media.key)":"https://images.example.test/photo.jpg"}}"#
            )
            let url = try await media.upload(service, image: image())
            XCTAssertEqual(url, "https://images.example.test/photo.jpg")
            let request = try XCTUnwrap(ProfileMediaURLProtocol.lastRequest)
            XCTAssertEqual(request.url?.path, media.path)
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-access")
            XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data;") == true)
            XCTAssertTrue(refresher.allowed)
            XCTAssertFalse(service.isUploading)
        }
    }

    func testOldSessionSuccessIsRejectedForBothUploads() async {
        for media in Media.allCases {
            refresher.allowNewRevision()
            let started = expectation(description: "\(media) old session started")
            let release = ProfileMediaURLProtocol.configureHeld(
                status: 200,
                body: #"{"success":true,"\#(media.key)":"https://images.example.test/photo.jpg"}"#,
                started: started
            )
            let request = Task { try await media.upload(service, image: self.image()) }
            await fulfillment(of: [started], timeout: 5)
            refresher.replaceSession()
            release.signal()
            do {
                _ = try await request.value
                XCTFail("Old-session result must not be used for \(media)")
            } catch is CancellationError {
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
            XCTAssertTrue(refresher.allowed)
            XCTAssertFalse(service.isUploading)
        }
    }
}

@MainActor
private final class ProfileMediaRefresher: TokenRefreshing {
    private var context = AuthRequestContext(session: UUID(), consentRevision: UUID())
    var allowed = true
    private(set) var requiredCount = 0

    func refreshAccessTokenForRetry(staleAccessToken: String?) async throws {}
    func requestContext() -> AuthRequestContext { context }
    func isCurrentSession(_ context: AuthRequestContext) -> Bool { context.session == self.context.session }
    func isProtectedWorkAllowed(_ context: AuthRequestContext) -> Bool {
        allowed && isCurrentSession(context) && context.consentRevision == self.context.consentRevision
    }
    func requireLegalConsent(for context: AuthRequestContext) {
        guard isProtectedWorkAllowed(context) else { return }
        requiredCount += 1
        allowed = false
    }
    func handleRejectedRefresh(_ error: Error, context: AuthRequestContext, staleAccessToken: String?) {}
    func allowNewRevision() {
        context = AuthRequestContext(session: context.session, consentRevision: UUID())
        allowed = true
        requiredCount = 0
    }
    func replaceSession() {
        context = AuthRequestContext(session: UUID(), consentRevision: UUID())
        allowed = true
    }
}

private final class ProfileMediaURLProtocol: URLProtocol {
    private struct Fixture {
        var status = 200
        var body = "{}"
        var count = 0
        var request: URLRequest?
        var started: XCTestExpectation?
        var release: DispatchSemaphore?
    }
    private static let state = Mutex(Fixture())

    static var count: Int { state.withLock { $0.count } }
    static var lastRequest: URLRequest? { state.withLock { $0.request } }
    static func reset() { state.withLock { $0 = Fixture() } }
    static func configure(status: Int, body: String) {
        state.withLock { $0 = Fixture(status: status, body: body) }
    }
    static func configureHeld(status: Int, body: String, started: XCTestExpectation) -> DispatchSemaphore {
        let release = DispatchSemaphore(value: 0)
        state.withLock { $0 = Fixture(status: status, body: body, started: started, release: release) }
        return release
    }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let fixture = Self.state.withLock {
            $0.count += 1
            $0.request = request
            return $0
        }
        fixture.started?.fulfill()
        if let release = fixture.release, release.wait(timeout: .now() + 10) == .timedOut {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
        }
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: fixture.status,
                                             httpVersion: "HTTP/1.1", headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(fixture.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}
