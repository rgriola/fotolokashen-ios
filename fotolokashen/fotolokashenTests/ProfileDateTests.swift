@testable import fotolokashen
import XCTest

@MainActor
final class ProfileDateTests: XCTestCase {
    func testBirthdayAcceptsAPIFormatsAndPreservesWireDay() throws {
        let values = [
            "2000-02-29",
            "2000-02-29T00:00:00.000Z",
            "2000-02-29T00:00:00Z",
            "2000-02-29T00:00:00.123+14:00",
            "2000-02-29T23:30:00-08:00"
        ]
        for value in values {
            let date = try XCTUnwrap(ProfileDate.birthday(from: value), value)
            XCTAssertEqual(ProfileDate.canonical(date), "2000-02-29", value)
            XCTAssertEqual(ProfileDate.display(date), "2-29-2000", value)
        }
    }

    func testJoinedUsesUTCInstantRatherThanWireOrDeviceDay() throws {
        let cases = [
            ("2026-01-16", "1-16-2026"),
            ("2026-01-16T00:00:00.000Z", "1-16-2026"),
            ("2026-01-16T00:00:00Z", "1-16-2026"),
            ("2026-01-16T00:30:00.123+14:00", "1-15-2026"),
            ("2026-01-16T23:30:00-08:00", "1-17-2026")
        ]
        for (value, expected) in cases {
            XCTAssertEqual(ProfileDate.display(try XCTUnwrap(ProfileDate.joined(from: value))), expected, value)
        }
    }

