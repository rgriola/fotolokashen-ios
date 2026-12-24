import CoreLocation
@testable import fotolokashen
import Foundation
import XCTest

/// Regression coverage for production dates as calendar days rather than instants.
final class ProductionDateCreateFlowTests: XCTestCase {
    @MainActor
    func testCreateFlowCanonicalizesProductionDateAndBuildsCreateRequest() throws {
        let date = try XCTUnwrap(ProfileDate.calendar.date(from: DateComponents(
            year: 2026,
            month: 12,
            day: 31
        )))
        let productionDateString = ProductionDate.canonical(date)

        let request = CreateLocationRequest(
            placeId: "place-1",
            name: "Test Spot",
            address: "123 Main St",
            latitude: 40.7,
            longitude: -74.0,
            type: "BROLL",
            notes: nil,
            rating: nil,
            productionDate: productionDateString,
            details: nil,
            street: nil,
            city: nil,
            state: nil,
            zipcode: nil
        )

        let payload = try ProductionDateTestSupport.jsonObject(from: request)

        XCTAssertEqual(productionDateString, "2026-12-31")
        XCTAssertEqual(payload["productionDate"] as? String, "2026-12-31")
    }

    @MainActor
    func testCreateProductionDateToggleSeedsAndClearsDefault() {
        let viewModel = CreateLocationViewModel(photoLocation: CLLocation(latitude: 40.7, longitude: -74.0))

        XCTAssertNil(viewModel.productionDate)
        viewModel.didChangeHasProductionDate(true)
        XCTAssertNotNil(viewModel.productionDate)
        let seededDate = viewModel.productionDate
        viewModel.didChangeHasProductionDate(true)
        XCTAssertEqual(viewModel.productionDate, seededDate)

        viewModel.didChangeHasProductionDate(false)
        XCTAssertNil(viewModel.productionDate)
    }
}

final class ProductionDateDecodingTests: XCTestCase {
    func testTodayUsesTheCalendarDayInTheSuppliedTimeZoneAtYearBoundaries() throws {
        let cases = [
            TimeZoneDayCase(
                instant: "2026-01-01T00:30:00Z",
                timeZone: "Pacific/Kiritimati",
                expectedDay: "2026-01-01"
            ),
            TimeZoneDayCase(
                instant: "2026-01-01T00:30:00Z",
                timeZone: "America/Los_Angeles",
                expectedDay: "2025-12-31"
            ),
            TimeZoneDayCase(
                instant: "2026-01-01T10:30:00Z",
                timeZone: "Pacific/Kiritimati",
                expectedDay: "2026-01-02"
            ),
            TimeZoneDayCase(
                instant: "2026-01-01T10:30:00Z",
                timeZone: "America/Los_Angeles",
                expectedDay: "2026-01-01"
            )
        ]

        for testCase in cases {
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: testCase.instant))
            let timeZone = try XCTUnwrap(TimeZone(identifier: testCase.timeZone))

