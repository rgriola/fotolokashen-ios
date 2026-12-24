@testable import fotolokashen
import Foundation
import XCTest

nonisolated final class LocationCreateRequestTests: XCTestCase {
    @MainActor
    func testCreateUsesSeparateGeocodedStreetAndNumber() throws {
        let address = GeocodedAddress(
            placeId: "place-1", formattedAddress: "30 Hudson Yards, New York, NY",
            streetNumber: "30", street: "Hudson Yards", city: "New York",
            state: "NY", zipcode: "10001"
        )
        let date = try XCTUnwrap(ProductionDate.parse("2026-12-23"))
        let request = LocationService.makeCreateRequest(
            name: "Spot", type: "BROLL", latitude: 40.7, longitude: -73.9,
            geocodedAddress: address, details: "Notes", productionDate: date
        )
        let payload = try encodedPayload(request)

        XCTAssertEqual(payload["street"] as? String, "Hudson Yards")
        XCTAssertEqual(payload["number"] as? String, "30")
        XCTAssertEqual(payload["address"] as? String, address.formattedAddress)
        XCTAssertEqual(payload["placeId"] as? String, "place-1")
        XCTAssertEqual(payload["city"] as? String, "New York")
        XCTAssertEqual(payload["state"] as? String, "NY")
        XCTAssertEqual(payload["zipcode"] as? String, "10001")
        XCTAssertEqual(payload["lat"] as? Double, 40.7)
        XCTAssertEqual(payload["lng"] as? Double, -73.9)
        XCTAssertEqual(payload["productionDate"] as? String, "2026-12-23")
        XCTAssertEqual(payload["details"] as? String, "Notes")
    }

    @MainActor
    func testCreatePreservesPartialGeocodedComponents() throws {
        for (number, street) in [("12", nil), (nil, "Broadway"), (nil, nil)] as [(String?, String?)] {
            let address = GeocodedAddress(
                placeId: "place-1", formattedAddress: "Approximate address",
                streetNumber: number, street: street, city: nil, state: nil, zipcode: nil
            )
            let request = LocationService.makeCreateRequest(
                name: "Spot", type: "OTHER", latitude: 1, longitude: 2,
                geocodedAddress: address, details: nil, productionDate: nil
            )
            let payload = try encodedPayload(request)
            XCTAssertEqual(payload["number"] as? String, number)
            XCTAssertEqual(payload["street"] as? String, street)
            XCTAssertNil(payload["productionDate"])
        }
    }

    @MainActor
    func testCreateOptionalFlagsPreserveFalseAndOmission() throws {
        let address = GeocodedAddress(
            placeId: "place-1", formattedAddress: "Street", streetNumber: nil,
            street: nil, city: nil, state: nil, zipcode: nil
        )
        var request = LocationService.makeCreateRequest(
            name: "Spot", type: "OTHER", latitude: 1, longitude: 2,
            geocodedAddress: address, details: nil, productionDate: nil
        )
        let omitted = try encodedPayload(request)
        for field in [
            "productionDate", "details", "productionNotes", "entryPoint", "parking", "access",
            "indoorOutdoor", "operatingHours", "contactPerson", "contactPhone", "permitRequired",
            "permitCost", "restrictions", "tags", "isFavorite", "isPermanent", "siteAssessment"
        ] {
            XCTAssertNil(omitted[field], field)
        }

        request.isFavorite = false
        request.isPermanent = false
        let explicit = try encodedPayload(request)
        XCTAssertEqual(explicit["isFavorite"] as? Bool, false)
        XCTAssertEqual(explicit["isPermanent"] as? Bool, false)

        request.isFavorite = true
        request.isPermanent = true
        let enabled = try encodedPayload(request)
        XCTAssertEqual(enabled["isFavorite"] as? Bool, true)
        XCTAssertEqual(enabled["isPermanent"] as? Bool, true)
    }

    @MainActor
    func testCreateEncodesOptionalWebMetadataAndOmitsUnsetFields() throws {
        let address = GeocodedAddress(
            placeId: "place-1", formattedAddress: "12 Main St, New York, NY",
            streetNumber: "12", street: "Main St", city: "New York", state: "NY", zipcode: "10001"
        )
        var request = LocationService.makeCreateRequest(
            name: "Spot", type: "BROLL", latitude: 1, longitude: 2,
            geocodedAddress: address, details: "Location details", productionDate: nil
        )
        request.productionNotes = "Production notes"
        request.entryPoint = "North entrance"
        request.parking = "Garage"
        request.access = "Key required"
        request.indoorOutdoor = "indoor"
        request.operatingHours = "9 AM to 5 PM"
        request.contactPerson = "Alex"
        request.contactPhone = "01234"
        request.permitRequired = false
        request.permitCost = 0
        request.restrictions = "No overnight access"
        request.tags = ["scout"]
        request.isFavorite = false
        request.isPermanent = false
        request.siteAssessment = SiteAssessment(lighting: "Morning")

        let payload = try encodedPayload(request)
        XCTAssertEqual(payload["productionNotes"] as? String, "Production notes")
        XCTAssertEqual(payload["entryPoint"] as? String, "North entrance")
        XCTAssertEqual(payload["parking"] as? String, "Garage")
        XCTAssertEqual(payload["access"] as? String, "Key required")
        XCTAssertEqual(payload["indoorOutdoor"] as? String, "indoor")
        XCTAssertEqual(payload["operatingHours"] as? String, "9 AM to 5 PM")
        XCTAssertEqual(payload["contactPerson"] as? String, "Alex")
        XCTAssertEqual(payload["contactPhone"] as? String, "01234")
        XCTAssertEqual(payload["permitRequired"] as? Bool, false)
        XCTAssertEqual(payload["permitCost"] as? Double, 0)
        XCTAssertEqual(payload["restrictions"] as? String, "No overnight access")
        XCTAssertEqual(payload["tags"] as? [String], ["scout"])
        XCTAssertEqual(payload["isFavorite"] as? Bool, false)
        XCTAssertEqual(payload["isPermanent"] as? Bool, false)
        XCTAssertEqual((payload["siteAssessment"] as? [String: Any])?["lighting"] as? String, "Morning")
    }

    private func encodedPayload(_ request: CreateLocationRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
