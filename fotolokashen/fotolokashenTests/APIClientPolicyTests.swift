@testable import fotolokashen
import XCTest

extension APIClientTests {
    func testRevokeRequiresRevokedAtAndRejectsUnsuccessfulResponse() async throws {
        let service = LocationShareService(client: client)
        URLProtocolStub.stub(json: #"{"success":true}"#, statusCode: 200)
        do {
            try await service.revoke(locationID: 42, shareID: 8)
            XCTFail("Missing revokedAt must fail decoding")
        } catch APIError.decodingFailed(let error) {
            guard case DecodingError.keyNotFound(let key, _) = error else {
                return XCTFail("Unexpected decoding error: \(error)")
            }
            XCTAssertEqual(key.stringValue, "revokedAt")
        }

        URLProtocolStub.stub(
            json: #"{"success":false,"revokedAt":"2026-12-23T16:00:00.000Z"}"#,
            statusCode: 200
        )
        do {
            try await service.revoke(locationID: 42, shareID: 8)
            XCTFail("An unsuccessful revoke must fail")
        } catch LocationShareServiceError.revokeFailed {
            // Expected.
        }
    }

    func testManagementDecodesEachServingPolicy() async throws {
        let service = LocationShareService(client: client)
        for (wire, expected) in [
            ("people_i_follow", LocationVisibilityPolicy.peopleIFollow),
            ("followers", .followers),
            ("approved_followers", .approvedFollowers)
        ] {
            URLProtocolStub.stub(
                json: #"{"shares":[],"visibilityPolicy":"\#(wire)","canCreateShare":true}"#,
                statusCode: 200
            )
            let listing = try await service.management(locationID: 42)
            XCTAssertEqual(listing.visibilityPolicy, expected)
            XCTAssertEqual(listing.canCreateShare, true)
            XCTAssertEqual(URLProtocolStub.lastRequest?.url?.path, "/api/locations/42/share")
            XCTAssertEqual(URLProtocolStub.lastRequest?.value(forHTTPHeaderField: "Authorization"), "Bearer test-access-token")
            let policy = try await service.visibilityPolicy(locationID: 42)
            XCTAssertEqual(policy, expected)
        }
    }

    func testMissingNullAndUnknownPoliciesCannotBeUsedAsConfirmedPolicies() async throws {
        let service = LocationShareService(client: client)
        for field in ["", #","visibilityPolicy":null"#] {
            URLProtocolStub.stub(json: #"{"shares":[],"canCreateShare":true\#(field)}"#, statusCode: 200)
            let listing = try await service.management(locationID: 42)
            XCTAssertNil(listing.visibilityPolicy)
            do {
                _ = try await service.visibilityPolicy(locationID: 42)
                XCTFail("Missing policy must not be confirmed")
            } catch LocationShareServiceError.visibilityPolicyUnavailable {
                // Expected.
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
        for value in [#""future_policy""#, "true", "42"] {
            URLProtocolStub.stub(
                json: #"{"shares":[],"visibilityPolicy":\#(value),"canCreateShare":true}"#,
                statusCode: 200
            )
            do {
                _ = try await service.management(locationID: 42)
                XCTFail("Unknown or malformed policy \(value) must not be accepted")
            } catch APIError.decodingFailed {
                // No default audience is inferred.
            } catch {
                XCTFail("Unexpected error: \(error)")
            }
        }
    }
}
