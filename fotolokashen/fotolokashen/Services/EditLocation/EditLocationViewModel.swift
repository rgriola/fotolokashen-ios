//
//  EditLocationViewModel.swift
//  fotolokashen
//
//  Form state, photo metadata drafts, and the save pipeline for `EditLocationView`.
//
//  Owns 16 published form fields, parsed tags, photo loading, and the multi-step
//  save (metadata PATCH before staged photo deletions).
//

import Foundation
import Observation
import SwiftUI

private struct PhotoMetadataDraftState {
    struct CaptionDraft {
        let value: String?
    }

    var captions: [Int: CaptionDraft] = [:]
    var selectedPrimaryPhotoID: Int?
    var hasCompleteMetadata = false
}

@MainActor
struct EditLocationAssessmentOperations {
    let access: (Int) async throws -> SiteAssessmentAccessSnapshot
    let availability: () async throws -> Bool

    static var production: Self {
        Self(
            access: { try await LocationService.shared.fetchSiteAssessmentAccess(locationID: $0, source: .saved) },
            availability: { try await LocationService.shared.fetchSiteAssessmentAvailability() }
        )
    }
}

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
    @ObservationIgnored private let permanentPermission: @MainActor () -> Bool
    @ObservationIgnored private let assessmentOperations: EditLocationAssessmentOperations

    // MARK: - Form State (Basic Info)

    var locationName: String = ""
    var locationType: String = "OTHER"
    var details: String = ""   // Maps to Location.details (free-text from iOS Create form)

    // MARK: - Form State (Production Details)

    var productionNotes: String = ""
    var entryPoint: String = ""
    var parking: String = ""
    var access: String = ""
    var operatingHours: String = ""
    var contactPerson: String = ""
    var contactPhone: String = ""
    var permitCostText: String = "0.00"
    var restrictions: String = ""
    var assessmentLighting = ""
    var assessmentPower = ""
    var assessmentFacilities = ""
    var assessmentCamera = ""
    var assessmentLodging = ""
    private(set) var siteAssessmentAvailability: SiteAssessmentAvailabilityState = .loading
    private(set) var hasAuthorizedSavedFields = false
    @ObservationIgnored private var originalAssessment: SiteAssessment?
    @ObservationIgnored private var originalEntryPoint: String?
    @ObservationIgnored private var originalParking: String?
    @ObservationIgnored private var originalAccess: String?
    @ObservationIgnored private var originalOperatingHours: String?
    @ObservationIgnored private var originalContactPerson: String?
    @ObservationIgnored private var originalContactPhone: String?
    @ObservationIgnored private var originalRestrictions: String?
    var indoorOutdoor: String = ""
    var isPermanent: Bool = false

    // MARK: - Form State (Production Date)

    var hasProductionDate: Bool = false
    var productionDate: Date = ProductionDate.today()

    // MARK: - Form State (UserSave fields)

    var color: String = ""
    var tagsText: String = ""  // comma-separated
    private var visibilityWasEdited = false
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
    @ObservationIgnored private let photoAdditionModel: EditorPhotoAddModel
    private var photoMetadataDraftState = PhotoMetadataDraftState()
    @ObservationIgnored private var photoLoadInProgress = false
    @ObservationIgnored private let fetchPhotos: @MainActor (Int) async throws -> PhotosResponse

    // MARK: - Save State

    private(set) var isSaving: Bool = false
    /// A returned update did not confirm the requested audience.
    private(set) var visibilityNeedsConfirmation = false
    /// A save did not complete, but some changes may have committed.
    private(set) var savePartiallyCompleted = false
    enum PartialSaveStatus: Equatable {
        case patchConfirmed
        case patchUnconfirmed
    }
    private(set) var partialSaveStatus: PartialSaveStatus?
    /// Best available metadata for the partial callback, never pre-delete photos.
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

    // MARK: - Field Limits (mirror Web/API validation)

    static let nameLimit = 50
    static let textLimit200 = 200
    static let textLimit500 = 500
    static let textLimit2000 = 2000
    static let operatingHoursLimit = textLimit500
    static let restrictionsLimit = textLimit2000
    static let contactPersonLimit = 100
    static let contactPhoneLimit = 50
    static let tagCountLimit = 20
    static let tagLengthLimit = 25
    // Matches the web tag control's ECMAScript whitespace and trim rules.
    private static let tagWhitespace = CharacterSet(
        charactersIn: "\t\n\u{000B}\u{000C}\r \u{00A0}\u{1680}"
            + "\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}"
            + "\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}"
            + "\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
    )

    enum LimitedTextField: CaseIterable {
        case name
        case productionNotes
        case entryPoint
        case parking
        case access
        case operatingHours
        case contactPerson
        case contactPhone
        case restrictions
        case details
    }

    // MARK: - Init

    init(
        location: Location,
        canManagePermanent: @escaping @MainActor () -> Bool = { false },
        saveOperations: SaveOperations? = nil,
        assessmentOperations: EditLocationAssessmentOperations? = nil,
        fetchPhotos: @escaping @MainActor (Int) async throws -> PhotosResponse = { locationID in
            try await APIClient.shared.get("/api/locations/\(locationID)/photos?limit=100")
        }
    ) {
        self.location = location
        self.permanentPermission = canManagePermanent
        self.saveOperations = saveOperations ?? .production
        self.assessmentOperations = assessmentOperations ?? .production
        self.fetchPhotos = fetchPhotos
        self.photoAdditionModel = EditorPhotoAddModel(locationID: location.id)
        populateForm()
    }

    // MARK: - Computed

    var canManagePermanent: Bool { permanentPermission() }

    var parsedTags: [String] {
        tagsText
            .split(separator: ",")
            .map { $0.trimmingCharacters(in: Self.tagWhitespace) }
            .filter { !$0.isEmpty }
    }

    private var originalTags: [String] { location.tags ?? [] }

    /// Also recognizes semantically equivalent comma/space formatting, while
    /// retaining the exact original payload for untouched legacy tag values.
    private var tagsAreUnchanged: Bool {
        tagsText == originalTags.joined(separator: ", ") || parsedTags == originalTags
    }

    private static func hasValidTagCharacters(_ tag: String) -> Bool {
        tag.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 45, 48...57, 65...90, 97...122:
                true
            default:
                tagWhitespace.contains(scalar)
            }
        }
    }

    /// A changed value must meet the API limit; an untouched legacy value is
    /// allowed through unchanged so unrelated edits do not destroy old data.
    func validationMessage(for field: LimitedTextField) -> String? {
        let value = textValue(for: field)
        if field == .name && value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Location name is required."
        }
        let original = originalValue(for: field)
        let limit = limit(for: field)
        guard value != (original ?? ""), value.utf16.count > limit else { return nil }
        let label = label(for: field)
        let overBy = value.utf16.count - limit
        let unit = overBy == 1 ? "character" : "characters"
        return "\(limit)-character limit. (\(overBy) \(unit) over)."
    }

    func characterCountText(for field: LimitedTextField) -> String {
        "\(textValue(for: field).utf16.count) of \(limit(for: field)) chars"
    }

    func accessibilityHint(for field: LimitedTextField) -> String {
        let feedback = fieldFeedbackText(for: field)
        if let message = validationMessage(for: field) {
            return message
        }
        if textValue(for: field).utf16.count > limit(for: field) {
            return "\(feedback) Shorten it to \(limit(for: field)) chars or fewer to change it."
        }
        return "\(feedback). Maximum \(limit(for: field)) characters."
    }

    func fieldFeedbackText(for field: LimitedTextField) -> String {
        if let message = validationMessage(for: field) { return message }
        let value = textValue(for: field)
        let limit = limit(for: field)
        if value.utf16.count > limit {
            return "Existing \(label(for: field).lowercased()) has \(value.utf16.count) characters, over the \(limit)-character limit, and will be preserved while unchanged."
        }
        return characterCountText(for: field)
    }

    var tagValidationMessage: String? {
        let tags = parsedTags
        guard !tagsAreUnchanged else { return nil }
        if tags.count > Self.tagCountLimit {
            let extraCount = tags.count - Self.tagCountLimit
            let unit = extraCount == 1 ? "tag" : "tags"
            return "Tags contain \(tags.count) items; the limit is \(Self.tagCountLimit). Remove \(extraCount) \(unit) before saving."
        }
        if let tag = tags.first(where: { $0.utf16.count > Self.tagLengthLimit }) {
            return "“\(tag)” is \(tag.utf16.count) characters. Max \(Self.tagLengthLimit) chars."
        }
        if Set(tags).count != tags.count {
            return "Use unique tags."
        }
        if tags.contains(where: { !Self.hasValidTagCharacters($0) }) {
            return "Only ASCII letters, numbers, spaces, and hyphens."
        }
        return nil
    }

    var tagFeedbackText: String {
        let tags = tagsAreUnchanged ? originalTags : parsedTags
        let isUnchanged = tagsAreUnchanged
        let hasDuplicateTags = Set(tags).count != tags.count
        let hasInvalidCharacters = tags.contains { !Self.hasValidTagCharacters($0) }
        let hasLegacyViolation = tags.count > Self.tagCountLimit
            || tags.contains(where: { $0.utf16.count > Self.tagLengthLimit })
            || hasDuplicateTags || hasInvalidCharacters
        if isUnchanged && hasLegacyViolation {
            return "Existing tags preserved. Edited tags must meet limits."
        }
        return tagValidationMessage
            ?? "\(parsedTags.count) of \(Self.tagCountLimit) tags. Max \(Self.tagLengthLimit) chars."
    }

    var tagAccessibilityHint: String {
        let displayTags = tagsAreUnchanged ? originalTags : parsedTags
        let status = "\(displayTags.count) of \(Self.tagCountLimit) tags. Each tag can contain up to \(Self.tagLengthLimit) characters."
        if let tagValidationMessage {
            return "\(status) \(tagValidationMessage)"
        }
        if tagFeedbackText.hasPrefix("Existing tags") {
            return "\(status) \(tagFeedbackText)"
        }
        return status
    }

    private func textValue(for field: LimitedTextField) -> String {
        switch field {
        case .name: locationName
        case .productionNotes: productionNotes
        case .entryPoint: entryPoint
        case .parking: parking
        case .access: access
        case .operatingHours: operatingHours
        case .contactPerson: contactPerson
        case .contactPhone: contactPhone
        case .restrictions: restrictions
        case .details: details
        }
    }

    private func originalValue(for field: LimitedTextField) -> String? {
        switch field {
        case .name: location.name
        case .productionNotes: location.productionNotes
        case .entryPoint: originalEntryPoint
        case .parking: originalParking
        case .access: originalAccess
        case .operatingHours: originalOperatingHours
        case .contactPerson: originalContactPerson
        case .contactPhone: originalContactPhone
        case .restrictions: originalRestrictions
        case .details: location.details
        }
    }

    private func limit(for field: LimitedTextField) -> Int {
        switch field {
        case .name: Self.nameLimit
        case .productionNotes, .restrictions, .details: Self.textLimit2000
        case .operatingHours: Self.operatingHoursLimit
        case .contactPerson: Self.contactPersonLimit
        case .contactPhone: Self.contactPhoneLimit
        case .entryPoint, .parking, .access: Self.textLimit200
        }
    }

    private func label(for field: LimitedTextField) -> String {
        switch field {
        case .name: "Location name"
        case .productionNotes: "Production notes"
        case .entryPoint: "Entry point"
        case .parking: "Parking"
        case .access: "Access"
        case .operatingHours: "Operating hours"
        case .contactPerson: "Contact person"
        case .contactPhone: "Contact phone"
        case .restrictions: "Restrictions"
        case .details: "Details"
        }
    }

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
        details = location.details ?? ""   // Populate from the `details` field (iOS Create form)
        productionNotes = location.productionNotes ?? ""
        populateWebMetadata()
        indoorOutdoor = location.indoorOutdoor ?? ""
        isPermanent = location.isPermanent ?? false
        color = location.color ?? ""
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
        if photoMetadataDraftState.selectedPrimaryPhotoID == id {
            photoMetadataDraftState.selectedPrimaryPhotoID = nil
        }
    }

    func undoAllPhotoDeletions() {
        guard canEdit else { return }
        photosToDelete.removeAll()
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

        // A nil result cannot distinguish a rejected PATCH from one that committed
        // without a usable response. Never delete or replay this draft in either case.
        guard let updated = await saveOperations.update(location, prepared.request) else {
            errorMessage = saveOperations.updateError()
            if !prepared.photoIDs.isEmpty {
                let recovery = "No staged photos were deleted. Close the editor and refresh the location before retrying."
                errorMessage = [errorMessage, recovery].compactMap { $0 }.joined(separator: "\n")
            }
            recordUnconfirmedPartialSave()
            return nil
        }
        hasCompletedSave = true
        guard !prepared.photoIDs.isEmpty else { return updated }
        let deletionComplete = await deleteMarkedPhotos(prepared.photoIDs, from: updated)
        guard let refreshed = await saveOperations.refresh(updated),
              Self.confirmsPhotoRefresh(refreshed, after: updated) else {
            recordPartialSave(confirmed: updated)
            return nil
        }
        if refreshed.photos == nil
            || refreshed.photos?.contains(where: { prepared.photoIDs.contains($0.id) }) == true {
            recordPartialSave(confirmed: updated)
        }
        if !deletionComplete {
            #if DEBUG
            dlog("EditLocationViewModel", "Photo deletion failed; refreshed state checked")
            #endif
        }
        var confirmed = updated
        confirmed.photos = refreshed.photos
        return confirmed
    }

    private func recordPartialSave(confirmed updated: Location) {
        var metadata = updated
        metadata.photos = nil
        pendingConfirmedPartialLocation = metadata
        partialSaveStatus = .patchConfirmed
        savePartiallyCompleted = true
    }

    private func recordUnconfirmedPartialSave() {
        pendingConfirmedPartialLocation = nil
        partialSaveStatus = .patchUnconfirmed
        savePartiallyCompleted = true
    }

    private func deleteMarkedPhotos(_ photoIDs: [Int], from updated: Location) async -> Bool {
        var allSucceeded = true
        for photoID in photoIDs {
            let success = await saveOperations.deletePhoto(photoID, updated)
            if !success {
                allSucceeded = false
                #if DEBUG
                dlog("EditLocationViewModel", "Failed to delete photo")
                #endif
            }
        }
        return allSucceeded
    }

}

