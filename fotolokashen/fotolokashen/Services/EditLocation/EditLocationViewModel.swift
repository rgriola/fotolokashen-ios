//
//  EditLocationViewModel.swift
//  fotolokashen
//
//  Phase 2a-3: form state + change tracking + save pipeline for `EditLocationView`.
//
//  Owns 16 published form fields, parsed tags, photo loading, and the multi-step
//  save (delete marked photos → PATCH location). Behavior parity with the inline
//  `populateForm` / `loadPhotos` / `saveChanges` that previously lived in the view.
//

import Foundation
import Observation
import SwiftUI

@Observable
@MainActor
final class EditLocationViewModel {

    nonisolated struct PreparedSave: Sendable {
        let request: UpdateLocationRequest
        let photoIDs: [Int]
        fileprivate let id: UUID
    }

    // MARK: - Source of Truth

    let location: Location

    // MARK: - Form State (Basic Info)

    var locationName: String = ""
    var locationType: String = "OTHER"
    var notes: String = ""
    var details: String = ""   // Maps to Location.details (free-text from iOS Create form)

    // MARK: - Form State (Production Details)

    var productionNotes: String = ""
    var entryPoint: String = ""
    var parking: String = ""
    var access: String = ""
    var indoorOutdoor: String = ""
    var isPermanent: Bool = false

    // MARK: - Form State (Production Date)

    var hasProductionDate: Bool = false
    var productionDate: Date = ProductionDate.today()

    // MARK: - Form State (UserSave fields)

    var isFavorite: Bool = false
    var personalRating: Double = 0
    var color: String = ""
    var caption: String = ""
    var tagsText: String = ""  // comma-separated
    @ObservationIgnored private var visibilityWasEdited = false
    @ObservationIgnored private var storedVisibility: LocationVisibility?
    var visibility: LocationVisibility? {
        get {
            access(keyPath: \.visibility)
            return storedVisibility
        }
        set {
            guard canEdit else { return }
            // Count an explicit selection even when it equals the previous value.
            withMutation(keyPath: \.visibility) {
                storedVisibility = newValue
                visibilityWasEdited = true
            }
        }
    }

    // MARK: - Photos State

    var photos: [DetailPhoto] = []
    var isLoadingPhotos: Bool = true
    var photosToDelete: [Int] = []

    // MARK: - Save State

    private(set) var isSaving: Bool = false
    /// A returned update did not confirm the requested audience.
    private(set) var visibilityNeedsConfirmation = false
    // Keep the form locked after success until the view dismisses.
    private var hasCompletedSave = false
    var errorMessage: String?
    // A snapshot belongs to this view model and may only be executed once.
    @ObservationIgnored private var activeSaveID: UUID?
    @ObservationIgnored private var saveExecutionStarted = false
    @ObservationIgnored private var editGeneration: UInt64 = 0

    // MARK: - Field Limits (mirror server)

    static let nameLimit = 50
    static let textLimit200 = 200
    static let textLimit500 = 500
    static let textLimit2000 = 2000

    // MARK: - Init

    init(location: Location) {
        self.location = location
        populateForm()
    }

    // MARK: - Computed