            XCTAssertEqual(
                ProductionDateTestSupport.writtenDay(
                    ProductionDate.today(now: now, timeZone: timeZone)
                ),
                testCase.expectedDay,
                "\(testCase.instant) in \(testCase.timeZone)"
            )
        }
    }

    func testAPICreatedLocationHydratesISOProductionDateWithFractionalSeconds() throws {
        let json = """
        {
          "userSave": {
            "id": 11, "userId": 12, "locationId": 13,
            "location": {
              "id": 13, "name": "New Year Spot", "lat": 1, "lng": 2,
              "createdAt": "2026-01-01T00:00:00Z",
              "productionDate": "2026-01-01T00:00:00.123Z"
            }
          }
        }
        """
        let response = try ProductionDateTestSupport.apiDecoder().decode(
            CreateLocationResponse.self,
            from: Data(json.utf8)
        )
        let location = response.userSave.unwrappedLocation

        XCTAssertEqual(ProductionDateTestSupport.writtenDay(location.productionDate), "2026-01-01")
    }

    func testAPIProductionTimestampsHydrateWrittenCalendarDayRegardlessOfOffset() throws {
        let cases = [
            TimestampDayCase(timestamp: "2026-01-01T00:00:00Z", expectedDay: "2026-01-01"),
            TimestampDayCase(timestamp: "2026-01-01T00:00:00.123Z", expectedDay: "2026-01-01"),
            TimestampDayCase(timestamp: "2026-12-31T00:00:00.000Z", expectedDay: "2026-12-31"),
            TimestampDayCase(timestamp: "2026-01-01T00:30:00.123+14:00", expectedDay: "2026-01-01"),
            TimestampDayCase(timestamp: "2026-01-01T23:30:00.123-08:00", expectedDay: "2026-01-01"),
            TimestampDayCase(timestamp: "2026-12-31T23:30:00.123-08:00", expectedDay: "2026-12-31")
        ]

        for testCase in cases {
            let location = try ProductionDateTestSupport.decodeLocation(
                productionDate: testCase.timestamp
            )
            XCTAssertEqual(
                ProductionDateTestSupport.writtenDay(location.productionDate),
                testCase.expectedDay,
                testCase.timestamp
            )
        }
    }

    func testProductionDateAcceptsDateOnlyAndRejectsInvalidValues() throws {
        let dateOnly = try ProductionDateTestSupport.decodeLocation(productionDate: "2026-12-31")
        XCTAssertEqual(ProductionDateTestSupport.writtenDay(dateOnly.productionDate), "2026-12-31")

        let invalidValues = [
            "2026-02-29",
            "2026-13-31",
            "2026-12-31T",
            "2026-12-31T00:00:00",
            "2026-12-31T24:00:00Z",
            "2026-12-31junk"
        ]

        for invalid in invalidValues {
            XCTAssertThrowsError(
                try ProductionDateTestSupport.decodeLocation(productionDate: invalid),
                invalid
            )
        }
    }

    func testLocationReencodesTimestampAndDateOnlyProductionDatesAsCanonicalDays() throws {
        let cases = [
            TimestampDayCase(timestamp: "2026-12-31T23:59:59.987Z", expectedDay: "2026-12-31"),
            TimestampDayCase(timestamp: "2026-12-31", expectedDay: "2026-12-31")
        ]

        for testCase in cases {
            let location = try ProductionDateTestSupport.decodeLocation(
                productionDate: testCase.timestamp
            )
            let payload = try ProductionDateTestSupport.jsonObject(from: location)

            XCTAssertEqual(
                payload["productionDate"] as? String,
                testCase.expectedDay,
                testCase.timestamp
            )
            XCTAssertEqual(
                payload["createdAt"] as? String,
                "2026-01-01T00:00:00Z",
                testCase.timestamp
            )
        }
    }

    func testUnrelatedCreatedAtDecodingRemainsUnchanged() throws {
        let json = """
        {
          "id": 13, "name": "Existing Spot", "lat": 1, "lng": 2,
          "createdAt": "2026-12-31T23:30:00.123-08:00",
          "productionDate": "2026-12-31T23:30:00.123-08:00"
        }
        """
        let location = try ProductionDateTestSupport.apiDecoder().decode(
            Location.self,
            from: Data(json.utf8)
        )

        XCTAssertEqual(location.createdAt, "2026-12-31T23:30:00.123-08:00")
        XCTAssertEqual(ProductionDateTestSupport.writtenDay(location.productionDate), "2026-12-31")
    }
}

final class ProductionDateUpdateRequestTests: XCTestCase {
    func testUpdateRequestProductionDateOmissionSetClearAndReassignment() throws {
        var request = UpdateLocationRequest()
        var payload = try ProductionDateTestSupport.jsonObject(from: request)
        XCTAssertNil(payload["productionDate"], "An unchanged date must be omitted")

        request.productionDate = "2026-02-03"
        payload = try ProductionDateTestSupport.jsonObject(from: request)
        XCTAssertEqual(payload["productionDate"] as? String, "2026-02-03")
        XCTAssertNil(payload["notes"])
        XCTAssertNil(payload["details"])
        XCTAssertNil(payload["tags"])

        request.clearProductionDate()
        payload = try ProductionDateTestSupport.jsonObject(from: request)
        XCTAssertTrue(payload["productionDate"] is NSNull, "Clearing must encode explicit JSON null")
        XCTAssertNil(payload["notes"])
        XCTAssertNil(payload["details"])
        XCTAssertNil(payload["tags"])

        request.productionDate = "2026-03-04"
        payload = try ProductionDateTestSupport.jsonObject(from: request)
        XCTAssertEqual(payload["productionDate"] as? String, "2026-03-04")
        XCTAssertNil(payload["notes"])
        XCTAssertNil(payload["details"])
        XCTAssertNil(payload["tags"])
    }

