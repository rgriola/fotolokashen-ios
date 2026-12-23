//
//  EditLocationViewModel.swift
//  fotolokashen
//
//  Phase 2a-3: form state + change tracking + save pipeline for `EditLocationView`.
//
//  Owns 16 published form fields, parsed tags, photo loading, and the multi-step
//  save (visibility PATCH first when requested; otherwise photos first).
//

import Foundation
import Observation
import SwiftUI

@Observable
@MainActor
final class EditLocationViewModel {

    /// Injectable at the operation boundary; the default uses the production services.
    struct SaveOperations {
        var policy: @MainActor (Int) async throws -> LocationVisibilityPolicy
        var update: @MainActor (Location, UpdateLocationRequest) async -> Location?
        var deletePhoto: @MainActor (Int, Location) async -> Bool
        var refresh: @MainActor (Location) async -> Location?
        var updateError: @MainActor () -> String?

        static var production: Self {
            Self(
                policy: { try await LocationShareService.shared.visibilityPolicy(locationID: $0) },
                update: { await LocationStore.shared.updateLocation($0, request: $1) },
                deletePhoto: { await LocationStore.shared.deletePhoto(photoId: $0, from: $1) },
                refresh: { location in
                    let repository = LocationStore.shared.repository
                    guard let saveID = location.userSaveId,
                          repository.locations.contains(where: {
                              $0.id == location.id && $0.userSaveId == saveID
                          }) else { return nil }
                    let snapshot = repository.visibilitySnapshot()
                    do {
                        let refreshed = try await LocationService.shared.fetchLocation(userSaveId: saveID)
                        guard repository.isCurrentVisibilitySnapshot(snapshot),
                              EditLocationViewModel.confirmsPhotoRefresh(refreshed, after: location),
                              repository.locations.contains(where: {
                                  $0.id == location.id && $0.userSaveId == saveID
                              }) else { return nil }
                        repository.applyPhotoRefresh(refreshed, for: location, since: snapshot)
                        return repository.locations.first {
                            $0.id == location.id && $0.userSaveId == saveID
                        }
                    } catch {
                        return nil
                    }
                },
                updateError: { LocationStore.shared.errorMessage }
            )
        }
    }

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
    /// The visibility PATCH was confirmed, but photo deletion or refresh was not.
    private(set) var savePartiallyCompleted = false
    /// Confirmed PATCH metadata for the partial callback, never pre-delete photos.
    private(set) var pendingConfirmedPartialLocation: Location?
    /// A visibility save can no longer be retried from this stale editor.
    private(set) var requiresFreshVisibilitySelection = false
    private(set) var visibilityPolicy: LocationVisibilityPolicy?
    // Keep the form locked after success until the view dismisses.
    private var hasCompletedSave = false
    var errorMessage: String?
    // A snapshot belongs to this view model and may only be executed once.
    @ObservationIgnored private var activeSaveID: UUID?
    @ObservationIgnored private var saveExecutionStarted = false
    @ObservationIgnored private var editGeneration: UInt64 = 0
    @ObservationIgnored private let saveOperations: SaveOperations

    // MARK: - Field Limits (mirror server)

    static let nameLimit = 50
    static let textLimit200 = 200
    static let textLimit500 = 500
    static let textLimit2000 = 2000

    // MARK: - Init

    init(location: Location, saveOperations: SaveOperations? = nil) {
        self.location = location
        self.saveOperations = saveOperations ?? .production
        populateForm()
    }

    // MARK: - Computed

    var parsedTags: [String] {
        tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    var canEdit: Bool {
        !isSaving && !hasCompletedSave && !requiresFreshVisibilitySelection && activeSaveID == nil
    }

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

    /// Fetch the serving policy before presenting any audience-dependent copy.
    func loadVisibilityPolicy() async {
        do {
            visibilityPolicy = try await saveOperations.policy(location.id)
        } catch {
            visibilityPolicy = nil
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
            expectedUserSaveId: visibilityWasEdited ? location.userSaveId : nil,
            expectedVisibilityPolicy: visibilityWasEdited ? visibilityPolicy : nil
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

    /// Check the raw GET before repository reconciliation can promote its version.
    nonisolated static func confirmsPhotoRefresh(_ refreshed: Location, after updated: Location) -> Bool {
        guard let saveID = updated.userSaveId,
              refreshed.id == updated.id, refreshed.userSaveId == saveID,
              let savedVersion = updated.visibilityVersion,
              let version = refreshed.visibilityVersion, version >= savedVersion,
              let visibility = updated.confirmedVisibility,
              refreshed.confirmedVisibility == visibility else { return false }
        return true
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

        if prepared.request.visibility != nil {
            guard let expectedPolicy = prepared.request.expectedVisibilityPolicy else {
                errorMessage = "The current visibility policy could not be confirmed. Refresh this location and reopen the editor before changing its audience."
                requiresFreshVisibilitySelection = true
                return nil
            }
            do {
                let currentPolicy = try await saveOperations.policy(location.id)
                guard currentPolicy == expectedPolicy else {
                    errorMessage = "The visibility policy changed. Refresh this location and reopen the editor before choosing an audience again."
                    requiresFreshVisibilitySelection = true
                    return nil
                }
            } catch {
                errorMessage = "The current visibility policy could not be confirmed. Refresh this location and reopen the editor before changing its audience."
                requiresFreshVisibilitySelection = true
                return nil
            }
        }

        // A visibility write is attempted before separate photo-delete requests.
        // If its policy/version fence conflicts or the result is uncertain, do
        // not perform those additional destructive operations.
        if prepared.request.visibility != nil {
            guard let updated = await saveOperations.update(location, prepared.request) else {
                errorMessage = saveOperations.updateError()
                requiresFreshVisibilitySelection = true
                return nil
            }
            if Self.confirmsVisibility(prepared.request.visibility, in: updated) {
                // Never replay this versioned PATCH, even if a subsequent operation fails.
                hasCompletedSave = true
                guard !prepared.photoIDs.isEmpty else { return updated }
                var deletionComplete = true
                for photoID in prepared.photoIDs {
                    if !(await saveOperations.deletePhoto(photoID, updated)) {
                        deletionComplete = false
                        break
                    }
                }
                // A failed delete may still have committed; refresh in both cases.
                guard let refreshed = await saveOperations.refresh(updated),
                      Self.confirmsPhotoRefresh(refreshed, after: updated) else {
                    recordPartialSave(confirmed: updated)
                    return nil
                }
                if !deletionComplete || refreshed.photos == nil
                    || refreshed.photos?.contains(where: { prepared.photoIDs.contains($0.id) }) == true {
                    recordPartialSave(confirmed: updated)
                }
                return refreshed
            } else {
                visibilityNeedsConfirmation = true
                requiresFreshVisibilitySelection = true
            }
            return updated
        }

        // Preserve the established ordering for edits that do not change visibility.
        await deleteMarkedPhotos(prepared.photoIDs)
        guard let updated = await saveOperations.update(location, prepared.request) else {
            errorMessage = saveOperations.updateError()
            return nil
        }
        hasCompletedSave = true
        return updated
    }

    private func recordPartialSave(confirmed updated: Location) {
        var metadata = updated
        metadata.photos = nil
        pendingConfirmedPartialLocation = metadata
        savePartiallyCompleted = true
    }

    private func deleteMarkedPhotos(_ photoIDs: [Int]) async {
        for photoID in photoIDs {
            let success = await saveOperations.deletePhoto(photoID, location)
            if !success {
                #if DEBUG
                dlog("EditLocationViewModel", "Failed to delete photo")
                #endif
            }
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
