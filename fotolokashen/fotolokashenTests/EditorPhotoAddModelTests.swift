@testable import fotolokashen
import Foundation
import UIKit
import XCTest

/// Focused coverage for the editor photo-add model's capacity and receipt state.
/// Uses the shared authorization state; run with parallel testing disabled.
@MainActor
final class EditorPhotoAddModelTests: XCTestCase {
    private var tokenRefresher: TestTokenRefresher!

    override func setUp() async throws {
        try await super.setUp()
        tokenRefresher = TestTokenRefresher()
        APIClient.setTokenRefresher(tokenRefresher)
    }

    override func tearDown() async throws {
        APIClient.setTokenRefresher(nil)
        tokenRefresher = nil
        try await super.tearDown()
    }

    func testAddAcceptsOnlyRemainingCapacityIncludingReservations() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.success(try decode(photosResponse(count: 23))))

        await model.refresh()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try XCTUnwrap(model.serverPhotos).count, 23)
        let candidates = makePhotos(4)
        let accepted = model.add(candidates)

        XCTAssertEqual(accepted, 2)
        XCTAssertEqual(model.items.count, 2)
        XCTAssertTrue(model.items.allSatisfy { isReady($0.state) })
        XCTAssertEqual(model.add(makePhotos(1)), 0)
    }

    func testStagingFailureIsRecordedAsUploadFailure() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await model.refresh()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try XCTUnwrap(model.serverPhotos).count, 0)
        let photo = makePhotos(1)[0]
        XCTAssertEqual(model.add([photo]), 1)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.failure(URLError(.badServerResponse)))
        await model.upload(id: photo.id)

        let state = try XCTUnwrap(model.items.first?.state)
        XCTAssertTrue(isUploadFailed(state))
        XCTAssertEqual(service.calls, ["fetch:10", "fetch:10", "stage"])
    }

    func testStagedCaptionIsPresentInAssociationPayload() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await model.refresh()
        XCTAssertNil(model.errorMessage)
        let photo = makePhotos(1)[0]
        XCTAssertEqual(model.add([photo]), 1)
        model.setCaption("Before association", for: photo.id)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.success(try decode(stagedUploadResponse(filePath: "/editor/caption.jpg"))))
        service.associationReplies.append(.success(try decode(
            #"{"id":78,"imagekitFilePath":"/editor/caption.jpg","url":"https://cdn.example.test/photo.jpg","thumbnailUrl":"https://cdn.example.test/thumb.jpg","uploadedAt":"2026-01-01T00:00:00Z","isPrimary":false}"#
        )))
        let started = expectation(description: "Association reached")
        let gate = EditorPhotoTestGate(started: started)
        service.associationGate = gate
        defer { gate.release() }
        let task = Task { await model.upload(id: photo.id) }
        await fulfillment(of: [started], timeout: 2)

        let request = try XCTUnwrap(service.associationRequests.first)
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )
        XCTAssertEqual(body["filePath"] as? String, "/editor/caption.jpg")
        XCTAssertEqual(body["caption"] as? String, "Before association")
        XCTAssertEqual(service.calls, ["fetch:10", "fetch:10", "stage", "associate:10"])
        gate.release()
        await task.value
        XCTAssertTrue(isUploaded(try XCTUnwrap(model.items.first?.state), photoID: 78))
    }

    func testStagedCaptionIsClippedBeforeAssociation() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await model.refresh()
        XCTAssertNil(model.errorMessage)
        let photo = makePhotos(1)[0]
        XCTAssertEqual(model.add([photo]), 1)

        let expected = String(repeating: "😀", count: 50)
        model.setCaption(expected + "x", for: photo.id)
        let caption = try XCTUnwrap(model.items.first?.photo.caption)
        XCTAssertEqual(Array(caption.utf16), Array(expected.utf16))
        XCTAssertLessThanOrEqual(caption.utf16.count, 100)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.success(try decode(stagedUploadResponse(filePath: "/editor/caption.jpg"))))
        service.associationReplies.append(.success(try decode(
            #"{"id":78,"imagekitFilePath":"/editor/caption.jpg","url":"https://cdn.example.test/photo.jpg","thumbnailUrl":"https://cdn.example.test/thumb.jpg","uploadedAt":"2026-01-01T00:00:00Z","isPrimary":false}"#
        )))
        await model.upload(id: photo.id)

        let request = try XCTUnwrap(service.associationRequests.first)
        let body = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(request)) as? [String: Any]
        )
        let associatedCaption = try XCTUnwrap(body["caption"] as? String)
        XCTAssertEqual(Array(associatedCaption.utf16), Array(expected.utf16))
        XCTAssertEqual(service.calls, ["fetch:10", "fetch:10", "stage", "associate:10"])
    }

    func testUploadingAndAssociatingStatesAreObservable() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await model.refresh()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try XCTUnwrap(model.serverPhotos).count, 0)
        let photo = makePhotos(1)[0]
        XCTAssertEqual(model.add([photo]), 1)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.success(try decode(stagedUploadResponse(filePath: "/editor/file-2.jpg"))))
        service.associationReplies.append(.success(try decode(
            #"{"id":78,"imagekitFilePath":"/editor/file-2.jpg","url":"https://cdn.example.test/photo.jpg","thumbnailUrl":"https://cdn.example.test/thumb.jpg","uploadedAt":"2026-01-01T00:00:00Z","isPrimary":false}"#
        )))
        let uploadStarted = expectation(description: "Upload request started")
        let uploadGate = EditorPhotoTestGate(started: uploadStarted)
        service.stageGate = uploadGate
        let associationStarted = expectation(description: "Association request started")
        let associationGate = EditorPhotoTestGate(started: associationStarted)
        service.associationGate = associationGate
        defer {
            uploadGate.release()
            associationGate.release()
        }

        let uploadTask = Task { await model.upload(id: photo.id) }
        await fulfillment(of: [uploadStarted], timeout: 2)
        XCTAssertTrue(isUploading(try XCTUnwrap(model.items.first?.state)))
        uploadGate.release()

        await fulfillment(of: [associationStarted], timeout: 2)
        XCTAssertTrue(isAssociating(try XCTUnwrap(model.items.first?.state)))
        associationGate.release()
        await uploadTask.value

        XCTAssertTrue(isUploaded(try XCTUnwrap(model.items.first?.state), photoID: 78))
        XCTAssertEqual(service.calls, ["fetch:10", "fetch:10", "stage", "associate:10"])
    }

    func testUncertainAssociationIsNotReplayedAndCanBeConfirmedByRefresh() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        let stagedPath = "/editor/file-1.jpg"
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await model.refresh()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try XCTUnwrap(model.serverPhotos).count, 0)
        let photo = makePhotos(1)[0]
        XCTAssertEqual(model.add([photo]), 1)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.success(try decode(stagedUploadResponse(filePath: stagedPath))))
        service.associationReplies.append(.failure(URLError(.networkConnectionLost)))
        await model.upload(id: photo.id)

        let uncertainState = try XCTUnwrap(model.items.first?.state)
        XCTAssertTrue(isAssociationUncertain(uncertainState))
        let callsAfterFailure = service.calls
        await model.upload(id: photo.id)
        XCTAssertEqual(service.calls, callsAfterFailure)
        XCTAssertEqual(
            service.calls.filter { $0 == "associate:10" }.count,
            1,
            "An uncertain association must not be blindly replayed"
        )

        service.fetchReplies.append(.success(try decode(photosResponse(count: 1, filePath: stagedPath, photoID: 77))))
        await model.refresh()

        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try XCTUnwrap(model.serverPhotos).count, 1)
        let confirmedState = try XCTUnwrap(model.items.first?.state)
        XCTAssertTrue(isUploaded(confirmedState, photoID: 77))
    }

    func testFailedOrIncompleteRefreshDoesNotAllowStaging() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.failure(URLError(.notConnectedToInternet)))
        await model.refresh()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(model.serverPhotos)
        XCTAssertEqual(model.add(makePhotos(1)), 0)

        service.fetchReplies.append(.success(try decode(
            #"{"photos":[],"pagination":{"page":1,"limit":100,"total":1,"totalPages":1}}"#
        )))
        await model.refresh()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(model.serverPhotos)
        XCTAssertEqual(model.add(makePhotos(1)), 0)
        XCTAssertEqual(service.calls, ["fetch:10", "fetch:10"])
    }

    func testRateLimitedAssociationRetriesWithRetainedReceipt() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await model.refresh()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try XCTUnwrap(model.serverPhotos).count, 0)
        let photo = makePhotos(1)[0]
        XCTAssertEqual(model.add([photo]), 1)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.success(try decode(stagedUploadResponse(filePath: "/editor/retry.jpg"))))
        service.associationReplies.append(.failure(APIError.rateLimited(retryNotBefore: .distantPast)))
        await model.upload(id: photo.id)
        guard case .associationRejected = try XCTUnwrap(model.items.first?.state) else {
            return XCTFail("Expected a retryable association rejection")
        }

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.associationReplies.append(.success(try decode(
            #"{"id":79,"imagekitFilePath":"/editor/retry.jpg","url":"https://cdn.example.test/photo.jpg","thumbnailUrl":"https://cdn.example.test/thumb.jpg","uploadedAt":"2026-01-01T00:00:00Z","isPrimary":false}"#
        )))
        await model.upload(id: photo.id)
        XCTAssertTrue(isUploaded(try XCTUnwrap(model.items.first?.state), photoID: 79))
        XCTAssertEqual(service.calls, ["fetch:10", "fetch:10", "stage", "associate:10", "fetch:10", "associate:10"])
        XCTAssertEqual(service.associatedPaths, ["/editor/retry.jpg", "/editor/retry.jpg"])
    }

    func testRateLimitedAssociationWaitsUntilRetryTime() async throws {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await model.refresh()
        XCTAssertNil(model.errorMessage)
        XCTAssertEqual(try XCTUnwrap(model.serverPhotos).count, 0)
        let photo = makePhotos(1)[0]
        XCTAssertEqual(model.add([photo]), 1)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.success(try decode(stagedUploadResponse(filePath: "/editor/wait.jpg"))))
        service.associationReplies.append(.failure(APIError.rateLimited(retryNotBefore: .distantFuture)))
        await model.upload(id: photo.id)
        guard case .associationRejected = try XCTUnwrap(model.items.first?.state) else {
            return XCTFail("Expected a retryable association rejection")
        }
        let calls = service.calls
        await model.upload(id: photo.id)
        XCTAssertEqual(service.calls, calls)
    }

    func testConsentDenialPreventsFetchAndStaging() async {
        let service = FakeEditorPhotoOperations()
        let model = EditorPhotoAddModel(locationID: 10, operations: service.operations)
        tokenRefresher.consentDenied = true
        await model.refresh()
        XCTAssertNotNil(model.errorMessage)
        XCTAssertNil(model.serverPhotos)
        XCTAssertEqual(model.add(makePhotos(1)), 0)
        XCTAssertTrue(service.calls.isEmpty)
    }

    func testSaveUploadsStagedPhotosBeforeSavingTheForm() async throws {
        let service = FakeEditorPhotoOperations()
        let fixture = try PhotoSaveFixture()
        let edit = fixture.makeEditor(photoAdditionOperations: service.operations)
        edit.isLoadingPhotos = false
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        await edit.refreshPhotoAdditions()
        XCTAssertFalse(edit.canSave)
        XCTAssertEqual(edit.stagePhotoAdditions(makePhotos(1)), 1)

        // The first attempt fails, so nothing else may be written.
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.failure(URLError(.badServerResponse)))
        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        let failed = await edit.saveChanges(try XCTUnwrap(edit.beginSave()))

        XCTAssertNil(failed)
        XCTAssertTrue(edit.photoUploadFailed)
        XCTAssertTrue(fixture.calls.isEmpty)
        XCTAssertTrue(edit.canSave)

        service.fetchReplies.append(.success(try decode(photosResponse(count: 0))))
        service.stageReplies.append(.success(try decode(stagedUploadResponse(filePath: "/editor/new.jpg"))))
        service.associationReplies.append(.success(try decode(
            #"{"id":78,"imagekitFilePath":"/editor/new.jpg","url":"https://cdn.example.test/photo.jpg","thumbnailUrl":"https://cdn.example.test/thumb.jpg","uploadedAt":"2026-01-01T00:00:00Z","isPrimary":false}"#
        )))
        service.fetchReplies.append(.success(try decode(
            photosResponse(count: 1, filePath: "/editor/new.jpg", photoID: 78)
        )))
        let saved = await edit.saveChanges(try XCTUnwrap(edit.beginSave()))

        XCTAssertNotNil(saved)
        XCTAssertFalse(edit.photoUploadFailed)
        XCTAssertEqual(fixture.calls, ["patch"])
        XCTAssertEqual(edit.photos.map(\.id), [78])
    }

    func testFailedRefreshKeepsPrimarySelectionSaveable() async throws {
        let service = FakeEditorPhotoOperations()
        let fixture = try PhotoSaveFixture()
        fixture.photoResponse = try fixture.makePhotoResponse(primaryIDs: [9])
        let edit = fixture.makeEditor(photoAdditionOperations: service.operations)
        await edit.loadPhotos()
        edit.selectPrimaryPhoto(id: 10)
        XCTAssertTrue(edit.canSave)

        service.fetchReplies.append(.failure(CancellationError()))
        await edit.refreshPhotoAdditions()

        XCTAssertNotNil(edit.photoAdditionError)
        XCTAssertTrue(edit.canEditPhotoMetadata)
        XCTAssertTrue(edit.canSave)
    }

    private func decode<T: Decodable>(_ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    private func photosResponse(count: Int, filePath: String = "/existing/photo.jpg", photoID: Int = 1) -> String {
        let photos = (0..<count).map { index in
            let path = count == 1 ? filePath : "\(filePath)-\(index)"
            return """
            {"id":\(photoID + index),"imagekitFilePath":"\(path)","isPrimary":false}
            """
        }
        return """
        {"photos":[\(photos.joined(separator: ","))],"pagination":{"page":1,"limit":100,"total":\(count),"totalPages":\(count == 0 ? 0 : 1)}}
        """
    }

    private func stagedUploadResponse(filePath: String) -> String {
        """
        {"fileId":"file-1","filePath":"\(filePath)","url":"https://cdn.example.test/photo.jpg","thumbnailUrl":null,"width":1,"height":1}
        """
    }

    private func makePhotos(_ count: Int) -> [PipelinePhoto] {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 1, height: 1)).image { context in
            UIColor.red.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1, height: 1))
        }
        return (0..<count).map { _ in
            var photo = PipelinePhoto(source: .library, image: image, stage: .compressed)
            photo.compressedData = Data([0xFF, 0xD8, 0xFF])
            return photo
        }
    }

    private func isReady(_ state: EditorPhotoAddModel.State) -> Bool {
        if case .ready = state { return true }
        return false
    }

    private func isUploadFailed(_ state: EditorPhotoAddModel.State) -> Bool {
        if case .uploadFailed = state { return true }
        return false
    }

    private func isUploading(_ state: EditorPhotoAddModel.State) -> Bool {
        if case .uploading = state { return true }
        return false
    }

    private func isAssociating(_ state: EditorPhotoAddModel.State) -> Bool {
        if case .associating = state { return true }
        return false
    }

    private func isAssociationUncertain(_ state: EditorPhotoAddModel.State) -> Bool {
        if case .associationUncertain = state { return true }
        return false
    }

    private func isUploaded(_ state: EditorPhotoAddModel.State, photoID: Int) -> Bool {
        if case .uploaded(let actualID) = state { return actualID == photoID }
        return false
    }
}

