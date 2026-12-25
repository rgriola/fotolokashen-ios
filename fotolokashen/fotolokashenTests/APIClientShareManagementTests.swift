@testable import fotolokashen
import Synchronization
import XCTest

/// Responses are selected by method so a mutation and its mandatory revalidation
/// can complete without timing-dependent changes to the stub.
private final class ShareManagementProtocol: URLProtocol {
    private struct Reply {
        let body: String
        let status: Int
    }
    private struct State {
        var replies: [String: Reply] = [:]
        var methods: [String] = []
    }
    private static let state = Mutex(State())

    static func reset() { state.withLock { $0 = State() } }
    static func stub(_ method: String, _ body: String, status: Int = 200) {
        state.withLock { $0.replies[method] = Reply(body: body, status: status) }
    }
    static var methods: [String] { state.withLock { $0.methods } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        let reply = Self.state.withLock {
            $0.methods.append(method)
            return $0.replies[method]
        }
        guard let reply, let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: reply.status, httpVersion: nil, headerFields: nil)
        else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class ShareManagementBehaviorTests: XCTestCase {
    private var session: URLSession!
    private var service: LocationShareService!
    private let refresher = TestTokenRefresher()
    private let empty = #"{"shares":[],"visibilityPolicy":"followers","canCreateShare":true}"#
    private let active = #"{"shares":[{"shareId":7,"createdAt":"2024-01-01T00:00:00Z","expiresAt":"2099-01-01T00:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#

    override func setUp() async throws {
        try await super.setUp()
        ShareManagementProtocol.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [ShareManagementProtocol.self]
        session = URLSession(configuration: config)
        service = LocationShareService(client: APIClient(
            session: session, baseURL: URL(string: "https://test.fotolokashen.com")!,
            accessTokenProvider: { "test-access-token" }
        ))
        APIClient.setTokenRefresher(refresher)
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        APIClient.setTokenRefresher(nil)
        ShareManagementProtocol.reset()
        try await super.tearDown()
    }

    private func save(visibility: String = "following", version: Int = 7, userID: Int = 301) throws
        -> UserSaveDetailResponse {
        let json = """
        {"userSave":{"id":201,"userId":\(userID),"locationId":42,"visibility":"\(visibility)",
         "visibilityVersion":\(version),"location":{"id":42,"name":"Pier","lat":1,"lng":2,
         "createdAt":"2024-01-01T00:00:00Z"}}}
        """
        return try JSONDecoder().decode(UserSaveDetailResponse.self, from: Data(json.utf8))
    }

    private func model(_ save: UserSaveDetailResponse) -> LocationShareManagementModel {
        LocationShareManagementModel(
            locationID: 42, visibility: .following, service: service, saveID: 201, visibilityVersion: 7,
            loadSave: { _ in save }
        )
    }

    private func load(_ model: LocationShareManagementModel, activate: Bool = false) async {
        let done = expectation(description: "listing completed")
        let waiter = ObservationWaiter(model, \.isLoading, fulfilling: done) { !$0 }
        if activate { model.activate(userID: 301) } else { model.loadLinks(force: true) }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
    }

    private func finishCreate(_ model: LocationShareManagementModel) async {
        model.createLink()
        XCTAssertTrue(model.isCreating)
        let done = expectation(description: "creation and verification completed")
        let waiter = ObservationWaiter(model, \.isCreating, fulfilling: done) { !$0 }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
    }

    private func finishRevoke(_ model: LocationShareManagementModel) async {
        model.revoke(shareID: 7)
        XCTAssertTrue(model.revokingShareIDs.contains(7))
        let done = expectation(description: "revoke completed")
        let waiter = ObservationWaiter(model, \.revokingShareIDs, fulfilling: done) { !$0.contains(7) }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        if model.isLoading {
            let loaded = expectation(description: "post-revoke listing completed")
            let listWaiter = ObservationWaiter(model, \.isLoading, fulfilling: loaded) { !$0 }
            await fulfillment(of: [loaded], timeout: 2)
            listWaiter.cancel()
        }
    }

    func testCreateRevalidatesBeforePresentingAndRevokeFiltersStaleListing() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        XCTAssertTrue(model.canCreateLink)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        ShareManagementProtocol.stub("GET", active)
        await finishCreate(model)
        XCTAssertNotNil(model.shareURL)
        XCTAssertTrue(model.isShareSheetPresented)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        model.finishSharing()
        XCTAssertFalse(model.canCreateLink)

        ShareManagementProtocol.stub("DELETE", #"{"success":true,"revokedAt":"2024-01-01T00:00:00Z"}"#)
        await finishRevoke(model)
        XCTAssertNil(model.shareURL)
        XCTAssertTrue(model.links.isEmpty, "A stale post-revoke listing must not restore the link")
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.canCreateLink)
        XCTAssertEqual(ShareManagementProtocol.methods, ["GET", "POST", "GET", "DELETE", "GET"])
    }

