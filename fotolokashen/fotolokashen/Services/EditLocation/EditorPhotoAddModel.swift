import Foundation
import Observation

/// Matches the web caption budget without splitting extended grapheme clusters.
nonisolated enum PhotoCaptionLimit {
    /// String equality alone treats differently encoded, canonically equivalent text as equal.
    static func matches(_ first: String?, _ second: String?) -> Bool {
        switch (first, second) {
        case (nil, nil):
            return true
        case let (first?, second?):
            return first.utf16.elementsEqual(second.utf16)
        default:
            return false
        }
    }

    static func clipped(_ caption: String?) -> String? {
        guard let caption else { return nil }
        var end = caption.startIndex
        var remaining = 100
        while end < caption.endIndex {
            let next = caption.index(after: end)
            let length = caption[end..<next].utf16.count
            guard length <= remaining else { break }
            remaining -= length
            end = next
        }
        return String(caption[..<end])
    }
}

/// In-memory editor additions. An uncertain association is never blindly replayed.
@Observable
@MainActor
final class EditorPhotoAddModel {
    /// Actor-isolated operation boundary; production retains the secure upload service.
    struct Operations {
        var fetch: @MainActor (Int, AuthRequestContext) async throws -> PhotosResponse
        var stage: @MainActor (Data, String, EXIFMetadata?, AuthRequestContext) async throws -> SecureUploadDetails
        var associate: @MainActor (SecureUploadDetails, Int, String?, EXIFMetadata?, AuthRequestContext) async throws -> Photo

        static var production: Self {
            let uploader = PhotoUploadService()
            return Self(
                fetch: { locationID, context in
                    try await APIClient.$originatingRequestContext.withValue(context) {
                        try await APIClient.shared.get("/api/locations/\(locationID)/photos?limit=100")
                    }
                },
                stage: { data, filename, exif, context in
                    try await uploader.stageEditorPhoto(data: data, filename: filename, exif: exif, context: context)
                },
                associate: { upload, locationID, caption, exif, context in
                    try await uploader.associateEditorPhoto(
                        upload, locationId: locationID, caption: caption, exif: exif, context: context
                    )
                }
            )
        }
    }

    enum State {
        case ready
        case uploading
        case uploadFailed(String)
        case associating
        case associationRejected(String, retryNotBefore: Date)
        case associationUncertain(String)
        case uploaded(Int)
    }

    struct Item: Identifiable {
        var photo: PipelinePhoto
        var state: State
        var id: UUID { photo.id }
    }

    private struct Receipt {
        let upload: SecureUploadDetails
        let context: AuthRequestContext
    }

    private let locationID: Int
    @ObservationIgnored private let operations: Operations
    private let compressor = PhotoCompressionService()
    @ObservationIgnored private var receipts: [UUID: Receipt] = [:]
    @ObservationIgnored private var contexts: [UUID: AuthRequestContext] = [:]
    @ObservationIgnored private var photoListSession: UUID?
    @ObservationIgnored private var boundSession: UUID?
    private(set) var items: [Item] = []
    private(set) var serverPhotos: [DetailPhoto]?
    private(set) var isWorking = false
    private(set) var errorMessage: String?

    init(locationID: Int, operations: Operations? = nil) {
        self.locationID = locationID
        self.operations = operations ?? .production
    }

    private var reservedCount: Int {
        items.reduce(0) { count, item in
            if case .uploaded = item.state { return count }
            return count + 1
        }
    }

    var hasPending: Bool { reservedCount > 0 }

    /// Fetch before staging: a failed or incomplete read never implies free capacity.
    func refresh() async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        do {
            guard let context = authorizedContext() else { throw LegalConsentError.unavailable }
            boundSession = context.session
            try await refreshPhotos(context: context)
            errorMessage = nil
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// Returns the number accepted; pending deletions do not free capacity.
    func add(_ photos: [PipelinePhoto]) -> Int {
        guard !isWorking, let serverPhotos,
              let context = authorizedContext(),
              photoListSession == context.session else { return 0 }
        let remaining = max(0, ConfigLoader.maxPhotosPerLocation - serverPhotos.count - reservedCount)
        var accepted = 0
        for photo in photos where accepted < remaining {
            guard !photo.stage.isUploaded,
                  !items.contains(where: { $0.id == photo.id }) else { continue }
            items.append(Item(photo: photo, state: .ready))
            contexts[photo.id] = context
            accepted += 1
        }
        return accepted
    }

    /// Only locally unassociated work can be discarded safely.
    func remove(id: UUID) {
        guard !isWorking, let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch items[index].state {
        case .ready, .uploadFailed, .associationRejected:
            items.remove(at: index)
            contexts.removeValue(forKey: id)
            receipts.removeValue(forKey: id)
        default:
            break
        }
    }

    /// Only change a caption while no association can have committed.
    func setCaption(_ caption: String?, for id: UUID) {
        guard !isWorking, let index = items.firstIndex(where: { $0.id == id }) else { return }
        switch items[index].state {
        case .ready, .uploadFailed, .associationRejected:
            guard !PhotoCaptionLimit.matches(caption, items[index].photo.caption) else { return }
            items[index].photo.caption = PhotoCaptionLimit.clipped(caption)
        default:
            break
        }
    }

    /// Serial execution avoids overlapping editor writes and preserves each receipt.
    func upload(id: UUID) async {
        guard !isWorking, let index = items.firstIndex(where: { $0.id == id }),
              let original = contexts[id], let context = authorizedContext(),
              original.session == context.session else {
            errorMessage = "The original session is unavailable. Reopen the editor."
            return
        }
        guard canRetryUpload(id: id, at: index) else { return }
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }

        guard await refreshCapacity(context: context) else { return }
        guard await stageUploadIfNeeded(id: id, at: index, context: context) else { return }
        await associateReceipt(id: id, at: index, context: context)
    }