extension EditLocationViewModel {
    enum AssessmentField: CaseIterable {
        case lighting, power, facilities, camera, lodging
    }

    /// End this save's lock; bindings captured before or during it stay stale.
    func finishSave(_ prepared: PreparedSave) {
        guard activeSaveID == prepared.id else { return }
        editGeneration &+= 1
        activeSaveID = nil
        saveExecutionStarted = false
        isSaving = false
    }

    /// Draft captions retain nil distinctly from an empty string.
    func photoCaption(id: Int) -> String? {
        if let draft = photoMetadataDraftState.captions[id] { return draft.value }
        return photos.first(where: { $0.id == id })?.caption
    }

    var canEditPhotoMetadata: Bool {
        canEdit && !isLoadingPhotos && photoMetadataDraftState.hasCompleteMetadata
            && Set(photos.map(\.id)).count == photos.count
            && photos.allSatisfy { $0.isPrimary != nil }
    }

    func setPhotoCaption(_ caption: String?, id: Int) {
        guard canEditPhotoMetadata,
              let photo = photos.first(where: { $0.id == id }),
              !photosToDelete.contains(id),
              !PhotoCaptionLimit.matches(caption, photoCaption(id: id)) else { return }
        let clippedCaption = PhotoCaptionLimit.clipped(caption)
        photoMetadataDraftState.captions[id] = PhotoCaptionLimit.matches(clippedCaption, photo.caption)
            ? nil
            : PhotoMetadataDraftState.CaptionDraft(value: clippedCaption)
    }