    func testProfileDatesAreStableAcrossDeviceTimeZones() throws {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        for identifier in ["America/Los_Angeles", "Pacific/Kiritimati"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: identifier))
            let birthday = try XCTUnwrap(ProfileDate.birthday(from: "1990-07-14T00:00:00.000Z"))
            XCTAssertEqual(ProfileDate.display(birthday), "7-14-1990")
            XCTAssertEqual(ProfileDate.canonical(birthday), "1990-07-14")
            let joined = try XCTUnwrap(ProfileDate.joined(from: "2026-01-16T00:00:00.000Z"))
            XCTAssertEqual(ProfileDate.display(joined), "1-16-2026")
            XCTAssertEqual(ProfileDate.calendar.component(.day, from: birthday), 14)
            XCTAssertEqual(ProfileDate.calendar.timeZone, ProfileDate.timeZone)
        }
    }

    func testSpokenDatesLocalizeWithoutChangingGregorianUTCDay() throws {
        let previous = NSTimeZone.default
        defer { NSTimeZone.default = previous }
        let birthday = try XCTUnwrap(ProfileDate.birthday(from: "1990-07-14T00:00:00+14:00"))
        let joined = try XCTUnwrap(ProfileDate.joined(from: "2026-01-16T00:30:00+14:00"))
        for identifier in ["America/Los_Angeles", "Pacific/Kiritimati"] {
            NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: identifier))
            XCTAssertEqual(ProfileDate.spokenDate(birthday, locale: Locale(identifier: "en_US")), "July 14, 1990")
            XCTAssertEqual(ProfileDate.spokenDate(birthday, locale: Locale(identifier: "fr_FR")), "14 juillet 1990")
            XCTAssertEqual(ProfileDate.spokenDate(joined, locale: Locale(identifier: "en_US")), "January 15, 2026")
            XCTAssertTrue(ProfileDate.spokenDate(birthday, locale: Locale(identifier: "th_TH")).contains("1990"))
            XCTAssertEqual(ProfileDate.display(birthday), "7-14-1990")
        }
    }

    func testLateTextHydrationUpdatesAllUntouchedFieldsWithoutFalseChanges() {
        let initial = ProfileEditFields(userID: 1)
        let hydrated = ProfileEditFields(
            userID: 1, firstName: "First", lastName: "Last", bio: "Bio",
            city: "City", state: "State", country: "Country"
        )
        var fields = initial
        fields.hydrate(from: hydrated, previousSource: initial)
        XCTAssertEqual(fields, hydrated)

        var updated = hydrated
        updated.city = "Updated city"
        fields.hydrate(from: updated, previousSource: hydrated)
        XCTAssertEqual(fields, updated)
    }

    func testLateTextHydrationPreservesEachLocallyEditedFieldAndBirthday() throws {
        let initial = ProfileEditFields(
            userID: 1, firstName: "First", lastName: "Last", bio: "Bio",
            city: "City", state: "State", country: "Country"
        )
        let hydrated = ProfileEditFields(
            userID: 1, firstName: "New first", lastName: "New last", bio: "New bio",
            city: "New city", state: "New state", country: "New country",
            dateOfBirth: "1990-07-14"
        )
        let textFields: [WritableKeyPath<ProfileEditFields, String>] = [
            \.firstName, \.lastName, \.bio, \.city, \.state, \.country
        ]
        for editedField in textFields {
            var fields = initial
            fields[keyPath: editedField] = "Local edit"
            fields.hydrate(from: hydrated, previousSource: initial)
            var expected = hydrated
            expected[keyPath: editedField] = "Local edit"
            XCTAssertEqual(fields, expected)

            var nextSource = hydrated
            nextSource.city = "Next city"
            fields.hydrate(from: nextSource, previousSource: hydrated)
            expected = nextSource
            expected[keyPath: editedField] = "Local edit"
            XCTAssertEqual(fields, expected)

            fields = initial
            fields[keyPath: editedField] = ""
            fields.hydrate(from: hydrated, previousSource: initial)
            expected = hydrated
            expected[keyPath: editedField] = ""
            XCTAssertEqual(fields, expected)
        }

        var birthday = BirthdayDraft()
        birthday.reset(from: initial.dateOfBirth)
        birthday.select(try XCTUnwrap(ProfileDate.birthday(from: "1991-08-15")))
        birthday.hydrate(from: hydrated.dateOfBirth)
        XCTAssertEqual(birthday.valueToSave, "1991-08-15")
    }

    func testTextHydrationResetsOnNilSourceOrAccountTransition() {
        let initial = ProfileEditFields(userID: 1, firstName: "First", bio: "Private bio")
        let otherAccount = ProfileEditFields(userID: 2, firstName: "Other")
        var fields = initial
        fields.bio = "Unsaved private bio"
        fields.hydrate(from: otherAccount, previousSource: initial)
        XCTAssertEqual(fields, otherAccount)

        fields.bio = "Other unsaved bio"
        fields.hydrate(from: nil, previousSource: otherAccount)
        XCTAssertEqual(fields, ProfileEditFields())

        fields.firstName = "Draft without an account"
        fields.hydrate(from: initial, previousSource: nil)
        XCTAssertEqual(fields, initial)
    }

    func testMalformedAndMissingDatesNeverProduceDisplayDates() {
        let values: [String?] = [
            nil, "", "not-a-date", "1900-02-29", "2025-02-29", "2026-04-31",
            "2026-13-01", "2026-00-01", "0000-01-01", "2026-1-01",
            "2026-01-01 trailing", "2026-01-01\n", "2026-01-01T00:00:00Zgarbage",
            "2026-01-01T00:00:00.000Z\n", "2026-02-30T00:00:00.000Z",
            "2026-01-01T24:00:00Z", "2026-01-01T00:60:00Z",
            "2026-01-01T00:00:00", "2026-01-01T00:00:00+25:00"
        ]
        for value in values {
            XCTAssertNil(ProfileDate.birthday(from: value), value ?? "nil")
            XCTAssertNil(ProfileDate.joined(from: value), value ?? "nil")
        }
    }

    func testNormalizedBirthdayDoesNotBecomeDirtyOrGetSentWithUnrelatedSave() throws {
        var draft = BirthdayDraft()
        draft.reset(from: "1990-07-14T00:00:00.000Z")
        draft.select(try XCTUnwrap(ProfileDate.birthday(from: "1990-07-14")))
        XCTAssertFalse(draft.hasChanges)
        XCTAssertNil(draft.valueToSave)

        let data = try JSONEncoder().encode(ProfileUpdateRequest(firstName: "Updated", dateOfBirth: draft.valueToSave))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["firstName"] as? String, "Updated")
        XCTAssertNil(object["dateOfBirth"])
        XCTAssertNil(object["createdAt"])

        draft.reset(from: "invalid server date")
        XCTAssertNil(draft.date)
        XCTAssertFalse(draft.hasChanges)
        XCTAssertNil(draft.valueToSave)
    }

    func testLateBirthdayHydrationAfterNilLoadsWithoutChanges() throws {
        var draft = BirthdayDraft()
        draft.reset(from: nil)
        draft.hydrate(from: "1990-07-14T00:00:00.000Z")
        XCTAssertEqual(ProfileDate.canonical(try XCTUnwrap(draft.date)), "1990-07-14")
        XCTAssertFalse(draft.hasChanges)
        XCTAssertNil(draft.valueToSave)
    }

    func testLateHydrationProtectsUnsavedBirthdayAndSavesCanonicalDay() throws {
        var draft = BirthdayDraft()
        draft.reset(from: nil)
        draft.select(try XCTUnwrap(ProfileDate.birthday(from: "1991-08-15")))
        draft.hydrate(from: "1990-07-14T00:00:00.000Z")
        XCTAssertTrue(draft.hasChanges)
        XCTAssertEqual(draft.valueToSave, "1991-08-15")

        let data = try JSONEncoder().encode(ProfileUpdateRequest(dateOfBirth: draft.valueToSave))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(object["dateOfBirth"] as? String, "1991-08-15")
        XCTAssertNil(object["createdAt"])

        draft.reset(from: "1991-08-15T00:00:00.000Z")
        XCTAssertFalse(draft.hasChanges)
        XCTAssertNil(draft.valueToSave)
        draft.select(try XCTUnwrap(ProfileDate.birthday(from: "1992-09-16")))
        XCTAssertEqual(draft.valueToSave, "1992-09-16")
    }

    func testServerNilClearsUneditedStaleDraftButNotLocalSelection() throws {
        var draft = BirthdayDraft()
        draft.reset(from: "1990-07-14")
        draft.hydrate(from: nil)
        XCTAssertNil(draft.date)
        XCTAssertFalse(draft.hasChanges)

        draft.select(try XCTUnwrap(ProfileDate.birthday(from: "1991-08-15")))
        draft.hydrate(from: nil)
        XCTAssertEqual(draft.valueToSave, "1991-08-15")
        draft.reset(from: nil)
        XCTAssertNil(draft.date)
        XCTAssertFalse(draft.hasChanges)
    }
}
