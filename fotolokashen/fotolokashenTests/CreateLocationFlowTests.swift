import CoreLocation
@testable import fotolokashen
import Foundation
import UIKit
import XCTest

nonisolated final class CreateLocationFlowTests: XCTestCase {
    @MainActor
    func testSaveRequiresSelectedLocation() {
        let viewModel = CreateLocationViewModel(photoLocation: nil)
        viewModel.locationName = "Park"
        viewModel.locationDetails = "Great spot"

        XCTAssertFalse(viewModel.canSave(photoCount: 1), "No selected location = no save")
    }

    @MainActor
    func testProductionNotesUseUTF16LimitWithoutTruncating() {
        let viewModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 40.7, longitude: -74)
        )
        viewModel.locationName = "Park"
        viewModel.productionNotes = String(repeating: "😀", count: 1000)
        XCTAssertTrue(viewModel.canSave(photoCount: 1))

        viewModel.productionNotes += "x"
        viewModel.enforceLimits()

        XCTAssertFalse(viewModel.canSave(photoCount: 1))
        XCTAssertEqual(viewModel.productionNotes.utf16.count, 2001)
    }

    @MainActor
    func testValidationFailurePreservesDraftAndPhotos() async {
        let viewModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 40.7, longitude: -74)
        )
        viewModel.locationName = "Park"
        viewModel.locationDetails = "Details"
        viewModel.productionNotes = String(repeating: "x", count: 2001)
        let photos = PhotoPickerViewModel()
        photos.photos = [PipelinePhoto(source: .camera, image: UIImage())]

        await viewModel.save(using: photos)

        XCTAssertEqual(viewModel.locationName, "Park")
        XCTAssertEqual(viewModel.locationDetails, "Details")
        XCTAssertEqual(viewModel.productionNotes.count, 2001)
        XCTAssertEqual(photos.photos.count, 1)
        XCTAssertFalse(viewModel.isSaving)
        XCTAssertNil(viewModel.createdLocation)
    }

    @MainActor
    func testSaveAndFirstPhotoFailuresPreserveDraft() async throws {
        URLProtocolStub.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [URLProtocolStub.self]
        let session = URLSession(configuration: configuration)
        let refresher = TestTokenRefresher()
        APIClient.setTokenRefresher(refresher)
        defer {
            _ = refresher
            APIClient.setTokenRefresher(nil)
            URLProtocolStub.reset()
            session.invalidateAndCancel()
        }
        let client = APIClient(
            session: session,
            baseURL: try XCTUnwrap(URL(string: "https://test.fotolokashen.com")),
            accessTokenProvider: { "test-access-token" }
        )
        let viewModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 40.7, longitude: -74),
            locationService: LocationService(apiClient: client)
        )
        viewModel.locationName = "Park"
        viewModel.locationDetails = ""
        viewModel.productionNotes = " \n "
        let photos = PhotoPickerViewModel()
        photos.photos = [PipelinePhoto(source: .camera, image: UIImage())]

        URLProtocolStub.stub(json: "{}", statusCode: 500)
        await viewModel.save(using: photos)
        let failedBody = try XCTUnwrap(URLProtocolStub.lastRequestBody)
        let failedPayload = try XCTUnwrap(JSONSerialization.jsonObject(with: failedBody) as? [String: Any])
        XCTAssertNil(failedPayload["productionNotes"])
        XCTAssertEqual(viewModel.productionNotes, " \n ")
        XCTAssertEqual(viewModel.locationName, "Park")
        XCTAssertEqual(photos.photos.count, 1)
        XCTAssertFalse(viewModel.isSaving)
        XCTAssertNil(viewModel.createdLocation)

        viewModel.productionNotes = "Lights\nand stands"
        URLProtocolStub.stub(json: """
        {"userSave":{"id":7,"userId":8,"locationId":1,
         "location":{"id":1,"name":"Park","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"}}}
        """, statusCode: 201)
        await viewModel.save(using: photos)
        let body = try XCTUnwrap(URLProtocolStub.lastRequestBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["productionNotes"] as? String, "Lights\nand stands")
        XCTAssertNil(payload["details"])
        XCTAssertEqual(viewModel.productionNotes, "Lights\nand stands")
        XCTAssertEqual(viewModel.locationName, "Park")
        XCTAssertEqual(photos.photos.count, 1)
        XCTAssertEqual(viewModel.createdLocation?.id, 1)
        XCTAssertTrue(viewModel.photoUploadIncomplete)
        XCTAssertFalse(viewModel.showingSuccess)
        XCTAssertFalse(viewModel.canSave(photoCount: 1))

        let requestCount = URLProtocolStub.requestCount
        await viewModel.save(using: photos)
        XCTAssertEqual(URLProtocolStub.requestCount, requestCount)
    }
}