    /// A selection replaces every previously primary photo, including deletions.
    func selectPrimaryPhoto(id: Int) {
        guard canEditPhotoMetadata,
              photos.contains(where: { $0.id == id }),
              !photosToDelete.contains(id) else { return }
        photoMetadataDraftState.selectedPrimaryPhotoID = id
    }

    func isPhotoPrimary(id: Int) -> Bool {
        guard let photo = photos.first(where: { $0.id == id }) else { return false }
        return photoMetadataDraftState.selectedPrimaryPhotoID.map { $0 == id } ?? (photo.isPrimary == true)
    }

    /// Also permits recovery when a refreshed list no longer contains a draft.
    func discardPhotoMetadataEdits() {
        guard canEdit else { return }
        photoMetadataDraftState.captions.removeAll()
        photoMetadataDraftState.selectedPrimaryPhotoID = nil
    }

    private var photoMetadataUpdates: [PhotoMetadataUpdate] {
        let changed = photos.compactMap { photo -> PhotoMetadataUpdate? in
            let caption = photoCaption(id: photo.id)
            let primary = isPhotoPrimary(id: photo.id)
            guard !PhotoCaptionLimit.matches(caption, photo.caption)
                    || primary != (photo.isPrimary == true) else { return nil }
            return PhotoMetadataUpdate(id: photo.id, caption: caption, isPrimary: primary)
        }
        return changed.filter { !$0.isPrimary } + changed.filter { $0.isPrimary }
    }

