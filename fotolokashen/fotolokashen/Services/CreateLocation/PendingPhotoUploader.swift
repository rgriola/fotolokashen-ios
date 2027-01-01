//
//  PendingPhotoUploader.swift
//  fotolokashen
//
//  Uploads the photos of an already-created location. Anything the server has
//  not confirmed stays in the draft so it can be retried without duplicates.
//

import CoreLocation
import Foundation
import Observation
import OSLog

@Observable
@MainActor
final class PendingPhotoUploader {
    struct Operations {
        var fetch: @MainActor (Int, AuthRequestContext) async throws -> PhotosResponse
        var stage: @MainActor (Data, String, CLLocation?, EXIFMetadata?, AuthRequestContext) async throws -> SecureUploadDetails
        var associate: @MainActor (SecureUploadDetails, Int, String?, CLLocation?, EXIFMetadata?, AuthRequestContext) async throws -> Void

        static var production: Self {
            let uploader = PhotoUploadService()
            return Self(
                fetch: EditorPhotoAddModel.Operations.production.fetch,
                stage: { data, filename, location, exif, context in
                    try await uploader.stageEditorPhoto(
                        data: data, filename: filename, exif: exif, context: context, location: location
                    )
                },
                associate: { upload, locationId, caption, location, exif, context in
                    _ = try await uploader.associateEditorPhoto(
                        upload, locationId: locationId, caption: caption, exif: exif,
                        context: context, location: location
                    )
                }
            )
        }
    }

    /// The server deletes unattached uploads after seven days.
    static let receiptLifetime: TimeInterval = 6 * 24 * 60 * 60

    /// Stops two screens from uploading the same draft at once.
    private static var activeDrafts: Set<UUID> = []

    let draftId: UUID
    private let ownerId: Int?
    private(set) var content: LocationDraftContent
    private(set) var isUploading = false
    private(set) var errorMessage: String?

    var remainingCount: Int { content.photos.count }
    var isComplete: Bool { content.photos.isEmpty }

    @ObservationIgnored private let photos: [UUID: PipelinePhoto]
    @ObservationIgnored private let store: LocationDraftStore
    @ObservationIgnored private let operations: Operations
    private let compressor = PhotoCompressionService()

    init(
        draftId: UUID,
        ownerId: Int?,
        content: LocationDraftContent,
        photos: [PipelinePhoto],
        store: LocationDraftStore? = nil,
        operations: Operations? = nil
    ) {
        self.draftId = draftId
        self.ownerId = ownerId
        self.content = content
        self.photos = Dictionary(photos.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        self.store = store ?? .shared
        self.operations = operations ?? .production
    }

    /// Returns true once every photo is confirmed on the location.
    @discardableResult
    func upload(progress: (@MainActor (Double) -> Void)? = nil) async -> Bool {
        guard let locationId = content.uploadLocationId else { return false }
        guard !Self.activeDrafts.contains(draftId) else { return false }
        guard let context = APIClient.originatingRequestContext ?? APIClient.currentRequestContext(),
              APIClient.protectedWorkAllowed(context) else {
            errorMessage = LegalConsentError.unavailable.localizedDescription
            return false
        }
        Self.activeDrafts.insert(draftId)
        isUploading = true
        errorMessage = nil
        defer {
            Self.activeDrafts.remove(draftId)
            isUploading = false
        }

        let pending = content.photos
        var serverPaths: Set<String>?
        for (index, entry) in pending.enumerated() {
            guard !Task.isCancelled, APIClient.protectedWorkAllowed(context) else { break }
            // The user may have discarded the draft while an earlier photo was uploading.
            guard content.photos.contains(where: { $0.id == entry.id }) else { continue }
            do {
                var receipt = entry.receipt
                if let existing = receipt {
                    // An earlier attach may have succeeded without us hearing back.
                    if serverPaths == nil {
                        let response = try await operations.fetch(locationId, context)
                        serverPaths = Set(response.photos.compactMap(\.imagekitFilePath))
                    }
                    if serverPaths?.contains(existing.upload.filePath) == true {
                        confirm(entry.id)
                        progress?(Double(index + 1) / Double(pending.count))
                        continue
                    }
                    if Date().timeIntervalSince(existing.stagedAt) > Self.receiptLifetime {
                        receipt = nil
                    }
                }
                if receipt == nil {
                    receipt = try await stage(entry, context: context)
                }
                guard let receipt else { continue }
                try await operations.associate(
                    receipt.upload, locationId, entry.caption, photoLocation, entry.exif, context
                )
                confirm(entry.id)
                progress?(Double(index + 1) / Double(pending.count))
            } catch {
                errorMessage = error.localizedDescription
                Log.photos.error("Pending photo upload failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            }
        }
        return isComplete
    }

    private var photoLocation: CLLocation? { content.form.photoCoordinate?.location }

    private func stage(_ entry: LocationDraftPhoto, context: AuthRequestContext) async throws -> UploadReceipt {
        guard let photo = photos[entry.id],
              let data = await compressor.compress(photo.originalImage) else {
            throw PhotoUploadError.compressionFailed
        }
        let upload = try await operations.stage(
            data, "photo_\(entry.id.uuidString).jpg", photoLocation, entry.exif, context
        )
        let receipt = UploadReceipt(upload: upload, stagedAt: Date())
        if let index = content.photos.firstIndex(where: { $0.id == entry.id }) {
            content.photos[index].receipt = receipt
            persist()
        }
        return receipt
    }

    private func confirm(_ photoId: UUID) {
        content.photos.removeAll { $0.id == photoId }
        persist()
    }

    private func persist() {
        guard let ownerId else { return }
        if content.photos.isEmpty {
            store.delete(draftId: draftId, ownerId: ownerId)
        } else {
            store.update(content, draftId: draftId, ownerId: ownerId)
        }
    }
}