    private func assertPayload(
        of request: UpdateLocationRequest,
        equals expected: [String: Any],
        _ message: String = ""
    ) throws {
        let payload = try ProductionDateTestSupport.jsonObject(from: request)
        XCTAssertTrue(payload["details"] is NSNull, "Details must remain an explicit JSON null. \(message)")
        XCTAssertTrue(NSDictionary(dictionary: payload).isEqual(to: expected), message)
    }

    func testDecodedUpdateRequestPreservesProductionDateStateAndOtherFields() throws {
        let cases = [
            UpdateDateFieldCase(dateField: "", date: nil, clear: false),
            UpdateDateFieldCase(dateField: #","productionDate":null"#, date: nil, clear: true),
            UpdateDateFieldCase(
                dateField: #","productionDate":"2026-02-03""#,
                date: "2026-02-03",
                clear: false
            )
        ]
        let fields = """
        {"name":"Spot","notes":null,"rating":4.5,"type":"BROLL",
         "productionNotes":"Notes","entryPoint":"Gate","parking":"Street","access":"Open",
         "indoorOutdoor":"OUTDOOR","isPermanent":false,"details":null,
         "street":"Main","number":"123","city":"Town","state":"NY","zipcode":"10001",
         "tags":["scout"],"isFavorite":false,"personalRating":3.5,"color":null,
         "visibility":"private","expectedVisibilityVersion":7,"expectedUserSaveId":42
        """
        let expectedFields: [String: Any] = [
            "name": "Spot", "rating": 4.5, "type": "BROLL", "productionNotes": "Notes",
            "entryPoint": "Gate", "parking": "Street", "access": "Open",
            "indoorOutdoor": "OUTDOOR", "isPermanent": false, "details": NSNull(),
            "street": "Main", "number": "123",
            "city": "Town", "state": "NY", "zipcode": "10001", "tags": ["scout"],
            "isFavorite": false, "personalRating": 3.5, "visibility": "private",
            "expectedVisibilityVersion": 7, "expectedUserSaveId": 42
        ]

        for testCase in cases {
            let json = fields + testCase.dateField + "}"
            var request = try JSONDecoder().decode(
                UpdateLocationRequest.self,
                from: Data(json.utf8)
            )
            XCTAssertEqual(request.productionDate, testCase.date, json)
            XCTAssertEqual(request.shouldClearProductionDate, testCase.clear, json)

            var expected = expectedFields
            if testCase.clear {
                expected["productionDate"] = NSNull()
            } else if let date = testCase.date {
                expected["productionDate"] = date
            }
            try assertPayload(of: request, equals: expected, json)

            if testCase.clear {
                request.productionDate = "2026-03-04"
                expected["productionDate"] = "2026-03-04"
                XCTAssertFalse(request.shouldClearProductionDate)
                try assertPayload(of: request, equals: expected)
            }
        }
    }
}

final class ProductionDateEditFlowTests: XCTestCase {
    @MainActor
    func testEditHydratesExistingProductionDateAndOmitsItUntilChanged() throws {
        let location = try ProductionDateTestSupport.decodeLocation(
            productionDate: "2026-01-01T00:00:00.123Z"
        )
        let viewModel = EditLocationViewModel(location: location)

        XCTAssertTrue(viewModel.hasProductionDate)
        let unchangedPayload = try ProductionDateTestSupport.jsonObject(
            from: viewModel.makeUpdateRequest()
        )
        XCTAssertNil(unchangedPayload["productionDate"], "An unchanged date must not be sent")
        XCTAssertNil(unchangedPayload["notes"])
        XCTAssertNil(unchangedPayload["details"])
        XCTAssertNil(unchangedPayload["tags"])
        XCTAssertNil(unchangedPayload["isFavorite"], "An unchanged favorite must not be sent")
        XCTAssertNil(unchangedPayload["visibility"])

        viewModel.productionDate = try XCTUnwrap(ProfileDate.calendar.date(from: DateComponents(
            year: 2026,
            month: 2,
            day: 3
        )))
        let setPayload = try ProductionDateTestSupport.jsonObject(
            from: viewModel.makeUpdateRequest()
        )
        XCTAssertEqual(setPayload["productionDate"] as? String, "2026-02-03")
        XCTAssertNil(setPayload["notes"])
        XCTAssertNil(setPayload["details"])
        XCTAssertNil(setPayload["tags"])

        viewModel.hasProductionDate = false
        let clearedPayload = try ProductionDateTestSupport.jsonObject(
            from: viewModel.makeUpdateRequest()
        )
        XCTAssertTrue(
            clearedPayload["productionDate"] is NSNull,
            "Clearing must send explicit JSON null"
        )
        XCTAssertNil(clearedPayload["notes"])
        XCTAssertNil(clearedPayload["details"])
        XCTAssertNil(clearedPayload["tags"])

        viewModel.hasProductionDate = true
        viewModel.productionDate = try XCTUnwrap(ProfileDate.calendar.date(from: DateComponents(
            year: 2026,
            month: 3,
            day: 4
        )))
        let reassignedPayload = try ProductionDateTestSupport.jsonObject(
            from: viewModel.makeUpdateRequest()
        )
        XCTAssertEqual(reassignedPayload["productionDate"] as? String, "2026-03-04")
        XCTAssertNil(reassignedPayload["notes"])
        XCTAssertNil(reassignedPayload["details"])
        XCTAssertNil(reassignedPayload["tags"])
    }