    private var photoMetadataIsValid: Bool {
        guard !photoMetadataDraftState.captions.isEmpty
                || photoMetadataDraftState.selectedPrimaryPhotoID != nil else { return true }
        let ids = Set(photos.map(\.id))
        return photoMetadataDraftState.hasCompleteMetadata && !isLoadingPhotos
            && ids.count == photos.count && photos.allSatisfy({ $0.isPrimary != nil })
            && photoMetadataDraftState.captions.keys.allSatisfy { ids.contains($0) }
            && (photoMetadataDraftState.selectedPrimaryPhotoID.map {
                ids.contains($0) && !photosToDelete.contains($0)
            } ?? true)
            && photoMetadataUpdates.filter(\.isPrimary).count <= 1
    }

    /// Refresh capacity and reconcile uncertain associations before staging more.
    func refreshPhotoAdditions() async {
        guard canEdit, !isLoadingPhotos else { return }
        photoMetadataDraftState.hasCompleteMetadata = false
        await photoAdditionModel.refresh()
        if photoAdditionModel.errorMessage == nil, let refreshed = photoAdditionModel.serverPhotos {
            photos = refreshed
            photoMetadataDraftState.hasCompleteMetadata = true
        }
    }

    @discardableResult
    func stagePhotoAdditions(_ photos: [PipelinePhoto]) -> Int {
        guard canEdit, !isLoadingPhotos else { return 0 }
        return photoAdditionModel.add(photos)
    }

