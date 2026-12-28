@testable import fotolokashen
import Foundation
import XCTest

@MainActor
private final class SiteAssessmentAvailabilityStub {
    var isEnabled = true
}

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
            geocodedAddress: address, details: "Notes", productionDate: date,
            productionNotes: "Bring lights\nand stands"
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
        XCTAssertEqual(payload["productionNotes"] as? String, "Bring lights\nand stands")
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
            geocodedAddress: address, details: nil, productionDate: nil,
            tags: [],
            parking: " \n ",
            entryPoint: "",
            access: " ",
            operatingHours: "",
            contactPerson: "  ",
            contactPhone: "\n",
            restrictions: ""
        )
        let omitted = try encodedPayload(request)
        for field in [
            "productionDate", "details", "productionNotes", "entryPoint", "parking", "access",
            "operatingHours", "contactPerson", "contactPhone", "permitRequired",
            "permitCost", "restrictions", "tags", "isFavorite", "isPermanent", "siteAssessment"
        ] {
            XCTAssertNil(omitted[field], field)
        }
        XCTAssertNil(omitted["indoorOutdoor"])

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
            geocodedAddress: address, details: "Location details", productionDate: nil,
            productionNotes: "Production notes", tags: ["scout"],
            indoorOutdoor: "indoor", parking: "Garage", entryPoint: "North entrance",
            access: "Key required", operatingHours: "9 AM to 5 PM",
            contactPerson: "Alex", contactPhone: "01234", permitRequired: false,
            permitCost: 0, restrictions: "No overnight access"
        )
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

    @MainActor
    func testCreateAssessmentPayloadRequiresConfirmedGlobalAvailability() throws {
        let address = GeocodedAddress(
            placeId: "place-1", formattedAddress: "Street", streetNumber: nil,
            street: nil, city: nil, state: nil, zipcode: nil
        )
        let assessment = SiteAssessment(
            lighting: "Soft morning light",
            power: "Two outlets",
            facilities: "Restrooms",
            camera: "Room for a tripod",
            lodging: "Nearby hotel",
            parking: "Garage",
            access: "Key required",
            entryPoint: "North entrance",
            operatingHours: "9 AM to 5 PM"
        )

        let disabledRequest = LocationService.makeCreateRequest(
            name: "Spot", type: "OTHER", latitude: 1, longitude: 2,
            geocodedAddress: address, details: nil, productionDate: nil,
            parking: "Garage", entryPoint: "North entrance", access: "Key required",
            operatingHours: "9 AM to 5 PM", siteAssessment: assessment,
            siteAssessmentEnabled: false
        )
        let disabledPayload = try encodedPayload(disabledRequest)
        XCTAssertNil(disabledPayload["siteAssessment"])
        XCTAssertEqual(disabledPayload["parking"] as? String, "Garage")
        XCTAssertEqual(disabledPayload["entryPoint"] as? String, "North entrance")
        XCTAssertEqual(disabledPayload["access"] as? String, "Key required")
        XCTAssertEqual(disabledPayload["operatingHours"] as? String, "9 AM to 5 PM")

        let enabledRequest = LocationService.makeCreateRequest(
            name: "Spot", type: "OTHER", latitude: 1, longitude: 2,
            geocodedAddress: address, details: nil, productionDate: nil,
            parking: "Garage", entryPoint: "North entrance", access: "Key required",
            operatingHours: "9 AM to 5 PM", siteAssessment: assessment,
            siteAssessmentEnabled: true
        )
        let enabledPayload = try encodedPayload(enabledRequest)
        let encodedAssessment = try XCTUnwrap(enabledPayload["siteAssessment"] as? [String: Any])
        XCTAssertEqual(encodedAssessment["lighting"] as? String, "Soft morning light")
        XCTAssertEqual(encodedAssessment["power"] as? String, "Two outlets")
        XCTAssertEqual(encodedAssessment["facilities"] as? String, "Restrooms")
        XCTAssertEqual(encodedAssessment["camera"] as? String, "Room for a tripod")
        XCTAssertEqual(encodedAssessment["lodging"] as? String, "Nearby hotel")
        XCTAssertEqual(encodedAssessment["parking"] as? String, "Garage")
        XCTAssertEqual(encodedAssessment["access"] as? String, "Key required")
        XCTAssertEqual(encodedAssessment["entryPoint"] as? String, "North entrance")
        XCTAssertEqual(encodedAssessment["operatingHours"] as? String, "9 AM to 5 PM")
    }

    @MainActor
    func testSiteAssessmentAvailabilityFailsClosedAndPreservesOrdinaryCreate() async {
        let availability = SiteAssessmentAvailabilityStub()
        let enabledModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 1, longitude: 2),
            siteAssessmentAvailabilityLookup: { availability.isEnabled }
        )
        XCTAssertEqual(enabledModel.siteAssessmentAvailability, .loading)
        XCTAssertFalse(enabledModel.isSiteAssessmentAvailable)
        enabledModel.locationName = "Photo-first location"
        enabledModel.assessmentLighting = "Keep this if the gate changes"

        await enabledModel.loadSiteAssessmentAvailability()
        XCTAssertTrue(enabledModel.isSiteAssessmentAvailable)
        XCTAssertTrue(enabledModel.canSave(photoCount: 1))
        enabledModel.assessmentPower = String(
            repeating: "x",
            count: CreateLocationViewModel.siteAssessmentFieldLimit + 1
        )
        XCTAssertFalse(enabledModel.canSave(photoCount: 1))
        enabledModel.assessmentPower = ""

        let disabledModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 1, longitude: 2),
            siteAssessmentAvailabilityLookup: { false }
        )
        disabledModel.locationName = "Photo-first location"
        disabledModel.assessmentLighting = String(
            repeating: "x",
            count: CreateLocationViewModel.siteAssessmentFieldLimit + 1
        )
        await disabledModel.loadSiteAssessmentAvailability()
        XCTAssertFalse(disabledModel.isSiteAssessmentAvailable)
        XCTAssertEqual(
            disabledModel.assessmentLighting.utf16.count,
            CreateLocationViewModel.siteAssessmentFieldLimit + 1
        )
        XCTAssertTrue(disabledModel.canSave(photoCount: 1))

        let errorModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 1, longitude: 2),
            siteAssessmentAvailabilityLookup: {
                throw NSError(
                    domain: "AssessmentAvailability",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Assessment temporarily unavailable"]
                )
            }
        )
        errorModel.locationName = "Photo-first location"
        await errorModel.loadSiteAssessmentAvailability()
        XCTAssertEqual(
            errorModel.siteAssessmentAvailability,
            .failed("Assessment temporarily unavailable")
        )
        XCTAssertTrue(errorModel.canSave(photoCount: 1))

        let cancelledModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 1, longitude: 2),
            siteAssessmentAvailabilityLookup: { throw CancellationError() }
        )
        cancelledModel.locationName = "Photo-first location"
        await cancelledModel.loadSiteAssessmentAvailability()
        XCTAssertEqual(cancelledModel.siteAssessmentAvailability, .unavailable)
        XCTAssertTrue(cancelledModel.canSave(photoCount: 1))

        // A later unavailable result hides the controls but does not erase draft input.
        availability.isEnabled = false
        await enabledModel.loadSiteAssessmentAvailability()
        XCTAssertEqual(enabledModel.siteAssessmentAvailability, .unavailable)
        XCTAssertEqual(enabledModel.assessmentLighting, "Keep this if the gate changes")
    }

    @MainActor
    func testCreateMetadataDefaultsAndExplicitFalseAndZero() throws {
        let address = GeocodedAddress(
            placeId: "place-1", formattedAddress: "Street", streetNumber: nil,
            street: nil, city: nil, state: nil, zipcode: nil
        )
        let request = LocationService.makeCreateRequest(
            name: "Spot", type: "OTHER", latitude: 1, longitude: 2,
            geocodedAddress: address, details: nil, productionDate: nil,
            permitRequired: false, permitCost: 0
        )

        let payload = try encodedPayload(request)
        XCTAssertNil(payload["indoorOutdoor"])
        XCTAssertEqual(payload["permitRequired"] as? Bool, false)
        XCTAssertEqual(payload["permitCost"] as? Double, 0)
        for field in [
            "tags", "parking", "entryPoint", "access", "operatingHours",
            "contactPerson", "contactPhone", "restrictions"
        ] {
            XCTAssertNil(payload[field], field)
        }
    }

    @MainActor
    func testCreateFormValidatesUTF16LimitsAndWebTagRulesWithoutDiscardingInput() {
        let model = CreateLocationViewModel(photoLocation: CLLocation(latitude: 1, longitude: 2))
        XCTAssertTrue(model.permitCostIsValid)
        XCTAssertEqual(model.parsedPermitCost, 0)

        model.locationName = "Park"
        model.parking = String(repeating: "a", count: 198) + "😀x"
        model.contactPerson = String(repeating: "a", count: 99) + "😀"
        model.tagInput = "  scout-team  "
        XCTAssertEqual(model.parking.utf16.count, CreateLocationViewModel.shortFieldLimit + 1)
        XCTAssertEqual(model.contactPerson.utf16.count, CreateLocationViewModel.contactPersonLimit + 1)
        XCTAssertFalse(model.canSave(photoCount: 1))

        model.parking = String(repeating: "a", count: 198) + "😀"
        model.contactPerson = String(repeating: "a", count: 98) + "😀"
        XCTAssertFalse(model.canSave(photoCount: 1), "Pending tag input must not be silently discarded")

        model.addTag()
        XCTAssertEqual(model.tags, ["scout-team"])
        XCTAssertTrue(model.canSave(photoCount: 1))
        model.tagInput = "scout-team"
        model.addTag()
        XCTAssertEqual(model.tagError, "Tags must be unique.")
        XCTAssertEqual(model.tags, ["scout-team"])
        XCTAssertFalse(model.canSave(photoCount: 1))

        model.tagInput = "invalid!"
        model.addTag()
        XCTAssertEqual(model.tags, ["scout-team"])
        XCTAssertTrue(model.tagError?.contains("letters, numbers") == true)

        model.tagInput = String(repeating: "x", count: CreateLocationViewModel.tagLengthLimit + 1)
        model.addTag()
        XCTAssertEqual(model.tags, ["scout-team"])
        XCTAssertTrue(model.tagError?.contains("25 characters") == true)

        model.tags = (0..<CreateLocationViewModel.tagCountLimit).map { "tag\($0)" }
        model.tagInput = "extra"
        model.addTag()
        XCTAssertEqual(model.tags.count, CreateLocationViewModel.tagCountLimit)
        XCTAssertTrue(model.tagError?.contains("up to 20 tags") == true)

        model.permitCostText = "0"
        XCTAssertTrue(model.permitCostIsValid)
        XCTAssertEqual(model.parsedPermitCost, 0)
        model.permitCostText = "-0.01"
        XCTAssertFalse(model.permitCostIsValid)
        XCTAssertNil(model.parsedPermitCost)
    }

    @MainActor
    func testLocationSelectionIsRequiredWithoutPhotoGPSAndDoesNotChangePhotoGPS() async throws {
        let photoGPS = CLLocation(latitude: 10, longitude: 20)
        let model = CreateLocationViewModel(
            photoLocation: photoGPS,
            addressLookup: { _, _ in
                GeocodedAddress(
                    placeId: "selected-place",
                    formattedAddress: "Selected address",
                    streetNumber: nil,
                    street: nil,
                    city: nil,
                    state: nil,
                    zipcode: nil
                )
            }
        )
        model.locationName = "Spot"

        let correctedAddress = model.selectLocation(
            coordinate: CLLocationCoordinate2D(latitude: 30, longitude: 40)
        )
        await correctedAddress?.value

        XCTAssertTrue(model.canSave(photoCount: 1))
        XCTAssertFalse(model.canSave(photoCount: 0), "Photo-first creation remains mandatory.")
        XCTAssertEqual(model.selectedLocation?.coordinate.latitude, 30)
        XCTAssertEqual(model.selectedLocation?.coordinate.longitude, 40)
        XCTAssertEqual(model.photoLocation?.coordinate.latitude, 10)
        XCTAssertEqual(model.photoLocation?.coordinate.longitude, 20)
        XCTAssertEqual(model.geocodedAddressData?.formattedAddress, "Selected address")

        let noGPSModel = CreateLocationViewModel(
            photoLocation: nil,
            addressLookup: { _, _ in
                GeocodedAddress(
                    placeId: "manual-place",
                    formattedAddress: "Manual address",
                    streetNumber: nil,
                    street: nil,
                    city: nil,
                    state: nil,
                    zipcode: nil
                )
            }
        )
        noGPSModel.locationName = "Spot"
        XCTAssertFalse(noGPSModel.canSave(photoCount: 1))
        XCTAssertNil(noGPSModel.selectedLocation)
        let manualSelection = noGPSModel.selectLocation(
            coordinate: CLLocationCoordinate2D(latitude: 1, longitude: 2)
        )
        await manualSelection?.value
        XCTAssertTrue(noGPSModel.canSave(photoCount: 1))
    }

    @MainActor
    func testOlderGeocodeCannotOverwriteNewerLocationSelection() async {
        let model = CreateLocationViewModel(
            photoLocation: nil,
            addressLookup: { latitude, _ in
                try await Task.sleep(for: .milliseconds(latitude == 1 ? 80 : 10))
                return GeocodedAddress(
                    placeId: "place-\(latitude)",
                    formattedAddress: "Address \(Int(latitude))",
                    streetNumber: nil,
                    street: nil,
                    city: nil,
                    state: nil,
                    zipcode: nil
                )
            }
        )

        let olderSelection = model.selectLocation(
            coordinate: CLLocationCoordinate2D(latitude: 1, longitude: 1)
        )
        try? await Task.sleep(for: .milliseconds(5))
        let newerSelection = model.selectLocation(
            coordinate: CLLocationCoordinate2D(latitude: 2, longitude: 2)
        )
        await olderSelection?.value
        await newerSelection?.value

        XCTAssertEqual(model.selectedLocation?.coordinate.latitude, 2)
        XCTAssertEqual(model.geocodedAddressData?.formattedAddress, "Address 2")
        XCTAssertFalse(model.isLoadingAddress)
    }

    @MainActor
    func testGeocodingFailureKeepsManualSelectionAndExposesError() async {
        let model = CreateLocationViewModel(
            photoLocation: nil,
            addressLookup: { _, _ in
                throw NSError(
                    domain: "CreateLocationTests",
                    code: 1,
                    userInfo: [NSLocalizedDescriptionKey: "Address lookup failed"]
                )
            }
        )

        let lookup = model.selectLocation(
            coordinate: CLLocationCoordinate2D(latitude: 3, longitude: 4)
        )
        await lookup?.value

        XCTAssertEqual(model.selectedLocation?.coordinate.latitude, 3)
        XCTAssertEqual(model.addressError, "Address lookup failed")
        XCTAssertFalse(model.isLoadingAddress)
    }

    private func encodedPayload(_ request: CreateLocationRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
