import CoreLocation
@testable import fotolokashen
import SwiftUI
import XCTest

/// Form and focused create-save coverage for the location view models.
final class LocationViewModelTests: XCTestCase {

    // MARK: - Fixtures

    @MainActor
    private func makeCreateVM(location: CLLocation? = CLLocation(latitude: 40.7, longitude: -74.0)) -> CreateLocationViewModel {
        CreateLocationViewModel(photoLocation: location)
    }

    @MainActor
    private func makeLocation(
        name: String = "Test Spot",
        type: String = "BROLL",
        productionDate: Date? = nil,
        notes: String? = nil,
        productionNotes: String? = nil,
        entryPoint: String? = nil,
        parking: String? = nil,
        access: String? = nil,
        indoorOutdoor: String? = nil,
        details: String? = nil,
        tags: [String]? = nil,
        isFavorite: Bool? = nil,
        personalRating: Double? = nil
    ) -> Location {
        var loc = Location(
            id: 1,
            name: name,
            address: "123 Main St",
            latitude: 40.7,
            longitude: -74.0,
            type: type,
            createdAt: "2026-01-01T00:00:00Z",
            photosCount: 0,
            thumbnailUrl: nil,
            productionDate: productionDate,
            productionNotes: productionNotes,
            entryPoint: entryPoint,
            parking: parking,
            access: access,
            indoorOutdoor: indoorOutdoor,
            details: details
        )
        loc.tags = tags
        loc.isFavorite = isFavorite
        loc.personalRating = personalRating
        loc.caption = notes
        return loc
    }

    // MARK: - CreateLocationViewModel — canSave

    @MainActor
    func testCreateCanSaveRequiresNamePhotoAndSelectedLocation() {
        let vm = makeCreateVM()
        XCTAssertFalse(vm.canSave(photoCount: 1), "Empty form")

        vm.locationName = "  "
        XCTAssertFalse(vm.canSave(photoCount: 1), "Whitespace-only name")

        vm.locationName = "\n\t"
        XCTAssertFalse(vm.canSave(photoCount: 1), "Whitespace-only name")

        vm.locationName = "Park"
        XCTAssertFalse(vm.canSave(photoCount: 0), "Zero photos")
        XCTAssertTrue(vm.canSave(photoCount: 1))
    }

    // MARK: - CreateLocationViewModel — enforceLimits

    @MainActor
    func testCreateEnforceLimitsTruncatesOverlongInputs() {
        let vm = makeCreateVM()
        vm.locationName = String(repeating: "x", count: CreateLocationViewModel.nameLimit + 50)
        vm.enforceLimits()

        XCTAssertEqual(vm.locationName.count, CreateLocationViewModel.nameLimit)
    }

    @MainActor
    func testCreateEnforceLimitsLeavesShortInputsAlone() {
        let vm = makeCreateVM()
        vm.locationName = "OK"
        vm.enforceLimits()
        XCTAssertEqual(vm.locationName, "OK")
    }

    // MARK: - CreateLocationViewModel — production date toggle

    @MainActor
    func testProductionDateToggleSeedsDateWhenEnabled() {
        let vm = makeCreateVM()
        XCTAssertNil(vm.productionDate)
        vm.didChangeHasProductionDate(true)
        XCTAssertNotNil(vm.productionDate, "Enabling should default to now")

        let seeded = vm.productionDate
        vm.didChangeHasProductionDate(true)
        XCTAssertEqual(vm.productionDate, seeded, "Already-seeded date should not be replaced")

        vm.didChangeHasProductionDate(false)
        XCTAssertNil(vm.productionDate, "Disabling should clear the date")
    }

    // MARK: - CreateLocationViewModel — address helpers

    @MainActor
    func testStateAbbrPassthrough() {
        let vm = makeCreateVM()
        XCTAssertEqual(vm.stateAbbr("ny"), "NY", "Two-letter state should be uppercased")
        XCTAssertEqual(vm.stateAbbr("California"), "California", "Full name preserved as-is")
        XCTAssertNil(vm.stateAbbr(nil))
        XCTAssertNil(vm.stateAbbr(""))
    }

    @MainActor
    func testShortZipStripsPlusFour() {
        let vm = makeCreateVM()
        XCTAssertEqual(vm.shortZip("12345-6789"), "12345")
        XCTAssertEqual(vm.shortZip("12345"), "12345")
        XCTAssertEqual(vm.shortZip("00501"), "00501")
        XCTAssertNil(vm.shortZip(nil))
        XCTAssertNil(vm.shortZip(""))
    }

