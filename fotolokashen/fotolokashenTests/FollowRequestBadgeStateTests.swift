@testable import fotolokashen
import Foundation
import Synchronization
import XCTest

// Uses APIClient's process-wide token refresher and the app keychain.
// Run with parallel testing disabled.
@MainActor
final class FollowRequestBadgeStateTests: XCTestCase {
    private var client: APIClient!
    private var authService: AuthService?
    private var networkMonitor: NetworkMonitor!
    private var sut: FollowRequestBadgeState!

    override func setUp() async throws {
        try await super.setUp()
        try KeychainService.shared.clearTokens()
        APIClient.setTokenRefresher(nil)
        FollowBadgeURLProtocol.reset()

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [FollowBadgeURLProtocol.self]
        client = APIClient(
            session: URLSession(configuration: configuration),
            baseURL: URL(string: "https://follow-badge.example.test")!,
            accessTokenProvider: { "badge-test-token" }
        )
        networkMonitor = NetworkMonitor(startMonitoring: false)
        sut = FollowRequestBadgeState(
            followService: FollowService(apiClient: client),
            networkMonitor: networkMonitor
        )
        sut.setActive(true)
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me",
            response: .ok(Self.acceptedProfile())
        )
        FollowBadgeURLProtocol.configure(path: "/api/locations", response: .ok("{}"))
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-status/\(Self.username)",
            response: .ok(Self.followStatus(approvalRequired: true))
        )
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: 0))
        )
    }

    override func tearDown() async throws {
        sut?.invalidate()
        authService?.advanceSessionGeneration()
        authService?.isAuthenticated = false
        APIClient.setTokenRefresher(nil)
        authService = nil
        FollowBadgeURLProtocol.reset()
        try KeychainService.shared.clearTokens()
        try await super.tearDown()
    }

    func testFollowRequestPageDecodesOptionalTotalCount() throws {
        let decoder = JSONDecoder()
        let withCount = try decoder.decode(
            FollowRequestPage.self,
            from: Data(Self.page(totalCount: 17).utf8)
        )
        let withoutCount = try decoder.decode(
            FollowRequestPage.self,
            from: Data(#"{"requests":[],"nextCursor":null}"#.utf8)
        )
        let nullCount = try decoder.decode(
            FollowRequestPage.self,
            from: Data(#"{"requests":[],"nextCursor":null,"totalCount":null}"#.utf8)
        )

        XCTAssertEqual(withCount.totalCount, 17)
        XCTAssertNil(withoutCount.totalCount)
        XCTAssertNil(nullCount.totalCount)
    }

    func testBadgeUsesServerTotalRatherThanFirstPageLength() async throws {
        authService = try await makeAuthorizedService()
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: 41, requestIDs: [1, 2]))
        )

        await sut.refresh(authService: authService!)

        XCTAssertEqual(sut.count, 41)
    }

    func testLegacyResponseInfersCountOnlyWhenFirstPageIsComplete() async throws {
        authService = try await makeAuthorizedService()
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(nextCursor: nil, requestIDs: [1, 2, 3]))
        )

        await sut.refresh(authService: authService!)

        XCTAssertEqual(sut.count, 3, "A cursor-free legacy response is a complete first page.")

        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(nextCursor: 10, requestIDs: [1, 2, 3]))
        )
        await sut.refresh(authService: authService!)

        XCTAssertNil(sut.count, "A legacy response with another page cannot establish an exact total.")
    }

    func testFailedStatusAndRequestFetchesLeaveCountUnknown() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(12)
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)
        FollowBadgeURLProtocol.resetPaths()

        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-status/\(Self.username)",
            response: .failure(status: 503)
        )
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count)
        XCTAssertEqual(
            FollowBadgeURLProtocol.paths.filter { $0 == "/api/v1/users/me/follow-requests" }.count,
            0,
            "A failed status check must not proceed to the requests endpoint."
        )

        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-status/\(Self.username)",
            response: .ok(#"{"isFollowing":false,"isFollowedBy":false}"#)
        )
        FollowBadgeURLProtocol.resetPaths()
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count)
        XCTAssertEqual(
            FollowBadgeURLProtocol.paths.filter { $0 == "/api/v1/users/me/follow-requests" }.count,
            0,
            "Request listing is skipped when the server does not advertise approval support."
        )

        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-status/\(Self.username)",
            response: .ok(Self.followStatus(approvalRequired: true))
        )
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .failure(status: 503)
        )
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count)
    }

    func testFeatureUnavailableOrInactiveStateDoesNotFetchRequests() async throws {
        authService = try await makeAuthorizedService()
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-status/\(Self.username)",
            response: .ok(Self.followStatus(approvalRequired: false))
        )

        await sut.refresh(authService: authService!)

        XCTAssertNil(sut.count)
        XCTAssertEqual(
            FollowBadgeURLProtocol.paths.filter { $0 == "/api/v1/users/me/follow-requests" }.count,
            0
        )

        FollowBadgeURLProtocol.resetPaths()
        sut.setActive(false)
        await sut.refresh(authService: authService!)
        XCTAssertTrue(FollowBadgeURLProtocol.paths.isEmpty, "An inactive badge must not issue requests.")
        XCTAssertNil(sut.count)
    }

    func testCountIsInvalidatedByAuthenticationSessionOwnerAndConsentChanges() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(12)
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)

        authService!.isAuthenticated = false
        XCTAssertNil(sut.count, "Signing out invalidates the verified count.")

        authService!.isAuthenticated = true
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)
        authService!.advanceSessionGeneration()
        XCTAssertNil(sut.count, "A replacement session must not inherit the old count.")

        await authService!.refreshLegalConsent()
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)
        authService!.currentUser = try Self.makeUser(id: 2, username: "new-owner")
        XCTAssertNil(sut.count, "A different owner must not inherit the prior owner's count.")

        // Restore the fixture owner and a fresh authorized request context.
        authService!.currentUser = try Self.makeUser(id: 1, username: Self.username)
        await authService!.refreshLegalConsent()
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)
        authService!.prepareForForegroundConsentCheck()
        XCTAssertNil(sut.count, "Starting a consent recheck invalidates protected data.")
    }

    func testOfflineTransitionMakesCountUnknown() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(12)
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)

        networkMonitor.isConnected = false

        XCTAssertNil(sut.count)
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count)
    }

    func testOverlappingRefreshesKeepTheLatestStartedResult() async throws {
        authService = try await makeAuthorizedService()
        let firstPageStarted = expectation(description: "First page request is held")
        let firstPage = FollowBadgeURLProtocol.holdNext(
            "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: 4)),
            started: firstPageStarted
        )
        defer { firstPage.release() }

        let firstRefresh = Task { await self.sut.refresh(authService: self.authService!) }
        await fulfillment(of: [firstPageStarted], timeout: 2)

        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: 9))
        )
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 9)

        firstPage.release()
        await firstRefresh.value
        XCTAssertEqual(sut.count, 9, "The older response must not overwrite the latest refresh.")
    }

    func testOfflineTransitionWhileRefreshIsInFlightRejectsLateResult() async throws {
        authService = try await makeAuthorizedService()
        let pageStarted = expectation(description: "Page request is held")
        let heldPage = FollowBadgeURLProtocol.holdNext(
            "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: 7)),
            started: pageStarted
        )
        defer { heldPage.release() }

        let refresh = Task { await self.sut.refresh(authService: self.authService!) }
        await fulfillment(of: [pageStarted], timeout: 2)
        networkMonitor.isConnected = false
        heldPage.release()
        await refresh.value

        XCTAssertNil(sut.count)
    }

    func testResolvingRequestAndRefreshingUsesUpdatedServerTotal() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(12)
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)

        sut.invalidate()
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests/5",
            response: .ok(#"{"success":true}"#)
        )
        try await FollowService(apiClient: client).resolveFollowRequest(id: 5, approve: true)
        XCTAssertEqual(FollowBadgeURLProtocol.lastMethod, "PATCH")
        XCTAssertEqual(FollowBadgeURLProtocol.lastPath, "/api/v1/users/me/follow-requests/5")
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: 11))
        )

        await sut.refresh(authService: authService!)

        XCTAssertEqual(sut.count, 11)
    }

    func testFailedMutationBlocksPollingUntilRequestsRecover() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(12)
        await sut.refresh(authService: authService!)
        let token = try XCTUnwrap(sut.beginMutation(authService: authService!))
        XCTAssertNil(sut.count)
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests/5",
            response: .failure(status: 503)
        )
        do {
            try await FollowService(apiClient: client).resolveFollowRequest(id: 5, approve: true)
            XCTFail("Expected mutation failure")
        } catch {
            XCTAssertFalse(sut.endMutation(token, succeeded: false, authService: authService!))
        }

        FollowBadgeURLProtocol.resetPaths()
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count)
        XCTAssertTrue(FollowBadgeURLProtocol.paths.isEmpty)
        XCTAssertTrue(sut.clearFailure(.requests, authService: authService!))
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 12)
    }

    func testAvailabilityAndListFailuresIndependentlyBlockRefresh() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(3)
        await sut.refresh(authService: authService!)
        sut.recordFailure(.availability, authService: authService!)
        sut.recordFailure(.requests, authService: authService!)
        XCTAssertNil(sut.count)

        XCTAssertTrue(sut.clearFailure(.availability, authService: authService!))
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count)
        XCTAssertTrue(sut.clearFailure(.requests, authService: authService!))
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 3)
    }

    func testUncertainMutationDoesNotAffectReplacementSession() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(4)
        let token = try XCTUnwrap(sut.beginMutation(authService: authService!))
        authService!.advanceSessionGeneration()
        await authService!.refreshLegalConsent()
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 4)

        XCTAssertFalse(sut.endMutation(token, succeeded: false, authService: authService!))
        XCTAssertEqual(sut.count, 4)

        let cancelled = try XCTUnwrap(sut.beginMutation(authService: authService!))
        XCTAssertFalse(sut.endMutation(cancelled, succeeded: false, authService: authService!))
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count, "An uncertain or cancelled mutation must not expose a count.")
    }

    func testSuccessfulMutationAllowsRefreshAfterPendingGate() async throws {
        authService = try await makeAuthorizedService()
        configureRequestCount(8)
        let earlierListRevision = sut.requestsRevision
        let token = try XCTUnwrap(sut.beginMutation(authService: authService!))
        XCTAssertNotEqual(sut.requestsRevision, earlierListRevision)
        await sut.refresh(authService: authService!)
        XCTAssertNil(sut.count)
        XCTAssertTrue(sut.endMutation(token, succeeded: true, authService: authService!))
        await sut.refresh(authService: authService!)
        XCTAssertEqual(sut.count, 8)
    }

    func testListFailureInvalidatesInFlightBadgeRefresh() async throws {
        authService = try await makeAuthorizedService()
        let started = expectation(description: "Badge page request is held")
        let held = FollowBadgeURLProtocol.holdNext(
            "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: 6)),
            started: started
        )
        defer { held.release() }
        let refresh = Task { await self.sut.refresh(authService: self.authService!) }
        await fulfillment(of: [started], timeout: 2)
        let earlierListRevision = sut.requestsRevision
        sut.recordFailure(.requests, authService: authService!)
        XCTAssertNotEqual(sut.requestsRevision, earlierListRevision)
        held.release()
        await refresh.value
        XCTAssertNil(sut.count)
    }

    private func makeAuthorizedService() async throws -> AuthService {
        let service = AuthService(apiClient: client, postConsentSync: {})
        authService = service
        if service.isRestoringInitialSession {
            let restored = expectation(description: "Initial session restore completed")
            let waiter = ObservationWaiter(
                service,
                \.isRestoringInitialSession,
                fulfilling: restored
            ) { !$0 }
            defer { waiter.cancel() }
            await fulfillment(of: [restored], timeout: 2)
        }

        service.isAuthenticated = true
        await service.refreshLegalConsent()
        XCTAssertEqual(service.legalConsentState, .allowed)
        XCTAssertEqual(service.currentUser?.id, 1)
        return service
    }

    private func configureRequestCount(_ count: Int) {
        FollowBadgeURLProtocol.configure(
            path: "/api/v1/users/me/follow-requests",
            response: .ok(Self.page(totalCount: count))
        )
    }

    private static let username = "badge-owner"

    private static func acceptedProfile(id: Int = 1, username: String = "badge-owner") -> String {
        """
        {"user":{"id":\(id),"email":"owner@example.test","username":"\(username)",
         "termsAcceptedAt":"2026-01-01","termsVersion":"1",
         "privacyAcceptedAt":"2026-01-01","privacyVersion":"1"}}
        """
    }

    private static func followStatus(approvalRequired: Bool) -> String {
        #"{"isFollowing":false,"isFollowedBy":false,"approvalRequired":\#(approvalRequired)}"#
    }

    private static func page(
        totalCount: Int? = nil,
        nextCursor: Int? = nil,
        requestIDs: [Int] = []
    ) -> String {
        let requests = requestIDs.map {
            #"{"id":\#($0),"createdAt":"2026-01-01","requester":{"username":"requester-\#($0)"}}"#
        }.joined(separator: ",")
        let cursor = nextCursor.map { String($0) } ?? "null"
        let count = totalCount.map { #","totalCount":\#($0)"# } ?? ""
        return #"{"requests":[\#(requests)],"nextCursor":\#(cursor)\#(count)}"#
    }

    private static func makeUser(id: Int, username: String) throws -> User {
        try JSONDecoder().decode(
            User.self,
            from: Data(#"{"id":\#(id),"email":"owner@example.test","username":"\#(username)"}"#.utf8)
        )
    }
}

/// Route-aware URLProtocol fixture with one deterministic hold for concurrency cases.
private final class FollowBadgeURLProtocol: URLProtocol, @unchecked Sendable {
    struct Response: Sendable {
        let status: Int
        let body: String

        static func ok(_ body: String) -> Response { Response(status: 200, body: body) }
        static func failure(status: Int) -> Response { Response(status: status, body: "{}") }
    }

    private struct Gate: @unchecked Sendable {
        let id: UUID
        let path: String
        let response: Response
        let started: XCTestExpectation
    }

    struct Release: Sendable {
        fileprivate let id: UUID
        func release() { FollowBadgeURLProtocol.release(id) }
    }

    private struct Held: @unchecked Sendable {
        let loader: FollowBadgeURLProtocol
        let response: Response
    }

    private struct State: Sendable {
        var responses: [String: Response] = [:]
        var paths: [String] = []
        var lastPath: String?
        var lastMethod: String?
        var gate: Gate?
        var held: [UUID: Held] = [:]
    }

    private static let state = Mutex(State())
    private let deliveryQueue = DispatchQueue(label: "follow.badge.test.protocol.delivery")
    private let queueKey = DispatchSpecificKey<Bool>()
    private var stopped = false
    private var finished = false
    private var heldID: UUID?

    static var paths: [String] { state.withLock { $0.paths } }
    static var lastPath: String? { state.withLock { $0.lastPath } }
    static var lastMethod: String? { state.withLock { $0.lastMethod } }

    static func configure(path: String, response: Response) {
        state.withLock { $0.responses[path] = response }
    }

    static func resetPaths() {
        state.withLock {
            $0.paths = []
            $0.lastPath = nil
            $0.lastMethod = nil
        }
    }

    static func reset() {
        let held = state.withLock { state -> [Held] in
            let held = Array(state.held.values)
            state = State()
            return held
        }
        for request in held { request.loader.cancelHeld() }
    }

    static func holdNext(
        _ path: String,
        response: Response,
        started: XCTestExpectation
    ) -> Release {
        let gate = Gate(id: UUID(), path: path, response: response, started: started)
        state.withLock {
            precondition($0.gate == nil, "Only one unclaimed hold may be installed.")
            $0.gate = gate
        }
        return Release(id: gate.id)
    }

    private static func release(_ id: UUID) {
        let held = state.withLock { $0.held[id] }
        if let held {
            held.loader.deliver(held.response)
        }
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
                    url: url,
                    statusCode: response.status,
                    httpVersion: "HTTP/1.1",
                    headerFields: ["Content-Type": "application/json"]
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

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        serialized {
            guard !stopped, !finished else { return }
            let path = request.url?.path ?? ""
            let (response, gate) = Self.state.withLock { state -> (Response, Gate?) in
                state.paths.append(path)
                state.lastPath = path
                state.lastMethod = request.httpMethod
                let matchingGate = state.gate?.path == path ? state.gate : nil
                if matchingGate != nil { state.gate = nil }
                let response = matchingGate?.response
                    ?? state.responses[path]
                    ?? .failure(status: 500)
                if let matchingGate {
                    heldID = matchingGate.id
                    state.held[matchingGate.id] = Held(loader: self, response: response)
                }
                return (response, matchingGate)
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
