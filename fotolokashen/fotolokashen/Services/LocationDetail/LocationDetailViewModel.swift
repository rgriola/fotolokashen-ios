import Foundation
import Observation
import SwiftUI

/// Phase 2a-1 — ViewModel for the unified `LocationDetailView`.
///
/// Owns all data state and async lifecycle for the detail screen so the view
/// stays thin and the data flow is independently testable. Mode (owner vs
/// read-only) is encoded in a single enum instead of being scattered across
/// initialisers + an `isReadOnly` flag.
@Observable
@MainActor
final class LocationDetailViewModel {

    // MARK: - Mode

    /// Distinguishes owner mode (editable, full metadata) from read-only mode
    /// (viewing someone else's location).
    enum Mode: Equatable {
        case owner
        case readOnly(
            socialLocationId: Int?,
            ownerUsername: String,
            ownerDisplayName: String,
            inlinePhotos: [LocationPhoto]
        )

        var isReadOnly: Bool {
            if case .readOnly = self { return true }
            return false
        }

        var ownerUsername: String? {
            if case .readOnly(_, let username, _, _) = self { return username }
            return nil
        }

        var ownerDisplayName: String? {
            if case .readOnly(_, _, let name, _) = self { return name }
            return nil
        }

        var socialLocationId: Int? {
            if case .readOnly(let id, _, _, _) = self { return id }
            return nil
        }

        var inlinePhotos: [LocationPhoto] {
            if case .readOnly(_, _, _, let photos) = self { return photos }
            return []
        }
    }

    // MARK: - Published State

    // Location equality compares IDs only; always publish replacement details.
    @ObservationIgnored private var storedLocation: Location
    @ObservationIgnored private var storedVisibilitySnapshot: LocationRepository.VisibilitySnapshot
    private(set) var currentLocation: Location {
        get {
            access(keyPath: \.currentLocation)
            var location = storedLocation
            if !mode.isReadOnly {
                location.visibility = repository.effectiveVisibility(
                    for: location,
                    since: storedVisibilitySnapshot
                )
                location.visibilityVersion = repository.effectiveVisibilityVersion(
                    for: location, since: storedVisibilitySnapshot
                )
            }
            return location
        }
        set {
            let snapshot = repository.visibilitySnapshot()
            withMutation(keyPath: \.currentLocation) {
                storedLocation = newValue
                storedVisibilitySnapshot = snapshot
            }
        }
    }

    @ObservationIgnored private var storedPhotos: [DetailPhoto] = []
    var photos: [DetailPhoto] {
        get {
            access(keyPath: \.photos)
            return storedPhotos
        }
        set {
            if storedPhotos.map(\.id) != newValue.map(\.id) {
                photoRevision += 1
            }
            withMutation(keyPath: \.photos) {
                storedPhotos = newValue
            }
        }
    }

    @ObservationIgnored private(set) var photoRevision: UInt64 = 0

    @ObservationIgnored private var storedIsLoadingPhotos = true
    var isLoadingPhotos: Bool {
        get {
            access(keyPath: \.isLoadingPhotos)
            return storedIsLoadingPhotos
        }
        set {
            if storedIsLoadingPhotos != newValue {
                photoRevision += 1
            }
            withMutation(keyPath: \.isLoadingPhotos) {
                storedIsLoadingPhotos = newValue
            }
        }
    }

    @ObservationIgnored private var storedUserSaveDetails: UserSaveWithLocation?
    var userSaveDetails: UserSaveWithLocation? {
        get {
            access(keyPath: \.userSaveDetails)
            guard let details = storedUserSaveDetails else { return nil }
            if mode.isReadOnly { return details }
            let location = currentLocation
            return UserSaveWithLocation(
                id: details.id,
                userId: details.userId,
                locationId: details.locationId,
                location: details.location,
                savedAt: details.savedAt,
                color: details.color,
                isFavorite: details.isFavorite,
                personalRating: details.personalRating,
                caption: details.caption,
                tags: details.tags,
                visibility: details.id == location.userSaveId && details.locationId == location.id
                    && details.location.id == location.id
                    ? location.visibility : nil,
                visibilityVersion: location.visibilityVersion
            )
        }
        set {
            withMutation(keyPath: \.userSaveDetails) {
                storedUserSaveDetails = newValue
            }
        }
    }
    var isLoadingDetails = true
    // MainActor-only generations reject stale responses and superseded edit reloads.
    @ObservationIgnored private var detailRequestGeneration: UInt64 = 0
    @ObservationIgnored private var appliedEditGeneration: UInt64 = 0