    @MainActor
    func testShortZipReturnsPartialDigitsForBadInput() {
        let vm = makeCreateVM()
        XCTAssertEqual(vm.shortZip("123"), "123", "Less than 5 digits passes through verbatim")
    }

    // MARK: - EditLocationViewModel — populateForm

    @MainActor
    func testEditFormPopulatesFromLocation() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let location = makeLocation(
            name: "Bridge",
            type: "DRONE",
            productionDate: date,
            notes: nil,
            productionNotes: "Get golden hour",
            tags: ["sunset", "river"],
            isFavorite: true,
            personalRating: 4.0
        )
        let vm = EditLocationViewModel(location: location)

        XCTAssertEqual(vm.locationName, "Bridge")
        XCTAssertEqual(vm.locationType, "DRONE")
        XCTAssertEqual(vm.productionNotes, "Get golden hour")
        XCTAssertTrue(vm.hasProductionDate)
        XCTAssertEqual(vm.productionDate, date)
        XCTAssertEqual(vm.tagsText, "sunset, river")
    }

    @MainActor
    func testEditFormDefaultsTypeAndProductionDateAbsent() {
        var loc = makeLocation()
        loc.tags = nil
        let vm = EditLocationViewModel(location: loc)

        XCTAssertEqual(vm.locationType, "BROLL")  // value passed in
        XCTAssertFalse(vm.hasProductionDate)
        XCTAssertEqual(vm.tagsText, "")
        XCTAssertTrue(vm.parsedTags.isEmpty)
    }

    @MainActor
    func testLegacyEnvironmentRemainsSelectableAndIsOnlyWrittenWhenChanged() throws {
        for legacy in ["OUTDOOR", "mixed"] {
            let vm = EditLocationViewModel(location: makeLocation(indoorOutdoor: legacy))
            XCTAssertEqual(vm.legacyIndoorOutdoor, legacy)
            XCTAssertEqual(vm.indoorOutdoor, legacy)
            XCTAssertFalse(vm.hasChanges)
            vm.locationName = "Changed"
            XCTAssertNil(vm.makeUpdateRequest().indoorOutdoor)

            vm.indoorOutdoor = "outdoor"
            XCTAssertEqual(vm.makeUpdateRequest().indoorOutdoor, "outdoor")
            vm.indoorOutdoor = legacy
            XCTAssertNil(vm.makeUpdateRequest().indoorOutdoor)

            vm.indoorOutdoor = ""
            let payload = try XCTUnwrap(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(vm.makeUpdateRequest())) as? [String: Any]
            )
            XCTAssertTrue(payload["indoorOutdoor"] is NSNull)
        }
        for canonical in ["", "indoor", "outdoor", "both"] {
            let vm = EditLocationViewModel(location: makeLocation(indoorOutdoor: canonical))
            XCTAssertNil(vm.legacyIndoorOutdoor)
            XCTAssertFalse(vm.hasChanges)
        }
    }

    // MARK: - EditLocationViewModel — parsedTags

    @MainActor
    func testParsedTagsTrimsAndRejectsEmpties() {
        let vm = EditLocationViewModel(location: makeLocation())
        vm.tagsText = "  bridge ,  river,, sunset  ,"
        XCTAssertEqual(vm.parsedTags, ["bridge", "river", "sunset"])
    }

    // MARK: - EditLocationViewModel — canSave

    @MainActor
    func testEditCanSaveRequiresName() {
        let vm = EditLocationViewModel(location: makeLocation())
        XCTAssertFalse(vm.canSave)
        vm.locationName = "Changed"
        XCTAssertTrue(vm.canSave)
        vm.locationName = ""
        XCTAssertFalse(vm.canSave)
        vm.locationName = " \n\t "
        XCTAssertFalse(vm.canSave, "Whitespace-only names cannot be saved")
        XCTAssertEqual(vm.validationMessage(for: .name), "Location name is required.")
    }

    @MainActor
    func testUntouchedEditorCannotSaveButFieldOrPhotoEditCan() {
        let vm = EditLocationViewModel(location: makeLocation())
        XCTAssertFalse(vm.hasChanges)
        XCTAssertFalse(vm.canSave)
        XCTAssertNil(vm.beginSave())
        XCTAssertFalse(vm.isSaving)

        vm.locationName = "Changed"
        XCTAssertTrue(vm.hasChanges)
        XCTAssertTrue(vm.canSave)
        vm.locationName = vm.location.name
        XCTAssertFalse(vm.canSave)

        vm.markPhotoForDeletion(7)
        XCTAssertTrue(vm.hasChanges)
        XCTAssertTrue(vm.canSave)
        vm.undoAllPhotoDeletions()
        XCTAssertFalse(vm.canSave)
        vm.markPhotoForDeletion(7)
        XCTAssertNotNil(vm.beginSave())
    }

    @MainActor
    func testEditingOtherFieldsPreservesRetiredRatingAndCaption() throws {
        let location = makeLocation(notes: "Existing caption", personalRating: 4)
        let vm = EditLocationViewModel(location: location)
        XCTAssertFalse(vm.canSave)
        vm.locationName = "Changed"

        let request = try XCTUnwrap(vm.beginSave()?.request)
        let payload = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )
        XCTAssertNil(payload["caption"])
        XCTAssertNil(payload["personalRating"])
        XCTAssertEqual(vm.location.caption, "Existing caption")
        XCTAssertEqual(vm.location.personalRating, 4)
    }

    @MainActor
    func testEditChangeTrackingCoversEditableFields() {
        let textFields: [ReferenceWritableKeyPath<EditLocationViewModel, String>] = [
            \.locationName, \.locationType, \.productionNotes, \.entryPoint, \.parking,
            \.access, \.indoorOutdoor, \.details, \.tagsText, \.color
        ]
        for field in textFields {
            let vm = EditLocationViewModel(location: makeLocation())
            vm[keyPath: field] = "Changed"
            XCTAssertTrue(vm.hasChanges, "\(field)")
            XCTAssertTrue(vm.canSave, "\(field)")
        }

        let vm = EditLocationViewModel(location: makeLocation(), canManagePermanent: { true })
        vm.isPermanent = true
        XCTAssertTrue(vm.hasChanges)
        vm.isPermanent = false
        vm.visibility = vm.visibility
        XCTAssertTrue(vm.hasChanges, "An explicit visibility selection counts even if unchanged")
        XCTAssertTrue(vm.canSave)
    }

    @MainActor
    func testEditChangeTrackingUsesProductionDayAndSemanticTags() {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let vm = EditLocationViewModel(location: makeLocation(productionDate: date, tags: ["one", "two"]))
        vm.tagsText = "one,two"
        vm.productionDate = date.addingTimeInterval(1)
        XCTAssertFalse(vm.hasChanges)
        vm.productionDate = date.addingTimeInterval(86_400)
        XCTAssertTrue(vm.hasChanges)
        vm.productionDate = date
        vm.hasProductionDate = false
        XCTAssertTrue(vm.hasChanges)

        let withoutDate = EditLocationViewModel(location: makeLocation())
        withoutDate.hasProductionDate = true
        XCTAssertTrue(withoutDate.hasChanges)
    }

    @MainActor
    func testBeginSaveRequiresNonemptyNameWithoutEnteringSavingState() {
        let vm = EditLocationViewModel(location: makeLocation())
        vm.locationName = ""

        XCTAssertTrue(vm.canEdit)
        XCTAssertFalse(vm.canSave)
        XCTAssertNil(vm.beginSave())
        XCTAssertFalse(vm.isSaving)
        XCTAssertTrue(vm.canEdit)

        vm.locationName = "Restored name"
        XCTAssertNotNil(vm.beginSave())
        XCTAssertTrue(vm.isSaving)
    }

    @MainActor
    func testBeginSaveSnapshotsEditsAndPhotoDeletionsAndRejectsDuplicate() throws {
        let vm = EditLocationViewModel(location: makeLocation(), canManagePermanent: { true })
        var nameSetterCalls = 0
        var visibilitySetterCalls = 0
        let name = vm.editableBinding(Binding(
            get: { vm.locationName },
            set: {
                nameSetterCalls += 1
                vm.locationName = $0
            }
        ))
        let tags = vm.editableBinding(Binding(get: { vm.tagsText }, set: { vm.tagsText = $0 }))
        let permanent = vm.editableBinding(Binding(get: { vm.isPermanent }, set: { vm.isPermanent = $0 }))
        let visibility = vm.editableBinding(Binding(
            get: { vm.visibility },
            set: {
                visibilitySetterCalls += 1
                vm.visibility = $0
            }
        ))

        name.wrappedValue = "Name at save"
        tags.wrappedValue = "first, second"
        permanent.wrappedValue = true
        visibility.wrappedValue = .private
        vm.markPhotoForDeletion(7)
        vm.markPhotoForDeletion(8)

        XCTAssertEqual(name.wrappedValue, "Name at save")
        XCTAssertEqual(tags.wrappedValue, "first, second")
        XCTAssertTrue(permanent.wrappedValue)
        XCTAssertEqual(visibility.wrappedValue, .private)
        XCTAssertEqual(nameSetterCalls, 1)
        XCTAssertEqual(visibilitySetterCalls, 1)

        // Simulate callbacks queued by controls while the form is editable.
        let queuedEdits = {
            name.wrappedValue = "Name after save"
            tags.wrappedValue = "third"
            permanent.wrappedValue = false
            visibility.wrappedValue = .following
        }
        let queuedUndo = { vm.undoAllPhotoDeletions() }
        let queuedDeletion = { vm.markPhotoForDeletion(9) }

        XCTAssertFalse(vm.isSaving)
        XCTAssertTrue(vm.canEdit)
        XCTAssertTrue(vm.canSave)
        let prepared = try XCTUnwrap(vm.beginSave())

        XCTAssertTrue(vm.isSaving)
        XCTAssertFalse(vm.canEdit)
        XCTAssertFalse(vm.canSave)
        XCTAssertEqual(prepared.request.name, "Name at save")
        let payload = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(prepared.request)) as? [String: Any]
        )
        XCTAssertNil(payload["notes"])
        XCTAssertEqual(prepared.request.tags, ["first", "second"])
        XCTAssertEqual(prepared.request.isPermanent, true)
        XCTAssertNil(prepared.request.isFavorite)
        XCTAssertEqual(prepared.request.visibility, .private)
        XCTAssertEqual(prepared.photoIDs, [7, 8])
        XCTAssertNil(vm.beginSave(), "A second begin must be rejected before any task starts")
        XCTAssertEqual(vm.visibility, .private)
        XCTAssertEqual(vm.photosToDelete, [7, 8])

        queuedEdits()
        XCTAssertEqual(nameSetterCalls, 1, "The late name setter must not be delivered")
        XCTAssertEqual(visibilitySetterCalls, 1, "The late visibility setter must not be delivered")
        XCTAssertEqual(vm.locationName, "Name at save")
        XCTAssertEqual(vm.tagsText, "first, second")
        XCTAssertTrue(vm.isPermanent)
        XCTAssertEqual(vm.visibility, .private)
        XCTAssertEqual(name.wrappedValue, "Name at save")
        XCTAssertEqual(visibility.wrappedValue, .private)

        vm.visibility = .public
        XCTAssertEqual(vm.visibility, .private, "Direct late visibility changes must also be rejected")
        queuedUndo()
        XCTAssertEqual(vm.photosToDelete, [7, 8], "A late undo must not change the pending deletions")
        queuedDeletion()
        XCTAssertEqual(vm.photosToDelete, [7, 8], "A late deletion must not be added")

        XCTAssertNil(vm.beginSave())
        XCTAssertTrue(vm.isSaving)
        XCTAssertFalse(vm.canEdit)
        XCTAssertEqual(prepared.request.name, "Name at save")
        XCTAssertEqual(prepared.request.tags, ["first", "second"])
        XCTAssertEqual(prepared.request.isPermanent, true)
        XCTAssertEqual(prepared.request.visibility, .private)
        XCTAssertEqual(prepared.photoIDs, [7, 8])
    }

    // MARK: - EditLocationViewModel — validation feedback

    @MainActor
    func testEditRejectsChangedOverLimitFieldsWithoutTruncationAndProvidesLimitFeedback() {
        let fields = [
            LimitedTextValidationCase(field: \.locationName, limit: 50, validationField: .name, label: "Location name"),
            LimitedTextValidationCase(field: \.entryPoint, limit: 200, validationField: .entryPoint, label: "Entry point"),
            LimitedTextValidationCase(field: \.parking, limit: 200, validationField: .parking, label: "Parking"),
            LimitedTextValidationCase(field: \.access, limit: 200, validationField: .access, label: "Access"),
            LimitedTextValidationCase(field: \.operatingHours, limit: 500, validationField: .operatingHours, label: "Operating hours"),
            LimitedTextValidationCase(field: \.contactPerson, limit: 100, validationField: .contactPerson, label: "Contact person"),
            LimitedTextValidationCase(field: \.contactPhone, limit: 50, validationField: .contactPhone, label: "Contact phone"),
            LimitedTextValidationCase(field: \.restrictions, limit: 2000, validationField: .restrictions, label: "Restrictions"),
            LimitedTextValidationCase(field: \.productionNotes, limit: 2000, validationField: .productionNotes, label: "Production notes"),
            LimitedTextValidationCase(field: \.details, limit: 2000, validationField: .details, label: "Details")
        ]
        for testCase in fields {
            let vm = EditLocationViewModel(location: makeLocation())
            let value = String(repeating: "x", count: testCase.limit + 1)
            vm[keyPath: testCase.field] = value
            XCTAssertEqual(vm[keyPath: testCase.field], value)
            let expected = "\(testCase.limit)-character limit. (1 character over)."
            XCTAssertEqual(vm.validationMessage(for: testCase.validationField), expected, testCase.label)
            XCTAssertEqual(vm.accessibilityHint(for: testCase.validationField), expected, testCase.label)
            XCTAssertFalse(vm.canSave)
            XCTAssertNil(vm.beginSave())
            XCTAssertFalse(vm.isSaving)
            vm[keyPath: testCase.field] = String(repeating: "x", count: testCase.limit)
            XCTAssertTrue(vm.canSave)
            XCTAssertNil(vm.validationMessage(for: testCase.validationField))
        }
    }

    @MainActor
    func testEditValidatesChangedTags() {
        let vm = EditLocationViewModel(location: makeLocation())
        let cases = [
            (String(repeating: "a", count: 26), "Max 25 chars."),
            ("one, one", "Use unique tags."),
            ("one, two!", "Only ASCII letters, numbers, spaces, and hyphens."),
            ("café", "Only ASCII letters, numbers, spaces, and hyphens."),
            ("one\u{0085}two", "Only ASCII letters, numbers, spaces, and hyphens."),
            ((0...20).map { "tag\($0)" }.joined(separator: ", "), "the limit is 20")
        ]
        for (invalid, expectedFeedback) in cases {
            vm.tagsText = invalid
            XCTAssertFalse(vm.canSave, invalid)
            XCTAssertNil(vm.beginSave(), invalid)
            XCTAssertTrue(vm.tagValidationMessage?.contains(expectedFeedback) == true, invalid)
            XCTAssertTrue(vm.tagAccessibilityHint.contains(expectedFeedback), invalid)
        }

        vm.tagsText = "one, One, 123, north-east"
        XCTAssertTrue(vm.canSave)
        XCTAssertNil(vm.tagValidationMessage)
        XCTAssertEqual(vm.makeUpdateRequest().tags, ["one", "One", "123", "north-east"])
        vm.tagsText = "\u{FEFF}one\u{00A0}, two\u{2003}words"
        XCTAssertEqual(vm.parsedTags, ["one", "two\u{2003}words"])
        XCTAssertTrue(vm.canSave)
        vm.tagsText = String(repeating: "a", count: 25)
        XCTAssertTrue(vm.canSave)
        vm.tagsText = (1...20).map { "tag\($0)" }.joined(separator: ", ")
        XCTAssertTrue(vm.canSave)
    }

    @MainActor
    func testUnchangedNonWebTagsDoNotBlockOtherEdits() throws {
        let vm = EditLocationViewModel(
            location: makeLocation(tags: ["café", "one", "one"]), canManagePermanent: { true }
        )
        vm.isPermanent = true
        XCTAssertTrue(vm.canSave)
        XCTAssertTrue(vm.tagFeedbackText.contains("preserved"))
        XCTAssertTrue(vm.tagAccessibilityHint.contains("preserved"))
        let payload = try XCTUnwrap(
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(vm.makeUpdateRequest())) as? [String: Any]
        )
        XCTAssertNil(payload["tags"])
    }

    @MainActor
    func testChangedTextUsesWebUTF16LengthAndUnchangedLegacyValuesArePreserved() throws {
        XCTAssertEqual(EditLocationViewModel.operatingHoursLimit, 500)
        XCTAssertEqual(EditLocationViewModel.contactPersonLimit, 100)
        XCTAssertEqual(EditLocationViewModel.contactPhoneLimit, 50)
        XCTAssertEqual(EditLocationViewModel.restrictionsLimit, 2000)

        let overLimitName = String(repeating: "n", count: 51)
        let overLimitNotes = String(repeating: "p", count: 2001)
        let overLimitDetails = String(repeating: "d", count: 2001)
        let overLimitParking = String(repeating: "x", count: 201)
        let legacyTags = [" legacy1 "] + (2...21).map { "legacy\($0)" }
        let location = makeLocation(
            name: overLimitName,
            productionNotes: overLimitNotes,
            parking: overLimitParking,
            details: overLimitDetails,
            tags: legacyTags
        )
        let vm = EditLocationViewModel(location: location, canManagePermanent: { true })

        vm.isPermanent = true
        XCTAssertTrue(vm.canSave, "Untouched legacy over-limit values should not block unrelated edits")
        XCTAssertTrue(vm.fieldFeedbackText(for: .name).contains("preserved"))
        XCTAssertTrue(vm.accessibilityHint(for: .name).contains("preserved"))
        XCTAssertTrue(vm.tagFeedbackText.contains("preserved"))
        let prepared = try XCTUnwrap(vm.beginSave())
        XCTAssertNil(prepared.request.name)
        XCTAssertNil(prepared.request.productionNotes)
        XCTAssertNil(prepared.request.details)
        XCTAssertNil(prepared.request.parking)
        XCTAssertNil(prepared.request.tags)

        let emojiName = EditLocationViewModel(location: makeLocation())
        emojiName.locationName = String(repeating: "😀", count: 25)
        XCTAssertNil(emojiName.validationMessage(for: .name), "Web counts UTF-16 code units")
        emojiName.locationName += "😀"
        XCTAssertTrue(emojiName.validationMessage(for: .name)?.contains("2 characters over") == true)
    }

    @MainActor
    func testUnchangedInvalidLegacyTagsDoNotBlockNameEdit() {
        let vm = EditLocationViewModel(location: makeLocation(tags: ["legacy!"]))
        vm.locationName = "Changed"
        XCTAssertTrue(vm.canSave)
        XCTAssertNil(vm.beginSave()?.request.tags)
    }

    // MARK: - EditLocationViewModel — photo deletion bookkeeping

    @MainActor
    func testMarkPhotoForDeletionDeduplicates() {
        let vm = EditLocationViewModel(location: makeLocation())
        vm.markPhotoForDeletion(7)
        vm.markPhotoForDeletion(8)
        vm.markPhotoForDeletion(7)  // duplicate
        XCTAssertEqual(vm.photosToDelete, [7, 8])
    }

    @MainActor
    func testUndoAllPhotoDeletionsClearsList() {
        let vm = EditLocationViewModel(location: makeLocation())
        vm.markPhotoForDeletion(1)
        vm.markPhotoForDeletion(2)
        vm.undoAllPhotoDeletions()
        XCTAssertTrue(vm.photosToDelete.isEmpty)
    }
}

