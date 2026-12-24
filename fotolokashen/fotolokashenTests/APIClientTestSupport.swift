@testable import fotolokashen
import Synchronization
import XCTest

@MainActor
final class TestTokenRefresher: TokenRefreshing {
    private let context = AuthRequestContext(session: UUID(), consentRevision: UUID())
    var consentDenied = false

    func refreshAccessTokenForRetry(staleAccessToken: String?) async throws {}

    func requestContext() -> AuthRequestContext { context }

    func isCurrentSession(_ context: AuthRequestContext) -> Bool {
        context.session == self.context.session
    }

    func requireLegalConsent(for context: AuthRequestContext) {}

    func isProtectedWorkAllowed(_ context: AuthRequestContext) -> Bool {
        !consentDenied && context.session == self.context.session
            && context.consentRevision == self.context.consentRevision
    }

    func handleRejectedRefresh(_ error: Error, context: AuthRequestContext, staleAccessToken: String?) {}
}

/// Holds a real URLSession response until the test changes the intent/session.
final class DelayedShareProtocol: URLProtocol {
    private static let requests = Mutex(0)
    private static let gate = DispatchSemaphore(value: 0)
    static var count: Int { requests.withLock { $0 } }
    static func release() { gate.signal() }

    override static func canInit(with request: URLRequest) -> Bool { true }
    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.withLock { $0 += 1 }
        Self.gate.wait()
        guard let url = request.url else { return }
        let status: Int
        switch url.lastPathComponent {
        case "error_404": status = 404
        case "error_503": status = 503
        default: status = 200
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let body = url.lastPathComponent == "assessment-access"
            ? #"{"siteAssessment":null}"#
            : #"{"share":{"view":"full","name":"Pier","lat":1,"lng":2,"photos":[],"expiresAt":"later"}}"#
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

// MARK: - URLProtocolStub

/// In-memory URLProtocol that returns a canned response for every request.
/// Records the most recent request + body for assertions.
final class URLProtocolStub: URLProtocol {

    private struct Response {
        let data: Data
        let statusCode: Int
        let headers: [String: String]
        let cacheStoragePolicy: URLCache.StoragePolicy
        let error: URLError?
    }

    private struct State {
        var queued: Response?
        var lastRequest: URLRequest?
        var lastBody: Data?
        var requestCount = 0
    }

    private static let state = Mutex(State())

    static func stub(
        json: String,
        statusCode: Int,
        headers: [String: String] = [:],
        cacheStoragePolicy: URLCache.StoragePolicy = .notAllowed
    ) {
        state.withLock {
            $0.queued = Response(
                data: Data(json.utf8), statusCode: statusCode, headers: headers,
                cacheStoragePolicy: cacheStoragePolicy, error: nil
            )
        }
    }

    static func stubError(_ error: URLError) {
        state.withLock {
            $0.queued = Response(
                data: Data(), statusCode: 0, headers: [:],
                cacheStoragePolicy: .notAllowed, error: error
            )
        }
    }

    static func reset() {
        state.withLock { $0 = State() }
    }

    static var lastRequest: URLRequest? {
        state.withLock { $0.lastRequest }
    }

    static var lastRequestBody: Data? {
        state.withLock { $0.lastBody }
    }

    static var requestCount: Int {
        state.withLock { $0.requestCount }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        // URLProtocol clones the request body into a stream when using
        // URLSessionConfiguration; capture either the body or stream contents.
        let bodyData: Data? = {
            if let data = request.httpBody { return data }
            if let stream = request.httpBodyStream {
                stream.open()
                defer { stream.close() }
                var buffer = [UInt8](repeating: 0, count: 4096)
                var collected = Data()
                while stream.hasBytesAvailable {
                    let read = stream.read(&buffer, maxLength: buffer.count)
                    if read <= 0 { break }
                    collected.append(buffer, count: read)
                }
                return collected.isEmpty ? nil : collected
            }
            return nil
        }()

        let queued = Self.state.withLock {
            $0.lastRequest = request
            $0.lastBody = bodyData
            $0.requestCount += 1
            return $0.queued
        }

        guard let response = queued, let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.unknown))
            return
        }
        if let error = response.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }

        let httpResponse = HTTPURLResponse(
            url: url,
            statusCode: response.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: response.headers.merging(["Content-Type": "application/json"]) { first, _ in first }
        )!

        client?.urlProtocol(self, didReceive: httpResponse, cacheStoragePolicy: response.cacheStoragePolicy)
        client?.urlProtocol(self, didLoad: response.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
