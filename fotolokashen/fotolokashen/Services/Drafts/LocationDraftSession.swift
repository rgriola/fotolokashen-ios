//
//  LocationDraftSession.swift
//  fotolokashen
//
//  Keeps one Create Location form backed by one draft.
//

import Foundation
import OSLog

@MainActor
final class LocationDraftSession {
    let draftId: UUID
    private(set) var ownerId: Int?
    let store: LocationDraftStore
    private var submissionStartedAt: Date?
    private var isFinished = false
    private var isHandedOff = false
    private var pendingWrite: Task<Void, Never>?
    private var latestContent: LocationDraftContent?
    private var latestPhotos: [PipelinePhoto] = []

    init(draftId: UUID? = nil, submissionStartedAt: Date? = nil, store: LocationDraftStore? = nil) {
        self.draftId = draftId ?? UUID()
        self.submissionStartedAt = submissionStartedAt
        self.store = store ?? .shared
    }

    /// The first owner wins, so a later account switch can't move a draft.
    func assignOwner(_ id: Int?) {
        if ownerId == nil { ownerId = id }
    }

    /// Writes run one at a time, so an older snapshot can't overwrite a newer one.
    @discardableResult
    func save(_ content: LocationDraftContent, photos: [PipelinePhoto]) -> Task<Void, Never>? {
        guard !isFinished, let ownerId else { return nil }
        latestContent = content
        latestPhotos = photos
        let previous = pendingWrite
        let task = Task { [weak self] in
            await previous?.value
            await self?.writeLatest(ownerId: ownerId)
        }
        pendingWrite = task
        return task
    }

    private func writeLatest(ownerId: Int) async {
        guard !isFinished, let content = latestContent else { return }
        guard content.isWorthKeeping else {
            store.delete(draftId: draftId, ownerId: ownerId)
            return
        }
        do {
            try await store.writePhotos(latestPhotos, draftId: draftId, ownerId: ownerId)
            // The form may have been saved or discarded while photos were written.
            guard !isFinished else {
                if !isHandedOff { store.delete(draftId: draftId, ownerId: ownerId) }
                return
            }
            try store.save(
                content, draftId: draftId, ownerId: ownerId, submissionStartedAt: submissionStartedAt
            )
        } catch {
            Log.persistence.error("Could not save location draft")
        }
    }

    // MARK: - Submission

    func submissionStarted() {
        submissionStartedAt = Date()
        guard let ownerId else { return }
        store.setSubmissionStarted(submissionStartedAt, draftId: draftId, ownerId: ownerId)
    }

    /// Keeps the warning unless the failure proves no location was created.
    func submissionFailed(_ error: Error) {
        let wasRejected: Bool
        switch error {
        case APIError.unauthorized, APIError.forbidden, APIError.notFound,
             APIError.rateLimited, APIError.apiError, is LegalConsentError:
            wasRejected = true
        default:
            wasRejected = false
        }
        guard wasRejected, let ownerId else { return }
        submissionStartedAt = nil
        store.setSubmissionStarted(nil, draftId: draftId, ownerId: ownerId)
    }

    /// The location exists, so the draft now only tracks its photo uploads and
    /// the form must no longer autosave over it.
    func handOff(_ content: LocationDraftContent, photos: [PipelinePhoto]) async {
        guard !isFinished, let ownerId else { return }
        isFinished = true
        isHandedOff = true
        submissionStartedAt = nil
        await pendingWrite?.value
        do {
            // Record the location first so a relaunch can't create it again.
            try store.save(content, draftId: draftId, ownerId: ownerId, submissionStartedAt: nil)
            try await store.writePhotos(photos, draftId: draftId, ownerId: ownerId)
            store.update(content, draftId: draftId, ownerId: ownerId)
        } catch {
            Log.persistence.error("Could not keep photos for upload")
        }
    }

    /// The user deleted the draft.
    func finish() {
        isFinished = true
        guard let ownerId else { return }
        store.delete(draftId: draftId, ownerId: ownerId)
    }
}
