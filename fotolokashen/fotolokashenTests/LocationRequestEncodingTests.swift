import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class LocationRequestEncodingTests: XCTestCase {
    func testEmptyUpdateRequestOmitsUnsetFields() throws {
        let payload = try encodedPayload(UpdateLocationRequest())

        XCTAssertTrue(payload.isEmpty)
    }

    func testNullableFieldsRoundTripNullAndAssignmentsReplaceClear() throws {
        let fields = [
            "rating", "productionNotes", "entryPoint", "parking", "access", "indoorOutdoor",
            "details", "operatingHours", "contactPerson", "contactPhone", "restrictions", "tags"
        ]
        let nulls = Dictionary(uniqueKeysWithValues: fields.map { ($0, NSNull()) })
        let data = try JSONSerialization.data(withJSONObject: nulls)
        var request = try JSONDecoder().decode(UpdateLocationRequest.self, from: data)
        let payload = try encodedPayload(request)
        for field in fields {
            XCTAssertTrue(payload[field] is NSNull, field)
        }
        let explicit: [UpdateLocationRequest.NullableField] = [
            .rating, .productionNotes, .entryPoint, .parking, .access, .indoorOutdoor,
            .details, .operatingHours, .contactPerson, .contactPhone, .restrictions, .tags
        ]
        var clears = UpdateLocationRequest()
        for field in explicit { clears.clear(field) }
        let explicitPayload = try encodedPayload(clears)
        for field in fields { XCTAssertTrue(explicitPayload[field] is NSNull, field) }
        request.rating = 0
        request.productionNotes = ""
        request.tags = []
        request.isPermanent = false
        let assigned = try encodedPayload(request)
        XCTAssertEqual(assigned["rating"] as? Double, 0)
        XCTAssertEqual(assigned["productionNotes"] as? String, "")
        XCTAssertEqual(assigned["tags"] as? [String], [])
        XCTAssertEqual(assigned["isPermanent"] as? Bool, false)
        request.clear(.rating)
        request.clear(.productionNotes)
        request.clear(.tags)
        let cleared = try encodedPayload(request)
        XCTAssertTrue(cleared["rating"] is NSNull)
        XCTAssertTrue(cleared["productionNotes"] is NSNull)
        XCTAssertTrue(cleared["tags"] is NSNull)
        let reassigned = try JSONDecoder().decode(UpdateLocationRequest.self, from: JSONEncoder().encode(request))
        XCTAssertTrue(try encodedPayload(reassigned)["tags"] is NSNull)
    }

    func testNullableFieldsRoundTripEmptyValuesAndOmission() throws {
        let json = #"{"rating":0,"productionNotes":"","entryPoint":"","parking":"","access":"","indoorOutdoor":"","details":"","operatingHours":"","contactPerson":"","contactPhone":"","restrictions":"","tags":[],"permitRequired":false}"#
        let request = try JSONDecoder().decode(UpdateLocationRequest.self, from: Data(json.utf8))
        let payload = try encodedPayload(request)
        XCTAssertEqual(payload["rating"] as? Double, 0)
        for field in ["productionNotes", "entryPoint", "parking", "access", "indoorOutdoor",
                      "details", "operatingHours", "contactPerson", "contactPhone", "restrictions"] {
            XCTAssertEqual(payload[field] as? String, "", field)
        }
        XCTAssertEqual(payload["tags"] as? [String], [])
        XCTAssertEqual(payload["permitRequired"] as? Bool, false)
        XCTAssertNil(payload["productionDate"])
        XCTAssertNil(payload["permitCost"])
        let empty = try JSONDecoder().decode(UpdateLocationRequest.self, from: Data("{}".utf8))
        XCTAssertTrue(try encodedPayload(empty).isEmpty)
    }

    func testUpdateRequestEncodesProvidedValuesAndOmitsUnsetFields() throws {
        var request = UpdateLocationRequest()
        request.name = "Test location"
        request.isFavorite = false
        request.tags = ["test"]
        request.productionDate = "2026-04-15"
        request.siteAssessment = nil

        let payload = try encodedPayload(request)

        XCTAssertEqual(payload["name"] as? String, "Test location")
        XCTAssertEqual(payload["isFavorite"] as? Bool, false)
        XCTAssertEqual(payload["tags"] as? [String], ["test"])
        XCTAssertEqual(payload["productionDate"] as? String, "2026-04-15")
        XCTAssertNil(payload["notes"])
        XCTAssertNil(payload["rating"])
        XCTAssertNil(payload["visibility"])
    }

    func testTopLevelNullSiteAssessmentIsRejectedInUpdate() {
        let json = #"{"siteAssessment":null}"#
        XCTAssertThrowsError(try JSONDecoder().decode(UpdateLocationRequest.self, from: Data(json.utf8)))
    }

    func testCreateRequestUsesCanonicalCoordinatesAndIncludesWebFields() throws {
        var request = CreateLocationRequest(
            placeId: "place-1", name: "Spot", address: "Street", latitude: 1, longitude: 2,
            type: "BROLL", notes: "Create-only note", rating: nil, productionDate: "2026-12-23",
            details: nil, street: nil, city: nil, state: nil, zipcode: nil
        )
        request.productionNotes = "Notes"
        request.contactPhone = "01234"
        request.permitRequired = false
        request.permitCost = 0
        request.tags = ["scout"]
        request.siteAssessment = SiteAssessment(lighting: "Morning")

        let data = try JSONEncoder().encode(request)
        let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(payload["lat"] as? Double, 1)
        XCTAssertEqual(payload["lng"] as? Double, 2)
        XCTAssertNil(payload["latitude"])
        XCTAssertNil(payload["longitude"])
        XCTAssertEqual(payload["notes"] as? String, "Create-only note")
        XCTAssertEqual(payload["productionNotes"] as? String, "Notes")
        XCTAssertEqual(payload["contactPhone"] as? String, "01234")
        XCTAssertEqual(payload["permitRequired"] as? Bool, false)
        XCTAssertEqual(payload["permitCost"] as? Double, 0)
        XCTAssertEqual(payload["tags"] as? [String], ["scout"])
        XCTAssertEqual((payload["siteAssessment"] as? [String: Any])?["lighting"] as? String, "Morning")
    }

    func testUpdateRequestEncodesClearZeroFalseAndNestedAssessment() throws {
        var request = UpdateLocationRequest()
        request.productionNotes = ""
        request.tags = []
        request.permitRequired = false
        request.permitCost = 0
        request.siteAssessment = SiteAssessment(lighting: "")
        var payload = try encodedPayload(request)
        XCTAssertEqual(payload["productionNotes"] as? String, "")
        XCTAssertEqual(payload["tags"] as? [String], [])
        XCTAssertEqual(payload["permitRequired"] as? Bool, false)
        XCTAssertEqual(payload["permitCost"] as? Double, 0)
        XCTAssertEqual((payload["siteAssessment"] as? [String: Any])?["lighting"] as? String, "")

        request.clearPermitCost()
        payload = try encodedPayload(request)
        XCTAssertTrue(payload["permitCost"] is NSNull)
        let decoded = try JSONDecoder().decode(UpdateLocationRequest.self, from: JSONEncoder().encode(request))
        XCTAssertTrue(try encodedPayload(decoded)["permitCost"] is NSNull)
        request.permitCost = 0
        XCTAssertEqual(try encodedPayload(request)["permitCost"] as? Double, 0)
    }

    func testNestedAssessmentExplicitClearsAndRoundTrips() throws {
        let fields: [(String, WritableKeyPath<SiteAssessment, String?>, (inout SiteAssessment) -> Void)] = [
            ("lighting", \.lighting, { $0.clearLighting() }),
            ("power", \.power, { $0.clearPower() }),
            ("facilities", \.facilities, { $0.clearFacilities() }),
            ("camera", \.camera, { $0.clearCamera() }),
            ("lodging", \.lodging, { $0.clearLodging() }),
            ("parking", \.parking, { $0.clearParking() }),
            ("access", \.access, { $0.clearAccess() }),
            ("entryPoint", \.entryPoint, { $0.clearEntryPoint() }),
            ("operatingHours", \.operatingHours, { $0.clearOperatingHours() })
        ]
        for (name, keyPath, clear) in fields {
            var assessment = SiteAssessment()
            assessment[keyPath: keyPath] = "Existing"
            clear(&assessment)
            XCTAssertNotEqual(assessment, SiteAssessment(), name)
            var request = UpdateLocationRequest()
            request.siteAssessment = assessment
            let payload = try XCTUnwrap(try encodedPayload(request)["siteAssessment"] as? [String: Any])
            XCTAssertEqual(Set(payload.keys), [name])
            XCTAssertTrue(payload[name] is NSNull, name)

            var decoded = try JSONDecoder().decode(UpdateLocationRequest.self, from: JSONEncoder().encode(request))
            XCTAssertEqual(decoded.siteAssessment, assessment, name)
            let roundTrip = try XCTUnwrap(try encodedPayload(decoded)["siteAssessment"] as? [String: Any])
            XCTAssertTrue(roundTrip[name] is NSNull, name)
            XCTAssertEqual(Set(roundTrip.keys), [name])

            decoded.siteAssessment?[keyPath: keyPath] = ""
            let reassigned = try XCTUnwrap(try encodedPayload(decoded)["siteAssessment"] as? [String: Any])
            XCTAssertEqual(reassigned[name] as? String, "", name)
            decoded.siteAssessment?[keyPath: keyPath] = nil
            XCTAssertTrue(try XCTUnwrap(try encodedPayload(decoded)["siteAssessment"] as? [String: Any]).isEmpty)
        }
    }

    func testAssessmentAvailabilityDistinguishesOmittedNullAndObject() throws {
        var assessment = SiteAssessment(lighting: "Morning")
        assessment.clearPower()
        let cases: [(String, SiteAssessmentAvailability)] = [
            ("", .unavailable),
            (#","siteAssessment":null"#, .empty),
            (#","siteAssessment":{"lighting":"Morning","power":null}"#, .available(assessment))
        ]
        for (field, expected) in cases {
            let json = #"{"id":1,"name":"Spot","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"\#(field)}"#
            let location = try JSONDecoder().decode(Location.self, from: Data(json.utf8))
            XCTAssertEqual(location.siteAssessment, expected)
            let data = try JSONEncoder().encode(location)
            let payload = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            switch expected {
            case .unavailable: XCTAssertNil(payload["siteAssessment"])
            case .empty: XCTAssertTrue(payload["siteAssessment"] is NSNull)
            case .available:
                let nested = try XCTUnwrap(payload["siteAssessment"] as? [String: Any])
                XCTAssertEqual(nested["lighting"] as? String, "Morning")
                XCTAssertTrue(nested["power"] is NSNull)
            }
        }
    }

    func testCreateResponsePreservesSaveFields() throws {
        let json = """
        {"userSave":{"id":7,"userId":8,"locationId":1,"tags":["scout"],
         "isFavorite":true,"caption":"Stored","personalRating":4,
         "location":{"id":1,"name":"Spot","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"}}}
        """
        let location = try JSONDecoder().decode(CreateLocationResponse.self, from: Data(json.utf8))
            .userSave.unwrappedLocation
        XCTAssertEqual(location.userSaveId, 7)
        XCTAssertEqual(location.tags, ["scout"])
        XCTAssertEqual(location.isFavorite, true)
        XCTAssertEqual(location.caption, "Stored")
        XCTAssertEqual(location.personalRating, 4)
    }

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
        edit.details = ""
        edit.indoorOutdoor = ""
        edit.tagsText = ""
        edit.isFavorite = false
        let payload = try encodedPayload(edit.makeUpdateRequest())
        XCTAssertTrue(payload["productionNotes"] is NSNull)
        XCTAssertTrue(payload["parking"] is NSNull)
        XCTAssertTrue(payload["details"] is NSNull)
        XCTAssertTrue(payload["indoorOutdoor"] is NSNull)
        XCTAssertEqual(payload["tags"] as? [String], [])
        XCTAssertEqual(payload["isFavorite"] as? Bool, false)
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
        edit.details = ""
        XCTAssertTrue(try encodedPayload(edit.makeUpdateRequest()).isEmpty)

        edit.productionNotes = "New notes"
        edit.entryPoint = "Side gate"
        edit.parking = "Street"
        edit.access = "Open"
        edit.details = "Quiet location"
        let payload = try encodedPayload(edit.makeUpdateRequest())
        XCTAssertEqual(payload["productionNotes"] as? String, "New notes")
        XCTAssertEqual(payload["entryPoint"] as? String, "Side gate")
        XCTAssertEqual(payload["parking"] as? String, "Street")
        XCTAssertEqual(payload["access"] as? String, "Open")
        XCTAssertEqual(payload["details"] as? String, "Quiet location")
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
        XCTAssertNil(edit.makeUpdateRequest().expectedVisibilityPolicy)

        edit.visibility = .private
        let payload = try encodedPayload(edit.makeUpdateRequest())

        XCTAssertEqual(location.visibilityVersion, 7)
        XCTAssertEqual(payload["expectedVisibilityVersion"] as? Int, 7)
        XCTAssertEqual(payload["expectedUserSaveId"] as? Int, 201)
        XCTAssertEqual(payload["visibility"] as? String, "private")
        XCTAssertNil(payload["expectedVisibilityPolicy"])
    }

    func testPolicyFenceEncodesAlongsideSaveIdentityAndVersion() throws {
        for (policy, wireValue) in [
            (LocationVisibilityPolicy.peopleIFollow, "people_i_follow"),
            (.followers, "followers"),
            (.approvedFollowers, "approved_followers")
        ] {
            var request = UpdateLocationRequest()
            request.visibility = .following
            request.expectedVisibilityVersion = 7
            request.expectedUserSaveId = 201
            request.expectedVisibilityPolicy = policy

            let data = try JSONEncoder().encode(request)
            let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            XCTAssertEqual(Set(payload.keys), Set([
                "visibility", "expectedVisibilityVersion", "expectedUserSaveId", "expectedVisibilityPolicy"
            ]))
            XCTAssertEqual(payload["visibility"] as? String, "following")
            XCTAssertEqual(payload["expectedVisibilityVersion"] as? Int, 7)
            XCTAssertEqual(payload["expectedUserSaveId"] as? Int, 201)
            XCTAssertEqual(payload["expectedVisibilityPolicy"] as? String, wireValue)
            XCTAssertEqual(try JSONDecoder().decode(UpdateLocationRequest.self, from: data).expectedVisibilityPolicy, policy)
        }
    }

    func testUnknownPolicyFenceCannotDecodeAsAConfirmedPolicy() throws {
        let data = Data(#"{"visibility":"following","expectedVisibilityVersion":7,"expectedUserSaveId":201,"expectedVisibilityPolicy":"future_policy"}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(UpdateLocationRequest.self, from: data))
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
