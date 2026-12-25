@testable import fotolokashen
import XCTest

extension APIClientTests {
    func testUnconfirmedMetadataPatchRetainsStagedDeletionsAndRequiresFreshDetail() async throws {
        for failure in ["rejected", "timeout", "malformed success"] {
            URLProtocolStub.reset()
            if failure == "timeout" {
                URLProtocolStub.stubError(URLError(.timedOut))
            } else if failure == "rejected" {
                URLProtocolStub.stub(json: #"{"error":"Invalid request"}"#, statusCode: 400)
            } else {
                URLProtocolStub.stub(json: "{}", statusCode: 200)
            }
            let location = Location(
                id: 101, name: "Original", address: "Street", latitude: 1, longitude: 2,
                type: "OTHER", createdAt: "2026-01-01T00:00:00Z",
                photosCount: nil, thumbnailUrl: nil, userSaveId: 201,
                visibility: .private, visibilityVersion: 7
            )
            let repository = LocationRepository(locationService: LocationService(apiClient: client))
            repository.locations = [location]
            let apiClient = try XCTUnwrap(client)
            let detail = LocationDetailViewModel(
                location: location, mode: .owner, repository: repository,
                saveDetailsLoader: { saveID in try await apiClient.get("/api/locations/\(saveID)") }
            )
            let edit = EditLocationViewModel(location: location, saveOperations: .init(
                policy: { _ in .followers },
                update: { await repository.updateLocation($0, request: $1) },
                deletePhoto: { _, _ in XCTFail("Deletion must not run after an unconfirmed PATCH"); return false },
                refresh: { _ in XCTFail("Photo refresh must not run after an unconfirmed PATCH"); return nil },
                updateError: { repository.errorMessage }
            ))
            edit.locationName = "Changed"
            edit.markPhotoForDeletion(9)
            let prepared = try XCTUnwrap(edit.beginSave(), failure)
            let updated = await edit.saveChanges(prepared)

            XCTAssertNil(updated, failure)
            XCTAssertEqual(edit.partialSaveStatus, .patchUnconfirmed, failure)
            XCTAssertEqual(edit.photosToDelete, [9], failure)
            XCTAssertTrue(edit.errorMessage?.contains("No staged photos were deleted") == true, failure)
            XCTAssertFalse(edit.canEdit, failure)
            XCTAssertFalse(edit.canSave, failure)
            XCTAssertNil(edit.beginSave(), failure)
            let repeated = await edit.saveChanges(prepared)
            XCTAssertNil(repeated, failure)
            XCTAssertEqual(URLProtocolStub.requestCount, 1, failure)

            try await assertUnconfirmedEditRecovery(
                detail: detail, repository: repository, location: location, context: failure
            )
        }
    }

    private func assertUnconfirmedEditRecovery(
        detail: LocationDetailViewModel,
        repository: LocationRepository,
        location: Location,
        context: String
    ) async throws {
        // Mirrors the unconfirmed-save callback when the editor closes.
        detail.recordUnconfirmedEdit()
        XCTAssertNotNil(repository.uncertainEditRevision(for: location), context)
        XCTAssertFalse(detail.hasVerifiedSavedLocationAccess, context)
        URLProtocolStub.stub(json: """
        {"userSave":{"id":201,"userId":301,"locationId":101,"visibility":"private","visibilityVersion":7,
         "location":{"id":101,"name":"Server state","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"}}}
        """, statusCode: 200)
        await detail.loadUserSaveDetails()
        XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "GET", context)
        XCTAssertEqual(URLProtocolStub.requestCount, 2, context)
        XCTAssertTrue(detail.hasVerifiedSavedLocationAccess, context)
        XCTAssertEqual(detail.currentLocation.name, "Server state", context)
        XCTAssertEqual(repository.locations.first?.name, "Server state", context)
    }

