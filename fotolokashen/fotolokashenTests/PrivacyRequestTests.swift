import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class PrivacyRequestTests: XCTestCase {
    func testPrivacyRequestEncodesAllSupportedFieldsIncludingFalse() throws {
        let request = PrivacyUpdateRequest(
            profileVisibility: "followers",
            showInSearch: false,
            showLocation: true,
            allowFollowRequests: false
        )

        let payload = try encodedPayload(request)

        XCTAssertEqual(
            Set(payload.keys),
            Set(["profileVisibility", "showInSearch", "showLocation", "allowFollowRequests"])
        )
        XCTAssertEqual(payload["profileVisibility"] as? String, "followers")
        XCTAssertEqual(payload["showInSearch"] as? Bool, false)
        XCTAssertEqual(payload["showLocation"] as? Bool, true)
        XCTAssertEqual(payload["allowFollowRequests"] as? Bool, false)
        XCTAssertNil(payload["showSavedLocations"])
    }

    func testPartialPrivacyRequestOmitsUnchangedFields() throws {
        var request = PrivacyUpdateRequest()
        request.showLocation = false

        let payload = try encodedPayload(request)

        XCTAssertEqual(Set(payload.keys), Set(["showLocation"]))
        XCTAssertEqual(payload["showLocation"] as? Bool, false)
        XCTAssertNil(payload["showSavedLocations"])
    }

    func testLegacyPrivacyRequestDoesNotResendRemovedField() throws {
        let json = """
        {
          "profileVisibility": "private",
          "showInSearch": true,
          "showLocation": false,
          "allowFollowRequests": true,
          "showSavedLocations": "public"
        }
        """
        let request = try JSONDecoder().decode(PrivacyUpdateRequest.self, from: Data(json.utf8))
        let payload = try encodedPayload(request)

        XCTAssertEqual(
            Set(payload.keys),
            Set(["profileVisibility", "showInSearch", "showLocation", "allowFollowRequests"])
        )
        XCTAssertEqual(payload["profileVisibility"] as? String, "private")
        XCTAssertEqual(payload["showInSearch"] as? Bool, true)
        XCTAssertEqual(payload["showLocation"] as? Bool, false)
        XCTAssertEqual(payload["allowFollowRequests"] as? Bool, true)
        XCTAssertNil(payload["showSavedLocations"])
    }

    func testUserResponseIgnoresLegacySavedLocationsPrivacyField() throws {
        let json = """
        {
          "user": {
            "id": 17,
            "email": "synthetic@example.invalid",
            "username": "synthetic",
            "profileVisibility": "followers",
            "showInSearch": false,
            "showLocation": true,
            "allowFollowRequests": false,
            "showSavedLocations": "public"
          }
        }
        """
        let response = try JSONDecoder().decode(V1MeResponse.self, from: Data(json.utf8))
        let user = response.user

        XCTAssertEqual(user.id, 17)
        XCTAssertEqual(user.email, "synthetic@example.invalid")
        XCTAssertEqual(user.username, "synthetic")
        XCTAssertEqual(user.profileVisibility, "followers")
        XCTAssertEqual(user.showInSearch, false)
        XCTAssertEqual(user.showLocation, true)
        XCTAssertEqual(user.allowFollowRequests, false)

        let encodedUser = try encodedPayload(user)
        XCTAssertEqual(encodedUser["profileVisibility"] as? String, "followers")
        XCTAssertEqual(encodedUser["showInSearch"] as? Bool, false)
        XCTAssertEqual(encodedUser["showLocation"] as? Bool, true)
        XCTAssertEqual(encodedUser["allowFollowRequests"] as? Bool, false)
        XCTAssertNil(encodedUser["showSavedLocations"])
    }

    func testV1MeResponseWithoutSavedLocationsPrivacyPreservesProfileFields() throws {
        // GET /api/v1/users/me: the removed field is deliberately absent.
        let json = """
        {
          "user": {
            "id": 18,
            "email": "profile@example.invalid",
            "username": "profile",
            "firstName": "Taylor",
            "lastName": "Example",
            "dateOfBirth": "1994-04-03",
            "avatar": "https://example.invalid/avatar.png",
            "bio": "Synthetic profile",
            "city": "Brooklyn",
            "state": "NY",
            "country": "US",
            "isActive": true,
            "isAdmin": false,
            "createdAt": "2026-01-02T03:04:05Z",
            "updatedAt": "2026-02-03T04:05:06Z",
            "language": "en",
            "timezone": "America/New_York",
            "emailNotifications": false,
            "profileVisibility": "followers",
            "showInSearch": false,
            "showLocation": true,
            "allowFollowRequests": false
          }
        }
        """
        let data = Data(json.utf8)
        let fixture = try XCTUnwrap(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let fixtureUser = try XCTUnwrap(fixture["user"] as? [String: Any])
        XCTAssertNil(fixtureUser["showSavedLocations"])

        let user = try JSONDecoder().decode(V1MeResponse.self, from: data).user
        XCTAssertEqual(user.id, 18)
        XCTAssertEqual(user.email, "profile@example.invalid")
        XCTAssertEqual(user.username, "profile")
        XCTAssertEqual(user.firstName, "Taylor")
        XCTAssertEqual(user.lastName, "Example")
        XCTAssertEqual(user.dateOfBirth, "1994-04-03")
        XCTAssertEqual(user.avatar, "https://example.invalid/avatar.png")
        XCTAssertEqual(user.bio, "Synthetic profile")
        XCTAssertEqual(user.city, "Brooklyn")
        XCTAssertEqual(user.state, "NY")
        XCTAssertEqual(user.country, "US")
        XCTAssertEqual(user.isActive, true)
        XCTAssertEqual(user.isAdmin, false)
        XCTAssertEqual(user.createdAt, "2026-01-02T03:04:05Z")
        XCTAssertEqual(user.updatedAt, "2026-02-03T04:05:06Z")
        XCTAssertEqual(user.language, "en")
        XCTAssertEqual(user.timezone, "America/New_York")
        XCTAssertEqual(user.emailNotifications, false)
        XCTAssertEqual(user.profileVisibility, "followers")
        XCTAssertEqual(user.showInSearch, false)
        XCTAssertEqual(user.showLocation, true)
        XCTAssertEqual(user.allowFollowRequests, false)

        let encodedUser = try encodedPayload(user)
        XCTAssertEqual(encodedUser["firstName"] as? String, "Taylor")
        XCTAssertEqual(encodedUser["lastName"] as? String, "Example")
        XCTAssertEqual(encodedUser["bio"] as? String, "Synthetic profile")
        XCTAssertEqual(encodedUser["city"] as? String, "Brooklyn")
        XCTAssertEqual(encodedUser["profileVisibility"] as? String, "followers")
        XCTAssertEqual(encodedUser["showInSearch"] as? Bool, false)
        XCTAssertEqual(encodedUser["showLocation"] as? Bool, true)
        XCTAssertEqual(encodedUser["allowFollowRequests"] as? Bool, false)
        XCTAssertNil(encodedUser["showSavedLocations"])
    }

    private func encodedPayload<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
