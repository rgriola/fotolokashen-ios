@testable import fotolokashen
import XCTest

extension APIClientTests {
    #if DEBUG && PHASE5_ISOLATED_TESTS
    func testIsolatedSessionsBlockUnstubbedRequests() async {
        let session = URLSession(configuration: .ephemeral)
        defer { session.invalidateAndCancel() }
        let isolatedClient = APIClient(session: session, baseURL: URL(string: "https://isolation.invalid")!)
        for transient in [false, true] {
            do {
                let _: Echo = try await transient
                    ? isolatedClient.getTransient("/api/share/fixture")
                    : isolatedClient.get("/api/share/fixture", authenticated: false)
                XCTFail("Unstubbed requests must not reach the network")
            } catch let error as URLError {
                XCTAssertEqual(error.code, .notConnectedToInternet)
            } catch {
                XCTFail("Expected an isolated network error")
            }
        }
    }
    #endif

    func testPublicShareResolutionUsesExactSafePayloadWithoutAuthentication() async throws {
        URLProtocolStub.stub(
            json: #"{"share":{"view":"preview","name":"Pier","address":"101 Shore Road","productionNotes":"Bring a tripod","lat":40.123,"lng":-73.4,"type":"Beach","details":"private fixture","expiresAt":"2026-12-09T12:00:00Z","photos":[{"id":7,"url":"https://images.example.test/photo.jpg?exp=1","expiresAt":"2026-12-02T14:00:00Z","isPrimary":true}],"contactInfo":"private fixture","contactPerson":"private fixture","contactPhone":"private fixture","contacts":[{"name":"private fixture"}],"siteAssessment":{"lighting":"private fixture"},"permitInfo":"private fixture","notes":"private fixture","locationId":99,"rating":5,"savedContacts":["private fixture"],"creator":{"name":"private fixture"},"location":{"id":42,"notes":"private fixture","creator":{"name":"private fixture"}},"user":{"name":"private fixture","phone":"private fixture"}}}"#,
            statusCode: 200
        )

        let location = try await LocationShareService(client: client).resolve(token: "abc_token")

        XCTAssertEqual(location.name, "Pier")
        XCTAssertEqual(location.address, "101 Shore Road")
        XCTAssertEqual(location.view, .preview)
        XCTAssertNil(location.lat)
        XCTAssertNil(location.lng)
        XCTAssertNil(location.type)
        XCTAssertEqual(location.expiresAt, "2026-12-09T12:00:00Z")
        XCTAssertEqual(
            Set(Mirror(reflecting: location).children.compactMap(\.label)),
            Set([
                "view", "name", "address", "lat", "lng", "type", "photos", "expiresAt",
                "details", "caption", "productionNotes", "access", "entryPoint", "parking",
                "bestTimeOfDay", "indoorOutdoor", "operatingHours", "permitRequired", "permitCost",
                "restrictions", "productionDate", "contactPerson", "contactPhone", "contacts", "siteAssessment"
            ])
        )
        for value in [location.details, location.caption, location.access, location.entryPoint,
                      location.parking, location.bestTimeOfDay, location.indoorOutdoor, location.operatingHours] {
            XCTAssertNil(value)
        }
        XCTAssertEqual(location.productionNotes, "Bring a tripod")
        XCTAssertNil(location.permitRequired)
        XCTAssertNil(location.permitCost)
        XCTAssertNil(location.restrictions)
        XCTAssertNil(location.productionDate)
        XCTAssertNil(location.contactPerson)
        XCTAssertNil(location.contactPhone)
        XCTAssertTrue(location.contacts.isEmpty)
        XCTAssertNil(location.siteAssessment)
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
              "view":"full","name":"Pier","lat":40.123,"lng":-73.4,"photos":[],"expiresAt":"2026-12-09T12:00:00Z",
              "details":"Stone pier","caption":"Sunset spot","productionNotes":"Bring a tripod",
              "access":"Walk-in","entryPoint":"North gate","parking":"Street parking",
              "bestTimeOfDay":"Golden hour","indoorOutdoor":"Outdoor","operatingHours":"Open all day",
              "permitRequired":false,"permitCost":0,"restrictions":"No drones",
              "productionDate":"2026-04-03",
              "contactPerson":"Alex","contactPhone":"555-0100",
              "contacts":[{"name":"Sam","role":"Manager","email":"sam@example.test","phone":"555-0101","notes":"Call first"}],
              "siteAssessment":{"lighting":"Bright","power":null,"facilities":null,"camera":null,
                "parking":null,"lodging":null,"access":null,"entryPoint":null,"operatingHours":null},
              "locationId":99,"rating":5,"savedContacts":["private fixture"],
              "creator":{"name":"private fixture"},
              "location":{"id":42,"name":"private fixture","rating":5,"creator":{"name":"private fixture"}},
              "user":{"name":"private fixture","phone":"private fixture"}
            }}
            """,
            statusCode: 200
        )

        let location = try await LocationShareService(client: client).resolveForAuthenticatedViewer(token: "details_fixture")

        XCTAssertEqual(location.view, .full)
        XCTAssertEqual(location.lat, 40.123)
        XCTAssertEqual(location.lng, -73.4)
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
        XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(URLProtocolStub.lastRequest?.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpShouldHandleCookies, false)
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Cache-Control"), "no-cache, no-store")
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
        XCTAssertEqual(location.contactPerson, "Alex")
        XCTAssertEqual(location.contactPhone, "555-0100")
        XCTAssertEqual(location.contacts.first?.name, "Sam")
        XCTAssertEqual(location.contacts.first?.email, "sam@example.test")
        XCTAssertEqual(location.siteAssessment?.lighting, "Bright")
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

    func testPublicShareResolutionRejectsMalformedPermitCost() async {
        URLProtocolStub.stub(
            json: #"{"share":{"view":"full","name":"Pier","lat":40,"lng":-73,"photos":[],"expiresAt":"expiry","permitRequired":false,"permitCost":"unknown","contactPerson":null,"contactPhone":null,"contacts":[]}}"#,
            statusCode: 200
        )
        do {
            _ = try await LocationShareService(client: client).resolveForAuthenticatedViewer(token: "malformed_cost")
            XCTFail("Malformed full projection must fail closed")
        } catch APIError.decodingFailed {
        } catch {
            XCTFail("Expected decoding failure")
        }
    }

    func testPublicShareExpiryIsRequiredAndMustBeAStringIndependentlyOfPhotoExpiry() async {
        for expiry in ["", #","expiresAt":null"#, #","expiresAt":123"#] {
            URLProtocolStub.stub(
                json: """
                {"share":{"view":"preview","name":"Pier","photos":[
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
            json: #"{"share":{"view":"preview","name":"Pier","photos":[],"expiresAt":"2026-12-09T12:00:00Z"}}"#,
            statusCode: 200
        )
        let location = try await LocationShareService(client: client).resolve(token: "expiry_fixture")
        XCTAssertNil(location.address)
        XCTAssertNil(location.type)
        XCTAssertEqual(location.expiresAt, "2026-12-09T12:00:00Z")
    }

    func testShareRejectsMissingUnknownScopeAndFullWithoutCoordinates() async {
        let fields = [
            "",
            #""view":"future","#,
            #""view":"full","lat":40,"#
        ]
        for field in fields {
            URLProtocolStub.stub(
                json: #"{"share":{\#(field)"name":"Pier","photos":[],"expiresAt":"expiry"}}"#,
                statusCode: 200
            )
            do {
                _ = try await LocationShareService(client: client)
                    .resolveForAuthenticatedViewer(token: "scope_fixture")
                XCTFail("Invalid share scope or incomplete full coordinates must fail")
            } catch APIError.decodingFailed {
                continue
            } catch {
                XCTFail("Expected a decoding failure")
            }
        }
    }

    func testAnonymousResolutionRejectsUnexpectedFullResponse() async {
        URLProtocolStub.stub(
            json: #"{"share":{"view":"full","name":"Pier","lat":40,"lng":-73,"photos":[],"expiresAt":"expiry","permitRequired":false,"permitCost":null,"contactPerson":null,"contactPhone":null,"contacts":[]}}"#,
            statusCode: 200
        )
        do {
            _ = try await LocationShareService(client: client).resolve(token: "unexpected_full")
            XCTFail("An anonymous response must not be used as full access")
        } catch LocationShareServiceError.invalidShareResponse {
            XCTAssertNil(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"))
        } catch {
            XCTFail("Expected an invalid share response")
        }
    }

    func testViewerAccessIsDeterminedByEachFreshServerProjection() async throws {
        let service = LocationShareService(client: client)
        let full = #"{"share":{"view":"full","name":"Pier","lat":40,"lng":-73,"photos":[],"expiresAt":"2099-01-01T00:00:00Z","permitRequired":false,"permitCost":null,"contactPerson":"Alex","contactPhone":null,"contacts":[]}}"#
        let preview = #"{"share":{"view":"preview","name":"Pier","lat":40,"lng":-73,"contactPerson":"Alex","contacts":[{"name":"Sam"}],"photos":[],"expiresAt":"2099-01-01T00:00:00Z"}}"#
        URLProtocolStub.stub(json: full, statusCode: 200)
        let authorized = try await service.resolveForAuthenticatedViewer(token: "access_change")
        XCTAssertEqual(authorized.contactPerson, "Alex")
        XCTAssertEqual(authorized.lat, 40)

        URLProtocolStub.stub(json: preview, statusCode: 200)
        let restricted = try await service.resolveForAuthenticatedViewer(token: "access_change")
        XCTAssertEqual(restricted.view, .preview)
        XCTAssertNil(restricted.lat)
        XCTAssertNil(restricted.lng)
        XCTAssertNil(restricted.contactPerson)
        XCTAssertTrue(restricted.contacts.isEmpty)
        XCTAssertEqual(URLProtocolStub.requestCount, 2)
        XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
    }

    func testPreviewRejectsExtraOrNonPrimaryPhotos() async {
        let photo = #"{"id":7,"url":"https://images.example.test/photo.jpg","expiresAt":"expiry","isPrimary":true}"#
        let nonPrimary = #"{"id":8,"url":"https://images.example.test/photo.jpg","expiresAt":"expiry","isPrimary":false}"#
        for photos in [nonPrimary, "\(photo),\(photo)"] {
            URLProtocolStub.stub(
                json: #"{"share":{"view":"preview","name":"Pier","photos":[\#(photos)],"expiresAt":"expiry"}}"#,
                statusCode: 200
            )
            do {
                _ = try await LocationShareService(client: client).resolve(token: "preview_fixture")
                XCTFail("A preview can contain only one primary photo")
            } catch APIError.decodingFailed {
                continue
            } catch {
                XCTFail("Expected a decoding failure")
            }
        }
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

    #if DEBUG
    func testLocalShareURLUsesConfiguredDebugBackend() throws {
        let backend = try XCTUnwrap(URL(string: "http://scouting-mac.local:3000"))
        XCTAssertEqual(
            try ShareLinkURLValidator.validate(
                "http://localhost:3000/s/abc_123", localBackendURL: backend
            ).absoluteString,
            "http://scouting-mac.local:3000/s/abc_123"
        )
        XCTAssertEqual(
            try ShareLinkURLValidator.validate(
                "http://scouting-mac.local:3000/s/abc_123", localBackendURL: backend
            ).absoluteString,
            "http://scouting-mac.local:3000/s/abc_123"
        )

        for value in [
            "http://attacker.local:3000/s/abc_123",
            "http://localhost:3001/s/abc_123",
            "http://localhost:3000/s/abc_123?query=1",
            "https://fotolokashen.com/s/abc_123"
        ] {
            XCTAssertThrowsError(try ShareLinkURLValidator.validate(value, localBackendURL: backend))
        }
        XCTAssertThrowsError(
            try ShareLinkURLValidator.validate(
                "http://localhost:3000/s/abc_123",
                localBackendURL: URL(string: "http://attacker.example:3000")
            )
        )
        XCTAssertThrowsError(try ShareLinkURLValidator.validate("http://localhost:3000/s/abc_123"))
    }
    #endif
}
