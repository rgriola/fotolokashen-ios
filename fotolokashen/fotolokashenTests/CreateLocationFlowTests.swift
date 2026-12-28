import CoreLocation
@testable import fotolokashen
import Foundation
import SwiftUI
import UIKit
import XCTest

nonisolated final class CreateLocationFlowTests: XCTestCase {
    @MainActor
    func testProductionNotesEditorStaysBoundedAndScrollableAfterLongInput() async throws {
        let draft = NSMutableString(string: "Initial notes")
        let binding = Binding<String>(
            get: { draft as String },
            set: { draft.setString($0) }
        )
        let host = UIHostingController(rootView: Form { ProductionNotesEditor(text: binding) })
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let previousKeyWindow = scene.windows.first(where: \.isKeyWindow)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 844)
        window.rootViewController = host
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            previousKeyWindow?.makeKey()
        }
        try await Task.sleep(for: .milliseconds(500))

        func findTextView(in view: UIView) -> UITextView? {
            if let textView = view as? UITextView { return textView }
            return view.subviews.lazy.compactMap { findTextView(in: $0) }.first
        }

        let textView = try XCTUnwrap(findTextView(in: host.view))
        let originalHeight = textView.bounds.height
        textView.becomeFirstResponder()
        let pastedText = String(repeating: "Long production note. ", count: 150)
        textView.insertText(pastedText)
        try await Task.sleep(for: .milliseconds(500))
        host.view.layoutIfNeeded()

        XCTAssertEqual(draft as String, "Initial notes" + pastedText)
        XCTAssertEqual(textView.bounds.height, originalHeight, accuracy: 1)
        XCTAssertTrue(textView.isScrollEnabled)
        XCTAssertGreaterThan(textView.contentSize.height, textView.bounds.height)
        textView.setContentOffset(
            CGPoint(x: 0, y: textView.contentSize.height - textView.bounds.height),
            animated: false
        )
        XCTAssertGreaterThan(textView.contentOffset.y, 0)
    }

    @MainActor
    func testSaveRequiresSelectedLocation() {
        let viewModel = CreateLocationViewModel(photoLocation: nil)
        viewModel.locationName = "Park"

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
        XCTAssertFalse(viewModel.canSave(photoCount: 1))
        XCTAssertEqual(viewModel.productionNotes.utf16.count, 2001)
    }

    @MainActor
    func testPendingTagBlocksSaveUntilAddedOrCleared() async {
        let viewModel = CreateLocationViewModel(photoLocation: CLLocation(latitude: 40.7, longitude: -74))
        viewModel.locationName = "Park"
        let photos = PhotoPickerViewModel()
        photos.photos = [PipelinePhoto(source: .camera, image: UIImage())]
        viewModel.tagInput = "scout"

        XCTAssertFalse(viewModel.canSave(photoCount: 1))
        await viewModel.save(using: photos)
        XCTAssertEqual(viewModel.tagInput, "scout")
        XCTAssertTrue(viewModel.tags.isEmpty)
        XCTAssertNil(viewModel.createdLocation)

        viewModel.addTag()
        XCTAssertEqual(viewModel.tags, ["scout"])
        XCTAssertTrue(viewModel.canSave(photoCount: 1))
        viewModel.tagInput = " \n "
        XCTAssertTrue(viewModel.canSave(photoCount: 1))
    }

    @MainActor
    func testValidationFailurePreservesDraftAndPhotos() async {
        let viewModel = CreateLocationViewModel(
            photoLocation: CLLocation(latitude: 40.7, longitude: -74)
        )
        viewModel.locationName = "Park"
        viewModel.productionNotes = String(repeating: "x", count: 2001)
        let photos = PhotoPickerViewModel()
        photos.photos = [PipelinePhoto(source: .camera, image: UIImage())]

        await viewModel.save(using: photos)

        XCTAssertEqual(viewModel.locationName, "Park")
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
        viewModel.productionNotes = " \n "
        viewModel.productionDate = try XCTUnwrap(ProductionDate.parse("2026-12-31"))
        viewModel.hasProductionDate = true
        viewModel.didChangeHasProductionDate(true)
        let photos = PhotoPickerViewModel()
        photos.photos = [PipelinePhoto(source: .camera, image: UIImage())]

        URLProtocolStub.stub(json: "{}", statusCode: 500)
        await viewModel.save(using: photos)
        let failedBody = try XCTUnwrap(URLProtocolStub.lastRequestBody)
        let failedPayload = try XCTUnwrap(JSONSerialization.jsonObject(with: failedBody) as? [String: Any])
        XCTAssertNil(failedPayload["productionNotes"])
        XCTAssertEqual(failedPayload["productionDate"] as? String, "2026-12-31")
        XCTAssertEqual(viewModel.productionNotes, " \n ")
        XCTAssertEqual(viewModel.locationName, "Park")
        XCTAssertEqual(photos.photos.count, 1)
        XCTAssertFalse(viewModel.isSaving)
        XCTAssertNil(viewModel.createdLocation)

        viewModel.productionNotes = "Lights\nand stands"
        viewModel.hasProductionDate = false
        viewModel.didChangeHasProductionDate(false)
        URLProtocolStub.stub(json: """
        {"userSave":{"id":7,"userId":8,"locationId":1,
         "location":{"id":1,"name":"Park","lat":1,"lng":2,"createdAt":"2026-01-01T00:00:00Z"}}}
        """, statusCode: 201)
        await viewModel.save(using: photos)
        let body = try XCTUnwrap(URLProtocolStub.lastRequestBody)
        let payload = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(payload["productionNotes"] as? String, "Lights\nand stands")
        XCTAssertNil(payload["productionDate"])
        XCTAssertNil(payload["details"])
        XCTAssertNil(payload["indoorOutdoor"])
        XCTAssertNil(payload["isPermanent"])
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