@MainActor
private final class FakeEditorPhotoOperations {
    var fetchReplies: [Result<PhotosResponse, Error>] = []
    var stageReplies: [Result<SecureUploadDetails, Error>] = []
    var associationReplies: [Result<Photo, Error>] = []
    var calls: [String] = []
    var associatedPaths: [String] = []
    var associationRequests: [AssociatePhotoRequest] = []
    var stageGate: EditorPhotoTestGate?
    var associationGate: EditorPhotoTestGate?

    var operations: EditorPhotoAddModel.Operations {
        .init(
            fetch: { locationID, _ in
                self.calls.append("fetch:\(locationID)")
                guard !self.fetchReplies.isEmpty else { throw URLError(.badServerResponse) }
                return try self.fetchReplies.removeFirst().get()
            },
            stage: { _, _, _, _ in
                self.calls.append("stage")
                if let gate = self.stageGate { await gate.wait() }
                guard !self.stageReplies.isEmpty else { throw URLError(.badServerResponse) }
                return try self.stageReplies.removeFirst().get()
            },
            associate: { upload, locationID, caption, exif, _ in
                self.calls.append("associate:\(locationID)")
                self.associatedPaths.append(upload.filePath)
                self.associationRequests.append(
                    AssociatePhotoRequest.make(upload: upload, caption: caption, location: nil, exif: exif)
                )
                if let gate = self.associationGate { await gate.wait() }
                guard !self.associationReplies.isEmpty else { throw URLError(.badServerResponse) }
                return try self.associationReplies.removeFirst().get()
            }
        )
    }
}

@MainActor
private final class EditorPhotoTestGate {
    private let started: XCTestExpectation
    private var continuation: CheckedContinuation<Void, Never>?
    private var released = false

    init(started: XCTestExpectation) {
        self.started = started
    }

    func wait() async {
        started.fulfill()
        guard !released else { return }
        await withCheckedContinuation { continuation in
            self.continuation = continuation
        }
    }

    func release() {
        released = true
        continuation?.resume()
        continuation = nil
    }
}
