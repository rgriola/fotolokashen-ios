import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class LocationRequestEncodingTests: XCTestCase {
    func testEmptyUpdateRequestOmitsUnsetFields() throws {
        let payload = try encodedPayload(UpdateLocationRequest())

        XCTAssertTrue(payload.isEmpty)
    }

    func testUpdateRequestEncodesProvidedValuesAndOmitsUnsetFields() throws {
        var request = UpdateLocationRequest()
        request.name = "Test location"
        request.isFavorite = false
        request.tags = ["test"]
        request.productionDate = "2026-04-15"

        let payload = try encodedPayload(request)

        XCTAssertEqual(payload["name"] as? String, "Test location")
        XCTAssertEqual(payload["isFavorite"] as? Bool, false)
        XCTAssertEqual(payload["tags"] as? [String], ["test"])
        XCTAssertEqual(payload["productionDate"] as? String, "2026-04-15")
        XCTAssertNil(payload["notes"])
        XCTAssertNil(payload["rating"])
        XCTAssertNil(payload["visibility"])
    }

    func testUpdateRequestEncodesEachCanonicalVisibility() throws {
        let cases: [(LocationVisibility, String)] = [
            (.public, "public"),
            (.private, "private"),
            (.following, "following")
        ]

        for (visibility, wireValue) in cases {
            var request = UpdateLocationRequest()
            request.name = "Synthetic location"
            request.isFavorite = false
            request.visibility = visibility

            let data = try JSONEncoder().encode(request)
            let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any], wireValue)
            let decoded = try JSONDecoder().decode(UpdateLocationRequest.self, from: data)
            let decodedVisibility = try XCTUnwrap(decoded.visibility, wireValue)

            XCTAssertTrue(visibility.isConfirmed, wireValue)
            XCTAssertEqual(decodedVisibility, visibility, wireValue)
            XCTAssertTrue(decodedVisibility.isConfirmed, wireValue)
            XCTAssertEqual(Set(payload.keys), Set(["name", "isFavorite", "visibility"]), wireValue)
            XCTAssertEqual(payload["name"] as? String, "Synthetic location", wireValue)
            XCTAssertEqual(payload["isFavorite"] as? Bool, false, wireValue)
            XCTAssertEqual(payload["visibility"] as? String, wireValue, wireValue)
        }
    }

    func testUnsupportedRequestVisibilityRetainsUnconfirmedMetadataAndFailsEncoding() throws {
        let inputs = [
            #""unlisted""#,
            #""followers""#,
            #""future-value""#,
            #""PUBLIC""#,
            #"" public""#,
            "true",
            "42",
            #"["public"]"#,
            #"{"visibility":"public"}"#
        ]

        for input in inputs {
            let data = Data(#"{"visibility":\#(input)}"#.utf8)
            let request = try JSONDecoder().decode(UpdateLocationRequest.self, from: data)
            let visibility = try XCTUnwrap(request.visibility, input)
            XCTAssertEqual(visibility.value, .private, input)
            XCTAssertEqual(visibility.rawValue, "private", input)
            XCTAssertFalse(visibility.isConfirmed, input)

            XCTAssertThrowsError(try JSONEncoder().encode(request), input) { error in
                guard let encodingError = error as? EncodingError,
                      case .invalidValue = encodingError else {
                    XCTFail("Expected EncodingError.invalidValue for \(input), got \(error)")
                    return
                }
            }
        }
    }

    func testMissingAndNullRequestVisibilityRemainOmittedWhenEncoded() throws {
        for json in [#"{}"#, #"{"visibility":null}"#] {
            let request = try JSONDecoder().decode(UpdateLocationRequest.self, from: Data(json.utf8))
            XCTAssertNil(request.visibility, json)

            let payload = try encodedPayload(request)
            XCTAssertNil(payload["visibility"], json)
        }
    }

    @MainActor
    func testVisibilityEditSendsTheVersionFromTheOwnerSave() throws {
        let response = try JSONDecoder().decode(UserSaveDetailResponse.self, from: versionedSaveResponse())
        let location = response.userSave.unwrappedLocation
        let edit = EditLocationViewModel(location: location)
        XCTAssertNil(edit.makeUpdateRequest().expectedVisibilityVersion)
        XCTAssertNil(edit.makeUpdateRequest().expectedUserSaveId)

        edit.visibility = .private
        let payload = try encodedPayload(edit.makeUpdateRequest())

        XCTAssertEqual(location.visibilityVersion, 7)
        XCTAssertEqual(payload["expectedVisibilityVersion"] as? Int, 7)
        XCTAssertEqual(payload["expectedUserSaveId"] as? Int, 201)
        XCTAssertEqual(payload["visibility"] as? String, "private")
    }

    func testEveryOwnerResponsePreservesTheSaveVersionInsteadOfTheNestedLocationVersion() throws {
        let data = versionedSaveResponse()
        let decoder = JSONDecoder()
        let detail = try decoder.decode(UserSaveDetailResponse.self, from: data)
        let save = detail.userSave
        let saveData = try JSONEncoder().encode(save)
        let list = try decoder.decode(
            LocationsResponse.self,
            from: Data("{\"locations\":[".utf8) + saveData + Data("]}".utf8)
        )
        let created = try decoder.decode(CreateLocationResponse.self, from: data)
        let patchData = try Data("{\"location\":".utf8)
            + JSONEncoder().encode(save.location)
            + Data(",\"userSave\":".utf8) + saveData + Data("}".utf8)
        let patched = try decoder.decode(UpdateLocationResponse.self, from: patchData)

        for location in [
            save.unwrappedLocation,
            try XCTUnwrap(list.unwrappedLocations.first),
            created.userSave.unwrappedLocation,
            patched.unwrappedLocation
        ] {
            XCTAssertEqual(location.visibilityVersion, 7)
            XCTAssertEqual(location.confirmedVisibility, .following)
        }
    }

    func testMissingSaveVisibilityAndVersionDoNotInheritNestedLocationValues() throws {
        let json = """
        {
          "id": 201, "userId": 301, "locationId": 101,
          "location": {
            "id": 101, "name": "Synthetic", "lat": 1, "lng": 2,
            "createdAt": "2026-01-01T00:00:00Z",
            "visibility": "public", "visibilityVersion": 99
          }
        }
        """
        let decoder = JSONDecoder()
        let detail = try decoder.decode(
            UserSaveDetailResponse.self, from: Data("{\"userSave\":\(json)}".utf8)
        )
        let list = try decoder.decode(
            LocationsResponse.self, from: Data("{\"locations\":[\(json)]}".utf8)
        )
        for location in [detail.userSave.unwrappedLocation, try XCTUnwrap(list.unwrappedLocations.first)] {
            XCTAssertEqual(location.userSaveId, 201)
            XCTAssertNil(location.confirmedVisibility)
            XCTAssertNil(location.visibilityVersion)
        }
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

    private func encodedPayload(_ request: UpdateLocationRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