    func removePhotoAddition(id: UUID) {
        guard canEdit else { return }
        photoAdditionModel.remove(id: id)
    }

    func uploadPhotoAddition(id: UUID) async {
        guard canEdit, !isLoadingPhotos else { return }
        photoMetadataDraftState.hasCompleteMetadata = false
        await photoAdditionModel.upload(id: id)
    }

    func setPhotoAdditionCaption(_ caption: String?, id: UUID) {
        guard canEdit else { return }
        photoAdditionModel.setCaption(caption, for: id)
    }

    var photoAdditions: [EditorPhotoAddModel.Item] { photoAdditionModel.items }
    var photoAdditionError: String? { photoAdditionModel.errorMessage }
    var isAddingPhotos: Bool { photoAdditionModel.isWorking }

    var canEdit: Bool {
        !isSaving && !hasCompletedSave && !savePartiallyCompleted
            && !requiresFreshVisibilitySelection && activeSaveID == nil && !photoAdditionModel.isWorking
    }
}

extension EditLocationViewModel {
    /// Load photos for this location.
    func loadPhotos() async {
        guard canEdit, !photoLoadInProgress else { return }
        photoLoadInProgress = true
        isLoadingPhotos = true
        photoMetadataDraftState.hasCompleteMetadata = false
        let generation = editGeneration
        defer {
            photoLoadInProgress = false
            isLoadingPhotos = false
        }
        do {
            let response = try await fetchPhotos(location.id)
            guard canEdit, editGeneration == generation else { return }
            self.photos = response.photos
            self.photoMetadataDraftState.hasCompleteMetadata = response.pagination.map {
                $0.page == 1 && $0.total == response.photos.count
            } ?? false
        } catch {
            #if DEBUG
            dlog("EditLocationViewModel", "Failed to load photos")
            #endif
        }
    }

