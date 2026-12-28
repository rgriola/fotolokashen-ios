import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class EditLocationRequestEncodingTests: XCTestCase {
    @MainActor
    func testEditOmitsUnchangedFieldsAndExplicitlyClearsExistingFields() throws {
        let json = """
        {"id":1,"name":"Spot","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z",
         "notes":"Retired legacy value","productionNotes":"Existing","parking":"Street",
         "details":"Details","indoorOutdoor":"OUTDOOR",
         "tags":["first"],"isFavorite":true}
        """
        let location = try JSONDecoder().decode(Location.self, from: Data(json.utf8))
        let edit = EditLocationViewModel(location: location)
        let unchangedPayload = try encodedPayload(edit.makeUpdateRequest())
        XCTAssertTrue(unchangedPayload.isEmpty)
        XCTAssertNil(unchangedPayload["notes"])

        edit.productionNotes = ""
        edit.parking = ""
        edit.tagsText = ""
        let payload = try encodedPayload(edit.makeUpdateRequest())
        XCTAssertTrue(payload["productionNotes"] is NSNull)
        XCTAssertTrue(payload["parking"] is NSNull)
        XCTAssertNil(payload["details"])
        XCTAssertNil(payload["indoorOutdoor"])
        XCTAssertEqual(payload["tags"] as? [String], [])
        XCTAssertNil(payload["isFavorite"])
        XCTAssertEqual(edit.location.isFavorite, true)
        XCTAssertNil(payload["notes"])
        XCTAssertNil(payload["isPermanent"])
    }

    @MainActor
    func testEmptyNullableTextIsOmittedWhenOriginalValueWasNilAndNonemptyIsSent() throws {
        let location = Location(
            id: 1, name: "Spot", address: "Street", latitude: 1, longitude: 2,
            type: "BROLL", createdAt: "2026-01-01T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil
        )
        let edit = EditLocationViewModel(location: location)
        edit.productionNotes = ""
        edit.entryPoint = ""
        edit.parking = ""
        edit.access = ""
        XCTAssertTrue(try encodedPayload(edit.makeUpdateRequest()).isEmpty)

        edit.productionNotes = "New notes"
        edit.entryPoint = "Side gate"
        edit.parking = "Street"
        edit.access = "Open"
        let payload = try encodedPayload(edit.makeUpdateRequest())
        XCTAssertEqual(payload["productionNotes"] as? String, "New notes")
        XCTAssertEqual(payload["entryPoint"] as? String, "Side gate")
        XCTAssertEqual(payload["parking"] as? String, "Street")
        XCTAssertEqual(payload["access"] as? String, "Open")
        XCTAssertNil(payload["details"])
    }

    @MainActor
    func testSaveDoesNotTruncateUnchangedLegacyValues() throws {
        let longParking = String(repeating: "p", count: 250)
        let longNotes = String(repeating: "n", count: 2001)
        let location = Location(
            id: 1, name: "Spot", address: "Street", latitude: 1, longitude: 2,
            type: "BROLL", createdAt: "2026-01-01T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, productionNotes: longNotes, entryPoint: longParking,
            parking: longParking, access: longParking
        )
        let edit = EditLocationViewModel(location: location)
        edit.locationName = "Changed"
        let prepared = try XCTUnwrap(edit.beginSave())
        XCTAssertEqual(edit.parking, longParking)
        XCTAssertEqual(edit.productionNotes, longNotes)
        XCTAssertEqual(edit.entryPoint, longParking)
        XCTAssertEqual(edit.access, longParking)
        XCTAssertNil(prepared.request.parking)
        XCTAssertNil(prepared.request.productionNotes)
        XCTAssertNil(prepared.request.entryPoint)
        XCTAssertNil(prepared.request.access)
    }

    @MainActor
    func testEditingProductionNotesPreservesRetiredLocationDetails() throws {
        let json = """
        {"id":1,"name":"Spot","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z",
         "details":"Legacy details","productionNotes":"Existing"}
        """
        let location = try JSONDecoder().decode(Location.self, from: Data(json.utf8))
        let edit = EditLocationViewModel(location: location)
        edit.productionNotes = "Updated"
        let payload = try encodedPayload(edit.makeUpdateRequest())
        XCTAssertEqual(payload["productionNotes"] as? String, "Updated")
        XCTAssertNil(payload["details"])
    }

    @MainActor
    func testEditingPreservesExistingFavoriteValues() throws {
        for favorite in [true, false, nil] as [Bool?] {
            var location = Location(
                id: 1, name: "Spot", address: "Street", latitude: 1, longitude: 2,
                type: "BROLL", createdAt: "2026-01-01T00:00:00Z",
                photosCount: nil, thumbnailUrl: nil
            )
            location.isFavorite = favorite
            let edit = EditLocationViewModel(location: location)
            edit.productionNotes = "Updated"
            let payload = try encodedPayload(edit.makeUpdateRequest())
            XCTAssertEqual(payload["productionNotes"] as? String, "Updated")
            XCTAssertNil(payload["isFavorite"])
            XCTAssertEqual(edit.location.isFavorite, favorite)
        }
    }

    @MainActor
    func testEditingPreservesExistingPermanentStatus() throws {
        for permanent in [true, false, nil] as [Bool?] {
            let location = Location(
                id: 1, name: "Spot", address: "Street", latitude: 1, longitude: 2,
                type: "BROLL", createdAt: "2026-01-01T00:00:00Z",
                photosCount: nil, thumbnailUrl: nil, isPermanent: permanent
            )
            let edit = EditLocationViewModel(location: location)
            edit.productionNotes = "Updated"
            let payload = try encodedPayload(edit.makeUpdateRequest())
            XCTAssertEqual(payload["productionNotes"] as? String, "Updated")
            XCTAssertNil(payload["isPermanent"])
            XCTAssertEqual(edit.location.isPermanent, permanent)
        }
    }

    @MainActor
    func testMetadataOnlyUpdatePreservesExistingSaveFields() {
        var original = Location(
            id: 1, name: "Spot", address: "Street", latitude: 1, longitude: 2,
            type: "BROLL", createdAt: "2026-01-01T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 7
        )
        original.tags = ["scout"]
        original.isFavorite = true
        original.caption = "Existing"
        original.personalRating = 4
        original.savedAt = "2026-02-01T10:00:00Z"
        let updated = Location(
            id: 1, name: "Updated", address: "Street", latitude: 1, longitude: 2,
            type: "BROLL", createdAt: "2026-01-01T00:00:00Z", photosCount: nil, thumbnailUrl: nil,
            lastModifiedAt: "2026-03-01T12:00:00Z"
        )
        let repository = LocationRepository()
        let result = repository.applyLocationUpdate(updated, for: original, since: repository.visibilitySnapshot())
        XCTAssertEqual(result.userSaveId, 7)
        XCTAssertEqual(result.tags, ["scout"])
        XCTAssertEqual(result.isFavorite, true)
        XCTAssertEqual(result.caption, "Existing")
        XCTAssertEqual(result.personalRating, 4)
        XCTAssertEqual(result.savedAt, "2026-02-01T10:00:00Z")
        XCTAssertEqual(result.lastModifiedAt, "2026-03-01T12:00:00Z")
    }

    private func encodedPayload(_ request: UpdateLocationRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
