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
        var patchPath: String?
        var patchBody: Data?
        var patchAuthorization: String?
    }
    private static let state = Mutex(State())

    static func reset() { state.withLock { $0 = State() } }
    static func stub(_ method: String, _ body: String, status: Int = 200) {
        state.withLock { $0.replies[method] = Reply(body: body, status: status) }
    }
    static var methods: [String] { state.withLock { $0.methods } }
    static var patch: (String?, Data?) { state.withLock { ($0.patchPath, $0.patchBody) } }
    static var patchAuthorization: String? { state.withLock { $0.patchAuthorization } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let method = request.httpMethod ?? "GET"
        let body: Data? = {
            if let body = request.httpBody { return body }
            guard method == "PATCH", let stream = request.httpBodyStream else { return nil }
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                guard count > 0 else { break }
                data.append(contentsOf: buffer.prefix(count))
            }
            return data
        }()
        let reply = Self.state.withLock {
            $0.methods.append(method)
            if method == "PATCH" {
                $0.patchPath = request.url?.path
                $0.patchBody = body
                $0.patchAuthorization = request.value(forHTTPHeaderField: "Authorization")
            }
            return $0.replies[method]
        }
        if reply?.status == -1 {
            client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
            return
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
        service = makeService()
        APIClient.setTokenRefresher(refresher)
    }

    override func tearDown() async throws {
        session.invalidateAndCancel()
        APIClient.setTokenRefresher(nil)
        ShareManagementProtocol.reset()
        try await super.tearDown()
    }

    func testNonCreatorMayEditOwnAudienceButCannotCreateLink() async throws {
        ShareManagementProtocol.stub("GET", #"{"shares":[],"visibilityPolicy":"followers","canCreateShare":false,"shareBlockReason":"not_creator"}"#)
        let detail = try save()
        let model = editableModel(repository: LocationRepository(), loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)
        XCTAssertTrue(model.canSelectVisibility)
        XCTAssertFalse(model.canCreateLink)
        model.selectVisibility(.public)
        XCTAssertTrue(model.canSaveVisibility)
        XCTAssertFalse(model.canCreateLink)
    }

    func testUnsavedAudienceDisablesLinkCreation() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save()
        let model = editableModel(repository: LocationRepository(), loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)
        XCTAssertTrue(model.canCreateLink)
        model.selectVisibility(.private)
        XCTAssertTrue(model.canSaveVisibility)
        XCTAssertFalse(model.canCreateLink)
        model.selectVisibility(.following)
        XCTAssertFalse(model.canSaveVisibility)
        XCTAssertTrue(model.canCreateLink)
    }

    func testChangedVersionAbortsAudienceWriteWithoutPatch() async throws {
        ShareManagementProtocol.stub("GET", empty)
        var detail = try save()
        let model = editableModel(repository: LocationRepository(), loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)
        model.selectVisibility(.public)
        detail = try save(version: 8)
        model.saveVisibility()
        let done = expectation(description: "audience verification completed")
        let waiter = ObservationWaiter(model, \.isSavingVisibility, fulfilling: done) { !$0 }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertFalse(ShareManagementProtocol.methods.contains("PATCH"))
    }

    func testNewActiveLinkAbortsUnconfirmedAudienceWrite() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save()
        let model = editableModel(repository: LocationRepository(), loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)
        model.selectVisibility(.public)
        ShareManagementProtocol.stub("GET", active)
        model.saveVisibility()
        let done = expectation(description: "active link verification completed")
        let waiter = ObservationWaiter(model, \.isSavingVisibility, fulfilling: done) { !$0 }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(ShareManagementProtocol.methods.contains("PATCH"))
    }

    func testChangedPolicyAbortsAudienceWrite() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save()
        let model = editableModel(repository: LocationRepository(), loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)
        model.selectVisibility(.public)
        ShareManagementProtocol.stub("GET", #"{"shares":[],"visibilityPolicy":"people_i_follow","canCreateShare":true}"#)
        model.saveVisibility()
        let done = expectation(description: "policy verification completed")
        let waiter = ObservationWaiter(model, \.isSavingVisibility, fulfilling: done) { !$0 }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(ShareManagementProtocol.methods.contains("PATCH"))
    }

    func testDeactivationDuringAudienceVerificationDoesNotWrite() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save()
        let paused = expectation(description: "save verification paused")
        let pauseReads = Mutex(false)
        var continuation: CheckedContinuation<UserSaveDetailResponse, Never>?
        var callbackCount = 0
        let model = editableModel(
            repository: LocationRepository(),
            onChange: { _ in callbackCount += 1 },
            loadSave: { _ in
                guard pauseReads.withLock({ $0 }) else { return detail }
                return await withCheckedContinuation {
                    continuation = $0
                    paused.fulfill()
                }
            }
        )
        await load(model, activate: true)
        model.selectVisibility(.public)
        pauseReads.withLock { $0 = true }
        model.saveVisibility()
        await fulfillment(of: [paused], timeout: 2)
        model.deactivate()
        continuation?.resume(returning: detail)
        await Task.yield()
        XCTAssertFalse(ShareManagementProtocol.methods.contains("PATCH"))
        XCTAssertEqual(callbackCount, 0)
        XCTAssertFalse(model.canSaveVisibility)
    }

    func testFailedAudienceWriteIsUnconfirmedAndNeverReplayed() async throws {
        for status in [409, -1] {
            ShareManagementProtocol.reset()
            ShareManagementProtocol.stub("GET", empty)
            ShareManagementProtocol.stub("PATCH", #"{"error":"conflict"}"#, status: status)
            let detail = try save()
            let api = APIClient(session: session, baseURL: URL(string: "https://test.fotolokashen.com")!,
                                accessTokenProvider: { "test-access-token" })
            let repository = LocationRepository(locationService: LocationService(apiClient: api))
            repository.replaceLocations([editableLocation()])
            let model = editableModel(repository: repository, loadSave: { _ in detail })
            await load(model, activate: true)
            model.selectVisibility(.public)
            model.saveVisibility()
            XCTAssertTrue(model.isSavingVisibility)
            // The repository publishes its pre-write invalidation to the sheet.
            model.locationChanged(visibility: nil, version: 7)
            XCTAssertTrue(model.isSavingVisibility)
            let done = expectation(description: "audience write completed")
            let waiter = ObservationWaiter(model, \.isSavingVisibility, fulfilling: done) { !$0 }
            await fulfillment(of: [done], timeout: 2)
            waiter.cancel()
            XCTAssertTrue(repository.requiresVisibilityConfirmation(for: editableLocation()))
            XCTAssertFalse(model.canCreateLink)
            XCTAssertNotNil(model.errorMessage)
            XCTAssertEqual(ShareManagementProtocol.patch.0, "/api/v1/locations/201/visibility")
            model.saveVisibility()
            XCTAssertEqual(ShareManagementProtocol.methods.filter { $0 == "PATCH" }.count, 1)
            await load(model)
            XCTAssertNil(model.draftVisibility)
            XCTAssertFalse(model.canCreateLink)
            XCTAssertTrue(repository.requiresVisibilityConfirmation(for: editableLocation()))
            model.saveVisibility()
            XCTAssertEqual(ShareManagementProtocol.methods.filter { $0 == "PATCH" }.count, 1)
            model.selectVisibility(.following)
            XCTAssertTrue(model.canSaveVisibility)
            XCTAssertFalse(model.canCreateLink)
            model.deactivate()
        }
    }

    func testNonCreatorAudienceSaveUsesVersionedOwnerSavePatchAndUpdatesRepository() async throws {
        ShareManagementProtocol.stub("GET", #"{"shares":[],"visibilityPolicy":"followers","canCreateShare":false,"shareBlockReason":"not_creator"}"#)
        ShareManagementProtocol.stub("PATCH", """
        {"success":true,"visibility":"public","visibilityVersion":8}
        """)
        var detail = try save()
        let nextDetail = try save(visibility: "public", version: 8)
        let api = APIClient(session: session, baseURL: URL(string: "https://test.fotolokashen.com")!,
                            accessTokenProvider: { "test-access-token" })
        let repository = LocationRepository(locationService: LocationService(apiClient: api))
        repository.replaceLocations([editableLocation()])
        var returned: Location?
        let model = editableModel(repository: repository, onChange: {
            returned = $0
            detail = nextDetail
        }, loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)
        model.selectVisibility(.public)
        model.saveVisibility()
        XCTAssertTrue(model.isSavingVisibility)
        // The repository publishes its pre-write invalidation to the sheet.
        model.locationChanged(visibility: nil, version: 7)
        XCTAssertTrue(model.isSavingVisibility)
        let done = expectation(description: "audience write completed")
        let waiter = ObservationWaiter(model, \.isSavingVisibility, fulfilling: done) { !$0 }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
        XCTAssertEqual(returned?.confirmedVisibility, .public)
        XCTAssertEqual(repository.locations.first?.confirmedVisibility, .public)
        XCTAssertEqual(repository.locations.first?.visibilityVersion, 8)
        XCTAssertEqual(ShareManagementProtocol.patch.0, "/api/v1/locations/201/visibility")
        XCTAssertEqual(ShareManagementProtocol.patchAuthorization, "Bearer test-access-token")
        let body = try XCTUnwrap(ShareManagementProtocol.patch.1)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(json["visibility"] as? String, "public")
        XCTAssertEqual(json["expectedVisibilityVersion"] as? Int, 7)
        XCTAssertNil(json["expectedUserSaveId"])
        XCTAssertEqual(json["expectedVisibilityPolicy"] as? String, "followers")
        XCTAssertEqual(Set(json.keys), Set(["visibility", "expectedVisibilityVersion", "expectedVisibilityPolicy"]))
        XCTAssertFalse(model.canCreateLink)
    }

    func testVerifiedReloadReconcilesChangedAudienceIntoRepositoryAndParent() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save(visibility: "public", version: 8)
        let repository = LocationRepository()
        repository.replaceLocations([editableLocation()])
        var parentLocation: Location?
        let model = editableModel(
            repository: repository,
            onChange: { parentLocation = $0 },
            loadSave: { _ in detail }
        )
        defer { model.deactivate() }
        await load(model, activate: true)

        XCTAssertEqual(repository.locations.first?.confirmedVisibility, .public)
        XCTAssertEqual(repository.locations.first?.visibilityVersion, 8)
        XCTAssertEqual(parentLocation?.confirmedVisibility, .public)
        XCTAssertEqual(parentLocation?.visibilityVersion, 8)
        XCTAssertEqual(model.draftVisibility, .public)
    }

    func testReloadAcceptsAlreadyCachedNewerAudienceForStaleLocation() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save(visibility: "public", version: 8)
        let repository = LocationRepository()
        var cached = editableLocation()
        cached.visibility = .public
        cached.visibilityVersion = 8
        repository.locations = [cached]
        var parentLocation: Location?
        let model = editableModel(
            repository: repository,
            onChange: { parentLocation = $0 },
            loadSave: { _ in detail }
        )
        defer { model.deactivate() }
        await load(model, activate: true)

        XCTAssertNil(model.errorMessage)
        XCTAssertTrue(model.hasVerifiedListing)
        XCTAssertTrue(model.canCreateLink)
        XCTAssertEqual(model.draftVisibility, .public)
        XCTAssertEqual(parentLocation?.visibilityVersion, 8)
    }

    func testReloadRejectsDetailOlderThanCachedAudience() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save(visibility: "public", version: 8)
        let repository = LocationRepository()
        var cached = editableLocation()
        cached.visibility = .public
        cached.visibilityVersion = 9
        repository.locations = [cached]
        let model = editableModel(repository: repository, loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)

        XCTAssertNotNil(model.errorMessage)
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertEqual(repository.locations.first?.visibilityVersion, 9)
    }

    func testReloadRetainsUnsavedDraftAndDistinguishesUnverifiedFromUnsaved() async throws {
        ShareManagementProtocol.stub("GET", empty)
        var detail = try save()
        let model = editableModel(repository: LocationRepository(), loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)
        model.selectVisibility(.public)
        XCTAssertEqual(
            model.audiencePickerAccessibilityValue,
            "Public. Not saved. Save audience to apply this selection."
        )

        ShareManagementProtocol.stub("GET", empty, status: -1)
        model.returnedToForeground()
        XCTAssertTrue(model.isLoading)
        XCTAssertTrue(model.audiencePickerAccessibilityValue.contains("Unsaved draft"))
        let failed = expectation(description: "failed refresh completed")
        let failedWaiter = ObservationWaiter(model, \.isLoading, fulfilling: failed) { !$0 }
        await fulfillment(of: [failed], timeout: 2)
        failedWaiter.cancel()
        XCTAssertEqual(model.draftVisibility, .public)
        XCTAssertFalse(model.hasVerifiedListing)
        XCTAssertTrue(model.audiencePickerAccessibilityValue.contains("could not be verified"))
        XCTAssertTrue(model.locationAudienceDescription(for: .public).contains("unsaved draft"))

        ShareManagementProtocol.stub("GET", empty)
        model.returnedToForeground()
        let refreshed = expectation(description: "foreground refresh completed")
        let refreshWaiter = ObservationWaiter(model, \.isLoading, fulfilling: refreshed) { !$0 }
        await fulfillment(of: [refreshed], timeout: 2)
        refreshWaiter.cancel()
        XCTAssertEqual(model.draftVisibility, .public)
        XCTAssertTrue(model.canSaveVisibility)

        model.selectVisibility(.private)
        detail = try save(visibility: "public", version: 8)
        await load(model)
        XCTAssertEqual(model.draftVisibility, .private)
        XCTAssertEqual(model.verifiedVisibility, .public)
        XCTAssertTrue(model.audienceChangedDuringReload)
        XCTAssertTrue(model.locationAudienceDescription(for: .private).contains("changed during reload"))
        XCTAssertTrue(model.canSaveVisibility)
    }

    func testAudienceSaveRejectsUnconfirmedOwnerSaveResponses() async throws {
        let responses = [
            #"{"success":false,"visibility":"public","visibilityVersion":8}"#,
            #"{"success":true,"visibility":"private","visibilityVersion":8}"#,
            #"{"success":true,"visibility":"public","visibilityVersion":7}"#,
            #"{"success":true,"visibility":"public"}"#
        ]
        for response in responses {
            ShareManagementProtocol.reset()
            ShareManagementProtocol.stub("GET", empty)
            ShareManagementProtocol.stub("PATCH", response)
            let detail = try save()
            let api = APIClient(session: session, baseURL: URL(string: "https://test.fotolokashen.com")!,
                                accessTokenProvider: { "test-access-token" })
            let repository = LocationRepository(locationService: LocationService(apiClient: api))
            repository.replaceLocations([editableLocation()])
            let model = editableModel(repository: repository, loadSave: { _ in detail })
            await load(model, activate: true)
            model.selectVisibility(.public)
            model.saveVisibility()
            let done = expectation(description: "unconfirmed audience response")
            let waiter = ObservationWaiter(model, \.isSavingVisibility, fulfilling: done) { !$0 }
            await fulfillment(of: [done], timeout: 2)
            waiter.cancel()
            XCTAssertTrue(repository.requiresVisibilityConfirmation(for: editableLocation()))
            XCTAssertNil(repository.locations.first?.confirmedVisibility)
            XCTAssertNotNil(model.errorMessage)
            XCTAssertEqual(ShareManagementProtocol.patch.0, "/api/v1/locations/201/visibility")
            model.saveVisibility()
            XCTAssertEqual(ShareManagementProtocol.methods.filter { $0 == "PATCH" }.count, 1)
            model.deactivate()
        }
    }

    func testAudienceDescriptionDistinguishesSavedDraftAndUnconfirmedStates() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let detail = try save()
        let model = editableModel(repository: LocationRepository(), loadSave: { _ in detail })
        defer { model.deactivate() }
        await load(model, activate: true)

        XCTAssertEqual(
            model.locationAudienceDescription(for: .following),
            "You and people who follow you can view this saved location, subject to other access restrictions."
        )
        model.selectVisibility(.private)
        XCTAssertEqual(
            model.locationAudienceDescription(for: .private),
            "Not saved. If you save this audience, only you can view this saved location, subject to other access restrictions."
        )

        let unconfirmed = try JSONDecoder().decode(
            LocationVisibility.self, from: Data(#""future-value""#.utf8)
        )
        let unknownDescription = "The saved-location audience is unconfirmed. Who can view this location is unknown."
        XCTAssertEqual(model.locationAudienceDescription(for: nil), unknownDescription)
        XCTAssertEqual(model.locationAudienceDescription(for: unconfirmed), unknownDescription)

        let location = editableLocation()
        let uncertainRepository = LocationRepository()
        uncertainRepository.replaceLocations([location])
        uncertainRepository.invalidateVisibility(for: location)
        let uncertainModel = editableModel(repository: uncertainRepository, loadSave: { _ in detail })
        XCTAssertEqual(
            uncertainModel.locationAudienceDescription(for: .private),
            "The saved audience could not be confirmed. Who can view this location is unknown; reload before changing it."
        )
    }
}