    var parsedPermitCost: Double? {
        PermitCost.parse(permitCostText)
    }

    var permitCostIsValid: Bool {
        parsedPermitCost != nil
    }

    var isSiteAssessmentAvailable: Bool {
        siteAssessmentAvailability == .available
    }

    var hasChanges: Bool {
        let originalDay = location.productionDate.map(ProductionDate.canonical)
        let selectedDay = hasProductionDate ? ProductionDate.canonical(productionDate) : nil
        return locationName != location.name
            || locationType != (location.type ?? "OTHER")
            || selectedDay != originalDay
            || productionNotes != (location.productionNotes ?? "")
            || webMetadataHasChanges
            || indoorOutdoor != (location.indoorOutdoor ?? "")
            || (canManagePermanent && isPermanent != (location.isPermanent ?? false))
            || details != (location.details ?? "")
            || !tagsAreUnchanged
            || color != (location.color ?? "")
            || visibilityWasEdited
            || !photosToDelete.isEmpty
            || !photoMetadataUpdates.isEmpty
            || !photoMetadataIsValid
    }

    var canSave: Bool {
        guard canEdit, !photoAdditionModel.hasPending,
              !locationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        guard hasChanges else { return false }
        guard photoMetadataIsValid else { return false }
        guard LimitedTextField.allCases.allSatisfy({ validationMessage(for: $0) == nil }) else { return false }
        guard webMetadataIsValid else { return false }
        let tags = parsedTags
        guard !tagsAreUnchanged else { return true }
        return tags.count <= Self.tagCountLimit
            && Set(tags).count == tags.count
            && tags.allSatisfy { tag in
                tag.utf16.count <= Self.tagLengthLimit
                    && Self.hasValidTagCharacters(tag)
            }
    }

    /// Assessment writes require both the global feature gate and a fresh,
    /// per-location owner authorization response.
    func loadSiteAssessmentAccess() async {
        siteAssessmentAvailability = .loading
        hasAuthorizedSavedFields = false
        do {
            let accessResult = try await assessmentOperations.access(location.id)
            guard case .saved(let snapshot) = accessResult else {
                siteAssessmentAvailability = .unavailable
                return
            }
            hasAuthorizedSavedFields = true
            let assessment = snapshot.siteAssessment
            originalAssessment = assessment
            originalEntryPoint = snapshot.entryPoint
            originalParking = snapshot.parking
            originalAccess = snapshot.access
            originalOperatingHours = snapshot.operatingHours
            originalContactPerson = snapshot.contactPerson
            originalContactPhone = snapshot.contactPhone
            entryPoint = snapshot.entryPoint ?? ""
            parking = snapshot.parking ?? ""
            access = snapshot.access ?? ""
            operatingHours = snapshot.operatingHours ?? ""
            contactPerson = snapshot.contactPerson ?? ""
            contactPhone = snapshot.contactPhone ?? ""
            assessmentLighting = assessment?.lighting ?? ""
            assessmentPower = assessment?.power ?? ""
            assessmentFacilities = assessment?.facilities ?? ""
            assessmentCamera = assessment?.camera ?? ""
            assessmentLodging = assessment?.lodging ?? ""
            do {
                let isEnabled = try await assessmentOperations.availability()
                siteAssessmentAvailability = isEnabled ? .available : .unavailable
            } catch {
                siteAssessmentAvailability = .failed(error.localizedDescription)
            }
        } catch is CancellationError {
            siteAssessmentAvailability = .unavailable
        } catch {
            siteAssessmentAvailability = .failed(error.localizedDescription)
        }
    }

    private var webMetadataHasChanges: Bool {
        entryPoint != (originalEntryPoint ?? "")
            || parking != (originalParking ?? "")
            || access != (originalAccess ?? "")
            || operatingHours != (originalOperatingHours ?? "")
            || contactPerson != (originalContactPerson ?? "")
            || contactPhone != (originalContactPhone ?? "")
            || (hasAuthorizedSavedFields && parsedPermitCost != (location.permitCost ?? 0))
            || (hasAuthorizedSavedFields && !permitCostIsValid)
            || restrictions != (originalRestrictions ?? "")
            || assessmentHasChanges
    }

