@testable import fotolokashen
import Synchronization
import XCTest

private final class PendingShareProtocol: URLProtocol {
    private struct State {
        var started: XCTestExpectation?
        var count = 0
    }
    private static let state = Mutex(State())
    private static let gate = DispatchSemaphore(value: 0)
    static var count: Int { state.withLock { $0.count } }
    static func prepare(_ expectation: XCTestExpectation) { state.withLock { $0.started = expectation } }
    static func release() { gate.signal() }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let started = Self.state.withLock {
            $0.count += 1
            let started = $0.started
            $0.started = nil
            return started
        }
        started?.fulfill()
        Self.gate.wait()
        guard let url = request.url else { return }
        let status = url.lastPathComponent == "error_404" ? 404 : (url.lastPathComponent == "error_503" ? 503 : 200)
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        let body = #"{"share":{"view":"full","name":"Pier","lat":1,"lng":2,"photos":[],"expiresAt":"2099-01-01T00:00:00Z","permitRequired":false,"permitCost":null,"contactPerson":null,"contactPhone":null,"contacts":[]}}"#
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class ShareMapFlowTests: XCTestCase {
    private var client: APIClient!
    private let baseURL = URL(string: "https://test.fotolokashen.com")!
    private let tokenRefresher = TestTokenRefresher()

    override func setUp() async throws {
        try await super.setUp()
        URLProtocolStub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        client = APIClient(
            session: URLSession(configuration: configuration),
            baseURL: baseURL,
            accessTokenProvider: { "test-access-token" }
        )
        APIClient.setTokenRefresher(tokenRefresher)
    }

    override func tearDown() async throws {
        URLProtocolStub.reset()
        APIClient.setTokenRefresher(nil)
        client = nil
        try await super.tearDown()
    }

    func testSharedMapRevalidatesWithCurrentAccountAfterDismissalAndSignIn() async throws {
        URLProtocolStub.stub(
            json: #"{"share":{"view":"preview","name":"Pier","photos":[],"expiresAt":"2099-12-09T12:00:00Z"}}"#,
            statusCode: 200
        )
        let service = LocationShareService(client: client)
        // Initial share presentation and map navigation are separate resolutions.
        _ = try await service.resolve(token: "abc_token")
        XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"))
        URLProtocolStub.stub(
            json: #"{"share":{"view":"full","name":"Pier","lat":40.123,"lng":-73.4,"photos":[],"expiresAt":"2099-12-09T12:00:00Z","permitRequired":false,"permitCost":null,"contactPerson":null,"contactPhone":null,"contacts":[]}}"#,
            statusCode: 200
        )
        let flow = ShareMapFlow()
        flow.begin(token: "abc_token")
        let id = try XCTUnwrap(flow.intent?.id)
        await flow.resolve(id: id, service: service, sessionIsCurrent: { true })
        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        flow.sheetDidDismiss()
        await flow.resolve(id: id, service: service, sessionIsCurrent: { false })
        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        await flow.resolve(id: id, service: service, sessionIsCurrent: { true })
        XCTAssertEqual(URLProtocolStub.requestCount, 2)
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
        XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(URLProtocolStub.lastRequest?.url?.path, "/api/share/abc_token")
        XCTAssertEqual(flow.pin?.latitude, 40.123)
        XCTAssertEqual(flow.pin?.longitude, -73.4)
        XCTAssertEqual(flow.pin?.name, "Pier")
        XCTAssertNotNil(flow.pin?.expiresAt)
        XCTAssertNil(flow.intent)
        flow.removePin()
        XCTAssertNil(flow.pin)
    }

    func testSharedMapRejectsRevokedAndInvalidCoordinates() async throws {
        let flow = ShareMapFlow()
        let service = LocationShareService(client: client)
        URLProtocolStub.stub(json: "{}", statusCode: 410)
        flow.begin(token: "revoked")
        flow.sheetDidDismiss()
        await flow.resolve(id: try XCTUnwrap(flow.intent?.id), service: service, sessionIsCurrent: { true })
        XCTAssertNil(flow.pin)
        XCTAssertEqual(flow.failure, .unavailable)
        XCTAssertNil(flow.intent)

        URLProtocolStub.stub(
            json: #"{"share":{"view":"full","name":"Invalid","lat":91,"lng":0,"photos":[],"expiresAt":"2099-12-09T12:00:00Z","permitRequired":false,"permitCost":null,"contactPerson":null,"contactPhone":null,"contacts":[]}}"#,
            statusCode: 200
        )
        flow.begin(token: "invalid")
        flow.sheetDidDismiss()
        await flow.resolve(id: try XCTUnwrap(flow.intent?.id), service: service, sessionIsCurrent: { true })
        XCTAssertNil(flow.pin)
        XCTAssertEqual(flow.failure, .unavailable)
        XCTAssertNil(flow.intent)
    }

    func testSharedMapRejectsInvalidAndExpiredServerExpiry() async throws {
        let flow = ShareMapFlow()
        let service = LocationShareService(client: client)
        for expiry in ["later", "2000-01-01T00:00:00Z"] {
            URLProtocolStub.stub(
                json: #"{"share":{"view":"full","name":"Pier","lat":40,"lng":-73,"photos":[],"expiresAt":"\#(expiry)","permitRequired":false,"permitCost":null,"contactPerson":null,"contactPhone":null,"contacts":[]}}"#,
                statusCode: 200
            )
            flow.begin(token: "expiry")
            flow.sheetDidDismiss()
            await flow.resolve(id: try XCTUnwrap(flow.intent?.id), service: service, sessionIsCurrent: { true })
            XCTAssertNil(flow.pin)
            XCTAssertEqual(flow.failure, .unavailable)
            XCTAssertNil(flow.intent)
        }

    }

    func testSharedMapIntentReplacementAndCancellation() async throws {
        let flow = ShareMapFlow()
        let service = LocationShareService(client: client)
        flow.begin(token: "first")
        flow.sheetDidDismiss()
        let oldID = try XCTUnwrap(flow.intent?.id)
        flow.begin(token: "second")
        await flow.resolve(id: oldID, service: service, sessionIsCurrent: { true })
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
        XCTAssertEqual(flow.intent?.token, "second")
        let newID = try XCTUnwrap(flow.intent?.id)
        flow.sheetDidDismiss()
        flow.cancel()
        await flow.resolve(id: newID, service: service, sessionIsCurrent: { true })
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
        XCTAssertNil(flow.pin)
        XCTAssertNil(flow.intent)
    }

    func testSharedMapCoordinateValidation() {
        XCTAssertTrue(ShareMapFlow.validCoordinate(latitude: 90, longitude: -180))
        XCTAssertTrue(ShareMapFlow.validCoordinate(latitude: -90, longitude: 180))
        XCTAssertFalse(ShareMapFlow.validCoordinate(latitude: 90.01, longitude: 0))
        XCTAssertFalse(ShareMapFlow.validCoordinate(latitude: 0, longitude: -180.01))
        XCTAssertFalse(ShareMapFlow.validCoordinate(latitude: .nan, longitude: 0))
        XCTAssertFalse(ShareMapFlow.validCoordinate(latitude: 0, longitude: .infinity))
    }

    func testSharedMapDiscardsInFlightResponsesAfterReplacementOrSessionChange() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PendingShareProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let service = LocationShareService(client: APIClient(
            session: session, baseURL: baseURL, accessTokenProvider: { "test-access-token" }
        ))

        for scenario in 0..<3 {
            let flow = ShareMapFlow()
            flow.begin(token: "first")
            flow.sheetDidDismiss()
            let id = try XCTUnwrap(flow.intent?.id)
            let initialCount = PendingShareProtocol.count
            var sessionCurrent = true
            let started = expectation(description: "share request started")
            PendingShareProtocol.prepare(started)
            let task = Task { @MainActor in
                await flow.resolve(id: id, service: service, sessionIsCurrent: { sessionCurrent })
            }
            await fulfillment(of: [started], timeout: 2)
            guard PendingShareProtocol.count > initialCount else {
                PendingShareProtocol.release()
                task.cancel()
                XCTFail("Resolution did not start")
                return
            }
            if scenario == 0 {
                flow.begin(token: "second")
            } else if scenario == 1 {
                sessionCurrent = false
            } else {
                task.cancel()
            }
            PendingShareProtocol.release()
            await task.value
            XCTAssertNil(flow.pin)
            XCTAssertNil(flow.failure)
            XCTAssertEqual(flow.intent?.token, scenario == 0 ? "second" : "first")
            flow.cancel()
        }
    }