    var parsedTags: [String] {
        tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var canEdit: Bool { !isSaving && !hasCompletedSave && activeSaveID == nil }

    var canSave: Bool { canEdit && !locationName.isEmpty }

    /// Ignore stale control callbacks once a save locks the form.
    func editableBinding<Value>(_ binding: Binding<Value>) -> Binding<Value> {
        let generation = editGeneration
        return Binding(
            get: { binding.wrappedValue },
            set: { [weak self] value, transaction in
                guard let self, self.canEdit, self.editGeneration == generation else { return }
                binding.transaction(transaction).wrappedValue = value
            }
        )
        .transaction(binding.transaction)
    }

    // MARK: - Form Population

    /// Populate form fields from the existing location data.
    private func populateForm() {
        locationName = location.name
        locationType = location.type ?? "OTHER"
        notes = location.notes ?? ""
        details = location.details ?? ""   // Populate from the `details` field (iOS Create form)
        productionNotes = location.productionNotes ?? ""
        entryPoint = location.entryPoint ?? ""
        parking = location.parking ?? ""
        access = location.access ?? ""
        indoorOutdoor = location.indoorOutdoor ?? ""
        isPermanent = location.isPermanent ?? false
        isFavorite = location.isFavorite ?? false
        personalRating = location.personalRating ?? 0
        color = location.color ?? ""
        caption = location.caption ?? ""
        tagsText = (location.tags ?? []).joined(separator: ", ")
        visibility = location.confirmedVisibility
        visibilityWasEdited = false

        if let date = location.productionDate {
            hasProductionDate = true
            productionDate = date
        } else {
            hasProductionDate = false
        }
    }

    // MARK: - Photos

    /// Load photos for this location.
    func loadPhotos() async {
        do {
            let response: PhotosResponse = try await APIClient.shared.get(
                "/api/locations/\(location.id)/photos"
            )
            self.photos = response.photos
            self.isLoadingPhotos = false
        } catch {
            #if DEBUG
            dlog("EditLocationViewModel", "Failed to load photos")
            #endif
            self.isLoadingPhotos = false
        }
    }

    func markPhotoForDeletion(_ id: Int) {
        guard canEdit else { return }
        if !photosToDelete.contains(id) {
            photosToDelete.append(id)
        }
    }

    func undoAllPhotoDeletions() {
        guard canEdit else { return }
        photosToDelete.removeAll()
    }

    // MARK: - Field Trimming Helpers

    /// Apply the per-field character limits — call from `.onChange` modifiers in the view.
    func enforceLimits() {
        guard canEdit else { return }
        applyLimits()
    }

    private func applyLimits() {
        if locationName.count > Self.nameLimit { locationName = String(locationName.prefix(Self.nameLimit)) }
        if details != (location.details ?? "") && details.count > Self.textLimit2000 { details = String(details.prefix(Self.textLimit2000)) }
        if productionNotes != (location.productionNotes ?? "") && productionNotes.count > Self.textLimit2000 { productionNotes = String(productionNotes.prefix(Self.textLimit2000)) }
        if entryPoint != (location.entryPoint ?? "") && entryPoint.count > Self.textLimit200 { entryPoint = String(entryPoint.prefix(Self.textLimit200)) }
        if parking != (location.parking ?? "") && parking.count > Self.textLimit200 { parking = String(parking.prefix(Self.textLimit200)) }
        if access != (location.access ?? "") && access.count > Self.textLimit200 { access = String(access.prefix(Self.textLimit200)) }
        if notes != (location.notes ?? "") && notes.count > Self.textLimit500 { notes = String(notes.prefix(Self.textLimit500)) }
        if caption != (location.caption ?? "") && caption.count > Self.textLimit200 { caption = String(caption.prefix(Self.textLimit200)) }
    }

    /// Build a PATCH body without changing an untouched visibility or production day.
    func makeUpdateRequest() -> UpdateLocationRequest {
        let originalDay = location.productionDate.map(ProductionDate.canonical)
        let selectedDay = hasProductionDate ? ProductionDate.canonical(productionDate) : nil
        func changedText(_ value: String, from original: String?) -> String? {
            value == (original ?? "") ? nil : value
        }

        var request = UpdateLocationRequest(
            name: locationName == location.name ? nil : locationName,
            notes: changedText(notes, from: location.notes),
            type: locationType == (location.type ?? "OTHER") ? nil : locationType,
            productionDate: selectedDay != originalDay ? selectedDay : nil,
            productionNotes: changedText(productionNotes, from: location.productionNotes),
            entryPoint: changedText(entryPoint, from: location.entryPoint),
            parking: changedText(parking, from: location.parking),
            access: changedText(access, from: location.access),
            indoorOutdoor: changedText(indoorOutdoor, from: location.indoorOutdoor),
            isPermanent: isPermanent == (location.isPermanent ?? false) ? nil : isPermanent,
            details: changedText(details, from: location.details),
            tags: parsedTags == (location.tags ?? []) ? nil : parsedTags,
            isFavorite: isFavorite == (location.isFavorite ?? false) ? nil : isFavorite,
            personalRating: personalRating == (location.personalRating ?? 0) ? nil : personalRating,
            color: changedText(color, from: location.color),
            visibility: visibilityWasEdited && visibility?.isConfirmed == true ? visibility : nil,
            expectedVisibilityVersion: visibilityWasEdited ? location.visibilityVersion : nil,
            expectedUserSaveId: visibilityWasEdited ? location.userSaveId : nil
        )
        if originalDay != nil && selectedDay == nil {
            request.clearProductionDate()
        }
        return request
    }

    // MARK: - Save

    /// An explicit audience is confirmed only by the returned server value.
    nonisolated static func confirmsVisibility(_ requested: LocationVisibility?, in updated: Location) -> Bool {
        guard let requested else { return true }
        guard let returned = updated.confirmedVisibility else { return false }
        return returned == requested
    }

    /// Start saving and capture the form before an asynchronous task is launched.
    func beginSave() -> PreparedSave? {
        guard canSave, activeSaveID == nil else { return nil }
        let id = UUID()
        editGeneration &+= 1
        activeSaveID = id
        isSaving = true
        errorMessage = nil
        visibilityNeedsConfirmation = false
        // Normalize under the lock before capturing the single-use snapshot.
        applyLimits()
        return PreparedSave(request: makeUpdateRequest(), photoIDs: photosToDelete, id: id)
    }

    /// Return the server's updated location even if its audience is unconfirmed.
    func saveChanges(_ prepared: PreparedSave) async -> Location? {
        guard activeSaveID == prepared.id, !saveExecutionStarted else { return nil }
        saveExecutionStarted = true
        defer {
            finishSave(prepared)
        }

        // Step 1: Delete marked photos
        for photoId in prepared.photoIDs {
            let success = await LocationStore.shared.deletePhoto(photoId: photoId, from: location)
            if !success {
                #if DEBUG
                dlog("EditLocationViewModel", "Failed to delete photo")
                #endif
            }
        }

        // Step 2: Update location fields
        if let updated = await LocationStore.shared.updateLocation(location, request: prepared.request) {
            if Self.confirmsVisibility(prepared.request.visibility, in: updated) {
                hasCompletedSave = true
            } else {
                visibilityNeedsConfirmation = true
            }
            return updated
        } else {
            errorMessage = LocationStore.shared.errorMessage
            return nil
        }
    }

    /// End this save's lock; bindings captured before or during it stay stale.
    func finishSave(_ prepared: PreparedSave) {
        guard activeSaveID == prepared.id else { return }
        editGeneration &+= 1
        activeSaveID = nil
        saveExecutionStarted = false
        isSaving = false
    }
}
