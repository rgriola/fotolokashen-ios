@testable import fotolokashen
import CoreLocation
import UIKit
import XCTest

@MainActor
final class LocationDraftTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func makePhoto() -> PipelinePhoto {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image {
            $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        return PipelinePhoto(source: .camera, image: image, exif: EXIFMetadata(latitude: 40.7, longitude: -74))
    }

    func testDraftDisplayTitleUsesNameThenAddressThenPlaceholder() {
        var form = LocationDraftForm()
        XCTAssertEqual(form.displayTitle, "Title TBD")
        form.address = GeocodedAddress(
            placeId: "pier", formattedAddress: "123 Pier Road",
            streetNumber: nil, street: nil, city: nil, state: nil, zipcode: nil
        )
        form.name = " \n"
        XCTAssertEqual(form.displayTitle, "123 Pier Road")
        form.name = "Pier"
        XCTAssertEqual(form.displayTitle, "Pier")
        form.name = ""
        form.address = GeocodedAddress(
            placeId: "pier", formattedAddress: " ",
            streetNumber: nil, street: nil, city: nil, state: nil, zipcode: nil
        )
        XCTAssertEqual(form.displayTitle, "Title TBD")
    }

    private func content(name: String, photos: [PipelinePhoto]) -> LocationDraftContent {
        let viewModel = CreateLocationViewModel(photoLocation: CLLocation(latitude: 40.7, longitude: -74))
        viewModel.locationName = name
        return LocationDraftContent(
            form: viewModel.draftForm,
            photos: photos.map { LocationDraftPhoto(id: $0.id, source: $0.source, exif: $0.exifMetadata) }
        )
    }

    private func savedSession(
        _ store: LocationDraftStore, ownerId: Int = 1
    ) async -> (LocationDraftSession, PipelinePhoto) {
        let session = LocationDraftSession(store: store)
        session.assignOwner(ownerId)
        let photo = makePhoto()
        await session.save(content(name: "Pier", photos: [photo]), photos: [photo])?.value
        return (session, photo)
    }

    func testDraftSurvivesRelaunchWithFormAndPhotos() async throws {
        let (session, photo) = await savedSession(LocationDraftStore(directory: directory))

        let relaunched = LocationDraftStore(directory: directory)
        let draft = try XCTUnwrap(relaunched.draft(id: session.draftId, ownerId: 1))
        let restored = CreateLocationViewModel(photoLocation: nil)
        restored.restore(draft.content.form)

        XCTAssertEqual(restored.locationName, "Pier")
        XCTAssertEqual(restored.selectedLocation?.coordinate.latitude, 40.7)
        XCTAssertEqual(relaunched.photos(for: draft).map(\.id), [photo.id])
        XCTAssertEqual(relaunched.photos(for: draft).first?.exifMetadata?.longitude, -74)
    }

    func testDraftsAreVisibleAndDeletableOnlyByTheirOwner() async {
        let store = LocationDraftStore(directory: directory)
        let (mine, photo) = await savedSession(store, ownerId: 1)
        let (theirs, _) = await savedSession(store, ownerId: 2)
        let file = store.photoURL(photo.id, draftId: mine.draftId, ownerId: 1)

        XCTAssertEqual(store.drafts(ownerId: 1).map(\.id), [mine.draftId])
        XCTAssertNil(store.draft(id: theirs.draftId, ownerId: 1))

        store.deleteAll(ownerId: 1)

        XCTAssertTrue(store.drafts(ownerId: 1).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.drafts(ownerId: 2).map(\.id), [theirs.draftId])
    }

    func testFinishedDraftIsNotRecreatedByAPendingSave() async {
        let store = LocationDraftStore(directory: directory)
        let session = LocationDraftSession(store: store)
        session.assignOwner(1)
        let photo = makePhoto()
        let write = session.save(content(name: "Pier", photos: [photo]), photos: [photo])

        session.finish()
        await write?.value

        XCTAssertTrue(store.drafts(ownerId: 1).isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(
            atPath: store.photoURL(photo.id, draftId: session.draftId, ownerId: 1).path
        ))
    }

    func testInterruptedWarningClearsOnlyWhenTheServerRejectedTheRequest() async throws {
        let store = LocationDraftStore(directory: directory)
        let (session, _) = await savedSession(store)

        session.submissionStarted()
        session.submissionFailed(URLError(.timedOut))
        XCTAssertNotNil(try XCTUnwrap(store.draft(id: session.draftId, ownerId: 1)).submissionStartedAt)

        session.submissionFailed(APIError.apiError("Invalid name", nil))
        XCTAssertNil(try XCTUnwrap(store.draft(id: session.draftId, ownerId: 1)).submissionStartedAt)
    }

    func testRemovedPhotosAndEmptiedDraftsAreDeletedFromDisk() async {
        let store = LocationDraftStore(directory: directory)
        let (session, photo) = await savedSession(store)
        let file = store.photoURL(photo.id, draftId: session.draftId, ownerId: 1)

        await session.save(content(name: "Pier", photos: []), photos: [])?.value
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(store.drafts(ownerId: 1).count, 1)

        await session.save(content(name: "", photos: []), photos: [])?.value
        XCTAssertTrue(store.drafts(ownerId: 1).isEmpty)
    }
}