    func testExternalRevocationRemovesCreatedLinkOnReload() async throws {
        ShareManagementProtocol.stub("GET", empty)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        ShareManagementProtocol.stub("GET", active)
        await finishCreate(model)
        XCTAssertNotNil(model.shareURL)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        model.finishSharing()

        // Another device revoked the link; no DELETE is sent by this model.
        ShareManagementProtocol.stub("GET", empty)
        let done = expectation(description: "external revocation reloaded")
        let waiter = ObservationWaiter(model, \.isLoading, fulfilling: done) { !$0 }
        model.loadLinks(force: true)
        XCTAssertNil(model.shareURL, "A URL must not be exposed while its listing is being reverified")
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertNil(model.shareURL)
        XCTAssertFalse(model.isShareSheetPresented)
        XCTAssertTrue(model.canCreateLink)
        XCTAssertEqual(ShareManagementProtocol.methods, ["GET", "POST", "GET", "GET"])
    }

    func testForegroundReloadDismissesOpenSheetAfterExternalRevocation() async throws {
        ShareManagementProtocol.stub("GET", empty)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        ShareManagementProtocol.stub("GET", active)
        await finishCreate(model)
        XCTAssertNotNil(model.shareURL)
        XCTAssertTrue(model.isShareSheetPresented)

        ShareManagementProtocol.stub("GET", empty)
        let done = expectation(description: "foreground listing completed")
        let waiter = ObservationWaiter(model, \.isLoading, fulfilling: done) { !$0 }
        model.returnedToForeground()
        XCTAssertTrue(model.isLoading)
        XCTAssertNil(model.shareURL)
        XCTAssertFalse(model.isShareSheetPresented)
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()

        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertNil(model.shareURL)
        XCTAssertTrue(model.canCreateLink)
        model.presentShareSheet()
        XCTAssertFalse(model.isShareSheetPresented)
        XCTAssertEqual(ShareManagementProtocol.methods, ["GET", "POST", "GET", "GET"])
    }

