@testable import fotolokashen
import XCTest

extension APIClientTests {
    func testVisibilityConflictIsReturnedWithoutAutomaticPatchRetry() async throws {
        URLProtocolStub.stub(
            json: #"{"error":"Visibility policy changed","code":"VISIBILITY_POLICY_CHANGED"}"#,
            statusCode: 409
        )
        var request = UpdateLocationRequest()
        request.visibility = .following
        request.expectedVisibilityVersion = 7
        request.expectedUserSaveId = 201
        request.expectedVisibilityPolicy = .followers

        do {
            let _: UpdateLocationResponse = try await client.patch("/api/locations/101", body: request)
            XCTFail("Expected conflict")
        } catch APIError.apiError(let message, let code) {
            XCTAssertEqual(message, "Visibility policy changed")
            XCTAssertEqual(code, "VISIBILITY_POLICY_CHANGED")
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "PATCH")
        let body = try XCTUnwrap(URLProtocolStub.lastRequestBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["expectedVisibilityPolicy"] as? String, "followers")
        XCTAssertEqual(payload["expectedVisibilityVersion"] as? Int, 7)
        XCTAssertEqual(payload["expectedUserSaveId"] as? Int, 201)
    }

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
}
