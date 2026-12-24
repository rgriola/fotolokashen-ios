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
        XCTAssertNil(omitted["isFavorite"])
        XCTAssertNil(omitted["isPermanent"])
        XCTAssertNil(omitted["siteAssessment"])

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

    private func encodedPayload(_ request: CreateLocationRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