    func testOlderListingCannotOverwriteNewerReload() async throws {
        ShareManagementProtocol.stub("GET", active)
        let fixture = try save()
        var reads = 0
        var resumeOldListing: CheckedContinuation<Void, Never>?
        let oldListingReceived = expectation(description: "old listing received")
        let oldListingResumed = expectation(description: "old listing resumed")
        let model = LocationShareManagementModel(
            locationID: 42, visibility: .following, service: service, saveID: 201, visibilityVersion: 7,
            loadSave: { _ in
                reads += 1
                if reads == 2 {
                    await withCheckedContinuation { continuation in
                        resumeOldListing = continuation
                        oldListingReceived.fulfill()
                    }
                    oldListingResumed.fulfill()
                }
                return fixture
            }
        )
        defer {
            resumeOldListing?.resume()
            model.deactivate()
        }
        model.activate(userID: 301)
        await fulfillment(of: [oldListingReceived], timeout: 2)

        ShareManagementProtocol.stub("GET", empty)
        await load(model)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.links.isEmpty)
        let continuation = resumeOldListing
        resumeOldListing = nil
        continuation?.resume()
        await fulfillment(of: [oldListingResumed], timeout: 2)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertTrue(model.canCreateLink)
    }

    func testCreateIsNotPresentedWhenServerDoesNotConfirmIt() async throws {
        ShareManagementProtocol.stub("GET", empty)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        await finishCreate(model)
        XCTAssertNil(model.shareURL)
        XCTAssertFalse(model.isShareSheetPresented)
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertNotNil(model.errorMessage)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        // The uncertain result blocks creation until a fresh listing resolves it.
        await load(model)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertTrue(model.canCreateLink)
        XCTAssertNil(model.shareURL)
    }

    func testChangedExpiryOnReloadInvalidatesShareURL() async throws {
        ShareManagementProtocol.stub("GET", empty)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        ShareManagementProtocol.stub("GET", active)
        await finishCreate(model)
        XCTAssertNotNil(model.shareURL)
        model.finishSharing()

        ShareManagementProtocol.stub("GET", #"{"shares":[{"shareId":7,"createdAt":"2024-01-01T00:00:00Z","expiresAt":"2098-01-01T00:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#)
        await load(model)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        XCTAssertNil(model.shareURL)
        XCTAssertFalse(model.canCreateLink)
    }

    func testUnchangedReloadRetainsVerifiedShareURL() async throws {
        ShareManagementProtocol.stub("GET", empty)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        ShareManagementProtocol.stub("GET", active)
        await finishCreate(model)
        let url = model.shareURL
        XCTAssertNotNil(url)
        model.finishSharing()
        await load(model)
        XCTAssertEqual(model.shareURL, url)
        model.presentShareSheet()
        XCTAssertTrue(model.isShareSheetPresented)
    }

    func testUnconfirmedCreateCanBeResolvedByLaterActiveListing() async throws {
        ShareManagementProtocol.stub("GET", empty)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        await finishCreate(model)
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertNil(model.shareURL)

        ShareManagementProtocol.stub("GET", active)
        await load(model)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        XCTAssertFalse(model.canCreateLink)
        XCTAssertNil(model.shareURL, "A failed post-create verification must not retain the bearer URL")
    }

    func testPostCreateVerificationRejectsRevokedTombstone() async throws {
        ShareManagementProtocol.stub("GET", active)
        ShareManagementProtocol.stub("DELETE", #"{"success":true,"revokedAt":"2024-01-01T00:00:00Z"}"#)
        ShareManagementProtocol.stub("POST", #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        await finishRevoke(model)
        XCTAssertTrue(model.canCreateLink)

        await finishCreate(model)
        XCTAssertNil(model.shareURL)
        XCTAssertFalse(model.isShareSheetPresented)
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertFalse(model.canCreateLink)
    }

    func testFailedRevokeRequiresFreshVerification() async throws {
        ShareManagementProtocol.stub("GET", active)
        ShareManagementProtocol.stub("DELETE", #"{"success":false,"revokedAt":"2024-01-01T00:00:00Z"}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        await finishRevoke(model)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertNotNil(model.errorMessage)
        await load(model)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        XCTAssertFalse(model.canCreateLink)
    }

    func testExpiredListingDoesNotBlockCreation() async throws {
        ShareManagementProtocol.stub("GET", #"{"shares":[{"shareId":7,"createdAt":"2000-01-01T00:00:00Z","expiresAt":"2001-01-01T00:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertTrue(model.canCreateLink)
    }

    func testUnavailablePolicyPrivateAccountAndServerErrorsFailClosed() async throws {
        let responses: [(String, Int)] = [
            (#"{"shares":[],"canCreateShare":true}"#, 200),
            (#"{"shares":[],"visibilityPolicy":"future","canCreateShare":true}"#, 200),
            (#"{"shares":[],"visibilityPolicy":"followers","canCreateShare":false,"shareBlockReason":"private_account"}"#, 200),
            (#"{"error":"unavailable"}"#, 403),
            (#"{"error":"unavailable"}"#, 429),
            (#"{"error":"unavailable"}"#, 503)
        ]
        for (body, status) in responses {
            ShareManagementProtocol.stub("GET", body, status: status)
            let model = model(try save())
            await load(model, activate: true)
            XCTAssertFalse(model.canCreateLink, "status \(status): \(body)")
            let count = ShareManagementProtocol.methods.count
            model.createLink()
            XCTAssertEqual(ShareManagementProtocol.methods.count, count)
            if status != 200 { XCTAssertNotNil(model.errorMessage) }
            model.deactivate()
        }
    }

    func testChangedAccountOrVisibilityCannotVerifyListing() async throws {
        ShareManagementProtocol.stub("GET", empty)
        for fixture in [try save(userID: 999), try save(visibility: "private"), try save(version: 6)] {
            let model = model(fixture)
            await load(model, activate: true)
            XCTAssertFalse(model.hasVerifiedListing)
            XCTAssertFalse(model.canCreateLink)
            XCTAssertNotNil(model.errorMessage)
            model.deactivate()
        }
    }

    func testDeactivationClearsVerifiedStateAndBlocksFurtherMutations() async throws {
        ShareManagementProtocol.stub("GET", active)
        let model = model(try save())
        await load(model, activate: true)
        XCTAssertTrue(model.hasVerifiedListing)
        model.deactivate()
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertNil(model.shareURL)
        let count = ShareManagementProtocol.methods.count
        model.revoke(shareID: 7)
        model.createLink()
        XCTAssertEqual(ShareManagementProtocol.methods.count, count)
    }

    func testSessionChangeImmediatelyBlocksOwnerActions() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let model = model(try save())
        defer { model.deactivate() }
        var current = true
        let done = expectation(description: "listing completed")
        let waiter = ObservationWaiter(model, \.isLoading, fulfilling: done) { !$0 }
        model.activate(userID: 301, sessionIsCurrent: { current })
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        XCTAssertTrue(model.canCreateLink)
        current = false
        XCTAssertFalse(model.canCreateLink)
        let count = ShareManagementProtocol.methods.count
        model.createLink()
        model.revoke(shareID: 7)
        XCTAssertEqual(ShareManagementProtocol.methods.count, count)
        XCTAssertNil(model.shareURL)
    }

    func testVisibilityChangeInvalidatesPreviousVerification() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let model = model(try save())
        defer { model.deactivate() }
        await load(model, activate: true)
        XCTAssertTrue(model.canCreateLink)

        let done = expectation(description: "changed visibility rechecked")
        let waiter = ObservationWaiter(model, \.isLoading, fulfilling: done) { !$0 }
        model.locationChanged(visibility: .private, version: 8)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertFalse(model.hasVerifiedListing)
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        XCTAssertFalse(model.canCreateLink)
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertNotNil(model.errorMessage)
    }
}