    private var webMetadataIsValid: Bool {
        (!hasAuthorizedSavedFields || permitCostIsValid)
            && AssessmentField.allCases.allSatisfy { assessmentValidationMessage(for: $0) == nil }
    }

    private var assessmentHasChanges: Bool {
        guard isSiteAssessmentAvailable else { return false }
        return assessmentLighting != (originalAssessment?.lighting ?? "")
            || assessmentPower != (originalAssessment?.power ?? "")
            || assessmentFacilities != (originalAssessment?.facilities ?? "")
            || assessmentCamera != (originalAssessment?.camera ?? "")
            || assessmentLodging != (originalAssessment?.lodging ?? "")
    }

    func assessmentValidationMessage(for field: AssessmentField) -> String? {
        let value: String
        let original: String?
        switch field {
        case .lighting:
            (value, original) = (assessmentLighting, originalAssessment?.lighting)
        case .power:
            (value, original) = (assessmentPower, originalAssessment?.power)
        case .facilities:
            (value, original) = (assessmentFacilities, originalAssessment?.facilities)
        case .camera:
            (value, original) = (assessmentCamera, originalAssessment?.camera)
        case .lodging:
            (value, original) = (assessmentLodging, originalAssessment?.lodging)
        }
        let count = value.utf16.count
        guard isSiteAssessmentAvailable, value != (original ?? ""), count > Self.textLimit2000 else {
            return nil
        }
        let excess = count - Self.textLimit2000
        let unit = excess == 1 ? "char" : "chars"
        return "\(count) / \(Self.textLimit2000) chars.\(excess) \(unit) over."
    }

    private func populateWebMetadata() {
        entryPoint = location.entryPoint ?? ""
        parking = location.parking ?? ""
        access = location.access ?? ""
        operatingHours = location.operatingHours ?? ""
        contactPerson = location.contactPerson ?? ""
        contactPhone = location.contactPhone ?? ""
        permitCostText = PermitCost.display(location.permitCost)
        restrictions = location.restrictions ?? ""
        originalEntryPoint = location.entryPoint
        originalParking = location.parking
        originalAccess = location.access
        originalOperatingHours = location.operatingHours
        originalContactPerson = location.contactPerson
        originalContactPhone = location.contactPhone
        originalRestrictions = location.restrictions
    }
}

