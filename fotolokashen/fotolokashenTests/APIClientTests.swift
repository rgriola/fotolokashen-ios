@testable import fotolokashen
import XCTest

/// Phase 4d — `APIClient` HTTP/decoding/error-mapping coverage via a
/// `URLProtocol` stub injected into a custom-config session.
///
/// The injected token provider keeps authenticated and public requests deterministic.
@MainActor
final class APIClientTests: XCTestCase {

    var client: APIClient!
    private let tokenRefresher = TestTokenRefresher()
    let baseURL = URL(string: "https://test.fotolokashen.com")!

    override func setUp() async throws {
        try await super.setUp()
        URLProtocolStub.reset()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: config)
        client = APIClient(
            session: session,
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

    // MARK: - Test Models

    nonisolated struct Echo: Codable, Equatable {
        let id: Int
        let name: String
    }

    private struct EmptyBody: Encodable {}

    // MARK: - Happy Path

    func testGetDecodesResponseBody() async throws {
        URLProtocolStub.stub(
            json: #"{"id":42,"name":"hello"}"#,
            statusCode: 200
        )
        let result: Echo = try await client.get("/api/test", authenticated: false)
        XCTAssertEqual(result, Echo(id: 42, name: "hello"))
    }

    func testGetBuildsCorrectURL() async throws {
        URLProtocolStub.stub(json: #"{"id":1,"name":"x"}"#, statusCode: 200)
        let _: Echo = try await client.get("/api/locations", authenticated: false)

        let request = URLProtocolStub.lastRequest
        XCTAssertEqual(request?.url?.absoluteString, "https://test.fotolokashen.com/api/locations")
        XCTAssertEqual(request?.httpMethod, "GET")
    }

    func testPostSendsJSONBody() async throws {
        URLProtocolStub.stub(json: #"{"id":7,"name":"posted"}"#, statusCode: 201)
        let body = Echo(id: 0, name: "input")
        let result: Echo = try await client.post("/api/items", body: body, authenticated: false)

        XCTAssertEqual(result.name, "posted")
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Content-Type"), "application/json")

        let bodyData = URLProtocolStub.lastRequestBody
        XCTAssertNotNil(bodyData)
        let decoded = try JSONDecoder().decode(Echo.self, from: bodyData!)
        XCTAssertEqual(decoded, body)
    }

    func testFollowDeclaresPendingSupportAndDecodesPendingResponse() async throws {
        URLProtocolStub.stub(json: #"{"success":true,"status":"pending"}"#, statusCode: 201)
        let response = try await FollowService(apiClient: client).follow(username: "creator")
        XCTAssertTrue(response.success)
        XCTAssertEqual(response.status, "pending")
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "X-Follow-Approval"), "pending-v1")
    }

    func testFollowStatusDecodesLegacyAndPendingResponses() throws {
        let decoder = JSONDecoder()
        let legacy = try decoder.decode(FollowStatus.self, from: Data(#"{"isFollowing":true,"isFollowedBy":false,"followedAt":null}"#.utf8))
        let pending = try decoder.decode(FollowStatus.self, from: Data(#"{"isFollowing":false,"isFollowedBy":false,"followedAt":null,"requestPending":true,"approvalRequired":true}"#.utf8))
        XCTAssertTrue(legacy.isFollowing)
        XCTAssertNil(legacy.requestPending)
        XCTAssertFalse(pending.isFollowing)
        XCTAssertEqual(pending.requestPending, true)
        XCTAssertEqual(pending.approvalRequired, true)
    }

    func testProfileLocationsUseAuthenticatedRequest() async throws {
        URLProtocolStub.stub(json: #"{"locations":[],"pagination":null}"#, statusCode: 200)
        _ = try await FollowService(apiClient: client).getUserLocations(username: "creator")
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
    }

    func testFollowRequestManagementUsesAuthenticatedEndpoints() async throws {
        let service = FollowService(apiClient: client)
        URLProtocolStub.stub(json: #"{"requests":[{"id":7,"createdAt":"2026-01-01","requester":{"username":"viewer","firstName":null,"lastName":null,"avatar":null}}],"nextCursor":5}"#, statusCode: 200)
        let page = try await service.getFollowRequests(cursor: 10)
        XCTAssertEqual(page.requests.first?.requester.username, "viewer")
        XCTAssertEqual(page.nextCursor, 5)
        XCTAssertEqual(URLProtocolStub.lastRequest?.url?.query, "cursor=10")
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")

        URLProtocolStub.stub(json: #"{"success":true,"action":"approve"}"#, statusCode: 200)
        try await service.resolveFollowRequest(id: 7, approve: true)
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "PATCH")
        XCTAssertEqual(URLProtocolStub.lastRequest?.url?.path, "/api/v1/users/me/follow-requests/7")
        let body = try XCTUnwrap(URLProtocolStub.lastRequestBody)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: String])
        XCTAssertEqual(object["action"], "approve")

        URLProtocolStub.stub(json: #"{"success":true}"#, statusCode: 200)
        try await service.removeFollower(username: "viewer")
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(URLProtocolStub.lastRequest?.url?.path, "/api/v1/users/me/followers/viewer")
    }

    func testPathWithoutLeadingSlashStillWorks() async throws {
        URLProtocolStub.stub(json: #"{"id":1,"name":"x"}"#, statusCode: 200)
        let _: Echo = try await client.get("api/test", authenticated: false)
        XCTAssertEqual(URLProtocolStub.lastRequest?.url?.absoluteString,
                       "https://test.fotolokashen.com/api/test")
    }

    // MARK: - Backend URL Security

    nonisolated func testBackendURLValidatorAcceptsHTTPS() throws {
        let url = URL(string: "https://api.example.test")!
        XCTAssertEqual(try BackendURLValidator.validate(url, allowsInsecureHTTP: false), url)
    }

    nonisolated func testBackendURLValidatorRejectsHTTPWhenInsecureTransportIsDisabled() {
        let url = URL(string: "http://api.example.test")!
        XCTAssertThrowsError(try BackendURLValidator.validate(url, allowsInsecureHTTP: false))
    }

    nonisolated func testBackendURLValidatorAllowsHTTPWhenExplicitlyEnabledForDebug() throws {
        let url = URL(string: "http://localhost:8080")!
        XCTAssertEqual(try BackendURLValidator.validate(url, allowsInsecureHTTP: true), url)
    }

    nonisolated func testBackendURLValidatorRejectsUnsupportedSchemesAndMalformedHosts() {
        XCTAssertThrowsError(
            try BackendURLValidator.validate(URL(string: "ftp://api.example.test")!, allowsInsecureHTTP: true)
        )
        XCTAssertThrowsError(
            try BackendURLValidator.validate(URL(string: "https:///path")!, allowsInsecureHTTP: false)
        )
    }

    func testBuiltAppInfoPlistUsesConfigurationSpecificLocalNetworkingValue() {
        let appInfo = Bundle(for: ConfigLoader.self).infoDictionary
        let transportSecurity = appInfo?["NSAppTransportSecurity"] as? [String: Any]

        #if DEBUG
        XCTAssertEqual(transportSecurity?["NSAllowsLocalNetworking"] as? Bool, true)
        #else
        XCTAssertEqual(transportSecurity?["NSAllowsLocalNetworking"] as? Bool, false)
        #endif
    }

    func testBuiltAppBackendURLUsesHTTPSOutsideDebug() {
        let appInfo = Bundle(for: ConfigLoader.self).infoDictionary
        guard let backendURL = appInfo?["BackendBaseURL"] as? String,
              let scheme = URLComponents(string: backendURL)?.scheme?.lowercased() else {
            XCTFail("Built app must contain a valid BackendBaseURL")
            return
        }

        #if DEBUG
        XCTAssertTrue(scheme == "https" || scheme == "http")
        #else
        XCTAssertEqual(scheme, "https")
        #endif
    }

    #if !DEBUG
    func testReleaseMapsKeyMatchesBundledConfiguration() {
        let bundle = Bundle(for: ConfigLoader.self)
        guard bundle.url(forResource: "Config", withExtension: "plist") != nil else {
            XCTFail("Release app must contain Config.plist")
            return
        }
        guard let infoKey = bundle.infoDictionary?["GMSApiKey"] as? String, !infoKey.isEmpty else {
            XCTFail("Release app must contain a configured Maps key")
            return
        }
        let trimmedKey = infoKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedKey == infoKey, !trimmedKey.isEmpty,
              trimmedKey != "YOUR_GOOGLE_MAPS_API_KEY_HERE",
              trimmedKey != "YOUR_RESTRICTED_IOS_MAPS_KEY" else {
            XCTFail("Release Maps key must be configured without whitespace or example placeholders")
            return
        }
        let configuredKey = ConfigLoader.shared.googleMapsAPIKey
        XCTAssertFalse(configuredKey.isEmpty, "Bundled Maps key must not be empty")
        XCTAssertTrue(infoKey == configuredKey, "Release Maps key configuration must be consistent")
    }
    #endif

    // MARK: - Error Mapping

    func testDecodeFailureMapsToDecodingFailed() async {
        URLProtocolStub.stub(json: #"{"unexpected":true}"#, statusCode: 200)
        do {
            let _: Echo = try await client.get("/api/test", authenticated: false)
            XCTFail("Expected decoding failure")
        } catch let error as APIError {
            guard case .decodingFailed = error else {
                XCTFail("Expected .decodingFailed, got \(error)")
                return
            }
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }

    func test403MapsToForbidden() async {
        URLProtocolStub.stub(json: "{}", statusCode: 403)
        await assertThrows(APIError.forbidden) {
            let _: Echo = try await self.client.get("/api/test", authenticated: false)
        }
    }

    func test404MapsToNotFound() async {
        URLProtocolStub.stub(json: "{}", statusCode: 404)
        await assertThrows(APIError.notFound) {
            let _: Echo = try await self.client.get("/api/test", authenticated: false)
        }
    }

    func test429MapsRetryAfterSecondsToRateLimitedError() async {
        URLProtocolStub.stub(
            json: #"{"error":"Too many requests","code":"RATE_LIMITED"}"#,
            statusCode: 429,
            headers: ["Retry-After": "120"]
        )

        do {
            let _: Echo = try await client.get("/api/test", authenticated: false)
            XCTFail("Expected rate-limit error")
        } catch APIError.rateLimited(let retryNotBefore) {
            XCTAssertEqual(retryNotBefore.timeIntervalSinceNow, 120, accuracy: 2)
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }

    func testRetryAfterParserAcceptsHTTPDateAndUsesFallbackForInvalidHeader() {
        let now = Date(timeIntervalSince1970: 0)
        let httpDate = APIError.retryNotBefore(
            from: "Thu, 01 Jan 1970 00:01:00 GMT",
            now: now
        )
        let fallback = APIError.retryNotBefore(from: "invalid", now: now)
        let cappedDate = APIError.retryNotBefore(
            from: "Tue, 01 Jan 2030 00:00:00 GMT",
            now: now
        )

        XCTAssertEqual(httpDate, Date(timeIntervalSince1970: 60))
        XCTAssertEqual(fallback, Date(timeIntervalSince1970: 60))
        XCTAssertEqual(cappedDate, Date(timeIntervalSince1970: 7 * 24 * 60 * 60))
    }

    func test400WithErrorBodyMapsToAPIError() async {
        URLProtocolStub.stub(
            json: #"{"error":"invalid input","code":"VALIDATION_FAILED"}"#,
            statusCode: 400
        )
        do {
            let _: Echo = try await client.get("/api/test", authenticated: false)
            XCTFail("Expected APIError")
        } catch APIError.apiError(let message, let code) {
            XCTAssertEqual(message, "invalid input")
            XCTAssertEqual(code, "VALIDATION_FAILED")
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }

    func test500WithUnparseableBodyMapsToUnknownError() async {
        URLProtocolStub.stub(json: "<html>oops</html>", statusCode: 500)
        do {
            let _: Echo = try await client.get("/api/test", authenticated: false)
            XCTFail("Expected unknownError")
        } catch APIError.unknownError(let code) {
            XCTAssertEqual(code, 500)
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }

    // MARK: - 401 Handling

    /// A 401 on an *unauthenticated* request (e.g. a failed login) must not tear down an
    /// existing session. Only an authenticated request that still 401s after a token
    /// refresh-and-retry posts `.authSessionInvalidated`.
    func test401OnUnauthenticatedRequestDoesNotInvalidateSession() async {
        URLProtocolStub.stub(json: #"{"error":"unauth"}"#, statusCode: 401)

        let notPosted = XCTNSNotificationExpectation(name: .authSessionInvalidated)
        notPosted.isInverted = true

        await assertThrows(APIError.unauthorized) {
            let _: Echo = try await self.client.get("/api/test", authenticated: false)
        }

        await fulfillment(of: [notPosted], timeout: 0.5)
    }

    // MARK: - Helpers

    private func assertThrows(_ expected: APIError, _ block: () async throws -> Void) async {
        do {
            try await block()
            XCTFail("Expected \(expected) to be thrown")
        } catch let error as APIError {
            // APIError is not Equatable — compare by case.
            XCTAssertEqual(String(describing: error).split(separator: "(").first,
                           String(describing: expected).split(separator: "(").first,
                           "Expected case \(expected), got \(error)")
        } catch {
            XCTFail("Wrong error type: \(error)")
        }
    }
}

extension APIClientTests {
    func testSavedAssessmentAccessUsesRequiredFreshProjection() async throws {
        URLProtocolStub.stub(json: """
        {"siteAssessment":{"lighting":"Morning","power":null,"facilities":null,"camera":null,
         "parking":null,"lodging":null,"access":null,"entryPoint":null,"operatingHours":null},
         "contactPerson":"Manager","contactPhone":null,"entryPoint":"North gate","parking":null,
         "access":"Walk-in","operatingHours":null}
        """, statusCode: 200)

        let result = try await LocationService(apiClient: client).fetchSiteAssessmentAccess(
            locationID: 42, source: .saved
        )
        guard case .saved(let snapshot) = result else { return XCTFail("Expected saved projection") }
        XCTAssertEqual(snapshot.siteAssessment?.lighting, "Morning")
        XCTAssertNil(snapshot.siteAssessment?.power)
        XCTAssertEqual(snapshot.contactPerson, "Manager")
        XCTAssertNil(snapshot.contactPhone)
        XCTAssertEqual(snapshot.entryPoint, "North gate")
        XCTAssertEqual(snapshot.access, "Walk-in")
        let request = try XCTUnwrap(URLProtocolStub.lastRequest)
        XCTAssertEqual(request.url?.absoluteString,
                       "https://test.fotolokashen.com/api/locations/42/assessment-access?source=user")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache, no-store")
    }

    func testSocialAssessmentAccessKeepsNullUnconfirmedAndIgnoresContactFields() async throws {
        let service = LocationService(apiClient: client)
        let cases: [(SiteAssessmentSource, String)] = [
            (.publicLocation(saverID: 17), "public"),
            (.friend(saverID: 23), "friend")
        ]
        for (source, sourceName) in cases {
            URLProtocolStub.stub(json: #"{"siteAssessment":null,"contactPerson":"not social data"}"#, statusCode: 200)
            let result = try await service.fetchSiteAssessmentAccess(locationID: 42, source: source)
            guard case .social(let snapshot) = result else { return XCTFail("Expected social projection") }
            XCTAssertNil(snapshot.siteAssessment)
            XCTAssertEqual(Mirror(reflecting: snapshot).children.compactMap(\.label), ["siteAssessment"])
            let query = try XCTUnwrap(URLProtocolStub.lastRequest?.url?.query)
            XCTAssertEqual(query, "source=\(sourceName)&saver=\(sourceName == "public" ? 17 : 23)")
        }
    }

    func testAssessmentAccessRejectsInvalidResponsesAndDeniedRequests() async {
        let service = LocationService(apiClient: client)
        for json in [#"{}"#, #"{"siteAssessment":{}}"#, #"{"siteAssessment":false}"#] {
            URLProtocolStub.stub(json: json, statusCode: 200)
            do {
                _ = try await service.fetchSiteAssessmentAccess(locationID: 42, source: .friend(saverID: 23))
                XCTFail("Expected invalid assessment response to fail: \(json)")
            } catch APIError.decodingFailed {
                continue
            } catch {
                XCTFail("Expected decoding failure, got \(error)")
            }
        }
        URLProtocolStub.stub(json: #"{"siteAssessment":null}"#, statusCode: 200)
        do {
            _ = try await service.fetchSiteAssessmentAccess(locationID: 42, source: .saved)
            XCTFail("Expected missing saved fields to fail")
        } catch APIError.decodingFailed {
        } catch {
            XCTFail("Expected decoding failure, got \(error)")
        }
        URLProtocolStub.stub(json: "{}", statusCode: 404)
        do {
            _ = try await service.fetchSiteAssessmentAccess(locationID: 42, source: .saved)
            XCTFail("Expected access check failure")
        } catch APIError.notFound {
        } catch {
            XCTFail("Expected not-found error, got \(error)")
        }
    }

    func testAssessmentAccessRejectsInvalidIdentifiersWithoutRequesting() async {
        let service = LocationService(apiClient: client)
        for id in [0, -1, Int(Int32.max) + 1] {
            do {
                _ = try await service.fetchSiteAssessmentAccess(locationID: id, source: .saved)
                XCTFail("Expected invalid location identifier")
            } catch SiteAssessmentAccessError.invalidLocationID {
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
            do {
                _ = try await service.fetchSiteAssessmentAccess(locationID: 42, source: .publicLocation(saverID: id))
                XCTFail("Expected invalid saver identifier")
            } catch SiteAssessmentAccessError.invalidSaverID {
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
    }

    func testAssessmentAccessDiscardsResponseWhenConsentChangesInFlight() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [DelayedShareProtocol.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let service = LocationService(apiClient: APIClient(
            session: session, baseURL: baseURL, accessTokenProvider: { "test-access-token" }
        ))
        let initialCount = DelayedShareProtocol.count
        let task = Task {
            try await service.fetchSiteAssessmentAccess(locationID: 42, source: .friend(saverID: 23))
        }
        for _ in 0..<200 where DelayedShareProtocol.count == initialCount {
            try await Task.sleep(for: .milliseconds(10))
        }
        guard DelayedShareProtocol.count > initialCount else {
            DelayedShareProtocol.release()
            task.cancel()
            return XCTFail("Assessment request did not start")
        }
        tokenRefresher.consentDenied = true
        defer { tokenRefresher.consentDenied = false }
        DelayedShareProtocol.release()
        do {
            _ = try await task.value
            XCTFail("Expected stale response to be discarded")
        } catch is CancellationError {
        } catch LegalConsentError.unavailable {
        } catch {
            XCTFail("Expected consent or cancellation error, got \(error)")
        }
    }

    func testAssessmentAvailabilityUsesFreshAuthenticatedFeatureGate() async throws {
        let service = LocationService(apiClient: client)
        URLProtocolStub.stub(json: #"{"siteAssessmentEnabled":false,"locations":[]}"#, statusCode: 200)
        let disabled = try await service.fetchSiteAssessmentAvailability()
        XCTAssertFalse(disabled)

        URLProtocolStub.stub(json: #"{"siteAssessmentEnabled":true,"locations":[]}"#, statusCode: 200)
        let enabled = try await service.fetchSiteAssessmentAvailability()
        XCTAssertTrue(enabled)
        XCTAssertEqual(URLProtocolStub.requestCount, 2)
        let request = try XCTUnwrap(URLProtocolStub.lastRequest)
        XCTAssertEqual(request.url?.absoluteString, "https://test.fotolokashen.com/api/locations?limit=1")
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Cache-Control"), "no-cache, no-store")
    }

    func testAssessmentAvailabilityDoesNotTreatInvalidOrFailedResponsesAsDisabled() async {
        let service = LocationService(apiClient: client)
        for json in [#"{}"#, #"{"siteAssessmentEnabled":null}"#, #"{"siteAssessmentEnabled":"true"}"#] {
            URLProtocolStub.stub(json: json, statusCode: 200)
            do {
                _ = try await service.fetchSiteAssessmentAvailability()
                XCTFail("Expected invalid availability response to fail: \(json)")
            } catch APIError.decodingFailed {
                continue
            } catch {
                XCTFail("Expected decoding failure, got \(error)")
            }
        }
        URLProtocolStub.stub(json: "{}", statusCode: 403)
        do {
            _ = try await service.fetchSiteAssessmentAvailability()
            XCTFail("Expected authorization failure")
        } catch APIError.forbidden {
            // A denied request is not a disabled feature.
        } catch {
            XCTFail("Expected forbidden error, got \(error)")
        }
    }

    func testSecurePhotoUploadMaps429RetryAfterHeader() async {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        URLProtocolStub.stub(
            json: #"{"error":"Too many requests","code":"RATE_LIMITED"}"#,
            statusCode: 429,
            headers: ["Retry-After": "90"]
        )
        let service = PhotoUploadService(
            uploadSession: session,
            accessTokenProvider: { "test-access-token" }
        )

        do {
            _ = try await service.uploadCompressedPhoto(
                data: Data([1, 2, 3]),
                locationId: 7,
                location: nil,
                caption: nil,
                exifMetadata: nil
            )
            XCTFail("Expected rate-limit error")
        } catch APIError.rateLimited(let retryNotBefore) {
            XCTAssertEqual(retryNotBefore.timeIntervalSinceNow, 90, accuracy: 2)
        } catch {
            XCTFail("Wrong error: \(error)")
        }
    }
}
