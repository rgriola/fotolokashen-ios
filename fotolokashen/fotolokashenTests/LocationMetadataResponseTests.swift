@testable import fotolokashen
import Foundation
import XCTest

nonisolated final class LocationMetadataResponseTests: XCTestCase {
    func testCreateResponseDecodesAndRoundTripsWebLocationMetadata() throws {
        let json = """
        {"userSave":{"id":7,"userId":8,"locationId":1,"tags":["scout"],"isFavorite":false,
         "location":{"id":1,"name":"Spot","address":"Street","lat":1,"lng":2,
          "createdAt":"2026-01-01T00:00:00Z","details":"Location details",
          "productionNotes":"Production notes","entryPoint":"North entrance","parking":"Garage",
          "access":"Key required","indoorOutdoor":"indoor","isPermanent":false,
          "contactPerson":"Manager","contactPhone":"01234","operatingHours":"9 AM to 5 PM",
          "permitRequired":false,"permitCost":0,"restrictions":"No overnight access",
          "siteAssessment":{"lighting":"Morning"}}}}
        """
        let response = try JSONDecoder().decode(CreateLocationResponse.self, from: Data(json.utf8))
        let location = response.userSave.unwrappedLocation
        assertWebMetadata(location)
        XCTAssertEqual(location.tags, ["scout"])
        XCTAssertEqual(location.isFavorite, false)

        let roundTripped = try JSONDecoder().decode(Location.self, from: JSONEncoder().encode(location))
        assertWebMetadata(roundTripped)
        XCTAssertEqual(roundTripped.tags, ["scout"])
        XCTAssertEqual(roundTripped.isFavorite, false)
    }

    func testUpdateResponsePreservesAssessmentOmissionNullAndObject() throws {
        let cases: [(String, SiteAssessmentAvailability)] = [
            ("", .unavailable),
            (#","siteAssessment":null"#, .empty),
            (#","siteAssessment":{"lighting":"Morning"}"#, .available(SiteAssessment(lighting: "Morning")))
        ]

        for (field, expected) in cases {
            let json = #"{"location":{"id":1,"name":"Spot","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"\#(field)}}"#
            let response = try JSONDecoder().decode(UpdateLocationResponse.self, from: Data(json.utf8))
            XCTAssertEqual(response.location.siteAssessment, expected)

            let roundTripped = try JSONDecoder().decode(
                Location.self,
                from: JSONEncoder().encode(response.location)
            )
            XCTAssertEqual(roundTripped.siteAssessment, expected)
        }
    }

    private func assertWebMetadata(_ location: Location, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(location.details, "Location details", file: file, line: line)
        XCTAssertEqual(location.productionNotes, "Production notes", file: file, line: line)
        XCTAssertEqual(location.entryPoint, "North entrance", file: file, line: line)
        XCTAssertEqual(location.parking, "Garage", file: file, line: line)
        XCTAssertEqual(location.access, "Key required", file: file, line: line)
        XCTAssertEqual(location.indoorOutdoor, "indoor", file: file, line: line)
        XCTAssertEqual(location.isPermanent, false, file: file, line: line)
        XCTAssertEqual(location.contactPerson, "Manager", file: file, line: line)
        XCTAssertEqual(location.contactPhone, "01234", file: file, line: line)
        XCTAssertEqual(location.operatingHours, "9 AM to 5 PM", file: file, line: line)
        XCTAssertEqual(location.permitRequired, false, file: file, line: line)
        XCTAssertEqual(location.permitCost, 0, file: file, line: line)
        XCTAssertEqual(location.restrictions, "No overnight access", file: file, line: line)
        XCTAssertEqual(location.siteAssessment, .available(SiteAssessment(lighting: "Morning")), file: file, line: line)
    }
}
