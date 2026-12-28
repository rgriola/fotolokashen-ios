@testable import fotolokashen
import Foundation
import Testing

@Suite("Location detail metadata")
struct LocationDetailMetadataTests: LocationDetailTestFixtures {
    @Test("Owner detail replaces stale list contacts and assessment with server redactions")
    @MainActor
    func ownerDetailUsesFreshAuthorizedProjection() throws {
        let initialLocation = try decodedLocation(
            id: 911,
            contactPerson: "Stale list contact",
            contactPhone: "555-0100",
            assessment: ["lighting": "Stale assessment"],
            userSaveID: 912
        )
        let viewModel = LocationDetailViewModel(
            location: initialLocation,
            mode: .owner,
            repository: LocationRepository()
        )
        let request = try #require(viewModel.beginUserSaveDetailsRequest())
        let redactedLocation = try decodedLocation(
            id: 911,
            contactPerson: NSNull(),
            contactPhone: NSNull(),
            assessment: nil,
            userSaveID: 912
        )
        let response = UserSaveWithLocation(
            id: 912,
            userId: 913,
            locationId: 911,
            location: redactedLocation,
            savedAt: nil,
            color: nil,
            isFavorite: nil,
            personalRating: nil,
            caption: nil,
            tags: ["authorized tag"],
            visibility: .public
        )

        #expect(viewModel.completeUserSaveDetails(response, for: request))
        #expect(viewModel.currentLocation.contactPerson == nil)
        #expect(viewModel.currentLocation.contactPhone == nil)
        #expect(viewModel.currentLocation.siteAssessment == .unavailable)
        #expect(viewModel.currentLocation.tags == ["authorized tag"])
        let fields = LocationDetailMetadata(
            location: viewModel.currentLocation,
            includesOwnerFields: true
        ).sections.flatMap(\.fields)
        #expect(!fields.contains { $0.label == "Contact Person" })
        #expect(!fields.contains { $0.label == "Contact Phone" })
        #expect(!fields.contains { $0.label == "Lighting" })
    }