    private func canRetryUpload(id: UUID, at index: Int) -> Bool {
        switch items[index].state {
        case .ready, .uploadFailed:
            return true
        case .associationRejected(_, let retryNotBefore):
            return Date() >= retryNotBefore && receipts[id] != nil
        default:
            return false
        }
    }

    private func refreshCapacity(context: AuthRequestContext) async -> Bool {
        do {
            try await refreshPhotos(context: context)
            try Task.checkCancellation()
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
        guard let serverPhotos, serverPhotos.count < ConfigLoader.maxPhotosPerLocation else {
            errorMessage = "The location already has the maximum number of photos."
            return false
        }
        return true
    }

    private func stageUploadIfNeeded(id: UUID, at index: Int, context: AuthRequestContext) async -> Bool {
        guard receipts[id] == nil else { return true }
        items[index].state = .uploading
        do {
            let data = try await compressedData(at: index)
            try Task.checkCancellation()
            let upload = try await operations.stage(
                data, "photo_\(id.uuidString).jpg", items[index].photo.exifMetadata, context
            )
            receipts[id] = Receipt(upload: upload, context: context)
            return true
        } catch {
            items[index].state = .uploadFailed(
                "\(error.localizedDescription) The upload may have left an unassociated file."
            )
            return false
        }
    }

    private func compressedData(at index: Int) async throws -> Data {
        if let compressed = items[index].photo.compressedData { return compressed }
        guard let compressed = await compressor.compress(items[index].photo.originalImage) else {
            throw PhotoUploadError.compressionFailed
        }
        items[index].photo.compressedData = compressed
        return compressed
    }

    private func associateReceipt(id: UUID, at index: Int, context: AuthRequestContext) async {
        guard let receipt = receipts[id] else { return }
        if Task.isCancelled || !APIClient.protectedWorkAllowed(context) {
            // No association was sent; the retained receipt can be retried.
            items[index].state = .associationRejected("Cancelled before association.", retryNotBefore: .distantPast)
            return
        }
        items[index].state = .associating
        do {
            let photo = try await operations.associate(
                receipt.upload, locationID, items[index].photo.caption, items[index].photo.exifMetadata, context
            )
            guard APIClient.protectedWorkAllowed(context) else {
                items[index].state = .associationUncertain("The session changed; reopen Edit Location to confirm the photo.")
                return
            }
            items[index].state = .uploaded(photo.id)
            receipts.removeValue(forKey: id)
            // Require a fresh count before accepting more selections.
            serverPhotos = nil
            photoListSession = nil
        } catch let error as APIError {
            setAssociationFailure(error, at: index)
        } catch {
            items[index].state = .associationUncertain(error.localizedDescription)
        }
    }

    private func setAssociationFailure(_ error: APIError, at index: Int) {
        if case .rateLimited(let retryNotBefore) = error {
            items[index].state = .associationRejected(error.localizedDescription, retryNotBefore: retryNotBefore)
        } else {
            items[index].state = .associationUncertain(error.localizedDescription)
        }
    }

    private func refreshPhotos(context: AuthRequestContext) async throws {
        serverPhotos = nil
        photoListSession = nil
        let response = try await operations.fetch(locationID, context)
        try Task.checkCancellation()
        guard APIClient.protectedWorkAllowed(context) else { throw CancellationError() }
        guard let pagination = response.pagination,
              pagination.page == 1, pagination.total == response.photos.count else {
            serverPhotos = nil
            throw PhotoUploadError.invalidResponse
        }
        serverPhotos = response.photos
        photoListSession = context.session
        for index in items.indices {
            guard case .associationUncertain = items[index].state,
                  let receipt = receipts[items[index].id],
                  receipt.context.session == context.session,
                  let photo = response.photos.first(where: { $0.imagekitFilePath == receipt.upload.filePath }) else {
                continue
            }
            items[index].state = .uploaded(photo.id)
            receipts.removeValue(forKey: items[index].id)
        }
    }

    private func authorizedContext() -> AuthRequestContext? {
        guard let context = APIClient.originatingRequestContext ?? APIClient.currentRequestContext(),
              APIClient.originatingSession == nil || APIClient.originatingSession == context.session,
              boundSession == nil || boundSession == context.session,
              APIClient.protectedWorkAllowed(context) else { return nil }
        return context
    }
}
