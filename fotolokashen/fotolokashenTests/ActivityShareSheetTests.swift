@testable import fotolokashen
import Foundation
import XCTest

@MainActor
final class ActivityShareSheetTests: XCTestCase {
    func testPublicSharePayloadContainsOnlyExactURL() throws {
        try assertSharePayload("https://fotolokashen.com/s/public_token-123")
    }

    func testRestrictedSharePayloadContainsOnlyExactURL() throws {
        try assertSharePayload("https://fotolokashen.com/s/restricted_token-456")
    }

    private func assertSharePayload(
        _ urlString: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let url = try XCTUnwrap(URL(string: urlString), file: file, line: line)
        let sheet = ActivityShareSheet(url: url, onFinish: {})
        let items = sheet.activityItems

        XCTAssertEqual(items.count, 1, file: file, line: line)
        let item = try XCTUnwrap(items.first, file: file, line: line)
        XCTAssertTrue(type(of: item) == URL.self, "The share item must be a URL", file: file, line: line)
        let sharedURL = try XCTUnwrap(item as? URL, file: file, line: line)
        XCTAssertEqual(sharedURL, url, file: file, line: line)
        XCTAssertEqual(sharedURL.absoluteString, urlString, file: file, line: line)
    }
}
