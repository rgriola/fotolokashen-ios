@testable import fotolokashen
import Foundation
import UIKit
import XCTest

/// Uses the shared authorization state; run with parallel testing disabled.
@MainActor
final class PendingPhotoUploaderTests: XCTestCase {
    private var directory: URL!
    private var tokenRefresher: TestTokenRefresher!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        tokenRefresher = TestTokenRefresher()
        APIClient.setTokenRefresher(tokenRefresher)
    }

    override func tearDown() async throws {
        APIClient.setTokenRefresher(nil)
        try? FileManager.default.removeItem(at: directory)
    }

    private func makePhoto() -> PipelinePhoto {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 4, height: 4)).image {
            $0.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        }
        return PipelinePhoto(source: .camera, image: image)
    }

    private func makeDraft(
        store: LocationDraftStore, photos: [PipelinePhoto]
    ) async -> LocationDraftSession {
        let session = LocationDraftSession(store: store)
        session.assignOwner(1)
        var content = LocationDraftContent(form: LocationDraftForm(), photos: photos.map(LocationDraftPhoto.init))
        content.uploadLocationId = 10
        await session.handOff(content, photos: photos)
        return session
    }

    private func uploader(
        _ server: FakePhotoServer, store: LocationDraftStore, draftId: UUID
    ) throws -> PendingPhotoUploader {
        let draft = try XCTUnwrap(store.draft(id: draftId, ownerId: 1))
        return PendingPhotoUploader(
            draftId: draftId, ownerId: 1, content: draft.content,
            photos: store.photos(for: draft), store: store, operations: server.operations
        )
    }

    func testFailedPhotoSurvivesRelaunchAndOnlyItIsRetried() async throws {
        let server = FakePhotoServer()
        server.failingStages = [2]
        let photos = [makePhoto(), makePhoto()]
        let session = await makeDraft(store: LocationDraftStore(directory: directory), photos: photos)
        let store = LocationDraftStore(directory: directory)

        let first = await (try uploader(server, store: store, draftId: session.draftId)).upload()
        XCTAssertFalse(first)
        XCTAssertEqual(store.draft(id: session.draftId, ownerId: 1)?.content.photos.map(\.id), [photos[1].id])

        let retried = await (try uploader(server, store: store, draftId: session.draftId)).upload()
        XCTAssertTrue(retried)
        XCTAssertEqual(server.attached.count, 2)
        XCTAssertNil(store.draft(id: session.draftId, ownerId: 1))
    }

    func testAttachWithLostResponseIsNotRepeated() async throws {
        let server = FakePhotoServer()
        server.losesNextAttachResponse = true
        let store = LocationDraftStore(directory: directory)
        let session = await makeDraft(store: store, photos: [makePhoto()])

        let first = await (try uploader(server, store: store, draftId: session.draftId)).upload()
        XCTAssertFalse(first)
        let retried = await (try uploader(server, store: store, draftId: session.draftId)).upload()

        XCTAssertTrue(retried)
        XCTAssertEqual(server.stageCount, 1)
        XCTAssertEqual(server.attached.count, 1)
    }

    func testRejectedAttachReusesTheStoredFile() async throws {
        let server = FakePhotoServer()
        server.rejectsNextAttach = true
        let store = LocationDraftStore(directory: directory)
        let session = await makeDraft(store: store, photos: [makePhoto()])

        _ = await (try uploader(server, store: store, draftId: session.draftId)).upload()
        let retried = await (try uploader(server, store: store, draftId: session.draftId)).upload()

        XCTAssertTrue(retried)
        XCTAssertEqual(server.stageCount, 1)
        XCTAssertEqual(server.attached.count, 1)
    }

    func testDiscardedDraftIsNotRecreatedByAnUpload() async throws {
        let server = FakePhotoServer()
        server.failingStages = [1]
        let store = LocationDraftStore(directory: directory)
        let session = await makeDraft(store: store, photos: [makePhoto()])
        let upload = try uploader(server, store: store, draftId: session.draftId)

        store.delete(draftId: session.draftId, ownerId: 1)
        _ = await upload.upload()

        XCTAssertNil(store.draft(id: session.draftId, ownerId: 1))
    }

    func testFormAutosaveCannotOverwriteAPendingUpload() async {
        let store = LocationDraftStore(directory: directory)
        let photo = makePhoto()
        let session = await makeDraft(store: store, photos: [photo])

        await session.save(
            LocationDraftContent(form: LocationDraftForm(), photos: [LocationDraftPhoto(photo)]), photos: [photo]
        )?.value

        XCTAssertEqual(store.draft(id: session.draftId, ownerId: 1)?.content.uploadLocationId, 10)
    }
}

@MainActor
private final class FakePhotoServer {
    var failingStages: Set<Int> = []
    var losesNextAttachResponse = false
    var rejectsNextAttach = false
    private(set) var stageCount = 0
    private(set) var attached: [String] = []

    var operations: PendingPhotoUploader.Operations {
        .init(
            fetch: { _, _ in
                let photos = self.attached.enumerated().map {
                    #"{"id":\#($0.offset + 1),"imagekitFilePath":"\#($0.element)","isPrimary":false}"#
                }
                return try JSONDecoder().decode(
                    PhotosResponse.self, from: Data(#"{"photos":[\#(photos.joined(separator: ","))]}"#.utf8)
                )
            },
            stage: { _, _, _, _, _ in
                self.stageCount += 1
                if self.failingStages.contains(self.stageCount) { throw URLError(.notConnectedToInternet) }
                return SecureUploadDetails(
                    fileId: "file-\(self.stageCount)", filePath: "/p/\(self.stageCount).jpg",
                    url: "https://cdn.example.test/p.jpg", thumbnailUrl: nil, width: 4, height: 4
                )
            },
            associate: { upload, _, _, _, _, _ in
                if self.rejectsNextAttach {
                    self.rejectsNextAttach = false
                    throw URLError(.cannotConnectToHost)
                }
                self.attached.append(upload.filePath)
                if self.losesNextAttachResponse {
                    self.losesNextAttachResponse = false
                    throw URLError(.networkConnectionLost)
                }
            }
        )
    }
}