    func testVisibilityConflictAndTimeoutLockEditorWithoutRetryOrPhotoDeletion() async throws {
        for failure in ["conflict", "timeout"] {
            URLProtocolStub.reset()
            if failure == "conflict" {
                URLProtocolStub.stub(
                    json: #"{"error":"Visibility changed","code":"VISIBILITY_CONFLICT"}"#,
                    statusCode: 409
                )
            } else {
                URLProtocolStub.stubError(URLError(.timedOut))
            }

            let location = Location(
                id: 101, name: "Spot", address: "Street", latitude: 1, longitude: 2,
                type: "OTHER", createdAt: "2026-01-01T00:00:00Z",
                photosCount: nil, thumbnailUrl: nil, userSaveId: 201,
                visibility: .following, visibilityVersion: 7
            )
            let repository = LocationRepository(locationService: LocationService(apiClient: client))
            repository.locations = [location]
            var deletedPhotos: [Int] = []
            let edit = EditLocationViewModel(location: location, saveOperations: .init(
                policy: { _ in .followers },
                update: { await repository.updateLocation($0, request: $1) },
                deletePhoto: { id, _ in deletedPhotos.append(id); return true },
                refresh: { _ in XCTFail("No refresh should run during the failed save"); return nil },
                updateError: { repository.errorMessage }
            ))
            await edit.loadVisibilityPolicy()
            edit.visibility = .private
            edit.markPhotoForDeletion(9)
            let prepared = try XCTUnwrap(edit.beginSave(), failure)

            let result = await edit.saveChanges(prepared)

            XCTAssertNil(result, failure)
            XCTAssertNotNil(edit.errorMessage, failure)
            XCTAssertTrue(edit.requiresFreshVisibilitySelection, failure)
            XCTAssertFalse(edit.canEdit, failure)
            XCTAssertFalse(edit.canSave, failure)
            XCTAssertTrue(repository.requiresVisibilityConfirmation(for: location), failure)
            XCTAssertNil(repository.effectiveVisibility(for: location), failure)
            XCTAssertEqual(deletedPhotos, [], failure)
            XCTAssertEqual(URLProtocolStub.requestCount, 1, failure)
            XCTAssertEqual(URLProtocolStub.lastRequest?.httpMethod, "PATCH", failure)
            XCTAssertEqual(URLProtocolStub.lastRequest?.url?.path, "/api/locations/101", failure)
            try assertVersionedVisibilityBody(failure)

            let repeated = await edit.saveChanges(prepared)
            XCTAssertNil(repeated, failure)
            XCTAssertNil(edit.beginSave(), failure)
            XCTAssertEqual(URLProtocolStub.requestCount, 1, failure)
        }
    }

    func testVisibilitySuccessConfirmsVersionThroughServiceAndRepository() async throws {
        URLProtocolStub.stub(json: """
        {"location":{"id":101,"name":"Spot","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"},
         "userSave":{"id":201,"userId":301,"locationId":101,"visibility":"private","visibilityVersion":8}}
        """, statusCode: 200)
        let location = Location(
            id: 101, name: "Spot", address: "Street", latitude: 1, longitude: 2,
            type: "OTHER", createdAt: "2026-01-01T00:00:00Z",
            photosCount: nil, thumbnailUrl: nil, userSaveId: 201,
            visibility: .following, visibilityVersion: 7
        )
        let repository = LocationRepository(locationService: LocationService(apiClient: client))
        repository.locations = [location]
        let edit = EditLocationViewModel(location: location, saveOperations: .init(
            policy: { _ in .followers },
            update: { await repository.updateLocation($0, request: $1) },
            deletePhoto: { _, _ in XCTFail("No photo deletion was requested"); return false },
            refresh: { _ in XCTFail("No photo refresh was requested"); return nil },
            updateError: { repository.errorMessage }
        ))
        await edit.loadVisibilityPolicy()
        edit.visibility = .private
        let prepared = try XCTUnwrap(edit.beginSave())

        let result = await edit.saveChanges(prepared)

        XCTAssertEqual(result?.confirmedVisibility, .private)
        XCTAssertEqual(result?.visibilityVersion, 8)
        XCTAssertEqual(repository.locations.first?.confirmedVisibility, .private)
        XCTAssertFalse(repository.requiresVisibilityConfirmation(for: location))
        XCTAssertFalse(edit.visibilityNeedsConfirmation)
        XCTAssertEqual(URLProtocolStub.requestCount, 1)
        try assertVersionedVisibilityBody("success")
    }

    private func assertVersionedVisibilityBody(_ context: String) throws {
        let body = try XCTUnwrap(URLProtocolStub.lastRequestBody, context)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["visibility"] as? String, "private", context)
        XCTAssertEqual(payload["expectedUserSaveId"] as? Int, 201, context)
        XCTAssertEqual(payload["expectedVisibilityVersion"] as? Int, 7, context)
        XCTAssertEqual(payload["expectedVisibilityPolicy"] as? String, "followers", context)
    }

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