    @Test("Detail metadata groups web fields and never projects retired save fields")
    @MainActor
    func detailMetadataGroupsFieldsWithoutCaptionOrPersonalRating() throws {
        var location = try decodedLocation(
            id: 914,
            contactPerson: "Authorized contact",
            contactPhone: "555-0111",
            assessment: [
                "lighting": "Morning",
                "power": "Available",
                "facilities": "Restrooms",
                "camera": "Camera team access",
                "lodging": "Nearby"
            ],
            extra: [
                "indoorOutdoor": "indoor",
                "productionDate": "2026-12-10",
                "productionNotes": "Production notes",
                "bestTimeOfDay": "Morning",
                "entryPoint": "North door",
                "parking": "Garage",
                "access": "Key required",
                "operatingHours": "9 AM to 5 PM",
                "permitRequired": false,
                "permitCost": 25,
                "restrictions": "No overnight access",
                "details": "Legacy location details"
            ]
        )
        location.personalRating = 5
        location.caption = "Retired location caption"
        location.tags = ["scout", "interview"]

        let sections = LocationDetailMetadata(location: location, includesOwnerFields: true).sections
        #expect(sections.map(\.title) == [
            "Production", "Location", "Environment", "Site Assessment", "Access & Facilities", "Contacts & Permits"
        ])
        #expect(sections.first?.fields.map(\.label) == ["Production Date", "Production Notes", "Tags"])
        let fields = sections.flatMap(\.fields)
        let displayedLabels = fields.map(\.label)
        #expect(displayedLabels.contains("Production Notes"))
        #expect(!displayedLabels.contains("Location Details"))
        #expect(!fields.contains { $0.value == "Legacy location details" })
        #expect(location.details == "Legacy location details")
        #expect(displayedLabels.contains("Tags"))
        #expect(displayedLabels.contains("Best Time of Day"))
        #expect(displayedLabels.contains("Camera Department"))
        #expect(displayedLabels.contains("Contact Person"))
        #expect(displayedLabels.contains("Permit Required"))
        #expect(fields.first { $0.label == "Permit Required" }?.value == "No")
        #expect(!displayedLabels.contains("Caption"))
        #expect(!displayedLabels.contains("Personal Rating"))
        #expect(!fields.contains { $0.value == "Retired location caption" || $0.value == "5" })
        #expect(LocationDetailMetadata(location: location, includesOwnerFields: false).sections.isEmpty)
    }

    @Test("Dialable phone values preserve display text and produce canonical tel URLs")
    func validatedPhoneURLs() throws {
        let accepted: [(String, String)] = [
            ("5550100", "5550100"),
            ("555-0100", "5550100"),
            ("212-555-0123", "2125550123"),
            ("1 212 555-0123", "12125550123"),
            ("+44 20 7946 0958", "+442079460958"),
            ("+1 (212) 555-0123", "+12125550123"),
            ("212.555.0123", "2125550123"),
            ("212-555-0123", "2125550123"),
            ("+123456789012345", "+123456789012345")
        ]
        for (input, canonical) in accepted {
            let phone = try #require(ValidatedPhoneNumber(input))
            #expect(phone.originalValue == input)
            #expect(phone.canonicalValue == canonical)
            #expect(phone.telephoneURL?.absoluteString == "tel:\(canonical)")
        }

        let rejected = [
            "", "123456", "1234567890123456", "555-0100 ext 4",
            "5550100;ext=4", "5550100?x=1", "5550100\n", "１２３４５６７",
            "1+2125550123", "++2125550123", "+1+2125550123", "+ 12125550123",
            "(2125550123", "212)5550123", "((212))5550123", "abc2125550123",
            "555--0100", "555..0100", "555-.0100", "555-0100 - 555-0101",
            "555-0100-555-0101"
        ]
        for input in rejected {
            #expect(ValidatedPhoneNumber(input) == nil, "Unexpectedly accepted: \(input)")
        }
    }

    @Test("Owner identity rows use fresh authorized dates and place ID")
    @MainActor
    func ownerIdentityRowsUseFreshAuthorizedProjection() throws {
        let cachedLocation = Location(
            id: 915,
            name: "Cached location",
            address: "Old address",
            latitude: 40.7,
            longitude: -73.9,
            type: "BROLL",
            placeId: "stale-place-id",
            createdAt: "2025-01-01T00:00:00Z",
            photosCount: nil,
            thumbnailUrl: nil,
            userSaveId: 916,
            lastModifiedAt: "2025-01-03T00:00:00Z",
            savedAt: "2025-01-02T00:00:00Z"
        )
        var authorizedLocation = try decodedLocation(
            id: 915,
            contactPerson: nil,
            contactPhone: nil,
            assessment: nil,
            userSaveID: 916,
            extra: [
                "createdAt": "2026-04-05T06:07:08.123Z",
                "lastModifiedAt": "2026-06-07T08:09:10Z",
                "placeId": "authorized-place-id"
            ]
        )
        authorizedLocation.savedAt = "2026-05-06T07:08:09.456Z"

        let viewModel = LocationDetailViewModel(
            location: cachedLocation,
            mode: .owner,
            repository: LocationRepository()
        )
        let request = try #require(viewModel.beginUserSaveDetailsRequest())
        let response = UserSaveWithLocation(
            id: 916,
            userId: 917,
            locationId: 915,
            location: authorizedLocation,
            savedAt: authorizedLocation.savedAt,
            color: nil,
            isFavorite: nil,
            personalRating: nil,
            caption: nil,
            tags: nil,
            visibility: .public
        )

        #expect(viewModel.completeUserSaveDetails(response, for: request))
        let fields = LocationDetailMetadata(
            location: viewModel.currentLocation,
            includesOwnerFields: true
        ).sections.flatMap(\.fields)
        let values = Dictionary(uniqueKeysWithValues: fields.map { ($0.label, $0.value) })

        #expect(values["Created"] == expectedLocalizedTimestamp("2026-04-05T06:07:08.123Z"))
        #expect(values["Last Modified"] == expectedLocalizedTimestamp("2026-06-07T08:09:10Z"))
        #expect(values["Saved"] == expectedLocalizedTimestamp("2026-05-06T07:08:09.456Z"))
        #expect(values["Place ID"] == "authorized-place-id")
        #expect(!fields.contains { $0.value == "stale-place-id" })
    }

    @Test("Owner identity rows omit absent or invalid optional values")
    @MainActor
    func ownerIdentityRowsOmitMissingAndInvalidValues() throws {
        let location = try decodedLocation(
            id: 918,
            contactPerson: nil,
            contactPhone: nil,
            assessment: nil,
            extra: [
                "createdAt": "not-a-timestamp",
                "lastModifiedAt": "2026-02-31T12:00:00Z",
                "placeId": " \n "
            ]
        )
        let fields = LocationDetailMetadata(location: location, includesOwnerFields: true)
            .sections.flatMap(\.fields)

        #expect(!fields.contains { ["Created", "Last Modified", "Saved", "Place ID"].contains($0.label) })
        #expect(!fields.contains { $0.value == "not-a-timestamp" || $0.value == "2026-02-31T12:00:00Z" })
        #expect(LocationDetailTimestamp.display("2026-01-01T12:00:00Z trailing text") == nil)
    }

}
