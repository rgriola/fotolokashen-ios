@testable import fotolokashen
import XCTest

/// Verifies upload endpoint errors and upload-state cleanup using an injected session.
/// Shares APIClient registration and URLProtocolStub; run with parallel testing disabled.
@MainActor
final class PhotoUploadServiceTests: XCTestCase {
    private var tokenRefresher: TestTokenRefresher!

    override func setUp() async throws {
        try await super.setUp()
        // Retain the authenticated, consent-allowed context: APIClient's hook is weak.
        tokenRefresher = TestTokenRefresher()
        APIClient.setTokenRefresher(tokenRefresher)
        URLProtocolStub.reset()
    }

    override func tearDown() async throws {
        APIClient.setTokenRefresher(nil)
        tokenRefresher = nil
        URLProtocolStub.reset()
        try await super.tearDown()
    }

    func testClosedConsentGateRejectsUploadBeforeReadingTokenOrSendingRequest() async {
        tokenRefresher.consentDenied = true
        let context = APIClient.currentRequestContext()
        XCTAssertNotNil(context)
        XCTAssertTrue(APIClient.sessionIsCurrent(context))
        XCTAssertFalse(APIClient.protectedWorkAllowed(context))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        var tokenReadCount = 0
        let service = PhotoUploadService(uploadSession: session, accessTokenProvider: {
            tokenReadCount += 1
            return "test-token"
        })

        do {
            _ = try await service.uploadCompressedPhoto(
                data: Data([0xFF, 0xD8, 0xFF]), locationId: 1, location: nil, exifMetadata: nil
            )
            XCTFail("Expected the closed consent gate to reject the upload")
        } catch LegalConsentError.unavailable {
        } catch {
            XCTFail("Unexpected error: \(error)")
        }

        XCTAssertEqual(tokenReadCount, 0)
        XCTAssertEqual(URLProtocolStub.requestCount, 0)
        XCTAssertFalse(service.isUploading)
        XCTAssertEqual(service.uploadProgress, 0)
    }

    func testPlainText413ReportsFileTooLarge() async {
        await assertUploadError(
            status: 413, body: "Request Entity Too Large",
            expected: .fileTooLarge("Try a smaller photo."),
            description: "File too large: Try a smaller photo."
        )
    }

    func testJSON413ReportsFileTooLargeRegardlessOfServerMessage() async {
        await assertUploadError(
            status: 413, body: #"{"error":"Server size limit","code":"FILE_TOO_LARGE"}"#,
            contentType: "application/json",
            expected: .fileTooLarge("Try a smaller photo."),
            description: "File too large: Try a smaller photo."
        )
    }

    func testNonJSON500ReportsStatus() async {
        await assertUploadError(
            status: 500, body: "Internal Server Error",
            expected: .serverError("Server error (500)"),
            description: "Upload failed: Server error (500)"
        )
    }

    func testJSON500ReportsServerMessage() async {
        await assertUploadError(
            status: 500, body: #"{"error":"Upload storage unavailable","code":"STORAGE_ERROR"}"#,
            contentType: "application/json",
            expected: .serverError("Upload storage unavailable"),
            description: "Upload failed: Upload storage unavailable"
        )
    }

    func testNonJSON400ReportsBadRequestStatus() async {
        await assertUploadError(
            status: 400, body: "Bad Request",
            expected: .serverError("Bad request (400)"),
            description: "Upload failed: Bad request (400)"
        )
    }

    private func assertUploadError(
        status: Int,
        body: String,
        contentType: String = "text/plain",
        expected: PhotoUploadError,
        description: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        URLProtocolStub.reset()
        URLProtocolStub.stub(json: body, statusCode: status, headers: ["Content-Type": contentType])
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            URLProtocolStub.reset()
        }
        let service = PhotoUploadService(uploadSession: session, accessTokenProvider: { "test-token" })

        do {
            _ = try await service.uploadCompressedPhoto(
                data: Data([0xFF, 0xD8, 0xFF]), locationId: 1, location: nil, exifMetadata: nil
            )
            XCTFail("Expected upload to fail", file: file, line: line)
        } catch {
            XCTAssertEqual(error.localizedDescription, description, file: file, line: line)
            switch (error as? PhotoUploadError, expected) {
            case let (.fileTooLarge(actual), .fileTooLarge(message)),
                 let (.serverError(actual), .serverError(message)):
                XCTAssertEqual(actual, message, file: file, line: line)
            default:
                XCTFail("Unexpected error type or case: \(error)", file: file, line: line)
            }
        }
        XCTAssertEqual(URLProtocolStub.requestCount, 1, file: file, line: line)
        XCTAssertFalse(service.isUploading, file: file, line: line)
    }
}