// MARK: - Link lifecycle

@MainActor
extension ShareManagementBehaviorTests {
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

    #if DEBUG
    func testCreatePresentsLocalServerLinkUsingReachableDebugBackend() async throws {
        ShareManagementProtocol.stub("GET", empty)
        let client = APIClient(
            session: session, baseURL: URL(string: "http://scouting-mac.local:3000")!,
            accessTokenProvider: { "test-access-token" }
        )
        let localService = LocationShareService(
            client: client, localBackendURL: URL(string: "http://scouting-mac.local:3000")
        )
        let detail = try save()
        let model = LocationShareManagementModel(
            locationID: 42, visibility: .following, service: localService, saveID: 201,
            visibilityVersion: 7, loadSave: { _ in detail }
        )
        defer { model.deactivate() }
        await load(model, activate: true)
        ShareManagementProtocol.stub(
            "POST",
            #"{"shareId":7,"shareUrl":"http://localhost:3000/s/fixture","expiresAt":"2099-01-01T00:00:00Z"}"#
        )
        ShareManagementProtocol.stub("GET", active)
        await finishCreate(model)
        XCTAssertEqual(model.shareURL?.absoluteString, "http://scouting-mac.local:3000/s/fixture")
        XCTAssertTrue(model.isShareSheetPresented)
        XCTAssertNil(model.errorMessage)
    }
    #endif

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

private extension ShareManagementBehaviorTests {
    func makeService() -> LocationShareService {
        LocationShareService(client: APIClient(
            session: session, baseURL: URL(string: "https://test.fotolokashen.com")!,
            accessTokenProvider: { "test-access-token" }
        ))
    }