    nonisolated struct UserSaveDetailsRequest: Sendable {
        fileprivate let generation: UInt64
        fileprivate let locationID: Int
        fileprivate let userSaveID: Int
        fileprivate let visibilitySnapshot: LocationRepository.VisibilitySnapshot
    }

    /// Keep the displayed value in sync with the current location's confirmation.
    var locationVisibility: LocationVisibility? { currentLocation.confirmedVisibility }

    // MARK: - Configuration

    let mode: Mode
    private let repository: LocationRepository
    private var hasCurrentSession: Bool {
        mode.isReadOnly || repository.isCurrentVisibilitySnapshot(storedVisibilitySnapshot)
    }

    // MARK: - Init

    init(location: Location, mode: Mode, repository: LocationRepository? = nil) {
        let repository = repository ?? LocationRepository.shared
        var initial = location
        if !mode.isReadOnly {
            initial.visibility = repository.effectiveVisibility(for: location)
            initial.visibilityVersion = repository.effectiveVisibilityVersion(for: location)
        }
        self.storedLocation = initial
        self.storedVisibilitySnapshot = repository.visibilitySnapshot()
        self.mode = mode
        self.repository = repository
    }

    // MARK: - Photo Loading

    /// Loads photos for this location.
    /// - Owner mode: fetches `/api/locations/{id}/photos`, with `currentLocation.photos` as fallback on failure.
    /// - Read-only mode: uses inline photos from `SocialLocation`; if empty,
    ///   falls back to fetching the owner's public locations and matching by id.
    func loadPhotos() async {
        await loadPhotos(forEditGeneration: nil)
    }

