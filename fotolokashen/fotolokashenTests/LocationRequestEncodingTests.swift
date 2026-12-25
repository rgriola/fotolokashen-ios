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

    private func encodedPayload(_ request: UpdateLocationRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