    func testSharedMapUnavailableErrorsAndFixedAlert() async throws {
        let flow = ShareMapFlow()
        let service = LocationShareService(client: client)
        let token = "secret_fixture"

        flow.begin(token: "bad/token")
        flow.sheetDidDismiss()
        await flow.resolve(id: try XCTUnwrap(flow.intent?.id), service: service, sessionIsCurrent: { true })
        XCTAssertEqual(flow.failure, .unavailable)
        XCTAssertNil(flow.pin)
        XCTAssertNil(flow.intent)
        XCTAssertEqual(URLProtocolStub.requestCount, 0)

        for status in [404, 410] {
            URLProtocolStub.stub(json: #"{"error":"secret_fixture"}"#, statusCode: status)
            flow.begin(token: token)
            flow.sheetDidDismiss()
            let count = URLProtocolStub.requestCount
            await flow.resolve(id: try XCTUnwrap(flow.intent?.id), service: service, sessionIsCurrent: { true })
            XCTAssertEqual(URLProtocolStub.requestCount, count + 1)
            XCTAssertEqual(flow.failure, .unavailable)
            XCTAssertNil(flow.pin)
            XCTAssertNil(flow.intent)
        }
        let failure = try XCTUnwrap(flow.failure)
        XCTAssertEqual(failure.title, "Shared Location Unavailable")
        XCTAssertEqual(failure.message, "This share is invalid, expired, revoked, or has invalid location details.")
        XCTAssertFalse(failure.title.contains(token))
        XCTAssertFalse(failure.message.contains(token))
        flow.cancel()
        XCTAssertNil(flow.failure)
    }

    func testSharedMapConnectionServerAndBadResponseErrorsUseFixedAlert() async throws {
        let flow = ShareMapFlow()
        let service = LocationShareService(client: client)
        let token = "secret_fixture"

        for status in [400, 401, 403, 429, 500, 503, 200] {
            // A 200 with this body is a decoding failure; error bodies may echo the token.
            URLProtocolStub.stub(json: #"{"error":"secret_fixture"}"#, statusCode: status)
            flow.begin(token: token)
            flow.sheetDidDismiss()
            let count = URLProtocolStub.requestCount
            await flow.resolve(id: try XCTUnwrap(flow.intent?.id), service: service, sessionIsCurrent: { true })
            XCTAssertEqual(URLProtocolStub.requestCount, count + (status == 401 ? 2 : 1))
            XCTAssertEqual(flow.failure, .connectionOrServer)
            XCTAssertNil(flow.pin)
            XCTAssertNil(flow.intent)
        }

        for code in [URLError.Code.notConnectedToInternet, .timedOut] {
            URLProtocolStub.stubError(URLError(code, userInfo: [
                NSURLErrorFailingURLStringErrorKey: baseURL.absoluteString + "/api/share/\(token)"
            ]))
            flow.begin(token: token)
            flow.sheetDidDismiss()
            let count = URLProtocolStub.requestCount
            await flow.resolve(id: try XCTUnwrap(flow.intent?.id), service: service, sessionIsCurrent: { true })
            XCTAssertEqual(URLProtocolStub.requestCount, count + 1)
            XCTAssertEqual(flow.failure, .connectionOrServer)
            XCTAssertNil(flow.pin)
            XCTAssertNil(flow.intent)
        }
        let failure = try XCTUnwrap(flow.failure)
        XCTAssertEqual(failure.title, "Couldn't Load Shared Location")
        XCTAssertEqual(
            failure.message,
            "There was a connection or server problem. Check your connection and try the share link again."
        )
        XCTAssertFalse(failure.title.contains(token))
        XCTAssertFalse(failure.message.contains(token))
        XCTAssertEqual(ShareMapFlow.failure(for: APIError.invalidResponse), .connectionOrServer)
        XCTAssertEqual(ShareMapFlow.failure(for: APIError.apiError(token, token)), .connectionOrServer)
    }

    func testSharedMapCancellationErrorsAreSilent() async throws {
        XCTAssertNil(ShareMapFlow.failure(for: CancellationError()))
        XCTAssertNil(ShareMapFlow.failure(for: URLError(.cancelled)))

        URLProtocolStub.stubError(URLError(.cancelled))
        let flow = ShareMapFlow()
        flow.begin(token: "cancelled_fixture")
        flow.sheetDidDismiss()
        let id = try XCTUnwrap(flow.intent?.id)
        await flow.resolve(
            id: id,
            service: LocationShareService(client: client),
            sessionIsCurrent: { true }
        )
        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        XCTAssertFalse(Task.isCancelled)
        XCTAssertNil(flow.failure)
        XCTAssertNil(flow.pin)
        XCTAssertNil(flow.intent)
    }

    func testSharedMapDiscardsInFlightErrorsAfterReplacementOrSessionChange() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [PendingShareProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let service = LocationShareService(client: APIClient(
            session: session, baseURL: baseURL, accessTokenProvider: { "test-access-token" }
        ))

        for (token, replaceIntent) in [("error_404", true), ("error_503", false)] {
            let flow = ShareMapFlow()
            flow.begin(token: token)
            flow.sheetDidDismiss()
            let id = try XCTUnwrap(flow.intent?.id)
            let initialCount = PendingShareProtocol.count
            var sessionCurrent = true
            let started = expectation(description: "share request started")
            PendingShareProtocol.prepare(started)
            let task = Task { @MainActor in
                await flow.resolve(id: id, service: service, sessionIsCurrent: { sessionCurrent })
            }
            await fulfillment(of: [started], timeout: 2)
            guard PendingShareProtocol.count > initialCount else {
                PendingShareProtocol.release()
                task.cancel()
                XCTFail("Resolution did not start")
                return
            }
            if replaceIntent {
                flow.begin(token: "replacement")
            } else {
                sessionCurrent = false
            }
            PendingShareProtocol.release()
            await task.value
            XCTAssertEqual(PendingShareProtocol.count, initialCount + 1)
            XCTAssertNil(flow.failure)
            XCTAssertNil(flow.pin)
            XCTAssertEqual(flow.intent?.token, replaceIntent ? "replacement" : token)
            flow.cancel()
        }
    }
}

extension ShareMapFlowTests {
    func testAuthenticatedPreviewDoesNotCreateMapPinEvenWithExtraCoordinates() async throws {
        URLProtocolStub.stub(
            json: #"{"share":{"view":"preview","name":"Pier","lat":40,"lng":-73,"photos":[],"expiresAt":"2099-12-09T12:00:00Z"}}"#,
            statusCode: 200
        )
        let flow = ShareMapFlow()
        flow.begin(token: "preview")
        flow.sheetDidDismiss()

        await flow.resolve(
            id: try XCTUnwrap(flow.intent?.id),
            service: LocationShareService(client: client),
            sessionIsCurrent: { true }
        )

        XCTAssertNil(flow.pin)
        XCTAssertNil(flow.intent)
        XCTAssertEqual(flow.failure, .restricted)
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
    }

    func testMapResolutionDoesNotRequestWhenConsentIsUnavailable() async throws {
        tokenRefresher.consentDenied = true
        defer { tokenRefresher.consentDenied = false }
        let flow = ShareMapFlow()
        flow.begin(token: "consent")
        flow.sheetDidDismiss()

        await flow.resolve(
            id: try XCTUnwrap(flow.intent?.id),
            service: LocationShareService(client: client),
            sessionIsCurrent: { true }
        )

        XCTAssertNil(flow.pin)
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
    }
}
