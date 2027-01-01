//
//  LocationDraftStore.swift
//  fotolokashen
//
//  On-device drafts of unsaved locations. Metadata lives in a dedicated
//  SwiftData store and photos in files beside it, all excluded from backup.
//  Every read is scoped to the account that created the draft.
//

import Foundation
import Observation
import OSLog
import SwiftData
import UIKit

@Model
final class LocationDraftRecord {
    @Attribute(.unique) var id: UUID
    var ownerId: Int
    var updatedAt: Date
    var submissionStartedAt: Date?
    var contentData: Data

    init(id: UUID, ownerId: Int, contentData: Data) {
        self.id = id
        self.ownerId = ownerId
        self.updatedAt = Date()
        self.contentData = contentData
    }
}

/// A value copy for views, which may outlive the stored record.
struct LocationDraft: Identifiable {
    let id: UUID
    let ownerId: Int
    let updatedAt: Date
    /// Set while a create request is in flight or its outcome is unknown.
    let submissionStartedAt: Date?
    let content: LocationDraftContent
}

@Observable
@MainActor
final class LocationDraftStore {
    static let shared = LocationDraftStore(
        directory: URL.applicationSupportDirectory.appending(path: "LocationDrafts", directoryHint: .isDirectory)
    )

    /// Bumped on every change so views reading drafts refresh.
    private(set) var revision = 0

    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let container: ModelContainer?

    init(directory: URL) {
        self.directory = directory
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var excluded = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try excluded.setResourceValues(values)
            let schema = Schema([LocationDraftRecord.self])
            let configuration = ModelConfiguration(
                "drafts",
                schema: schema,
                url: directory.appending(path: "drafts.store")
            )
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            Log.persistence.error("Could not open the draft store")
            container = nil
        }
    }

    // MARK: - Reading

    func drafts(ownerId: Int) -> [LocationDraft] {
        _ = revision
        return records(ownerId: ownerId).compactMap { record in
            guard let content = try? JSONDecoder().decode(
                LocationDraftContent.self, from: record.contentData
            ) else { return nil }
            return LocationDraft(
                id: record.id, ownerId: record.ownerId, updatedAt: record.updatedAt,
                submissionStartedAt: record.submissionStartedAt, content: content
            )
        }
    }

    func draft(id: UUID, ownerId: Int) -> LocationDraft? {
        drafts(ownerId: ownerId).first { $0.id == id }
    }

    private func records(ownerId: Int) -> [LocationDraftRecord] {
        let descriptor = FetchDescriptor<LocationDraftRecord>(
            predicate: #Predicate { $0.ownerId == ownerId },
            sortBy: [SortDescriptor(\.updatedAt, order: .reverse)]
        )
        return (try? container?.mainContext.fetch(descriptor)) ?? []
    }

    private func record(id: UUID, ownerId: Int) -> LocationDraftRecord? {
        records(ownerId: ownerId).first { $0.id == id }
    }

    func photos(for draft: LocationDraft) -> [PipelinePhoto] {
        draft.content.photos.compactMap { photo in
            let url = photoURL(photo.id, draftId: draft.id, ownerId: draft.ownerId)
            guard let image = UIImage(contentsOfFile: url.path) else { return nil }
            var restored = PipelinePhoto(id: photo.id, source: photo.source, image: image, exif: photo.exif)
            restored.caption = photo.caption
            return restored
        }
    }

    // MARK: - Writing

    /// Writes any photo not yet on disk, off the main actor.
    func writePhotos(_ photos: [PipelinePhoto], draftId: UUID, ownerId: Int) async throws {
        let folder = draftDirectory(draftId: draftId, ownerId: ownerId)
        let pending = photos.compactMap { photo -> (URL, UIImage)? in
            let url = photoURL(photo.id, draftId: draftId, ownerId: ownerId)
            return FileManager.default.fileExists(atPath: url.path) ? nil : (url, photo.originalImage)
        }
        guard !pending.isEmpty else { return }
        try await Task.detached(priority: .userInitiated) {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for (url, image) in pending {
                guard let data = image.jpegData(compressionQuality: 0.95) else {
                    throw CocoaError(.fileWriteUnknown)
                }
                try data.write(to: url, options: .atomic)
            }
        }.value
    }

    func save(_ content: LocationDraftContent, draftId: UUID, ownerId: Int, submissionStartedAt: Date?) throws {
        guard let context = container?.mainContext else { return }
        let data = try JSONEncoder().encode(content)
        if let existing = record(id: draftId, ownerId: ownerId) {
            existing.contentData = data
            existing.submissionStartedAt = submissionStartedAt
            existing.updatedAt = Date()
        } else {
            let record = LocationDraftRecord(id: draftId, ownerId: ownerId, contentData: data)
            record.submissionStartedAt = submissionStartedAt
            context.insert(record)
        }
        try context.save()
        removePhotoFiles(notIn: content.photos, draftId: draftId, ownerId: ownerId)
        revision += 1
    }

    /// Changes an existing draft only, so a deleted one is never recreated.
    func update(_ content: LocationDraftContent, draftId: UUID, ownerId: Int) {
        guard record(id: draftId, ownerId: ownerId) != nil else { return }
        do {
            try save(content, draftId: draftId, ownerId: ownerId, submissionStartedAt: nil)
        } catch {
            Log.persistence.error("Could not update location draft")
        }
    }

    func setSubmissionStarted(_ date: Date?, draftId: UUID, ownerId: Int) {
        guard let record = record(id: draftId, ownerId: ownerId) else { return }
        record.submissionStartedAt = date
        try? container?.mainContext.save()
        revision += 1
    }

    func delete(draftId: UUID, ownerId: Int) {
        if let record = record(id: draftId, ownerId: ownerId) {
            container?.mainContext.delete(record)
            try? container?.mainContext.save()
            revision += 1
        }
        try? FileManager.default.removeItem(at: draftDirectory(draftId: draftId, ownerId: ownerId))
    }

    /// Called after the account itself has been deleted.
    func deleteAll(ownerId: Int) {
        for record in records(ownerId: ownerId) {
            container?.mainContext.delete(record)
        }
        try? container?.mainContext.save()
        try? FileManager.default.removeItem(at: ownerDirectory(ownerId))
        revision += 1
    }

    // MARK: - Files

    func photoURL(_ photoId: UUID, draftId: UUID, ownerId: Int) -> URL {
        draftDirectory(draftId: draftId, ownerId: ownerId).appending(path: "\(photoId.uuidString).jpg")
    }

    private func ownerDirectory(_ ownerId: Int) -> URL {
        directory.appending(path: "\(ownerId)", directoryHint: .isDirectory)
    }

    private func draftDirectory(draftId: UUID, ownerId: Int) -> URL {
        ownerDirectory(ownerId).appending(path: draftId.uuidString, directoryHint: .isDirectory)
    }

    private func removePhotoFiles(notIn photos: [LocationDraftPhoto], draftId: UUID, ownerId: Int) {
        let folder = draftDirectory(draftId: draftId, ownerId: ownerId)
        let kept = Set(photos.map { "\($0.id.uuidString).jpg" })
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        for file in files where !kept.contains(file) {
            try? FileManager.default.removeItem(at: folder.appending(path: file))
        }
    }
}
