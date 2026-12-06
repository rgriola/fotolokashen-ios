@testable import fotolokashen
import Synchronization
import XCTest

/// Phase 4d — `APIClient` HTTP/decoding/error-mapping coverage via a
/// `URLProtocol` stub injected into a custom-config session.
///
/// The injected token provider keeps authenticated and public requests deterministic.
@MainActor
final class APIClientTests: XCTestCase {

    private var client: APIClient!
    private let baseURL = URL(string: "https://test.fotolokashen.com")!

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
    }

    override func tearDown() async throws {
        URLProtocolStub.reset()
        client = nil
        try await super.tearDown()
    }

    // MARK: - Test Models

    nonisolated private struct Echo: Codable, Equatable {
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

    // MARK: - Location Share API

    func testCreateShareUsesAuthenticatedBodylessPostAndValidatesReturnedURL() async throws {
        URLProtocolStub.stub(
            json: #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/test_token","expiresAt":"2026-12-09T12:00:00.000Z"}"#,
            statusCode: 201
        )

        let created = try await LocationShareService(client: client).create(locationID: 42)

        XCTAssertEqual(created.shareId, 7)
        XCTAssertEqual(created.url.absoluteString, "https://fotolokashen.com/s/test_token")
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "POST")
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.url?.absoluteString,
            "https://test.fotolokashen.com/api/locations/42/share"
        )
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"),
            "Bearer test-access-token"
        )
        XCTAssertNil(URLProtocolStub.lastRequestBody)
    }

    func testShareListIsAuthenticatedAndDoesNotDecodeTokenOrURLFields() async throws {
        URLProtocolStub.stub(
            json: #"{"shares":[{"shareId":8,"createdAt":"2026-12-02T12:00:00Z","expiresAt":"2026-12-09T12:00:00Z","token":"unexpected-fixture-token","shareUrl":"https://fotolokashen.com/s/unexpected-fixture-token"}]}"#,
            statusCode: 200
        )

        let shares = try await LocationShareService(client: client).list(locationID: 42)

        XCTAssertEqual(shares, [
            ManagedLocationShare(
                shareId: 8,
                createdAt: "2026-12-02T12:00:00Z",
                expiresAt: "2026-12-09T12:00:00Z"
            )
        ])
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "GET")
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.url?.absoluteString,
            "https://test.fotolokashen.com/api/locations/42/share"
        )
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"),
            "Bearer test-access-token"
        )
        XCTAssertEqual(
            Set(Mirror(reflecting: try XCTUnwrap(shares.first)).children.compactMap(\.label)),
            Set(["shareId", "createdAt", "expiresAt"])
        )
    }

    func testShareRevokeUsesAuthenticatedDeleteAndChecksSuccessResponse() async throws {
        URLProtocolStub.stub(
            json: #"{"success":true,"revokedAt":"2026-12-02T13:00:00Z"}"#,
            statusCode: 200
        )

        try await LocationShareService(client: client).revoke(locationID: 42, shareID: 8)

        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "DELETE")
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.url?.absoluteString,
            "https://test.fotolokashen.com/api/locations/42/share/8"
        )
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"),
            "Bearer test-access-token"
        )
        XCTAssertNil(URLProtocolStub.lastRequestBody)
    }

    func testOwnerShareOperationsFailLocallyWithoutCredentials() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let unauthenticatedClient = APIClient(
            session: session, baseURL: baseURL, accessTokenProvider: { nil }
        )
        let service = LocationShareService(client: unauthenticatedClient)
        let operations: [() async throws -> Void] = [
            { _ = try await service.create(locationID: 42) },
            { _ = try await service.list(locationID: 42) },
            { try await service.revoke(locationID: 42, shareID: 8) }
        ]
        for operation in operations {
            do {
                try await operation()
                XCTFail("Owner operations require authentication")
            } catch APIError.unauthorized {
                XCTAssertEqual(URLProtocolStub.requestCount, 0)
            } catch {
                XCTFail("Expected local unauthorized error")
            }
        }
    }

    func testCreateRejectsAnUnapprovedShareURLFromTheServer() async {
        URLProtocolStub.stub(
            json: #"{"shareId":7,"shareUrl":"https://attacker.example.test/s/fixture","expiresAt":"2026-12-09T12:00:00Z"}"#,
            statusCode: 201
        )
        do {
            _ = try await LocationShareService(client: client).create(locationID: 42)
            XCTFail("Server share URLs must pass the canonical host allowlist")
        } catch LocationShareServiceError.invalidShareURL {
            XCTAssertEqual(URLProtocolStub.requestCount, 1)
        } catch {
            XCTFail("Expected invalid share URL error")
        }
    }

    func testShareRevokeDoesNotTreatFalseSuccessAsRevoked() async {
        URLProtocolStub.stub(
            json: #"{"success":false,"revokedAt":"2026-12-02T13:00:00Z"}"#, statusCode: 200
        )
        do {
            try await LocationShareService(client: client).revoke(locationID: 42, shareID: 8)
            XCTFail("A false success response is not a successful revocation")
        } catch LocationShareServiceError.revokeFailed {
            XCTAssertEqual(URLProtocolStub.requestCount, 1)
        } catch {
            XCTFail("Expected revoke failure")
        }
    }

    func testPublicShareResolutionUsesExactSafePayloadWithoutAuthentication() async throws {
        URLProtocolStub.stub(
            json: #"{"share":{"name":"Pier","address":"101 Shore Road","lat":40.123,"lng":-73.4,"type":"Beach","expiresAt":"2026-12-09T12:00:00Z","photos":[{"id":7,"url":"https://images.example.test/photo.jpg?exp=1","expiresAt":"2026-12-02T14:00:00Z","isPrimary":true}],"contactInfo":"private fixture","contactPerson":"private fixture","contactPhone":"private fixture","permitInfo":"private fixture","notes":"private fixture","locationId":99,"rating":5,"savedContacts":["private fixture"],"creator":{"name":"private fixture"},"location":{"id":42,"notes":"private fixture","creator":{"name":"private fixture"}},"user":{"name":"private fixture","phone":"private fixture"}}}"#,
            statusCode: 200
        )

        let location = try await LocationShareService(client: client).resolve(token: "abc_token")

        XCTAssertEqual(location.name, "Pier")
        XCTAssertEqual(location.address, "101 Shore Road")
        XCTAssertEqual(location.lat, 40.123)
        XCTAssertEqual(location.lng, -73.4)
        XCTAssertEqual(location.type, "Beach")
        XCTAssertEqual(location.expiresAt, "2026-12-09T12:00:00Z")
        XCTAssertEqual(
            Set(Mirror(reflecting: location).children.compactMap(\.label)),
            Set([
                "name", "address", "lat", "lng", "type", "photos", "expiresAt",
                "details", "caption", "productionNotes", "access", "entryPoint", "parking",
                "bestTimeOfDay", "indoorOutdoor", "operatingHours", "permitRequired", "permitCost",
                "restrictions", "productionDate"
            ])
        )
        XCTAssertNil(location.details)
        XCTAssertNil(location.caption)
        XCTAssertNil(location.productionNotes)
        XCTAssertNil(location.access)
        XCTAssertNil(location.entryPoint)
        XCTAssertNil(location.parking)
        XCTAssertNil(location.bestTimeOfDay)
        XCTAssertNil(location.indoorOutdoor)
        XCTAssertNil(location.operatingHours)
        XCTAssertNil(location.permitRequired)
        XCTAssertNil(location.permitCost)
        XCTAssertNil(location.restrictions)
        XCTAssertNil(location.productionDate)
        XCTAssertEqual(location.photos, [
            PublicSharedPhoto(
                id: 7,
                url: "https://images.example.test/photo.jpg?exp=1",
                expiresAt: "2026-12-02T14:00:00Z",
                isPrimary: true
            )
        ])
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "GET")
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.url?.absoluteString,
            "https://test.fotolokashen.com/api/share/abc_token"
        )
        XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"))
        XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(URLProtocolStub.lastRequest?.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpShouldHandleCookies, false)
        XCTAssertEqual(
            URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Cache-Control"),
            "no-store, no-cache"
        )
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Pragma"), "no-cache")
    }

    func testPublicShareResolutionDecodesApprovedDetailsAndIgnoresUnapprovedFields() async throws {
        URLProtocolStub.stub(
            json: """
            {"share":{
              "name":"Pier","lat":40.123,"lng":-73.4,"photos":[],"expiresAt":"2026-12-09T12:00:00Z",
              "details":"Stone pier","caption":"Sunset spot","productionNotes":"Bring a tripod",
              "access":"Walk-in","entryPoint":"North gate","parking":"Street parking",
              "bestTimeOfDay":"Golden hour","indoorOutdoor":"Outdoor","operatingHours":"Open all day",
              "permitRequired":false,"permitCost":0,"restrictions":"No drones",
              "productionDate":"2026-04-03",
              "contactPerson":"private fixture","contactPhone":"private fixture",
              "locationId":99,"rating":5,"savedContacts":["private fixture"],
              "creator":{"name":"private fixture"},
              "location":{"id":42,"name":"private fixture","rating":5,"creator":{"name":"private fixture"}},
              "user":{"name":"private fixture","phone":"private fixture"}
            }}
            """,
            statusCode: 200
        )

        let location = try await LocationShareService(client: client).resolve(token: "details_fixture")

        XCTAssertEqual(location.details, "Stone pier")
        XCTAssertEqual(location.caption, "Sunset spot")
        XCTAssertEqual(location.productionNotes, "Bring a tripod")
        XCTAssertEqual(location.access, "Walk-in")
        XCTAssertEqual(location.entryPoint, "North gate")
        XCTAssertEqual(location.parking, "Street parking")
        XCTAssertEqual(location.bestTimeOfDay, "Golden hour")
        XCTAssertEqual(location.indoorOutdoor, "Outdoor")
        XCTAssertEqual(location.operatingHours, "Open all day")
        XCTAssertEqual(location.permitRequired, false)
        XCTAssertEqual(location.permitCost, 0)
        XCTAssertEqual(location.restrictions, "No drones")
        XCTAssertEqual(location.productionDate, "2026-04-03")
    }

    func testPublicSharedPhotoStoresOnlyAllowlistedFields() throws {
        let json = #"{"id":7,"url":"https://images.example.test/photo.jpg?exp=1","expiresAt":"2026-12-02T14:00:00Z","isPrimary":true,"ownerId":99,"metadata":{"notes":"private fixture"},"location":{"id":42}}"#

        let photo = try JSONDecoder().decode(PublicSharedPhoto.self, from: Data(json.utf8))

        XCTAssertEqual(
            Set(Mirror(reflecting: photo).children.compactMap(\.label)),
            Set(["id", "url", "expiresAt", "isPrimary"])
        )
        XCTAssertEqual(photo, PublicSharedPhoto(
            id: 7,
            url: "https://images.example.test/photo.jpg?exp=1",
            expiresAt: "2026-12-02T14:00:00Z",
            isPrimary: true
        ))
    }

    func testPublicShareResolutionIgnoresMalformedOptionalPermitCost() async throws {
        URLProtocolStub.stub(
            json: #"{"share":{"name":"Pier","lat":40,"lng":-73,"photos":[],"expiresAt":"expiry","permitCost":"unknown"}}"#,
            statusCode: 200
        )

        let location = try await LocationShareService(client: client).resolve(token: "malformed_cost")

        XCTAssertNil(location.permitCost)
    }

    func testPublicShareExpiryIsRequiredAndMustBeAStringIndependentlyOfPhotoExpiry() async {
        for expiry in ["", #","expiresAt":null"#, #","expiresAt":123"#] {
            URLProtocolStub.stub(
                json: """
                {"share":{"name":"Pier","lat":40,"lng":-73,"photos":[
                {"id":7,"url":"https://images.example.test/photo.jpg","expiresAt":"photo-expiry","isPrimary":true}
                ]\(expiry)}}
                """,
                statusCode: 200
            )
            do {
                let _ = try await LocationShareService(client: client).resolve(token: "expiry_fixture")
                XCTFail("Missing, null or non-string share expiry must fail decoding")
            } catch APIError.decodingFailed {
                // A photo expiry is not a substitute for the required share.expiresAt.
            } catch {
                XCTFail("Expected decoding failure")
            }
        }
    }

    func testPublicShareAllowsAbsentOptionalFieldsWithRequiredStringExpiry() async throws {
        URLProtocolStub.stub(
            json: #"{"share":{"name":"Pier","lat":40,"lng":-73,"photos":[],"expiresAt":"2026-12-09T12:00:00Z"}}"#,
            statusCode: 200
        )
        let location = try await LocationShareService(client: client).resolve(token: "expiry_fixture")
        XCTAssertNil(location.address)
        XCTAssertNil(location.type)
        XCTAssertEqual(location.expiresAt, "2026-12-09T12:00:00Z")
    }

    func testTransientRequestsIgnoreOwnerSessionCookiesHeadersCredentialsAndCache() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolStub.self]
        config.httpAdditionalHeaders = [
            "Authorization": "Bearer owner-session-fixture",
            "Cookie": "owner_session=fixture"
        ]
        let cookies = try XCTUnwrap(config.httpCookieStorage)
        cookies.setCookie(try XCTUnwrap(HTTPCookie(properties: [
            .domain: "test.fotolokashen.com", .path: "/", .name: "owner_cookie", .value: "fixture"
        ])))
        let cache = URLCache(memoryCapacity: 1_048_576, diskCapacity: 0, diskPath: nil)
        config.urlCache = cache
        config.requestCachePolicy = .returnCacheDataElseLoad
        let url = baseURL.appendingPathComponent("api/share/cache_fixture")
        let cachedResponse = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: nil,
            headerFields: ["Cache-Control": "public, max-age=3600"]
        )!
        cache.storeCachedResponse(
            CachedURLResponse(
                response: cachedResponse,
                data: Data(#"{"id":0,"name":"stale cached result"}"#.utf8)
            ),
            for: URLRequest(url: url)
        )
        let ownerSession = URLSession(configuration: config)
        defer { ownerSession.invalidateAndCancel() }
        let isolatedClient = APIClient(
            session: ownerSession, baseURL: baseURL,
            accessTokenProvider: { throw APIError.unauthorized }
        )

        for id in [1, 2] {
            URLProtocolStub.stub(
                json: #"{"id":\#(id),"name":"fresh"}"#, statusCode: 200,
                headers: [
                    "Cache-Control": "public, max-age=3600",
                    "Set-Cookie": "public_share_cookie=fixture; Path=/; Secure"
                ],
                cacheStoragePolicy: .allowedInMemoryOnly
            )
            let result: Echo = try await isolatedClient.getTransient("/api/share/cache_fixture")
            XCTAssertEqual(result.id, id)
            XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"))
            XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Cookie"))
            XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Proxy-Authorization"))
            XCTAssertEqual(URLProtocolStub.lastRequest?.httpShouldHandleCookies, false)
            XCTAssertEqual(URLProtocolStub.lastRequest?.cachePolicy, .reloadIgnoringLocalCacheData)
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 2, "Both resolutions must reach the protocol, not a cache")
        XCTAssertFalse(cookies.cookies?.contains(where: { $0.name == "public_share_cookie" }) ?? false)
    }

    func testPublicShare401DoesNotConsultOwnerCredentialsOrInvalidateSession() async {
        URLProtocolStub.stub(json: #"{"error":"unavailable"}"#, statusCode: 401)
        let notPosted = XCTNSNotificationExpectation(name: .authSessionInvalidated)
        notPosted.isInverted = true
        do {
            let _ = try await LocationShareService(client: client).resolve(token: "unauthorized_fixture")
            XCTFail("Expected unauthorized response")
        } catch APIError.unauthorized {
            // Anonymous failures must never trigger owner-session refresh/invalidation.
        } catch {
            XCTFail("Expected unauthorized error")
        }
        await fulfillment(of: [notPosted], timeout: 0.1)
        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"))
    }

    func testTransientErrorsDoNotExposeBearerURLsOrServerEchoes() async {
        let token = "redaction_fixture"
        URLProtocolStub.stubError(URLError(.timedOut, userInfo: [
            NSURLErrorFailingURLErrorKey: baseURL.appendingPathComponent("api/share/\(token)"),
            NSURLErrorFailingURLStringErrorKey: baseURL.absoluteString + "/api/share/\(token)"
        ]))
        do {
            let _: Echo = try await client.getTransient("/api/share/\(token)")
            XCTFail("Expected transport failure")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
            XCTAssertNil(error.userInfo[NSURLErrorFailingURLErrorKey])
            XCTAssertNil(error.userInfo[NSURLErrorFailingURLStringErrorKey])
            XCTAssertFalse(String(describing: error).contains(token))
        } catch {
            XCTFail("Expected sanitized transport error")
        }

        URLProtocolStub.stub(json: #"{"error":"redaction_fixture","code":"redaction_fixture"}"#, statusCode: 410)
        do {
            let _: Echo = try await client.getTransient("/api/share/\(token)")
            XCTFail("Expected unavailable response")
        } catch APIError.unknownError(let status) {
            XCTAssertEqual(status, 410)
        } catch {
            XCTFail("Server-provided bearer echo must not escape")
        }

        URLProtocolStub.stub(json: #"{"id":"redaction_fixture","name":"fixture"}"#, statusCode: 200)
        do {
            let _: Echo = try await client.getTransient("/api/share/\(token)")
            XCTFail("Expected decoding failure")
        } catch APIError.decodingFailed(let underlying) {
            XCTAssertFalse(String(describing: underlying).contains(token))
        } catch {
            XCTFail("Expected sanitized decoding failure")
        }
    }

    func testTransientBearerRequestsRejectInsecureTransportLocally() async {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let insecureClient = APIClient(session: session, baseURL: URL(string: "http://localhost:8080")!)
        do {
            let _: Echo = try await insecureClient.getTransient("/api/share/fixture")
            XCTFail("Bearer URLs require HTTPS even for a debug backend")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .badURL)
        } catch {
            XCTFail("Expected local bad URL error")
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
    }

    func testPublicShareNotFoundIsAnUnavailableResolution() async {
        URLProtocolStub.stub(json: #"{"error":"unavailable"}"#, statusCode: 404)

        do {
            let _: PublicSharedLocation = try await LocationShareService(client: client).resolve(token: "abc_token")
            XCTFail("Expected an unavailable response")
        } catch APIError.notFound {
            XCTAssertFalse(APIError.notFound.localizedDescription.contains("abc_token"))
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testMalformedShareTokenIsRejectedWithoutSendingItToTheAPI() async {
        for token in ["", "bad/token", "a%2Fb", "%41", "a?b", "a#b", "..", "é", String(repeating: "a", count: 257)] {
            do {
                let _ = try await LocationShareService(client: client).resolve(token: token)
                XCTFail("Expected malformed token rejection")
            } catch LocationShareServiceError.invalidToken {
                XCTAssertNil(URLProtocolStub.lastRequest)
                XCTAssertEqual(URLProtocolStub.requestCount, 0)
            } catch {
                XCTFail("Unexpected error type")
            }
        }
    }

    func testServerShareURLValidatorAcceptsOnlyCanonicalHTTPSShareLinks() throws {
        XCTAssertEqual(
            try ShareLinkURLValidator.validate("https://fotolokashen.com/s/abc_123").absoluteString,
            "https://fotolokashen.com/s/abc_123"
        )

        let invalid = [
            "http://fotolokashen.com/s/token",
            "https://fotolokashen.com.evil.test/s/token",
            "https://fotolokashen.com/username/locations/12",
            "https://fotolokashen.com/shared/12",
            "fotolokashen://share/token",
            "https://fotolokashen.com/s/",
            "https://fotolokashen.com/s/a/b",
            "https://fotolokashen.com/s/a%2Fb",
            "https://fotolokashen.com/s/token?query=1",
            "https://fotolokashen.com/s/token#fragment",
            "https://user@fotolokashen.com/s/token",
            "https://fotolokashen.com:444/s/token"
        ]
        for value in invalid {
            XCTAssertThrowsError(try ShareLinkURLValidator.validate(value))
        }
    }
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
        client?.urlProtocol(
            self,
            didLoad: Data(#"{"share":{"name":"Pier","lat":1,"lng":2,"photos":[],"expiresAt":"later"}}"#.utf8)
        )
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