    func save(visibility: String = "following", version: Int = 7, userID: Int = 301) throws
        -> UserSaveDetailResponse {
        let json = """
        {"userSave":{"id":201,"userId":\(userID),"locationId":42,"visibility":"\(visibility)",
         "visibilityVersion":\(version),"location":{"id":42,"name":"Pier","lat":1,"lng":2,
         "createdAt":"2024-01-01T00:00:00Z"}}}
        """
        return try JSONDecoder().decode(UserSaveDetailResponse.self, from: Data(json.utf8))
    }

    func model(_ save: UserSaveDetailResponse) -> LocationShareManagementModel {
        LocationShareManagementModel(
            locationID: 42, visibility: .following, service: service, saveID: 201, visibilityVersion: 7,
            loadSave: { _ in save }
        )
    }

    func load(_ model: LocationShareManagementModel, activate: Bool = false) async {
        let done = expectation(description: "listing completed")
        let waiter = ObservationWaiter(model, \.isLoading, fulfilling: done) { !$0 }
        if activate { model.activate(userID: 301) } else { model.loadLinks(force: true) }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
    }

    func finishCreate(_ model: LocationShareManagementModel) async {
        model.createLink()
        XCTAssertTrue(model.isCreating)
        let done = expectation(description: "creation and verification completed")
        let waiter = ObservationWaiter(model, \.isCreating, fulfilling: done) { !$0 }
        await fulfillment(of: [done], timeout: 2)
        waiter.cancel()
    }

    func finishRevoke(_ model: LocationShareManagementModel) async {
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

    func editableLocation() -> Location {
        Location(
            id: 42, name: "Pier", address: "", latitude: 1, longitude: 2,
            type: "OTHER", createdAt: "2024-01-01T00:00:00Z",
            photosCount: nil, thumbnailUrl: nil, userSaveId: 201,
            visibility: .following, visibilityVersion: 7
        )
    }

    func editableModel(
        repository: LocationRepository,
        onChange: @escaping @MainActor (Location?) -> Void = { _ in },
        loadSave: @escaping @MainActor (Int) async throws -> UserSaveDetailResponse
    ) -> LocationShareManagementModel {
        LocationShareManagementModel(
            locationID: 42, visibility: .following, service: service, saveID: 201,
            visibilityVersion: 7, location: editableLocation(), onVisibilityChanged: onChange,
            repository: repository, loadSave: loadSave
        )
    }
}
