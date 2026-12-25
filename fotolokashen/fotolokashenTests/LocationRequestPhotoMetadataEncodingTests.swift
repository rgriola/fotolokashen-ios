import Foundation
import XCTest
@testable import fotolokashen

nonisolated final class LocationRequestPhotoMetadataEncodingTests: XCTestCase {
    func testPhotoMetadataEncodesExplicitPrimaryAndDistinctCaptionValues() throws {
        var request = UpdateLocationRequest()
        request.photos = [
            PhotoMetadataUpdate(id: 1, caption: "Caption", isPrimary: true),
            PhotoMetadataUpdate(id: 2, caption: nil, isPrimary: false),
            PhotoMetadataUpdate(id: 3, caption: "", isPrimary: false)
        ]

        let data = try JSONEncoder().encode(request)
        let decoded = try JSONDecoder().decode(UpdateLocationRequest.self, from: data)
        for payload in [try encodedPayload(request), try encodedPayload(decoded)] {
            let rows = try XCTUnwrap(payload["photos"] as? [[String: Any]])
            XCTAssertEqual(rows.count, 3)
            guard rows.count == 3 else { continue }
            for row in rows {
                XCTAssertEqual(Set(row.keys), ["id", "caption", "isPrimary"])
            }
            XCTAssertEqual(rows[0]["id"] as? Int, 1)
            XCTAssertEqual(rows[0]["caption"] as? String, "Caption")
            XCTAssertEqual(rows[0]["isPrimary"] as? Bool, true)
            XCTAssertEqual(rows[1]["id"] as? Int, 2)
            XCTAssertTrue(rows[1]["caption"] is NSNull)
            XCTAssertEqual(rows[1]["isPrimary"] as? Bool, false)
            XCTAssertEqual(rows[2]["id"] as? Int, 3)
            XCTAssertEqual(rows[2]["caption"] as? String, "")
            XCTAssertEqual(rows[2]["isPrimary"] as? Bool, false)
        }
    }

    private func encodedPayload(_ request: UpdateLocationRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }
}