extension EditLocationViewModel {
    /// Build a PATCH body without changing an untouched visibility or production day.
    func makeUpdateRequest() -> UpdateLocationRequest {
        let originalDay = location.productionDate.map(ProductionDate.canonical)
        let selectedDay = hasProductionDate ? ProductionDate.canonical(productionDate) : nil
        func changedText(_ value: String, from original: String?) -> String? {
            value == (original ?? "") ? nil : value
        }

        var request = UpdateLocationRequest(
            name: locationName == location.name ? nil : locationName,
            type: locationType == (location.type ?? "OTHER") ? nil : locationType,
            productionDate: selectedDay != originalDay ? selectedDay : nil,
            isPermanent: canManagePermanent && isPermanent != (location.isPermanent ?? false) ? isPermanent : nil,
            tags: tagsAreUnchanged ? nil : parsedTags,
            color: changedText(color, from: location.color),
            visibility: visibilityWasEdited && visibility?.isConfirmed == true ? visibility : nil,
            expectedVisibilityVersion: visibilityWasEdited ? location.visibilityVersion : nil,
            expectedUserSaveId: visibilityWasEdited ? location.userSaveId : nil,
            expectedVisibilityPolicy: visibilityWasEdited ? visibilityPolicy : nil
        )
        let photoUpdates = photoMetadataUpdates
        request.photos = photoUpdates.isEmpty ? nil : photoUpdates
        Self.applyNullableText(
            productionNotes, original: location.productionNotes, field: .productionNotes,
            keyPath: \.productionNotes, to: &request
        )
        Self.applyNullableText(
            entryPoint, original: originalEntryPoint, field: .entryPoint,
            keyPath: \.entryPoint, to: &request
        )
        Self.applyNullableText(
            parking, original: originalParking, field: .parking,
            keyPath: \.parking, to: &request
        )
        Self.applyNullableText(
            operatingHours, original: originalOperatingHours, field: .operatingHours,
            keyPath: \.operatingHours, to: &request
        )
        Self.applyNullableText(
            contactPerson, original: originalContactPerson, field: .contactPerson,
            keyPath: \.contactPerson, to: &request
        )
        Self.applyNullableText(
            contactPhone, original: originalContactPhone, field: .contactPhone,
            keyPath: \.contactPhone, to: &request
        )
        Self.applyNullableText(
            restrictions, original: originalRestrictions, field: .restrictions,
            keyPath: \.restrictions, to: &request
        )
        request.siteAssessment = changedSiteAssessment()
        Self.applyNullableText(
            access, original: originalAccess, field: .access,
            keyPath: \.access, to: &request
        )
        Self.applyNullableText(
            details, original: location.details, field: .details,
            keyPath: \.details, to: &request
        )
        Self.applyNullableText(
            indoorOutdoor, original: location.indoorOutdoor, field: .indoorOutdoor,
            keyPath: \.indoorOutdoor, to: &request
        )
        if originalDay != nil && selectedDay == nil {
            request.clearProductionDate()
        }
        if hasAuthorizedSavedFields, let selectedPermitCost = parsedPermitCost,
           selectedPermitCost != location.permitCost {
            request.permitCost = selectedPermitCost
        }
        return request
    }

    /// PATCH only changed assessment leaves. Shared logistics fields are sent
    /// through their top-level keys, allowing the server to synchronize them
    /// without conflicting duplicate values in the nested assessment.
    private func changedSiteAssessment() -> SiteAssessment? {
        guard isSiteAssessmentAvailable else { return nil }
        var delta = SiteAssessment()
        var changed = false
        applyAssessmentText(
            assessmentLighting, original: originalAssessment?.lighting, keyPath: \.lighting,
            clear: { $0.clearLighting() }, to: &delta, changed: &changed
        )
        applyAssessmentText(
            assessmentPower, original: originalAssessment?.power, keyPath: \.power,
            clear: { $0.clearPower() }, to: &delta, changed: &changed
        )
        applyAssessmentText(
            assessmentFacilities, original: originalAssessment?.facilities, keyPath: \.facilities,
            clear: { $0.clearFacilities() }, to: &delta, changed: &changed
        )
        applyAssessmentText(
            assessmentCamera, original: originalAssessment?.camera, keyPath: \.camera,
            clear: { $0.clearCamera() }, to: &delta, changed: &changed
        )
        applyAssessmentText(
            assessmentLodging, original: originalAssessment?.lodging, keyPath: \.lodging,
            clear: { $0.clearLodging() }, to: &delta, changed: &changed
        )
        return changed ? delta : nil
    }

    private func applyAssessmentText(
        _ value: String,
        original: String?,
        keyPath: WritableKeyPath<SiteAssessment, String?>,
        clear: (inout SiteAssessment) -> Void,
        to assessment: inout SiteAssessment,
        changed: inout Bool
    ) {
        guard value != (original ?? "") else { return }
        changed = true
        if value.isEmpty {
            if original != nil { clear(&assessment) }
        } else {
            assessment[keyPath: keyPath] = value
        }
    }

    private static func applyNullableText(
        _ value: String,
        original: String?,
        field: UpdateLocationRequest.NullableField,
        keyPath: WritableKeyPath<UpdateLocationRequest, String?>,
        to request: inout UpdateLocationRequest
    ) {
        guard value != (original ?? "") else { return }
        if value.isEmpty {
            if original != nil { request.clear(field) }
        } else {
            request[keyPath: keyPath] = value
        }
    }
}

extension EditLocationViewModel {
    var legacyIndoorOutdoor: String? {
        guard let value = location.indoorOutdoor, !value.isEmpty,
              !["indoor", "outdoor", "both"].contains(value) else { return nil }
        return value
    }
}