final class EditLocationWebMetadataTests: XCTestCase {
    @MainActor
    private func makeLocation() -> Location {
        Location(
            id: 1,
            name: "Test Spot",
            address: "123 Main St",
            latitude: 40.7,
            longitude: -74.0,
            type: "BROLL",
            createdAt: "2026-01-01T00:00:00Z",
            photosCount: 0,
            thumbnailUrl: nil
        )
    }

    private func decodeLocation(_ json: String) throws -> Location {
        try JSONDecoder().decode(Location.self, from: Data(json.utf8))
    }

    @MainActor
    func testEditWebMetadataOmitsUnchangedAndDoesNotAlterUnavailablePermitFields() throws {
        let location = try decodeLocation("""
        {
          "id": 1, "name": "Test Spot", "type": "BROLL",
          "lat": 40.7, "lng": -74.0, "createdAt": "2026-01-01T00:00:00Z",
          "operatingHours": "9 AM–5 PM", "contactPerson": "Alex",
          "contactPhone": "555-0100", "permitRequired": true,
          "permitCost": 25, "restrictions": "No overnight parking"
        }
        """)
        let vm = EditLocationViewModel(location: location)

        XCTAssertFalse(vm.hasChanges)
        let untouched = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(vm.makeUpdateRequest())) as? [String: Any]
        )
        let metadataKeys = [
            "operatingHours", "contactPerson", "contactPhone",
            "permitRequired", "permitCost", "restrictions"
        ]
        for key in metadataKeys {
            XCTAssertNil(untouched[key], "Unchanged \(key) must be omitted")
        }

        vm.operatingHours = ""
        vm.contactPhone = "555-0199"
        vm.permitCostText = "0"
        vm.restrictions = ""
        XCTAssertTrue(vm.hasChanges)
        XCTAssertTrue(vm.canSave)

        let changed = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(vm.makeUpdateRequest())) as? [String: Any]
        )
        XCTAssertTrue(changed["operatingHours"] is NSNull)
        XCTAssertNil(changed["contactPerson"], "Unchanged fields stay omitted")
        XCTAssertEqual(changed["contactPhone"] as? String, "555-0199")
        XCTAssertNil(changed["permitRequired"])
        XCTAssertNil(changed["permitCost"])
        XCTAssertTrue(changed["restrictions"] is NSNull)

        vm.permitCostText = ""
        let clearedCost = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(vm.makeUpdateRequest())) as? [String: Any]
        )
        XCTAssertNil(clearedCost["permitCost"])
    }

    @MainActor
    func testPermitCostValidationAndUnavailableAssessmentOmission() {
        let vm = EditLocationViewModel(location: makeLocation())
        vm.permitCostText = "-1"
        XCTAssertFalse(vm.permitCostIsValid)
        XCTAssertFalse(vm.canSave)

        vm.permitCostText = "not a number"
        XCTAssertFalse(vm.permitCostIsValid)
        XCTAssertFalse(vm.canSave)

        vm.permitCostText = ""
        vm.locationName = "Changed"
        vm.assessmentLighting = "Do not send without confirmed access"
        XCTAssertTrue(vm.canSave)
        XCTAssertNil(vm.makeUpdateRequest().siteAssessment)
    }

    @MainActor
    func testPermitCostBoundariesOnCreateAndEdit() {
        let create = CreateLocationViewModel(photoLocation: CLLocation(latitude: 1, longitude: 2))
        let edit = EditLocationViewModel(location: makeLocation())
        create.locationName = "Park"
        XCTAssertEqual(create.permitCostText, "0.00")
        XCTAssertEqual(edit.permitCostText, "0.00")
        for value in ["0", "0.00", "1.5", "12,34", "99999.99"] {
            create.permitCostText = value
            edit.permitCostText = value
            XCTAssertTrue(create.permitCostIsValid, value)
            XCTAssertTrue(edit.permitCostIsValid, value)
        }
        for value in ["", "-1", "1.234", "100000", "1e2", "1.", "12x", "$1"] {
            create.permitCostText = value
            edit.permitCostText = value
            XCTAssertFalse(create.permitCostIsValid, value)
            XCTAssertFalse(edit.permitCostIsValid, value)
            XCTAssertFalse(create.canSave(photoCount: 1), value)
        }
        XCTAssertEqual(PermitCost.display(12.345), "12.345")
    }

    @MainActor
    func testAuthorizedEditRequiresPermitCostAndSendsZeroForMissingCost() async throws {
        let json = #"{"siteAssessment":null,"contactPerson":null,"contactPhone":null,"entryPoint":null,"parking":null,"access":null,"operatingHours":null}"#
        let snapshot = try JSONDecoder().decode(SavedAssessmentSnapshot.self, from: Data(json.utf8))
        let vm = EditLocationViewModel(
            location: makeLocation(),
            assessmentOperations: .init(access: { _ in .saved(snapshot) }, availability: { false })
        )
        await vm.loadSiteAssessmentAccess()
        XCTAssertFalse(vm.hasChanges)
        vm.locationName = "Changed"
        XCTAssertTrue(vm.canSave)
        XCTAssertEqual(vm.makeUpdateRequest().permitCost, 0)
        XCTAssertNil(vm.makeUpdateRequest().permitRequired)

        for value in ["", "-1", "1.234", "100000"] {
            vm.permitCostText = value
            XCTAssertFalse(vm.canSave, value)
        }
        vm.permitCostText = "99999.99"
        XCTAssertTrue(vm.canSave)
        XCTAssertEqual(vm.makeUpdateRequest().permitCost, 99999.99)
    }

    @MainActor
    func testAssessmentFeedbackMatchesSaveValidation() async throws {
        let json = #"{"siteAssessment":null,"contactPerson":null,"contactPhone":null,"entryPoint":null,"parking":null,"access":null,"operatingHours":null}"#
        let snapshot = try JSONDecoder().decode(SavedAssessmentSnapshot.self, from: Data(json.utf8))
        let vm = EditLocationViewModel(
            location: makeLocation(),
            assessmentOperations: .init(access: { _ in .saved(snapshot) }, availability: { true })
        )
        await vm.loadSiteAssessmentAccess()
        let fields: [(EditLocationViewModel.AssessmentField, ReferenceWritableKeyPath<EditLocationViewModel, String>)] = [
            (.lighting, \.assessmentLighting), (.power, \.assessmentPower),
            (.facilities, \.assessmentFacilities), (.camera, \.assessmentCamera), (.lodging, \.assessmentLodging)
        ]
        for (field, keyPath) in fields {
            vm[keyPath: keyPath] = String(repeating: "a", count: 2_000)
            XCTAssertNil(vm.assessmentValidationMessage(for: field))
            XCTAssertTrue(vm.canSave)
            vm[keyPath: keyPath] += "a"
            XCTAssertEqual(
                vm.assessmentValidationMessage(for: field),
                "2001 / 2000 chars.1 char over."
            )
            XCTAssertFalse(vm.canSave)
            vm[keyPath: keyPath] = ""
        }
        vm.assessmentLighting = String(repeating: "😀", count: 1_001)
        XCTAssertEqual(
            vm.assessmentValidationMessage(for: .lighting),
            "2002 / 2000 chars.2 chars over."
        )
        XCTAssertFalse(vm.canSave)
    }

    @MainActor
    func testUnchangedOverLimitAssessmentHasNoErrorAndIsPreserved() async throws {
        let legacy = String(repeating: "a", count: 2_001)
        let json = """
        {"siteAssessment":{"lighting":"\(legacy)","power":null,"facilities":null,"camera":null,
        "parking":null,"lodging":null,"access":null,"entryPoint":null,"operatingHours":null},
        "contactPerson":null,"contactPhone":null,"entryPoint":null,"parking":null,"access":null,"operatingHours":null}
        """
        let snapshot = try JSONDecoder().decode(SavedAssessmentSnapshot.self, from: Data(json.utf8))
        let vm = EditLocationViewModel(
            location: makeLocation(),
            assessmentOperations: .init(access: { _ in .saved(snapshot) }, availability: { true })
        )
        await vm.loadSiteAssessmentAccess()
        vm.locationName = "Updated"
        XCTAssertNil(vm.assessmentValidationMessage(for: .lighting))
        XCTAssertTrue(vm.canSave)
        XCTAssertNil(vm.makeUpdateRequest().siteAssessment)
        vm.assessmentLighting += "a"
        XCTAssertNotNil(vm.assessmentValidationMessage(for: .lighting))
        XCTAssertFalse(vm.canSave)
    }

    @MainActor
    func testUnchangedOverLimitWebMetadataSurvivesUnrelatedEdit() throws {
        let location = try decodeLocation("""
        {
          "id": 1, "name": "Test Spot", "type": "BROLL",
          "lat": 40.7, "lng": -74.0, "createdAt": "2026-01-01T00:00:00Z",
          "operatingHours": "\(String(repeating: "h", count: 501))",
          "contactPerson": "\(String(repeating: "c", count: 101))",
          "restrictions": "\(String(repeating: "r", count: 2_001))"
        }
        """)
        let vm = EditLocationViewModel(location: location)
        vm.locationName = "Updated name"

        XCTAssertTrue(vm.canSave)
        let request = try XCTUnwrap(vm.beginSave()?.request)
        XCTAssertNil(request.operatingHours)
        XCTAssertNil(request.contactPerson)
        XCTAssertNil(request.restrictions)

        let changedHours = EditLocationViewModel(location: location)
        changedHours.operatingHours += "x"
        XCTAssertFalse(changedHours.canSave, "Changing an over-limit legacy value is invalid")
    }
}

private struct LimitedTextValidationCase {
    let field: ReferenceWritableKeyPath<EditLocationViewModel, String>
    let limit: Int
    let validationField: EditLocationViewModel.LimitedTextField
    let label: String
}