    @MainActor
    func testEditSerializesCanonicalGregorianDayAcrossYearBoundary() throws {
        let cases = [
            EditDateCase(year: 2026, month: 1, day: 1, expected: "2026-01-01"),
            EditDateCase(year: 2025, month: 12, day: 31, expected: "2025-12-31")
        ]

        for testCase in cases {
            let date = try XCTUnwrap(ProfileDate.calendar.date(from: DateComponents(
                year: testCase.year,
                month: testCase.month,
                day: testCase.day
            )))
            let location = ProductionDateTestSupport.makeLocation(productionDate: nil)
            let viewModel = EditLocationViewModel(location: location)
            viewModel.hasProductionDate = true
            viewModel.productionDate = date

            let payload = try ProductionDateTestSupport.jsonObject(
                from: viewModel.makeUpdateRequest()
            )
            XCTAssertEqual(
                payload["productionDate"] as? String,
                testCase.expected,
                "\(testCase.year)-\(testCase.month)-\(testCase.day)"
            )
        }
    }
}

private struct TimeZoneDayCase {
    let instant: String
    let timeZone: String
    let expectedDay: String
}

private struct TimestampDayCase {
    let timestamp: String
    let expectedDay: String
}

private struct UpdateDateFieldCase {
    let dateField: String
    let date: String?
    let clear: Bool
}

private struct EditDateCase {
    let year: Int
    let month: Int
    let day: Int
    let expected: String
}

private enum ProductionDateTestSupport {
    static func apiDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    static func decodeLocation(productionDate: String) throws -> Location {
        let json = """
        {
          "id": 13, "name": "Existing Spot", "lat": 1, "lng": 2,
          "createdAt": "2026-01-01T00:00:00Z",
          "productionDate": "\(productionDate)"
        }
        """
        return try apiDecoder().decode(Location.self, from: Data(json.utf8))
    }

    @MainActor
    static func makeLocation(productionDate: Date?) -> Location {
        Location(
            id: 13,
            name: "Existing Spot",
            address: "123 Main St",
            latitude: 1,
            longitude: 2,
            type: "BROLL",
            createdAt: "2026-01-01T00:00:00Z",
            photosCount: 0,
            thumbnailUrl: nil,
            productionDate: productionDate
        )
    }

    static func writtenDay(_ date: Date?) -> String? {
        guard let date else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        guard let year = components.year, let month = components.month, let day = components.day else {
            return nil
        }
        return String(format: "%04d-%02d-%02d", year, month, day)
    }

    static func jsonObject<T: Encodable>(from value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
