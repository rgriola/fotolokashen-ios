import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class EditLocationSaveTests: XCTestCase {
    @MainActor
    func testUnchangedPhotoMetadataIsOmittedFromPreparedPatch() throws {
        let fixture = try PhotoSaveFixture()
        let edit = fixture.makeEditor()
        edit.photos = try JSONDecoder().decode([DetailPhoto].self, from: Data("""
        [{"id":9,"imagekitFilePath":"a","caption":"Existing","isPrimary":true},
         {"id":10,"imagekitFilePath":"b","caption":null,"isPrimary":false}]
        """.utf8))
        edit.isLoadingPhotos = false
        edit.locationName = "Changed"
        edit.markPhotoForDeletion(9)
        let prepared = try XCTUnwrap(edit.beginSave())
        XCTAssertEqual(prepared.photoIDs, [9])
        XCTAssertNil(prepared.request.photos)
        let data = try JSONEncoder().encode(prepared.request)
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(body["name"] as? String, "Changed")
        XCTAssertNil(body["photos"])
    }

    @MainActor
    func testVisibilitySaveWithoutPolicyFailsAndCannotReuseSnapshot() async throws {
        let response = try JSONDecoder().decode(UserSaveDetailResponse.self, from: versionedSaveResponse())
        let edit = EditLocationViewModel(location: response.userSave.unwrappedLocation)
        edit.visibility = .private
        edit.markPhotoForDeletion(9)
        let prepared = try XCTUnwrap(edit.beginSave())
        XCTAssertNil(prepared.request.expectedVisibilityPolicy)

        let result = await edit.saveChanges(prepared)
        XCTAssertNil(result)
        XCTAssertTrue(edit.errorMessage?.contains("policy could not be confirmed") == true)
        XCTAssertEqual(edit.photosToDelete, [9])
        XCTAssertFalse(edit.isSaving)
        XCTAssertTrue(edit.requiresFreshVisibilitySelection)
        XCTAssertFalse(edit.canEdit)
        XCTAssertFalse(edit.canSave)
        // A newly prepared snapshot must not retry the stale audience either.
        edit.visibility = .following
        XCTAssertEqual(edit.visibility, .private)
        XCTAssertNil(edit.beginSave())
        // The same prepared snapshot cannot initiate a second save.
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
    }

    @MainActor
    func testVisibilityAndPhotoSaveReturnsFreshPostDeletionLocation() async throws {
        let fixture = try PhotoSaveFixture()
        let edit = fixture.makeEditor()
        await edit.loadVisibilityPolicy()
        edit.visibility = .private
        edit.locationName = "Changed"
        edit.markPhotoForDeletion(9)
        edit.markPhotoForDeletion(10)
        let prepared = try XCTUnwrap(edit.beginSave())

        let result = await edit.saveChanges(prepared)

        XCTAssertEqual(result?.photos?.map(\.id), [11])
        XCTAssertEqual(result?.visibilityVersion, 8)
        XCTAssertEqual(fixture.calls, ["policy", "policy", "patch", "delete:9", "delete:10", "refresh"])
        XCTAssertEqual(fixture.request?.expectedUserSaveId, 201)
        XCTAssertEqual(fixture.request?.expectedVisibilityVersion, 7)
        XCTAssertEqual(fixture.request?.expectedVisibilityPolicy, .followers)
        XCTAssertEqual(fixture.request?.name, "Changed")
        XCTAssertFalse(edit.savePartiallyCompleted)
        XCTAssertNil(edit.pendingConfirmedPartialLocation)
        XCTAssertFalse(edit.visibilityNeedsConfirmation)
        XCTAssertFalse(edit.canSave)
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
        XCTAssertNil(edit.beginSave())
        XCTAssertEqual(fixture.calls.filter { $0 == "patch" }.count, 1)
    }

    @MainActor
    func testVisibilitySaveCannotBeExecutedTwiceWhilePatchIsInFlight() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.pausePatch = true
        let edit = fixture.makeEditor()
        await edit.loadVisibilityPolicy()
        edit.visibility = .private
        edit.markPhotoForDeletion(9)
        let prepared = try XCTUnwrap(edit.beginSave())
        var first: Task<Void, Never>?
        var firstResult: Location?
        await withCheckedContinuation { (started: CheckedContinuation<Void, Never>) in
            fixture.onPatchStarted = { started.resume() }
            first = Task { firstResult = await edit.saveChanges(prepared) }
        }

        XCTAssertTrue(edit.isSaving)
        XCTAssertNil(edit.beginSave())
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
        XCTAssertEqual(fixture.calls.filter { $0 == "patch" }.count, 1)
        fixture.patchGate?.resume()
        await first?.value
        XCTAssertNotNil(firstResult)
        XCTAssertEqual(fixture.calls.filter { $0 == "patch" }.count, 1)
    }

    @MainActor
    func testVisibilityPhotoDeleteFailureStopsAndReportsPartialEvenWhenRefreshSucceeds() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.failedPhoto = 9
        fixture.patchResult.caption = "Confirmed PATCH metadata"
        fixture.refreshResult?.caption = "Different GET metadata"
        let edit = fixture.makeEditor()
        await edit.loadVisibilityPolicy()
        edit.visibility = .private
        edit.markPhotoForDeletion(9)
        edit.markPhotoForDeletion(10)
        let prepared = try XCTUnwrap(edit.beginSave())

        let result = await edit.saveChanges(prepared)

        XCTAssertEqual(result?.photos?.map(\.id), [11])
        XCTAssertEqual(fixture.calls, ["policy", "policy", "patch", "delete:9", "refresh"])
        XCTAssertTrue(edit.savePartiallyCompleted)
        XCTAssertEqual(edit.partialSaveStatus, .patchConfirmed)
        XCTAssertEqual(edit.pendingConfirmedPartialLocation?.caption, "Confirmed PATCH metadata")
        XCTAssertNil(edit.pendingConfirmedPartialLocation?.photos)
        XCTAssertFalse(edit.visibilityNeedsConfirmation)
        XCTAssertFalse(edit.canEdit)
        XCTAssertNil(edit.beginSave())
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
        XCTAssertEqual(fixture.calls.filter { $0 == "patch" }.count, 1)
    }

    @MainActor
    func testVisibilityPhotoRefreshFailureIsPartialAndCannotRetryPatch() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.refreshResult = nil
        fixture.patchResult.caption = "Confirmed caption"
        let edit = fixture.makeEditor()
        await edit.loadVisibilityPolicy()
        edit.visibility = .private
        edit.markPhotoForDeletion(9)
        let prepared = try XCTUnwrap(edit.beginSave())

        let result = await edit.saveChanges(prepared)

        XCTAssertNil(result)
        XCTAssertTrue(edit.savePartiallyCompleted)
        XCTAssertEqual(edit.partialSaveStatus, .patchConfirmed)
        let pending = try XCTUnwrap(edit.pendingConfirmedPartialLocation)
        XCTAssertEqual(pending.id, fixture.patchResult.id)
        XCTAssertEqual(pending.userSaveId, fixture.patchResult.userSaveId)
        XCTAssertEqual(pending.caption, "Confirmed caption")
        XCTAssertEqual(pending.confirmedVisibility, .private)
        XCTAssertEqual(pending.visibilityVersion, 8)
        XCTAssertNil(pending.photos)
        // Sanitizing the callback must not mutate the actual PATCH response.
        XCTAssertEqual(fixture.patchResult.photos?.map(\.id), [9, 10, 11])
        XCTAssertFalse(edit.visibilityNeedsConfirmation)
        XCTAssertEqual(fixture.calls, ["policy", "policy", "patch", "delete:9", "refresh"])
        XCTAssertFalse(edit.canEdit)
        XCTAssertNil(edit.beginSave())
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
        XCTAssertEqual(fixture.calls.filter { $0 == "patch" }.count, 1)
    }

    @MainActor
    func testVisibilityPhotoRefreshRejectsDifferentSaveAndOldVersion() async throws {
        for mismatch in ["identity", "missing save", "version", "missing version", "missing visibility", "different visibility"] {
            let fixture = try PhotoSaveFixture()
            var stale = try XCTUnwrap(fixture.refreshResult)
            switch mismatch {
            case "identity": stale.userSaveId = 999
            case "missing save": stale.userSaveId = nil
            case "version": stale.visibilityVersion = 7
            case "missing version": stale.visibilityVersion = nil
            case "missing visibility": stale.visibility = nil
            default: stale.visibility = .following
            }
            fixture.refreshResult = stale
            let edit = fixture.makeEditor()
            await edit.loadVisibilityPolicy()
            edit.visibility = .private
            edit.markPhotoForDeletion(9)
            let prepared = try XCTUnwrap(edit.beginSave())

            let result = await edit.saveChanges(prepared)

            XCTAssertNil(result, mismatch)
            XCTAssertTrue(edit.savePartiallyCompleted, mismatch)
            XCTAssertEqual(edit.partialSaveStatus, .patchConfirmed, mismatch)
            XCTAssertEqual(edit.pendingConfirmedPartialLocation?.confirmedVisibility, .private, mismatch)
            XCTAssertEqual(edit.pendingConfirmedPartialLocation?.visibilityVersion, 8, mismatch)
            XCTAssertNil(edit.pendingConfirmedPartialLocation?.photos, mismatch)
            XCTAssertFalse(edit.visibilityNeedsConfirmation, mismatch)
            XCTAssertNil(edit.beginSave(), mismatch)
        }
    }

    @MainActor
    func testPhotoStillPresentAfterSuccessfulDeleteIsPartial() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.refreshResult = fixture.patchResult
        let edit = fixture.makeEditor()
        await edit.loadVisibilityPolicy()
        edit.visibility = .private
        edit.markPhotoForDeletion(9)
        let prepared = try XCTUnwrap(edit.beginSave())

        let result = await edit.saveChanges(prepared)

        XCTAssertEqual(result?.photos?.map(\.id), [9, 10, 11])
        XCTAssertTrue(edit.savePartiallyCompleted)
        XCTAssertEqual(edit.partialSaveStatus, .patchConfirmed)
        XCTAssertFalse(edit.visibilityNeedsConfirmation)
    }

    @MainActor
    func testPhotoRefreshReconcilesVisibilityAndRejectsMismatchedSave() throws {
        let fixture = try PhotoSaveFixture()
        let repository = LocationRepository()
        repository.locations = [fixture.original]
        let write = repository.beginVisibilityUpdate(
            for: fixture.original, requested: .private, expectedVersion: 7
        )
        let saved = try XCTUnwrap(repository.completeVisibilityUpdate(fixture.patchResult, for: write))
        let snapshot = repository.visibilitySnapshot()
        var oldRead = try XCTUnwrap(fixture.refreshResult)
        oldRead.visibility = .following
        oldRead.visibilityVersion = 7

        XCTAssertFalse(EditLocationViewModel.confirmsPhotoRefresh(oldRead, after: saved))
        var oldSameAudience = oldRead
        oldSameAudience.visibility = .private
        XCTAssertFalse(EditLocationViewModel.confirmsPhotoRefresh(oldSameAudience, after: saved))
        repository.applyPhotoRefresh(oldRead, for: saved, since: snapshot)
        let reconciled = try XCTUnwrap(repository.locations.first)
        XCTAssertEqual(reconciled.photos?.map(\.id), [11])
        XCTAssertEqual(reconciled.confirmedVisibility, .private)
        XCTAssertEqual(reconciled.visibilityVersion, 8)
        // Reconciliation can mask the stale raw version; validation must precede it.
        XCTAssertTrue(EditLocationViewModel.confirmsPhotoRefresh(reconciled, after: saved))

        var wrongSave = fixture.patchResult
        wrongSave.userSaveId = 999
        repository.applyPhotoRefresh(wrongSave, for: saved, since: snapshot)
        XCTAssertEqual(repository.locations.first?.photos?.map(\.id), [11])
        XCTAssertEqual(repository.locations.first?.confirmedVisibility, .private)
    }

    @MainActor
    func testRawPhotoRefreshRequiresConfirmedVersionedPatchAndMatchingLocation() throws {
        let fixture = try PhotoSaveFixture()
        var refreshed = try XCTUnwrap(fixture.refreshResult)
        XCTAssertTrue(EditLocationViewModel.confirmsPhotoRefresh(refreshed, after: fixture.patchResult))
        refreshed.visibilityVersion = 9
        XCTAssertTrue(EditLocationViewModel.confirmsPhotoRefresh(refreshed, after: fixture.patchResult))

        for missing in ["save", "version", "visibility"] {
            var patch = fixture.patchResult
            switch missing {
            case "save": patch.userSaveId = nil
            case "version": patch.visibilityVersion = nil
            default: patch.visibility = nil
            }
            XCTAssertFalse(EditLocationViewModel.confirmsPhotoRefresh(refreshed, after: patch), missing)
        }
        let otherLocation = try JSONDecoder().decode(Location.self, from: Data("""
        {"id":999,"name":"Other","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z",
         "userSaveId":201,"visibility":"private","visibilityVersion":9}
        """.utf8))
        XCTAssertFalse(EditLocationViewModel.confirmsPhotoRefresh(otherLocation, after: fixture.patchResult))
        refreshed.visibility = try JSONDecoder().decode(LocationVisibility.self, from: Data(#""unlisted""#.utf8))
        XCTAssertFalse(EditLocationViewModel.confirmsPhotoRefresh(refreshed, after: fixture.patchResult))
    }

    @MainActor
    func testUnconfirmedVisibilityNeverDeletesPhotos() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.patchResult.visibility = nil
        let edit = fixture.makeEditor()
        await edit.loadVisibilityPolicy()
        edit.visibility = .private
        edit.markPhotoForDeletion(9)
        let prepared = try XCTUnwrap(edit.beginSave())

        let result = await edit.saveChanges(prepared)

        XCTAssertNotNil(result)
        XCTAssertTrue(edit.visibilityNeedsConfirmation)
        XCTAssertFalse(edit.savePartiallyCompleted)
        XCTAssertNil(edit.pendingConfirmedPartialLocation)
        XCTAssertEqual(fixture.calls, ["policy", "policy", "patch"])
        XCTAssertFalse(edit.canEdit)
    }

    private func versionedSaveResponse() -> Data {
        Data("""
        {
          "userSave": {
            "id": 201, "userId": 301, "locationId": 101,
            "visibility": "following", "visibilityVersion": 7,
            "location": {
              "id": 101, "name": "Versioned location", "lat": 1, "lng": 2,
              "createdAt": "2026-01-01T00:00:00Z", "visibilityVersion": 99
            }
          }
        }
        """.utf8)
    }
}
