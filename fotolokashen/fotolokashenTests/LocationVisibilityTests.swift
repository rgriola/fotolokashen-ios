import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class LocationVisibilityTests: XCTestCase {
    private var unsupportedRequiredVisibilityJSON: [String] {
        [
            #""unlisted""#,
            #""followers""#,
            #""future-value""#,
            #""PUBLIC""#,
            #"" public""#,
            #""public ""#,
            #""following\n""#,
            #""""#,
            "42",
            "true",
            #"["public"]"#,
            #"{"visibility":"public"}"#,
            "null" // A required value cannot represent absence; optional null is tested below.
        ]
    }

    func testCanonicalVisibilityValuesRoundTripExactly() throws {
        let cases: [(String, LocationVisibility)] = [
            ("public", .public),
            ("private", .private),
            ("following", .following)
        ]

        XCTAssertEqual(
            Set(LocationVisibility.allCases.map(\.rawValue)),
            Set(["public", "private", "following"])
        )
        XCTAssertEqual(LocationVisibility.allCases.count, cases.count)
        XCTAssertEqual(Set(LocationVisibility.allCases), Set(cases.map { $0.1 }))

        for (wireValue, expected) in cases {
            let json = #""\#(wireValue)""#
            let decoded = try JSONDecoder().decode(LocationVisibility.self, from: Data(json.utf8))
            XCTAssertEqual(decoded, expected, wireValue)
            XCTAssertEqual(decoded.value, expected.value, wireValue)
            XCTAssertTrue(decoded.isConfirmed, wireValue)
            XCTAssertTrue(expected.isConfirmed, wireValue)
            XCTAssertEqual(expected.rawValue, wireValue)

            let encoded = try JSONEncoder().encode(decoded)
            XCTAssertEqual(String(data: encoded, encoding: .utf8), json)
            let roundTripped = try JSONDecoder().decode(LocationVisibility.self, from: encoded)
            XCTAssertEqual(roundTripped, expected, wireValue)
            XCTAssertTrue(roundTripped.isConfirmed, wireValue)
        }
    }

    func testUnknownAndMalformedRequiredVisibilityDefaultsToUnconfirmedPrivate() throws {
        for input in unsupportedRequiredVisibilityJSON {
            let decoded = try JSONDecoder().decode(LocationVisibility.self, from: Data(input.utf8))
            try assertVisibility(decoded, is: .unconfirmed, input)
        }
    }

    func testUnsupportedVisibilityCannotEncodeAndRedecodeAsConfirmedPrivate() throws {
        for input in unsupportedRequiredVisibilityJSON {
            let decoded = try JSONDecoder().decode(LocationVisibility.self, from: Data(input.utf8))
            try assertVisibility(decoded, is: .unconfirmed, input)

            switch Result(catching: { try JSONEncoder().encode(decoded) }) {
            case .success(let encoded):
                let roundTripped = try JSONDecoder().decode(LocationVisibility.self, from: encoded)
                XCTAssertFalse(roundTripped.isConfirmed, "Encoding invented confirmation for \(input)")
                XCTFail("Unconfirmed visibility must not encode: \(input)")
            case .failure(let error):
                guard let encodingError = error as? EncodingError,
                      case .invalidValue = encodingError else {
                    XCTFail("Expected EncodingError.invalidValue for \(input), got \(error)")
                    continue
                }
            }
        }
    }

    func testCanonicalPrivateAndUnconfirmedFallbackRemainDistinct() throws {
        let confirmed = try JSONDecoder().decode(LocationVisibility.self, from: Data(#""private""#.utf8))
        let unconfirmed = try JSONDecoder().decode(LocationVisibility.self, from: Data(#""future-value""#.utf8))

        XCTAssertEqual(confirmed.value, unconfirmed.value)
        XCTAssertEqual(confirmed.rawValue, unconfirmed.rawValue)
        XCTAssertTrue(confirmed.isConfirmed)
        XCTAssertFalse(unconfirmed.isConfirmed)
        XCTAssertNotEqual(confirmed, unconfirmed)
        XCTAssertEqual(Set([confirmed, unconfirmed]).count, 2)
    }

    func testOptionalVisibilityFieldsDecodeWithoutInventingValues() throws {
        for (label, value, expected) in visibilityCases {
            let locationJSON = locationPayload(visibility: value)
            let save = savePayload(visibility: value)
            let request = withVisibility(value, in: ["name": "Synthetic location"])
            let socialSave = withVisibility(value, in: ["id": 200, "location": locationPayload()])
            let location = try decode(Location.self, from: locationJSON)

            try assertVisibility(location.visibility, is: expected, "Location: \(label)")
            XCTAssertEqual(location.confirmedVisibility, expected.confirmedVisibility, "Location: \(label)")
            try assertVisibility(
                decode(UserSaveWrapper.self, from: save).visibility, is: expected, "List save: \(label)"
            )
            try assertVisibility(
                decode(UserSaveWithLocation.self, from: save).visibility, is: expected, "Single save: \(label)"
            )
            try assertVisibility(
                decode(UserSaveResponse.self, from: save).visibility, is: expected, "Created save: \(label)"
            )
            try assertVisibility(
                decode(UpdatedUserSave.self, from: save).visibility, is: expected, "Updated save: \(label)"
            )
            try assertVisibility(
                decode(UpdateLocationRequest.self, from: request).visibility, is: expected, "PATCH: \(label)"
            )
            try assertVisibility(
                decode(SocialLocation.self, from: socialSave).visibility, is: expected, "Social save: \(label)"
            )
            try assertVisibility(
                decode(MapSocialLocation.self, from: locationJSON).visibility, is: expected, "Social map: \(label)"
            )
        }
    }

    func testListSingleSaveAndPatchResponseUnwrapAllSavedFields() throws {
        var nested = locationPayload(visibility: "public")
        nested["userSaveId"] = 999
        nested["color"] = "#000000"
        nested["isFavorite"] = true
        nested["personalRating"] = 1.0
        nested["caption"] = "Nested caption"
        nested["tags"] = ["nested"]

        var save = savePayload(visibility: "following", location: nested)
        save["color"] = "#123456"
        save["isFavorite"] = false
        save["personalRating"] = 4.5
        save["caption"] = "Wrapper caption"
        save["tags"] = ["first", "second"]

        let list = try decode(LocationsResponse.self, from: ["locations": [save]])
        let detail = try decode(UserSaveDetailResponse.self, from: ["userSave": save])
        let patch = try decode(UpdateLocationResponse.self, from: ["location": nested, "userSave": save])
        let listSave = try XCTUnwrap(list.locations.first)
        let listLocation = try XCTUnwrap(list.unwrappedLocations.first)

        XCTAssertEqual(list.locations.count, 1)
        XCTAssertEqual(listSave.location.visibility, .public)
        XCTAssertEqual(detail.userSave.location.visibility, .public)
        assertWrapperFields(listLocation)
        assertWrapperFields(detail.userSave.unwrappedLocation)
        assertWrapperFields(patch.unwrappedLocation)
    }

    func testPatchResponseWithoutSaveKeepsLocationVisibility() throws {
        for (label, value, expected) in visibilityCases {
            let response = try decode(
                UpdateLocationResponse.self,
                from: ["location": locationPayload(visibility: value)]
            )

            let location = response.unwrappedLocation
            try assertVisibility(location.visibility, is: expected, label)
            XCTAssertEqual(location.confirmedVisibility, expected.confirmedVisibility, label)
            XCTAssertNil(location.userSaveId, label)
        }
    }

    func testListAndSingleSaveClearNestedFieldsWhenWrapperValuesAreAbsent() throws {
        for explicitNull in [false, true] {
            var nested = locationPayload(visibility: "public")
            nested["userSaveId"] = 999
            nested["color"] = "#000000"
            nested["isFavorite"] = true
            nested["personalRating"] = 1.0
            nested["caption"] = "Nested caption"
            nested["tags"] = ["nested"]

            var save = savePayload(
                visibility: explicitNull ? NSNull() : nil,
                location: nested
            )
            if explicitNull {
                for key in ["color", "isFavorite", "personalRating", "caption", "tags"] {
                    save[key] = NSNull()
                }
            }

            let list = try decode(LocationsResponse.self, from: ["locations": [save]])
            let detail = try decode(UserSaveDetailResponse.self, from: ["userSave": save])
            let listLocation = try XCTUnwrap(list.unwrappedLocations.first)

            for (source, location) in [
                ("list", listLocation),
                ("single", detail.userSave.unwrappedLocation)
            ] {
                let label = "\(source): \(explicitNull ? "null" : "missing")"
                XCTAssertEqual(location.userSaveId, 200, label)
                XCTAssertNil(location.color, label)
                XCTAssertNil(location.isFavorite, label)
                XCTAssertNil(location.personalRating, label)
                XCTAssertNil(location.caption, label)
                XCTAssertNil(location.tags, label)
                XCTAssertNil(location.visibility, label)
                XCTAssertNil(location.confirmedVisibility, label)
            }
        }
    }

    func testSaveResponsesPropagateVisibilityIncludingMissingAndNull() throws {
        let cases = visibilityCases
        let saves: [[String: Any]] = cases.enumerated().map { index, item in
            var nested = locationPayload(visibility: "public")
            nested["id"] = 100 + index
            var save = savePayload(visibility: item.value, location: nested)
            save["id"] = 200 + index
            save["locationId"] = 100 + index
            return save
        }

        let response = try decode(LocationsResponse.self, from: ["locations": saves])
        let locations = response.unwrappedLocations
        XCTAssertEqual(locations.count, cases.count)
        XCTAssertEqual(locations.map(\.userSaveId), cases.indices.map { Optional(200 + $0) })

        for (index, save) in saves.enumerated() {
            let listSave = try XCTUnwrap(response.locations.first { $0.id == 200 + index })
            let listLocation = try XCTUnwrap(locations.first { $0.id == 100 + index })
            let detail = try decode(UserSaveDetailResponse.self, from: ["userSave": save])
            let created = try decode(CreateLocationResponse.self, from: ["userSave": save])
            let nested = try XCTUnwrap(save["location"] as? [String: Any])
            let patched = try decode(UpdateLocationResponse.self, from: ["location": nested, "userSave": save])
            let label = cases[index].label
            let expected = cases[index].expected

            try assertVisibility(listSave.visibility, is: expected, "List wrapper: \(label)")
            for (source, location) in [
                ("List", listLocation),
                ("Single", detail.userSave.unwrappedLocation),
                ("Create", created.userSave.unwrappedLocation),
                ("PATCH", patched.unwrappedLocation)
            ] {
                let message = "\(source): \(label)"
                XCTAssertEqual(location.userSaveId, 200 + index, message)
                try assertVisibility(location.visibility, is: expected, message)
                XCTAssertEqual(location.confirmedVisibility, expected.confirmedVisibility, message)
            }
        }
    }

    @MainActor
    func testOwnerViewModelsExposeOnlyConfirmedVisibility() throws {
        for (label, value, expected) in visibilityCases {
            let nested = locationPayload(visibility: "public")
            let save = savePayload(visibility: value, location: nested)
            let list = try decode(LocationsResponse.self, from: ["locations": [save]])
            let single = try decode(UserSaveDetailResponse.self, from: ["userSave": save])
            let created = try decode(CreateLocationResponse.self, from: ["userSave": save])
            let updated = try decode(UpdateLocationResponse.self, from: ["location": nested, "userSave": save])
            let listLocation = try XCTUnwrap(list.unwrappedLocations.first, label)

            for (source, location) in [
                ("List", listLocation),
                ("Detail", single.userSave.unwrappedLocation),
                ("Create", created.userSave.unwrappedLocation),
                ("Update", updated.unwrappedLocation)
            ] {
                let message = "\(source): \(label)"
                let edit = EditLocationViewModel(location: location)
                let detail = LocationDetailViewModel(location: location, mode: .owner)

                try assertVisibility(location.visibility, is: expected, message)
                XCTAssertEqual(location.confirmedVisibility, expected.confirmedVisibility, message)
                XCTAssertEqual(edit.visibility, expected.confirmedVisibility, "Edit: \(message)")
                XCTAssertEqual(detail.locationVisibility, expected.confirmedVisibility, "Detail: \(message)")
            }
        }
    }

    @MainActor
    func testUnrelatedEditDoesNotSendUntouchedVisibility() throws {
        for (label, value, expected) in visibilityCases {
            let direct = try decode(Location.self, from: locationPayload(visibility: value))
            let save = savePayload(visibility: value, location: locationPayload(visibility: "public"))
            let detail = try decode(UserSaveDetailResponse.self, from: ["userSave": save])

            for (source, location) in [("Location", direct), ("UserSave", detail.userSave.unwrappedLocation)] {
                let message = "\(source): \(label)"
                let edit = EditLocationViewModel(location: location)
                edit.locationName = "Renamed synthetic location"

                try assertVisibility(location.visibility, is: expected, message)
                XCTAssertEqual(edit.visibility, expected.confirmedVisibility, message)
                let request = try XCTUnwrap(edit.beginSave(), message).request
                XCTAssertNil(request.visibility, message)
                let payload = try encodedPayload(request)
                XCTAssertEqual(payload["name"] as? String, "Renamed synthetic location", message)
                XCTAssertNil(payload["visibility"], message)
            }
        }
    }

    @MainActor
    func testExplicitEditVisibilityEncodesCanonicalPatchValue() throws {
        let cases: [(LocationVisibility, String)] = [
            (.public, "public"),
            (.private, "private"),
            (.following, "following")
        ]

        for (selection, wireValue) in cases {
            let location = try decode(Location.self, from: locationPayload())
            let edit = EditLocationViewModel(location: location)
            XCTAssertNil(edit.visibility)
            edit.visibility = selection

            let request = try XCTUnwrap(edit.beginSave(), wireValue).request
            let payload = try encodedPayload(request)
            XCTAssertEqual(request.visibility, selection, wireValue)
            XCTAssertEqual(request.visibility?.isConfirmed, true, wireValue)
            XCTAssertEqual(payload["visibility"] as? String, wireValue, wireValue)
        }
    }

    @MainActor
    func testExplicitPrivateSelectionAfterUnconfirmedIsSentInPatch() throws {
        let cases: [(label: String, value: Any?, expected: VisibilityExpectation)] = [
            ("missing", nil, .absent),
            ("null", NSNull(), .absent),
            ("unknown", "future-value", .unconfirmed),
            ("legacy unlisted", "unlisted", .unconfirmed),
            ("legacy followers", "followers", .unconfirmed),
            ("malformed", 42, .unconfirmed)
        ]

        for (label, value, expected) in cases {
            let save = savePayload(visibility: value, location: locationPayload(visibility: "public"))
            let detail = try decode(UserSaveDetailResponse.self, from: ["userSave": save])
            let location = detail.userSave.unwrappedLocation
            let edit = EditLocationViewModel(location: location)
            try assertVisibility(location.visibility, is: expected, label)
            XCTAssertNil(location.confirmedVisibility, label)
            XCTAssertNil(edit.visibility, label)

            edit.visibility = .private
            let request = try XCTUnwrap(edit.beginSave(), label).request
            let selected = try XCTUnwrap(request.visibility, label)
            XCTAssertEqual(selected, .private, label)
            XCTAssertEqual(selected.rawValue, "private", label)
            XCTAssertTrue(selected.isConfirmed, label)
            let payload = try encodedPayload(request)
            XCTAssertEqual(payload["visibility"] as? String, "private", label)
        }
    }

    @MainActor
    func testSocialVisibilityConfirmationSurvivesConversionAndLists() throws {
        for (label, value, expected) in visibilityCases {
            let social = try decode(MapSocialLocation.self, from: locationPayload(visibility: value))
            let location = Location(socialLocation: social)
            let friendItem = try XCTUnwrap(
                LocationListViewModel.mergeLocations(own: [], friends: [social], public: []).first
            )
            let publicItem = try XCTUnwrap(
                LocationListViewModel.mergeLocations(own: [], friends: [], public: [social]).first
            )
            let detail = LocationDetailViewModel(
                location: location,
                mode: .readOnly(
                    socialLocationId: social.id,
                    ownerUsername: "synthetic",
                    ownerDisplayName: "Synthetic",
                    inlinePhotos: [],
                    source: .friend,
                    saverID: nil
                )
            )

            try assertVisibility(social.visibility, is: expected, "Social payload: \(label)")
            for (source, converted) in [
                ("Social conversion", location),
                ("Friends list", friendItem.location),
                ("Public list", publicItem.location)
            ] {
                let message = "\(source): \(label)"
                try assertVisibility(converted.visibility, is: expected, message)
                XCTAssertEqual(converted.confirmedVisibility, expected.confirmedVisibility, message)
            }
            XCTAssertEqual(detail.locationVisibility, expected.confirmedVisibility, "Read-only detail: \(label)")
        }
    }

    @MainActor
    func testUnavailableVisibilityPresentationDoesNotClaimAnAudience() throws {
        let unknown = try decode(Location.self, from: locationPayload(visibility: "future-value"))
        let legacy = try decode(Location.self, from: locationPayload(visibility: "followers"))
        let malformed = try decode(Location.self, from: locationPayload(visibility: true))
        let cases: [(String, LocationVisibility?, VisibilityExpectation)] = [
            ("missing", nil, .absent),
            ("unknown", unknown.visibility, .unconfirmed),
            ("legacy", legacy.visibility, .unconfirmed),
            ("malformed", malformed.visibility, .unconfirmed)
        ]

        for (label, visibility, expected) in cases {
            try assertVisibility(visibility, is: expected, label)
            for isOwner in [true, false] {
                let presentation = LocationVisibilityPresentation(visibility: visibility, isOwner: isOwner)
                XCTAssertEqual(presentation.title, "Visibility unavailable", label)

                for confirmed in LocationVisibility.allCases {
                    let known = LocationVisibilityPresentation(visibility: confirmed, isOwner: isOwner)
                    XCTAssertNotEqual(presentation.audienceDescription, known.audienceDescription, label)
                }
            }
        }
    }

    private enum VisibilityExpectation {
        case absent
        case unconfirmed
        case confirmed(LocationVisibility)

        var confirmedVisibility: LocationVisibility? {
            if case .confirmed(let visibility) = self { return visibility }
            return nil
        }
    }

    private var visibilityCases: [(label: String, value: Any?, expected: VisibilityExpectation)] {
        [
            ("public", "public", .confirmed(.public)),
            ("private", "private", .confirmed(.private)),
            ("following", "following", .confirmed(.following)),
            ("unlisted", "unlisted", .unconfirmed),
            ("followers", "followers", .unconfirmed),
            ("unknown", "future-value", .unconfirmed),
            ("uppercase", "PUBLIC", .unconfirmed),
            ("whitespace", " public", .unconfirmed),
            ("empty", "", .unconfirmed),
            ("number", 42, .unconfirmed),
            ("boolean", true, .unconfirmed),
            ("boolean false", false, .unconfirmed),
            ("array", [String](), .unconfirmed),
            ("object", [String: Any](), .unconfirmed),
            ("null", NSNull(), .absent),
            ("missing", nil, .absent)
        ]
    }

    private func assertVisibility(
        _ visibility: LocationVisibility?,
        is expected: VisibilityExpectation,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        switch expected {
        case .absent:
            XCTAssertNil(visibility, message, file: file, line: line)
        case .unconfirmed:
            let visibility = try XCTUnwrap(visibility, message, file: file, line: line)
            XCTAssertEqual(visibility.value, .private, message, file: file, line: line)
            XCTAssertEqual(visibility.rawValue, "private", message, file: file, line: line)
            XCTAssertFalse(visibility.isConfirmed, message, file: file, line: line)
        case .confirmed(let expected):
            let visibility = try XCTUnwrap(visibility, message, file: file, line: line)
            XCTAssertEqual(visibility, expected, message, file: file, line: line)
            XCTAssertEqual(visibility.value, expected.value, message, file: file, line: line)
            XCTAssertEqual(visibility.rawValue, expected.rawValue, message, file: file, line: line)
            XCTAssertTrue(visibility.isConfirmed, message, file: file, line: line)
        }
    }

    private func assertWrapperFields(
        _ location: Location,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(location.id, 100, file: file, line: line)
        XCTAssertEqual(location.name, "Synthetic location", file: file, line: line)
        XCTAssertEqual(location.userSaveId, 200, file: file, line: line)
        XCTAssertEqual(location.color, "#123456", file: file, line: line)
        XCTAssertEqual(location.isFavorite, false, file: file, line: line)
        XCTAssertEqual(location.personalRating, 4.5, file: file, line: line)
        XCTAssertEqual(location.caption, "Wrapper caption", file: file, line: line)
        XCTAssertEqual(location.tags, ["first", "second"], file: file, line: line)
        XCTAssertEqual(location.visibility, .following, file: file, line: line)
        XCTAssertEqual(location.confirmedVisibility, .following, file: file, line: line)
    }

    private func locationPayload(visibility: Any? = nil) -> [String: Any] {
        withVisibility(visibility, in: [
            "id": 100,
            "name": "Synthetic location",
            "lat": 1.0,
            "lng": 2.0,
            "createdAt": "2026-01-01T00:00:00Z"
        ])
    }

    private func savePayload(visibility: Any?, location: [String: Any]? = nil) -> [String: Any] {
        withVisibility(visibility, in: [
            "id": 200,
            "userId": 300,
            "locationId": 100,
            "location": location ?? locationPayload()
        ])
    }

    private func withVisibility(_ visibility: Any?, in payload: [String: Any]) -> [String: Any] {
        var payload = payload
        if let visibility {
            payload["visibility"] = visibility
        }
        return payload
    }

    private func decode<T: Decodable>(_ type: T.Type, from payload: [String: Any]) throws -> T {
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try JSONDecoder().decode(type, from: data)
    }

    private func encodedPayload<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}

// Split to satisfy type_body_length.
extension LocationVisibilityTests {
    @MainActor
    func testConfirmedVisibilityPresentationPreservesOwnerAndViewerAudiences() {
        struct PresentationCase {
            let visibility: LocationVisibility
            let ownerTitle: String
            let viewerTitle: String
            let ownerAudience: String
            let viewerAudience: String
            let image: String
        }
        let cases = [
            PresentationCase(
                visibility: .public, ownerTitle: "Public", viewerTitle: "Public",
                ownerAudience: "Anyone can view", viewerAudience: "Anyone can view",
                image: AppIcons.visibilityPublic
            ),
            PresentationCase(
                visibility: .private, ownerTitle: "Private", viewerTitle: "Private",
                ownerAudience: "Only you can view", viewerAudience: "Only the owner can view",
                image: AppIcons.visibilityPrivate
            ),
            PresentationCase(
                visibility: .following, ownerTitle: "Restricted", viewerTitle: "Restricted",
                ownerAudience: "Access is limited by the location's visibility policy",
                viewerAudience: "Access is limited by the location's visibility policy",
                image: AppIcons.visibilityFollowing
            )
        ]

        for item in cases {
            let owner = LocationVisibilityPresentation(visibility: item.visibility, isOwner: true)
            let viewer = LocationVisibilityPresentation(visibility: item.visibility, isOwner: false)
            XCTAssertEqual(owner.title, item.ownerTitle)
            XCTAssertEqual(viewer.title, item.viewerTitle)
            XCTAssertEqual(owner.audienceDescription, item.ownerAudience)
            XCTAssertEqual(viewer.audienceDescription, item.viewerAudience)
            XCTAssertEqual(owner.systemImage, item.image)
            XCTAssertEqual(viewer.systemImage, item.image)
        }
    }
}
