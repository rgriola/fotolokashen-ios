@testable import fotolokashen
import Foundation
import XCTest

nonisolated final class LocationDateMetadataTests: XCTestCase {
    func testOwnerResponsesPreserveDistinctSavedAndModifiedDates() throws {
        let locationJSON = """
        {"id":1,"name":"Spot","lat":1,"lng":2,
         "createdAt":"2026-01-01T00:00:00Z","lastModifiedAt":"2026-03-01T12:00:00Z"}
        """
        let saveJSON = """
        {"id":7,"userId":8,"locationId":1,"savedAt":"2026-02-01T10:00:00Z","location":\(locationJSON)}
        """
        let decoder = JSONDecoder()
        let detail = try decoder.decode(UserSaveDetailResponse.self, from: Data("{\"userSave\":\(saveJSON)}".utf8))
        let created = try decoder.decode(CreateLocationResponse.self, from: Data("{\"userSave\":\(saveJSON)}".utf8))
        let list = try decoder.decode(LocationsResponse.self, from: Data("{\"locations\":[\(saveJSON)]}".utf8))
        let patch = try decoder.decode(
            UpdateLocationResponse.self,
            from: Data("{\"location\":\(locationJSON),\"userSave\":\(saveJSON)}".utf8)
        )
        for location in [
            detail.userSave.unwrappedLocation,
            created.userSave.unwrappedLocation,
            try XCTUnwrap(list.unwrappedLocations.first),
            patch.unwrappedLocation
        ] {
            XCTAssertEqual(location.createdAt, "2026-01-01T00:00:00Z")
            XCTAssertEqual(location.savedAt, "2026-02-01T10:00:00Z")
            XCTAssertEqual(location.lastModifiedAt, "2026-03-01T12:00:00Z")
            let decoded = try decoder.decode(Location.self, from: JSONEncoder().encode(location))
            XCTAssertEqual(decoded.savedAt, location.savedAt)
            XCTAssertEqual(decoded.lastModifiedAt, location.lastModifiedAt)
        }
    }

    func testMissingOptionalOwnerDatesRemainMissing() throws {
        let json = """
        {"userSave":{"id":7,"userId":8,"locationId":1,
         "location":{"id":1,"name":"Spot","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"}}}
        """
        let location = try JSONDecoder().decode(UserSaveDetailResponse.self, from: Data(json.utf8))
            .userSave.unwrappedLocation
        XCTAssertNil(location.savedAt)
        XCTAssertNil(location.lastModifiedAt)
    }

    @MainActor
    func testProfileSocialSaveDateRemainsSeparateFromUnknownCreationDate() throws {
        let json = """
        {"id":7,"savedAt":"2026-02-01T10:00:00.123Z",
         "location":{"id":1,"name":"Spot","lat":1,"lng":2}}
        """
        let social = try JSONDecoder().decode(SocialLocation.self, from: Data(json.utf8))
        let context = ReadOnlyLocationContext(socialLocation: social, ownerUsername: "owner", ownerDisplayName: "Owner")

        XCTAssertEqual(context.location.savedAt, social.savedAt)
        XCTAssertNotNil(context.location.savedDate)
        XCTAssertNil(context.location.createdDate)
    }

    @MainActor
    func testPhotoRefreshPreservesSaveDateWhenResponseOmitsIt() throws {
        var original = Location(
            id: 1, name: "Spot", address: "Street", latitude: 1, longitude: 2,
            type: "BROLL", createdAt: "2026-01-01T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 7
        )
        original.savedAt = "2026-02-01T10:00:00Z"
        let refreshed = Location(
            id: 1, name: "Spot", address: "Street", latitude: 1, longitude: 2,
            type: "BROLL", createdAt: "2026-01-01T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 7, lastModifiedAt: "2026-03-01T12:00:00Z"
        )
        let repository = LocationRepository()
        repository.locations = [original]
        repository.applyPhotoRefresh(refreshed, for: original, since: repository.visibilitySnapshot())

        let result = try XCTUnwrap(repository.locations.first)
        XCTAssertEqual(result.savedAt, original.savedAt)
        XCTAssertEqual(result.lastModifiedAt, "2026-03-01T12:00:00Z")
    }
}