    private func loadPhotos(forEditGeneration expected: UInt64?) async {
        if let expected, appliedEditGeneration != expected { return }
        if case .readOnly(let socialId, let username, _, let inline) = mode {
            if !inline.isEmpty {
                photos = DetailPhoto.fromLocationPhotos(inline)
                isLoadingPhotos = false
                return
            }
            guard !username.isEmpty else {
                isLoadingPhotos = false
                return
            }
            await fetchPhotosFromPublicProfile(
                username: username,
                socialLocationId: socialId
            )
            return
        }

        // Owner mode
        guard hasCurrentSession else {
            isLoadingPhotos = false
            return
        }
        let session = storedVisibilitySnapshot
        let editGeneration = appliedEditGeneration
        let locationId = currentLocation.id
        do {
            let response: PhotosResponse = try await APIClient.shared.get(
                "/api/locations/\(locationId)/photos"
            )
            guard appliedEditGeneration == editGeneration,
                  repository.isCurrentVisibilitySnapshot(session) else { return }
            photos = response.photos
            isLoadingPhotos = false
        } catch {
            guard appliedEditGeneration == editGeneration,
                  repository.isCurrentVisibilitySnapshot(session) else { return }
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("LocationDetailViewModel", "Failed to load photos")
            }
            #endif
            photos = DetailPhoto.fromLocationPhotos(currentLocation.photos ?? [])
            isLoadingPhotos = false
        }
    }

    /// Fetches photos from a user's public locations when inline photos are
    /// empty. Used when tapping a friend's marker on the map (which doesn't
    /// hydrate photos in the social-location payload).
    private func fetchPhotosFromPublicProfile(
        username: String,
        socialLocationId: Int?
    ) async {
        do {
            let response: UserLocationsResponse = try await APIClient.shared.get(
                "/api/v1/users/\(username)/locations",
                authenticated: true
            )

            let targetId = socialLocationId ?? currentLocation.id
            if let match = response.locations.first(where: { $0.location.id == targetId }) {
                photos = DetailPhoto.fromLocationPhotos(match.location.photos ?? [])
            } else {
                #if DEBUG
                if ConfigLoader.shared.enableDebugLogging {
                    dlog("LocationDetailViewModel", "Location not found in public locations")
                }
                #endif
            }
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("LocationDetailViewModel", "Failed to fetch public photos")
            }
            #endif
        }
        isLoadingPhotos = false
    }

    // MARK: - User Save Details

    /// Loads the wrapped `UserSave` payload (owner mode only). Provides
    /// creator info shown next to the "Added" date in the header.
    func loadUserSaveDetails() async {
        await loadUserSaveDetails(forEditGeneration: nil)
    }

    private func loadUserSaveDetails(forEditGeneration expected: UInt64?) async {
        if let expected, appliedEditGeneration != expected { return }
        guard let request = beginUserSaveDetailsRequest() else { return }
        do {
            let response: UserSaveDetailResponse = try await APIClient.shared.get(
                "/api/locations/\(request.userSaveID)"
            )
            completeUserSaveDetails(response.userSave, for: request)
        } catch {
            guard completeUserSaveDetails(nil, for: request) else { return }
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("LocationDetailViewModel", "Failed to load save details")
            }
            #endif
        }
    }

    /// Begin and complete the same request separately so response ordering can
    /// be exercised without making a network request.
    func beginUserSaveDetailsRequest() -> UserSaveDetailsRequest? {
        detailRequestGeneration &+= 1
        guard !mode.isReadOnly, hasCurrentSession else {
            isLoadingDetails = false
            return nil
        }
        guard let userSaveId = currentLocation.userSaveId else {
            isLoadingDetails = false
            return nil
        }
        isLoadingDetails = true
        return UserSaveDetailsRequest(
            generation: detailRequestGeneration,
            locationID: currentLocation.id,
            userSaveID: userSaveId,
            visibilitySnapshot: repository.visibilitySnapshot()
        )
    }

    /// A nil response represents a failed fetch, not a confirmed audience.
    @discardableResult
    func completeUserSaveDetails(
        _ details: UserSaveWithLocation?,
        for request: UserSaveDetailsRequest
    ) -> Bool {
        guard detailRequestGeneration == request.generation,
              currentLocation.id == request.locationID,
              currentLocation.userSaveId == request.userSaveID else { return false }
        defer { isLoadingDetails = false }
        guard repository.isCurrentVisibilitySnapshot(request.visibilitySnapshot) else { return false }

        let validDetails = details.flatMap { details in
            details.id == request.userSaveID
                && details.locationId == request.locationID
                && details.location.id == request.locationID ? details : nil
        }
        let visibility = repository.applyDetailVisibility(
            validDetails?.visibility,
            version: validDetails?.visibilityVersion,
            for: currentLocation,
            since: request.visibilitySnapshot
        )
        var location = currentLocation
        location.visibility = visibility
        location.visibilityVersion = repository.effectiveVisibilityVersion(for: validDetails?.unwrappedLocation ?? location)
        currentLocation = location
        if let details = validDetails { userSaveDetails = details }
        return true
    }

    // MARK: - Edit Apply

    /// Record the edit synchronously, before scheduling its reload task.
    @discardableResult
    func recordEdited(_ updated: Location) -> UInt64 {
        detailRequestGeneration &+= 1
        appliedEditGeneration &+= 1
        let previous = storedLocation
        guard hasCurrentSession, updated.id == previous.id,
              updated.userSaveId == nil || previous.userSaveId == nil
                  || updated.userSaveId == previous.userSaveId else {
            isLoadingDetails = false
            return appliedEditGeneration
        }
        var result = updated
        if result.userSaveId == nil { result.userSaveId = previous.userSaveId }
        isLoadingDetails = true
        currentLocation = result
        return appliedEditGeneration
    }

    /// Only the latest recorded edit may start a detail or photo reload.
    func reloadEdited(_ generation: UInt64) async {
        guard appliedEditGeneration == generation, hasCurrentSession else { return }
        await loadUserSaveDetails(forEditGeneration: generation)
        guard appliedEditGeneration == generation, hasCurrentSession else { return }
        await loadPhotos(forEditGeneration: generation)
    }

    /// Keep a failed or mismatched edit unconfirmed without starting a refetch.
    func markVisibilityUnconfirmed(updated: Location?) {
        detailRequestGeneration &+= 1
        appliedEditGeneration &+= 1
        guard hasCurrentSession else {
            isLoadingDetails = false
            isLoadingPhotos = false
            return
        }
        let previous = currentLocation
        var result = previous
        if let updated, updated.id == previous.id,
           updated.userSaveId == nil || previous.userSaveId == nil
                || updated.userSaveId == previous.userSaveId {
            result = updated
            if result.userSaveId == nil {
                result.userSaveId = previous.userSaveId
            }
        }
        if !mode.isReadOnly && !repository.requiresVisibilityConfirmation(for: result) {
            repository.invalidateVisibility(for: result)
        }
        result.visibility = nil
        currentLocation = result
        isLoadingDetails = false
        // Any in-flight photo load was invalidated above and will not finish it.
        if isLoadingPhotos {
            isLoadingPhotos = false
        }
    }

    /// Compatibility for existing callers; new callers must record before
    /// scheduling a task so task ordering cannot reorder edits.
    func applyEdited(_ updated: Location) async {
        let generation = recordEdited(updated)
        await reloadEdited(generation)
    }
}
