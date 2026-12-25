import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class EditLocationPhotoMetadataTests: XCTestCase {
    @MainActor
    func testEditedCaptionsRespectUTF16LimitAtCharacterBoundaries() async throws {
        let emoji = String(repeating: "😀", count: 50)
        let shortEmoji = String(repeating: "😀", count: 49)
        let cases = [
            (String(repeating: "a", count: 100), String(repeating: "a", count: 100)),
            (String(repeating: "a", count: 101), String(repeating: "a", count: 100)),
            (emoji + "x", emoji),
            (shortEmoji + "e\u{301}\u{302}" + "x", shortEmoji)
        ]

        for (input, expected) in cases {
            let fixture = try PhotoSaveFixture()
            fixture.photoResponse = try fixture.makePhotoResponse(primaryIDs: [9])
            let edit = fixture.makeEditor()
            await edit.loadPhotos()
            XCTAssertTrue(edit.canEditPhotoMetadata)

            edit.setPhotoCaption(input, id: 11)
            let caption = try XCTUnwrap(edit.photoCaption(id: 11))
            XCTAssertEqual(Array(caption.utf16), Array(expected.utf16))
            XCTAssertLessThanOrEqual(caption.utf16.count, 100)

            let prepared = try XCTUnwrap(edit.beginSave())
            let result = await edit.saveChanges(prepared)
            XCTAssertNotNil(result)
            let update = try XCTUnwrap(fixture.request?.photos?.first { $0.id == 11 })
            let saved = try XCTUnwrap(update.caption)
            XCTAssertEqual(Array(saved.utf16), Array(expected.utf16))
        }
    }

    @MainActor
    func testOverLimitExistingCaptionRemainsUntilRealEdit() async throws {
        let existing = String(repeating: "a", count: 101)
        let fixture = try PhotoSaveFixture()
        fixture.photoResponse = try fixture.makePhotoResponse(primaryIDs: [9], targetCaption: existing)
        let edit = fixture.makeEditor()
        await edit.loadPhotos()
        XCTAssertTrue(edit.canEditPhotoMetadata)
        XCTAssertEqual(edit.photoCaption(id: 11), existing)
        XCTAssertFalse(edit.hasChanges)

        edit.setPhotoCaption(existing, id: 11)
        XCTAssertEqual(edit.photoCaption(id: 11), existing)
        XCTAssertFalse(edit.hasChanges)
        XCTAssertNil(edit.beginSave())

        edit.locationName = "Changed"
        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)
        XCTAssertNotNil(result)
        XCTAssertNil(fixture.request?.photos)

        let secondEdit = fixture.makeEditor()
        await secondEdit.loadPhotos()
        secondEdit.setPhotoCaption(existing + "b", id: 11)
        let clipped = String(repeating: "a", count: 100)
        XCTAssertEqual(secondEdit.photoCaption(id: 11), clipped)
        let editedSave = try XCTUnwrap(secondEdit.beginSave())
        let editedResult = await secondEdit.saveChanges(editedSave)
        XCTAssertNotNil(editedResult)
        let update = try XCTUnwrap(fixture.request?.photos?.first { $0.id == 11 })
        XCTAssertEqual(update.caption, clipped)
    }

    @MainActor
    func testCaptionOnlySaveSendsChangedPhotosWithTheirCurrentPrimaryFlags() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.photoResponse = try fixture.makePhotoResponse(primaryIDs: [9])
        let edit = fixture.makeEditor()
        await edit.loadPhotos()
        XCTAssertEqual(fixture.fetchedLocationIDs, [101])
        XCTAssertTrue(edit.canEditPhotoMetadata)
        edit.setPhotoCaption("Primary edited", id: 9)
        edit.setPhotoCaption(nil, id: 10)

        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)

        XCTAssertNotNil(result)
        XCTAssertEqual(fixture.calls, ["patch"])
        let updates = try XCTUnwrap(fixture.request?.photos)
        XCTAssertEqual(updates.count, 2)
        XCTAssertEqual(Set(updates.map(\.id)), Set([9, 10]))
        let primary = try XCTUnwrap(updates.first { $0.id == 9 })
        XCTAssertEqual(primary.caption, "Primary edited")
        XCTAssertTrue(primary.isPrimary)
        let secondary = try XCTUnwrap(updates.first { $0.id == 10 })
        XCTAssertNil(secondary.caption)
        XCTAssertFalse(secondary.isPrimary)
    }

    @MainActor
    func testPrimarySwitchDemotesEveryPreviousPrimaryBeforePromotion() async throws {
        for previousPrimaries in [[9], [9, 10]] {
            let fixture = try PhotoSaveFixture()
            fixture.photoResponse = try fixture.makePhotoResponse(primaryIDs: Set(previousPrimaries))
            let edit = fixture.makeEditor()
            await edit.loadPhotos()
            XCTAssertTrue(edit.canEditPhotoMetadata)
            edit.markPhotoForDeletion(9)
            edit.selectPrimaryPhoto(id: 11)

            let prepared = try XCTUnwrap(edit.beginSave())
            let result = await edit.saveChanges(prepared)

            XCTAssertNotNil(result)
            XCTAssertEqual(fixture.calls, ["patch", "delete:9", "refresh"])
            let updates = try XCTUnwrap(fixture.request?.photos)
            XCTAssertEqual(updates.map(\.id), previousPrimaries + [11])
            XCTAssertEqual(updates.map(\.isPrimary), Array(repeating: false, count: previousPrimaries.count) + [true])
            XCTAssertEqual(updates.compactMap(\.caption), previousPrimaries.map { $0 == 9 ? "Primary" : "Secondary" } + ["Target"])
        }
    }

    @MainActor
    func testUncertainPhotoMetadataPatchRetainsDraftsAndStagedDeletions() async throws {
        for errorMessage in ["PATCH failed" as String?, nil] {
            let fixture = try PhotoSaveFixture()
            fixture.photoResponse = try fixture.makePhotoResponse(primaryIDs: [9])
            fixture.failedUpdate = true
            fixture.updateFailureMessage = errorMessage
            let edit = fixture.makeEditor()
            await edit.loadPhotos()
            XCTAssertTrue(edit.canEditPhotoMetadata)
            edit.setPhotoCaption("Target edited", id: 11)
            edit.selectPrimaryPhoto(id: 11)
            edit.markPhotoForDeletion(9)

            let prepared = try XCTUnwrap(edit.beginSave())
            let result = await edit.saveChanges(prepared)

            XCTAssertNil(result)
            XCTAssertEqual(fixture.calls, ["patch"])
            let updates = try XCTUnwrap(fixture.request?.photos)
            XCTAssertEqual(updates.map(\.id), [9, 11])
            XCTAssertEqual(updates.map(\.isPrimary), [false, true])
            XCTAssertEqual(updates.last?.caption, "Target edited")
            XCTAssertEqual(edit.photoCaption(id: 11), "Target edited")
            XCTAssertTrue(edit.isPhotoPrimary(id: 11))
            XCTAssertFalse(edit.isPhotoPrimary(id: 9))
            XCTAssertEqual(edit.photosToDelete, [9])
            XCTAssertTrue(edit.savePartiallyCompleted)
            XCTAssertEqual(edit.partialSaveStatus, .patchUnconfirmed)
            XCTAssertFalse(edit.canSave)
            XCTAssertNil(edit.beginSave())
        }
    }

    @MainActor
    func testPhotoMetadataPatchSucceedsBeforeStagedDeletion() async throws {
        let fixture = try PhotoSaveFixture()
        fixture.photoResponse = try fixture.makePhotoResponse(primaryIDs: [9])
        let edit = fixture.makeEditor()
        await edit.loadPhotos()
        XCTAssertTrue(edit.canEditPhotoMetadata)
        edit.setPhotoCaption("Target edited", id: 11)
        edit.selectPrimaryPhoto(id: 11)
        edit.markPhotoForDeletion(9)

        let prepared = try XCTUnwrap(edit.beginSave())
        let result = await edit.saveChanges(prepared)

        let updates = try XCTUnwrap(fixture.request?.photos)
        XCTAssertEqual(updates.map(\.id), [9, 11])
        XCTAssertEqual(updates.map(\.isPrimary), [false, true])
        XCTAssertEqual(updates.last?.caption, "Target edited")
        XCTAssertEqual(fixture.calls, ["patch", "delete:9", "refresh"])
        XCTAssertEqual(fixture.deleteLocationVersions, [8])
        XCTAssertEqual(result?.photos?.map(\.id), [11])
        XCTAssertFalse(edit.savePartiallyCompleted)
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
        var pausePatch = false
        var patchGate: CheckedContinuation<Void, Never>?
        var onPatchStarted: (@MainActor () -> Void)?
        var photoResponse: PhotosResponse?
        var fetchedLocationIDs: [Int] = []

        private enum FixtureError: Error {
            case missingPhotoResponse
        }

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

        func makePhotoResponse(primaryIDs: Set<Int>, targetCaption: String = "Target") throws -> PhotosResponse {
            let json = """
            {"photos":[
              {"id":11,"imagekitFilePath":"c","caption":"\(targetCaption)","isPrimary":\(primaryIDs.contains(11))},
              {"id":9,"imagekitFilePath":"a","caption":"Primary","isPrimary":\(primaryIDs.contains(9))},
              {"id":10,"imagekitFilePath":"b","caption":"Secondary","isPrimary":\(primaryIDs.contains(10))},
              {"id":12,"imagekitFilePath":"d","caption":"Unchanged","isPrimary":\(primaryIDs.contains(12))}
            ],"pagination":{"page":1,"limit":100,"total":4,"totalPages":1}}
            """
            return try JSONDecoder().decode(PhotosResponse.self, from: Data(json.utf8))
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
                    if self.pausePatch {
                        await withCheckedContinuation { continuation in
                            self.patchGate = continuation
                            self.onPatchStarted?()
                        }
                    }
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
            ), fetchPhotos: { locationID in
                self.fetchedLocationIDs.append(locationID)
                guard let response = self.photoResponse else { throw FixtureError.missingPhotoResponse }
                return response
            })
        }
    }
}
