import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class EditLocationPhotoMetadataRecoveryTests: XCTestCase {
    @MainActor
    func testMetadataSavePatchesBeforeDeletingPhotos() async throws {
        let fixture = try PhotoSaveFixture()
        let edit = fixture.makeEditor()
        edit.locationName = "Changed"
        edit.markPhotoForDeletion(9)
        edit.markPhotoForDeletion(10)
        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)

        XCTAssertEqual(result?.photos?.map(\.id), [11])
        XCTAssertEqual(fixture.calls, ["patch", "delete:9", "delete:10", "refresh"])
        XCTAssertEqual(fixture.deleteLocationVersions, [8, 8])
        XCTAssertFalse(edit.savePartiallyCompleted)
        XCTAssertFalse(edit.canSave)
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
    }

    @MainActor
    func testMetadataSaveReconcilesFailedDeletionWithFreshPhotos() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.failedPhoto = 9
        fixture.patchResult.caption = "Confirmed metadata"
        fixture.refreshResult?.caption = "Stale metadata"
        let edit = fixture.makeEditor()
        edit.locationName = "Changed"
        edit.markPhotoForDeletion(9)
        edit.markPhotoForDeletion(10)
        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)

        XCTAssertEqual(result?.photos?.map(\.id), [11])
        XCTAssertEqual(result?.caption, "Confirmed metadata")
        XCTAssertFalse(edit.savePartiallyCompleted)
        XCTAssertEqual(fixture.calls, ["patch", "delete:9", "delete:10", "refresh"])
        XCTAssertNil(fixture.request?.visibility)
    }

    @MainActor
    func testMetadataPatchFailureRetainsStagedDeletionsAndRequiresReconciliation() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.failedUpdate = true
        let edit = fixture.makeEditor()
        edit.markPhotoForDeletion(9)
        edit.markPhotoForDeletion(10)
        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)

        XCTAssertNil(result)
        XCTAssertTrue(edit.savePartiallyCompleted)
        XCTAssertEqual(edit.partialSaveStatus, .patchUnconfirmed)
        XCTAssertNil(edit.pendingConfirmedPartialLocation)
        XCTAssertTrue(edit.errorMessage?.contains("PATCH failed") == true)
        XCTAssertTrue(edit.errorMessage?.contains("No staged photos were deleted") == true)
        XCTAssertTrue(edit.errorMessage?.contains("refresh the location before retrying") == true)
        XCTAssertEqual(edit.photosToDelete, [9, 10])
        XCTAssertEqual(fixture.calls, ["patch"])
        XCTAssertFalse(edit.canEdit)
        XCTAssertFalse(edit.canSave)
        XCTAssertNil(edit.beginSave())
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
        XCTAssertEqual(fixture.calls.filter { $0 == "patch" }.count, 1)
    }

    @MainActor
    func testMetadataPartialDeletionRequiresReconciliationWithoutReplayingPatch() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.failedPhoto = 10
        fixture.refreshResult?.photos = fixture.patchResult.photos?.filter { $0.id != 9 }
        let edit = fixture.makeEditor()
        edit.markPhotoForDeletion(9)
        edit.markPhotoForDeletion(10)
        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)

        XCTAssertEqual(result?.photos?.map(\.id), [10, 11])
        XCTAssertEqual(fixture.calls, ["patch", "delete:9", "delete:10", "refresh"])
        XCTAssertTrue(edit.savePartiallyCompleted)
        XCTAssertEqual(edit.partialSaveStatus, .patchConfirmed)
        XCTAssertNil(edit.pendingConfirmedPartialLocation?.photos)
        XCTAssertFalse(edit.canEdit)
        XCTAssertNil(edit.beginSave())
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
        XCTAssertEqual(fixture.calls.filter { $0 == "patch" }.count, 1)
    }

    @MainActor
    func testMetadataPatchFailureWithoutDeletionsRequiresRefreshBeforeRetry() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.failedUpdate = true
        let edit = fixture.makeEditor()
        edit.locationName = "Changed"
        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)

        XCTAssertNil(result)
        XCTAssertTrue(edit.savePartiallyCompleted)
        XCTAssertEqual(edit.partialSaveStatus, .patchUnconfirmed)
        XCTAssertNil(edit.pendingConfirmedPartialLocation)
        XCTAssertEqual(edit.errorMessage, "PATCH failed")
        XCTAssertEqual(fixture.calls, ["patch"])
        XCTAssertFalse(edit.canEdit)
        XCTAssertFalse(edit.canSave)
        XCTAssertNil(edit.beginSave())
        let repeated = await edit.saveChanges(prepared)
        XCTAssertNil(repeated)
        XCTAssertEqual(fixture.calls, ["patch"])
    }

    @MainActor
    func testMetadataSaveRefreshFailureOrMismatchIsPartial() async throws {
        for mismatch in ["failure", "identity", "version"] {
            let fixture = try PhotoSaveFixture()
            fixture.failedPhoto = 9
            fixture.patchResult.caption = "Confirmed metadata"
            switch mismatch {
            case "failure": fixture.refreshResult = nil
            case "identity": fixture.refreshResult?.userSaveId = 999
            default: fixture.refreshResult?.visibilityVersion = 7
            }
            let edit = fixture.makeEditor()
            edit.markPhotoForDeletion(9)
            let prepared = try XCTUnwrap(edit.beginSave())
            let result = await edit.saveChanges(prepared)
            XCTAssertNil(result, mismatch)
            XCTAssertTrue(edit.savePartiallyCompleted, mismatch)
            XCTAssertEqual(edit.partialSaveStatus, .patchConfirmed, mismatch)
            XCTAssertEqual(edit.pendingConfirmedPartialLocation?.caption, "Confirmed metadata", mismatch)
            XCTAssertNil(edit.pendingConfirmedPartialLocation?.photos, mismatch)
            XCTAssertFalse(edit.canSave, mismatch)
        }
    }

    @MainActor
    func testMetadataSaveWithRemainingOrUnavailablePhotosIsPartial() async throws {
        for missingPhotos in [false, true] {
            let fixture = try PhotoSaveFixture()
            fixture.failedPhoto = 9
            fixture.refreshResult = fixture.patchResult
            if missingPhotos { fixture.refreshResult?.photos = nil }
            let edit = fixture.makeEditor()
            edit.markPhotoForDeletion(9)
            let prepared = try XCTUnwrap(edit.beginSave())
            _ = await edit.saveChanges(prepared)
            XCTAssertTrue(edit.savePartiallyCompleted)
            XCTAssertEqual(edit.partialSaveStatus, .patchConfirmed)
            XCTAssertNil(edit.pendingConfirmedPartialLocation?.photos)
        }
    }

    private final class PhotoSaveFixture {
        let original: Location
        var patchResult: Location
        var refreshResult: Location?
        var failedPhoto: Int?
        var failedUpdate = false
        var updateFailureMessage: String? = "PATCH failed"
        var calls: [String] = []
        var deleteLocationVersions: [Int?] = []
        var request: UpdateLocationRequest?
        var photoResponse: PhotosResponse?

        init() throws {
            func location(visibility: String, version: Int, photos: String) throws -> Location {
                let json = """
                {"userSave":{"id":201,"userId":301,"locationId":101,
                 "visibility":"\(visibility)","visibilityVersion":\(version),
                 "location":{"id":101,"name":"Spot","lat":1,"lng":2,
                 "createdAt":"2026-01-01T00:00:00Z","photos":[\(photos)]}}}
                """
                return try JSONDecoder().decode(UserSaveDetailResponse.self, from: Data(json.utf8))
                    .userSave.unwrappedLocation
            }
            let first = #"{"id":9,"imagekitFilePath":"a"}"#
            let second = #"{"id":10,"imagekitFilePath":"b"}"#
            let third = #"{"id":11,"imagekitFilePath":"c"}"#
            original = try location(visibility: "following", version: 7, photos: "\(first),\(second),\(third)")
            patchResult = try location(visibility: "private", version: 8, photos: "\(first),\(second),\(third)")
            refreshResult = try location(visibility: "private", version: 8, photos: third)
        }

        @MainActor
        func makeEditor() -> EditLocationViewModel {
            EditLocationViewModel(location: original, saveOperations: .init(
                policy: { _ in
                    self.calls.append("policy")
                    return .followers
                },
                update: { _, request in
                    self.calls.append("patch")
                    self.request = request
                    return self.failedUpdate ? nil : self.patchResult
                },
                deletePhoto: { id, location in
                    self.calls.append("delete:\(id)")
                    self.deleteLocationVersions.append(location.visibilityVersion)
                    return id != self.failedPhoto
                },
                refresh: { _ in
                    self.calls.append("refresh")
                    return self.refreshResult
                },
                updateError: { self.failedUpdate ? self.updateFailureMessage : nil }
            ), fetchPhotos: { _ in
                throw TestFixtureError.missingPhotoResponse
            })
        }
    }

    private enum TestFixtureError: Error {
        case missingPhotoResponse
    }
}
