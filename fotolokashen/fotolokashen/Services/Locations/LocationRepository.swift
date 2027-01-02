import Foundation
import Observation
import OSLog

/// Owns the canonical list of the current user's saved locations and all
/// CRUD operations against `LocationService`.
///
/// Phase 2b: extracted from the legacy `LocationStore` singleton so the data
/// layer can be tested and reused independent of map-navigation concerns.
@Observable
@MainActor
final class LocationRepository {
    static let shared = LocationRepository(cache: SavedLocationCache.shared)

    // Location equality compares IDs only, so an ordinary observable array
    // setter can suppress visibility-only changes.
    @ObservationIgnored private var storedLocations: [Location] = []
    var locations: [Location] {
        get {
            access(keyPath: \.locations)
            return storedLocations
        }
        set {
            var next = newValue
            // Unversioned assignments may not clear an outstanding uncertainty.
            for index in next.indices where requiresVisibilityConfirmation(for: next[index]) {
                next[index].visibility = nil
            }
            withMutation(keyPath: \.locations) {
                storedLocations = next
            }
            persistLocations()
        }
    }

    var isLoading = false
    var errorMessage = ""
    private(set) var cacheErrorMessage = ""
    private(set) var cacheUpdatedAt: Date?
    private(set) var isShowingCachedLocations = false
    private(set) var ownerId: Int?
    @ObservationIgnored private let cache: SavedLocationCache?
    @ObservationIgnored private var restoringCache = false

    private let locationService: LocationService
    @ObservationIgnored private let config = ConfigLoader.shared

    fileprivate nonisolated struct VisibilityIdentity: Hashable, Sendable {
        let locationID: Int
        let userSaveID: Int?
    }

    nonisolated struct VisibilitySnapshot: Sendable {
        fileprivate let epoch: UUID
        fileprivate let revision: UInt64
    }

    nonisolated struct VisibilityUpdate: Sendable {
        fileprivate let epoch: UUID
        fileprivate let revision: UInt64
        fileprivate let identity: VisibilityIdentity
        fileprivate let expectedSaveID: Int?
        fileprivate let requested: LocationVisibility
        fileprivate let expectedVersion: Int?
    }

    // Only saves whose visibility changed or became uncertain need state.
    private struct VisibilityState {
        var revision: UInt64
        var visibility: LocationVisibility?
        var version: Int?
        var isUnconfirmed = false
        var readConflict: ReadConflict?
        var activeWrites: Set<UInt64> = []
    }

    private struct ReadConflict {
        var knownVisibility: LocationVisibility?
        var equalVersionConflict: Bool
    }

    // The revision is observable so an open detail screen also sees a PATCH
    // become uncertain immediately, even when its location is not in the list.
    private var visibilityRevision: UInt64 = 0
    @ObservationIgnored private var visibilityEpoch = UUID()
    @ObservationIgnored private var visibilityStates: [VisibilityIdentity: VisibilityState] = [:]
    @ObservationIgnored private var insertionRevisions: [VisibilityIdentity: UInt64] = [:]
    @ObservationIgnored private var deletionRevisions: [VisibilityIdentity: UInt64] = [:]
    private var uncertainEditRevisions: [VisibilityIdentity: UInt64] = [:]
    @ObservationIgnored private var uncertainEditRevision: UInt64 = 0
    @ObservationIgnored private var uncertainEditReads: [VisibilityIdentity: UInt64] = [:]
    @ObservationIgnored private var uncertainEditReadRevision: UInt64 = 0
    @ObservationIgnored private var detailReads: [VisibilityIdentity: UUID] = [:]

    init(locationService: LocationService? = nil, cache: SavedLocationCache? = nil) {
        // Construct inside MainActor init body to satisfy Swift 6 isolation.
        self.locationService = locationService ?? LocationService.shared
        self.cache = cache
    }

    func activateOwner(_ id: Int?) {
        guard ownerId != id else { return }
        clear()
        ownerId = id
        guard let id, let cache else { return }
        do {
            guard let snapshot = try cache.load(ownerId: id) else { return }
            restoringCache = true
            locations = snapshot.locations
            restoringCache = false
            cacheUpdatedAt = snapshot.updatedAt
            isShowingCachedLocations = true
        } catch {
            cacheErrorMessage = "Saved locations could not be restored from this device."
            Log.persistence.error("Saved-location cache restoration failed")
        }
    }

    private func persistLocations() {
        guard !restoringCache, let ownerId, let cache else { return }
        do {
            try cache.save(storedLocations, ownerId: ownerId)
            cacheErrorMessage = ""
        } catch {
            cacheErrorMessage = "Locations could not be stored for offline access."
            Log.persistence.error("Saved-location cache write failed")
        }

    }

    func cachePhotos(_ photos: [DetailPhoto], for locationId: Int) {
        guard let index = locations.firstIndex(where: { $0.id == locationId }) else { return }
        locations[index].photos = photos.map {
            LocationPhoto(id: $0.id, imagekitFilePath: $0.imagekitFilePath, isPrimary: $0.isPrimary,
                          url: $0.url, thumbnailUrl: $0.thumbnailUrl, sizes: $0.sizes, caption: $0.caption)
        }
    }

    /// Fetch locations only if we don't have any (initial load).
    func fetchLocations() async {
        #if DEBUG
        if config.enableDebugLogging {
            dlog("LocationRepository", "Fetching locations")
        }
        #endif

        guard !isLoading else { return }
        guard locations.isEmpty || isShowingCachedLocations else { return }

        await refreshLocations()
    }

    /// Force refresh locations (for pull-to-refresh or after creating new location).
    func refreshLocations() async {
        guard !isLoading else { return }
        if cache != nil, !NetworkMonitor.shared.isConnected {
            isShowingCachedLocations = true
            errorMessage = "Offline. Only previously saved locations and downloaded photos are available."
            return
        }

        isLoading = true
        errorMessage = ""
        let snapshot = visibilitySnapshot()
        defer {
            if isCurrentVisibilitySnapshot(snapshot) { isLoading = false }
        }
        do {
            // Bounded so a hung request (e.g. a URLSession task orphaned by app
            // suspension, which never fires its own timeout) can't leave
            // `isLoading` stuck true forever with no in-app recovery path.
            let refreshed = try await withTimeout(seconds: 45) { [locationService] in
                try await locationService.fetchLocations()
            }
            guard isCurrentVisibilitySnapshot(snapshot) else { return }
            applyRefreshedLocations(refreshed, since: snapshot)
            isShowingCachedLocations = false
            cacheUpdatedAt = Date()
            #if DEBUG
            if config.enableDebugLogging {
                dlog("LocationRepository", "Locations refreshed")
            }
            #endif
        } catch {
            guard isCurrentVisibilitySnapshot(snapshot) else { return }
            #if DEBUG
            if config.enableDebugLogging {
                dlog("LocationRepository", "Location refresh failed")
            }
            #endif
            errorMessage = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    /// Add a newly created location to the store without refetching.
    func addLocation(_ location: Location) {
        var inserted = location
        let snapshot = visibilitySnapshot()
        let resolved = resolveVisibility(
            location.visibility, version: location.visibilityVersion,
            for: location, since: snapshot, isList: true
        )
        inserted.visibility = resolved.visibility
        inserted.visibilityVersion = resolved.version
        visibilityRevision &+= 1
        let identity = stateKey(for: location)
            ?? VisibilityIdentity(locationID: location.id, userSaveID: location.userSaveId)
        var state = visibilityStates[identity]
            ?? VisibilityState(revision: 0, visibility: resolved.visibility, version: resolved.version)
        if !state.isUnconfirmed { state.revision = visibilityRevision }
        visibilityStates[identity] = state
        let insertionIdentity = VisibilityIdentity(locationID: location.id, userSaveID: location.userSaveId)
        insertionRevisions[insertionIdentity] = visibilityRevision
        locations.insert(inserted, at: 0)
        #if DEBUG
        if config.enableDebugLogging {
            dlog("LocationRepository", "Location added")
        }
        #endif
    }

    /// Replace the in-memory locations array (used by the SwiftData sync path).
    func replaceLocations(_ newLocations: [Location]) {
        locations = newLocations
    }
}

extension LocationRepository {
    /// Delete a location from the server and remove from local store.
    @discardableResult
    func deleteLocation(_ location: Location) async -> Bool {
        await deleteLocation(location) { [locationService] saveID in
            try await locationService.deleteLocation(userSaveId: saveID)
        }
    }

    @discardableResult
    func deleteLocation(_ location: Location, delete: (Int) async throws -> Void) async -> Bool {
        guard let userSaveId = location.userSaveId else {
            errorMessage = "Cannot delete location: missing identifier"
            return false
        }

        let snapshot = visibilitySnapshot()
        do {
            try await delete(userSaveId)
            guard isCurrentVisibilitySnapshot(snapshot) else { return false }
            let identity = VisibilityIdentity(locationID: location.id, userSaveID: userSaveId)
            visibilityRevision &+= 1
            deletionRevisions[identity] = visibilityRevision
            locations.removeAll { $0.id == location.id && $0.userSaveId == userSaveId }
            insertionRevisions.removeValue(forKey: identity)
            uncertainEditRevisions.removeValue(forKey: identity)
            uncertainEditReads.removeValue(forKey: identity)
            detailReads.removeValue(forKey: identity)
            return true
        } catch {
            guard isCurrentVisibilitySnapshot(snapshot) else { return false }
            #if DEBUG
            if config.enableDebugLogging {
                dlog("LocationRepository", "Location deletion failed")
            }
            #endif
            errorMessage = "Failed to delete location: \(error.localizedDescription)"
            return false
        }
    }

    /// Update a location on the server and in the local store.
    @discardableResult
    func updateLocation(_ location: Location, request: UpdateLocationRequest) async -> Location? {
        guard request.visibility == nil || stateKey(for: location) != nil else {
            errorMessage = "Cannot update visibility: missing save identifier"
            return nil
        }
        if request.visibility != nil {
            guard let version = request.expectedVisibilityVersion, version >= 0, version < Int32.max,
                  let saveID = request.expectedUserSaveId, saveID > 0,
                  saveID == (location.userSaveId ?? cachedSaveID(for: location.id)) else {
                errorMessage = "Reload this location before changing its visibility."
                return nil
            }
        }
        let snapshot = visibilitySnapshot()
        // A failed or timed-out PATCH can still commit. Invalidate before the
        // first suspension, not only in the error handler.
        let visibilityUpdate = request.visibility.map {
            beginVisibilityUpdate(
                for: location, requested: $0,
                expectedVersion: request.expectedVisibilityVersion
            )
        }
        do {
            let updatedLocation = try await locationService.updateLocation(
                locationId: location.id,
                request: request
            )

            guard isCurrentVisibilitySnapshot(snapshot) else { return nil }
            if let visibilityUpdate {
                return completeVisibilityUpdate(updatedLocation, for: visibilityUpdate)
            }
            return applyLocationUpdate(updatedLocation, for: location, since: snapshot)
        } catch {
            guard isCurrentVisibilitySnapshot(snapshot) else { return nil }
            if let visibilityUpdate {
                completeVisibilityUpdate(nil, for: visibilityUpdate)
            }
            #if DEBUG
            if config.enableDebugLogging {
                dlog("LocationRepository", "Location update failed")
            }
            #endif
            errorMessage = "Failed to update location: \(error.localizedDescription)"
            return nil
        }
    }

    /// Change the current user's save without requiring ownership of the underlying location.
    @discardableResult
    func updateSaveVisibility(
        _ location: Location, saveID: Int, visibility: LocationVisibility,
        version: Int, policy: LocationVisibilityPolicy
    ) async -> Location? {
        guard visibility.isConfirmed, version >= 0, version < Int32.max,
              saveID > 0, stateKey(for: location) != nil,
              saveID == (location.userSaveId ?? cachedSaveID(for: location.id)) else {
            errorMessage = "Reload this location before changing its visibility."
            return nil
        }
        errorMessage = ""
        let snapshot = visibilitySnapshot()
        let update = beginVisibilityUpdate(for: location, requested: visibility, expectedVersion: version)
        do {
            let response = try await locationService.updateSaveVisibility(
                saveID: saveID, visibility: visibility, version: version, policy: policy
            )
            guard isCurrentVisibilitySnapshot(snapshot) else { return nil }
            guard response.success else {
                completeVisibilityUpdate(nil, for: update)
                return nil
            }
            let identity = VisibilityIdentity(locationID: location.id, userSaveID: saveID)
            var updated = matchingIndex(for: identity).map { storedLocations[$0] } ?? location
            updated.userSaveId = saveID
            updated.visibility = response.visibility
            updated.visibilityVersion = response.visibilityVersion
            return completeVisibilityUpdate(updated, for: update)
        } catch {
            guard isCurrentVisibilitySnapshot(snapshot) else { return nil }
            completeVisibilityUpdate(nil, for: update)
            errorMessage = "Failed to update location: \(error.localizedDescription)"
            return nil
        }
    }

    /// Forget visibility only for the affected saved location.
    func invalidateVisibility(for location: Location) {
        _ = markUnconfirmed(for: location)
    }

    /// Delete a photo from a location and refresh the location's photos list.
    @discardableResult
    func deletePhoto(photoId: Int, from location: Location) async -> Bool {
        let snapshot = visibilitySnapshot()
        do {
            try await locationService.deletePhoto(photoId: photoId)
            guard isCurrentVisibilitySnapshot(snapshot) else { return false }

            if let userSaveId = location.userSaveId,
               locations.contains(where: { $0.id == location.id && $0.userSaveId == userSaveId }) {
                let refreshed = try await locationService.fetchLocation(userSaveId: userSaveId)
                guard isCurrentVisibilitySnapshot(snapshot) else { return false }
                applyPhotoRefresh(refreshed, for: location, since: snapshot)
            }

            return true
        } catch {
            guard isCurrentVisibilitySnapshot(snapshot) else { return false }
            #if DEBUG
            if config.enableDebugLogging {
                dlog("LocationRepository", "Photo deletion failed")
            }
            #endif
            errorMessage = "Failed to delete photo: \(error.localizedDescription)"
            return false
        }
    }

    /// Remove a location from the store (local only).
    func removeLocation(id: Int) {
        locations.removeAll { $0.id == id }
        insertionRevisions = insertionRevisions.filter { $0.key.locationID != id }
        uncertainEditRevisions = uncertainEditRevisions.filter { $0.key.locationID != id }
        uncertainEditReads = uncertainEditReads.filter { $0.key.locationID != id }
        detailReads = detailReads.filter { $0.key.locationID != id }
    }

    /// Clear all data (for logout).
    func clear() {
        ownerId = nil
        cacheUpdatedAt = nil
        cacheErrorMessage = ""
        isShowingCachedLocations = false
        visibilityEpoch = UUID()
        visibilityStates.removeAll()
        insertionRevisions.removeAll()
        deletionRevisions.removeAll()
        uncertainEditRevisions.removeAll()
        uncertainEditRevision = 0
        uncertainEditReads.removeAll()
        uncertainEditReadRevision = 0
        detailReads.removeAll()
        visibilityRevision &+= 1
        locations = []
        isLoading = false
        errorMessage = ""
    }

    // MARK: - Visibility reconciliation

    /// Require a fresh detail read for this save on subsequent navigation.
    func markUncertainEdit(for location: Location) {
        guard let saveID = location.userSaveId else { return }
        uncertainEditRevision &+= 1
        let identity = VisibilityIdentity(locationID: location.id, userSaveID: saveID)
        uncertainEditRevisions[identity] = uncertainEditRevision
    }

    func uncertainEditRevision(for location: Location) -> UInt64? {
        guard let saveID = location.userSaveId else { return nil }
        return uncertainEditRevisions[VisibilityIdentity(locationID: location.id, userSaveID: saveID)]
    }

    func beginUncertainEditRead(for location: Location) -> UInt64? {
        guard let saveID = location.userSaveId, uncertainEditRevision(for: location) != nil else { return nil }
        uncertainEditReadRevision &+= 1
        let identity = VisibilityIdentity(locationID: location.id, userSaveID: saveID)
        uncertainEditReads[identity] = uncertainEditReadRevision
        return uncertainEditReadRevision
    }

    func isCurrentUncertainEditRead(_ revision: UInt64?, for location: Location) -> Bool {
        guard let revision else { return true }
        guard let saveID = location.userSaveId else { return false }
        return uncertainEditReads[VisibilityIdentity(locationID: location.id, userSaveID: saveID)] == revision
    }

    /// Order all owner detail projections for the same save, across view models.
    func beginDetailRead(locationID: Int, saveID: Int) -> UUID {
        let token = UUID()
        detailReads[VisibilityIdentity(locationID: locationID, userSaveID: saveID)] = token
        return token
    }

    func isCurrentDetailRead(_ token: UUID, locationID: Int, saveID: Int) -> Bool {
        detailReads[VisibilityIdentity(locationID: locationID, userSaveID: saveID)] == token
    }

    /// Capture immediately before a list, photo, detail, or non-visibility PATCH request.
    func visibilitySnapshot() -> VisibilitySnapshot {
        VisibilitySnapshot(epoch: visibilityEpoch, revision: visibilityRevision)
    }

    func isCurrentVisibilitySnapshot(_ snapshot: VisibilitySnapshot) -> Bool {
        snapshot.epoch == visibilityEpoch
    }

    /// Start an explicit visibility PATCH synchronously, before any network await.
    func beginVisibilityUpdate(
        for location: Location,
        requested: LocationVisibility,
        expectedVersion: Int? = nil
    ) -> VisibilityUpdate {
        let marked = markUnconfirmed(for: location, startingWrite: true)
        return VisibilityUpdate(
            epoch: visibilityEpoch,
            revision: marked.revision,
            identity: marked.identity,
            expectedSaveID: location.userSaveId ?? cachedSaveID(for: location.id),
            requested: requested,
            expectedVersion: expectedVersion ?? location.visibilityVersion
        )
    }

    /// Apply a PATCH response, or nil on failure. Only this PATCH's exact,
    /// canonical response can clear its still-current uncertainty.
    @discardableResult
    func completeVisibilityUpdate(_ response: Location?, for update: VisibilityUpdate) -> Location? {
        var identity = update.identity
        guard update.epoch == visibilityEpoch,
              var state = visibilityStates[identity],
              state.activeWrites.contains(update.revision) else { return nil }

        state.activeWrites.remove(update.revision)
        visibilityStates[identity] = state
        guard var result = response else { return nil }
        let returnedSaveID = result.userSaveId
        let expectedSaveID = update.expectedSaveID ?? identity.userSaveID
        if result.userSaveId == nil { result.userSaveId = expectedSaveID }
        guard state.revision == update.revision, state.isUnconfirmed,
              result.id == identity.locationID,
              returnedSaveID == nil || expectedSaveID == nil || returnedSaveID == expectedSaveID else {
            result.visibility = nil
            return result
        }

        let cachedSaveID = cachedSaveID(for: identity.locationID)
        let isCurrentSave = cachedSaveID == nil || cachedSaveID == (expectedSaveID ?? returnedSaveID)
        // A successful compare-and-set fences earlier requests even when their
        // transport timed out: their older version can no longer commit.
        if isCurrentSave,
           let returnedSaveID, update.requested.isConfirmed,
           let expectedVersion = update.expectedVersion,
           expectedVersion >= 0, expectedVersion < Int32.max,
           result.visibilityVersion == expectedVersion + 1,
           state.version.map({ expectedVersion + 1 >= $0 }) ?? true,
           result.confirmedVisibility == update.requested {
            if identity.userSaveID == nil {
                let identified = VisibilityIdentity(
                    locationID: identity.locationID, userSaveID: returnedSaveID
                )
                guard visibilityStates[identified] == nil else {
                    result.visibility = nil
                    return result
                }
                visibilityStates.removeValue(forKey: identity)
                identity = identified
            }
            state.revision = visibilityRevision &+ 1
            state.visibility = result.visibility
            state.version = result.visibilityVersion
            state.isUnconfirmed = false
            state.readConflict = nil
            visibilityStates[identity] = state
            visibilityRevision = state.revision
        } else {
            result.visibility = nil
        }

        if isCurrentSave { replaceCached(result, for: identity) }
        return result
    }

    /// Apply a list response without letting an older read undo newer visibility.
    func applyRefreshedLocations(_ refreshed: [Location], since snapshot: VisibilitySnapshot) {
        guard snapshot.epoch == visibilityEpoch else { return }
        var insertedIdentities = Set<VisibilityIdentity>()
        let insertedDuringRead = storedLocations.filter {
            let identity = VisibilityIdentity(locationID: $0.id, userSaveID: $0.userSaveId)
            guard (insertionRevisions[identity] ?? 0) > snapshot.revision else { return false }
            return insertedIdentities.insert(identity).inserted
        }
        // Skip deleted and newly inserted saves before reconciling stale visibility.
        var merged = refreshed.filter {
            let identity = VisibilityIdentity(locationID: $0.id, userSaveID: $0.userSaveId)
            return (deletionRevisions[identity] ?? 0) <= snapshot.revision
                && !insertedIdentities.contains(identity)
        }
        for index in merged.indices {
            let location = merged[index]
            let resolved = resolveVisibility(
                location.visibility, version: location.visibilityVersion,
                for: location, since: snapshot, isList: true
            )
            merged[index].visibility = resolved.visibility
            merged[index].visibilityVersion = resolved.version
        }
        locations = insertedDuringRead + merged
    }

    /// Apply the photo fetch, retaining cached save fields and reconciled visibility.
    func applyPhotoRefresh(
        _ refreshed: Location,
        for location: Location,
        since snapshot: VisibilitySnapshot
    ) {
        guard snapshot.epoch == visibilityEpoch,
              let userSaveID = location.userSaveId,
              refreshed.id == location.id,
              refreshed.userSaveId == nil || refreshed.userSaveId == userSaveID,
              let index = storedLocations.firstIndex(where: {
                  $0.id == location.id && $0.userSaveId == userSaveID
              }) else { return }

        var result = refreshed
        result.userSaveId = userSaveID
        let resolved = resolveVisibility(
            refreshed.visibility, version: refreshed.visibilityVersion, for: location, since: snapshot
        )
        result.visibility = resolved.visibility
        result.visibilityVersion = resolved.version
        result.savedAt = refreshed.savedAt ?? storedLocations[index].savedAt
        result.color = storedLocations[index].color
        result.isFavorite = storedLocations[index].isFavorite
        result.personalRating = storedLocations[index].personalRating
        result.caption = storedLocations[index].caption
        result.tags = storedLocations[index].tags
        var next = storedLocations
        next[index] = result
        locations = next
    }

    /// Reconcile an authoritative detail value without replacing any other field.
    @discardableResult
    func applyDetailVisibility(
        _ visibility: LocationVisibility?,
        version: Int? = nil,
        for location: Location,
        since snapshot: VisibilitySnapshot
    ) -> LocationVisibility? {
        guard snapshot.epoch == visibilityEpoch else { return nil }
        let resolved = resolveVisibility(
            visibility, version: version, for: location, since: snapshot, isDetail: true
        )
        if let identity = stateKey(for: location),
           let index = matchingIndex(for: identity),
           storedLocations[index].visibility != resolved.visibility
                || storedLocations[index].visibilityVersion != resolved.version {
            var next = storedLocations
            next[index].visibility = resolved.visibility
            next[index].visibilityVersion = resolved.version
            locations = next
        }

        return resolved.visibility
    }

    /// A detail view can immediately reflect changes made elsewhere in the repository.
    func effectiveVisibility(
        for location: Location,
        since snapshot: VisibilitySnapshot? = nil
    ) -> LocationVisibility? {
        _ = visibilityRevision
        if let snapshot, snapshot.epoch != visibilityEpoch { return nil }
        guard let identity = stateKey(for: location) else { return nil }
        guard let state = visibilityStates[identity] else { return location.visibility }
        if state.isUnconfirmed { return nil }
        if let snapshot {
            return state.revision > snapshot.revision ? state.visibility : location.visibility
        }
        if let index = matchingIndex(for: identity) { return storedLocations[index].visibility }
        return state.visibility
    }

    func requiresVisibilityConfirmation(for location: Location) -> Bool {
        _ = visibilityRevision
        guard let identity = stateKey(for: location) else { return true }
        return visibilityStates[identity]?.isUnconfirmed == true
    }

    func effectiveVisibilityVersion(
        for location: Location,
        since snapshot: VisibilitySnapshot? = nil
    ) -> Int? {
        _ = visibilityRevision
        if let snapshot, snapshot.epoch != visibilityEpoch { return nil }
        guard let identity = stateKey(for: location) else { return location.visibilityVersion }
        guard let state = visibilityStates[identity] else {
            if snapshot != nil { return location.visibilityVersion }
            return matchingIndex(for: identity).map { storedLocations[$0].visibilityVersion }
                ?? location.visibilityVersion
        }
        if state.isUnconfirmed { return state.version }
        if let snapshot, state.revision <= snapshot.revision { return location.visibilityVersion }
        return state.version
    }

    /// Apply a PATCH that did not itself request a visibility change.
    func applyLocationUpdate(
        _ updated: Location,
        for location: Location,
        since snapshot: VisibilitySnapshot
    ) -> Location {
        var result = updated
        guard snapshot.epoch == visibilityEpoch else {
            result.visibility = nil
            return result
        }
        let returnedSave = result.userSaveId != nil
        let expectedSaveID = location.userSaveId ?? cachedSaveID(for: location.id)
        if result.userSaveId == nil { result.userSaveId = expectedSaveID }
        guard result.id == location.id,
              result.userSaveId == nil || expectedSaveID == nil
                  || result.userSaveId == expectedSaveID else {
            result.visibility = nil
            return result
        }
        var target = location
        if target.userSaveId == nil { target.userSaveId = result.userSaveId }
        if !returnedSave {
            result.savedAt = location.savedAt
            result.color = location.color
            result.isFavorite = location.isFavorite
            result.personalRating = location.personalRating
            result.caption = location.caption
            result.tags = location.tags
        }
        let resolved = resolveVisibility(
            result.visibility, version: result.visibilityVersion, for: target, since: snapshot
        )
        result.visibility = resolved.visibility
        result.visibilityVersion = resolved.version
        if let identity = stateKey(for: target) { replaceCached(result, for: identity) }
        return result
    }

    @discardableResult
    private func markUnconfirmed(
        for location: Location, startingWrite: Bool = false
    ) -> (identity: VisibilityIdentity, revision: UInt64) {
        let resolved = stateKey(for: location)
        let identity = resolved
            ?? VisibilityIdentity(locationID: location.id, userSaveID: location.userSaveId)
        let cachedVersion = matchingIndex(for: identity).flatMap { storedLocations[$0].visibilityVersion }
        var state = visibilityStates[identity]
            ?? VisibilityState(revision: 0, visibility: nil, version: cachedVersion ?? location.visibilityVersion)
        let revision = visibilityRevision &+ 1
        if startingWrite {
            state.activeWrites.insert(revision)
        }
        state.revision = revision
        state.visibility = nil
        state.isUnconfirmed = true
        state.readConflict = nil
        visibilityStates[identity] = state
        visibilityRevision = revision

        if let index = matchingIndex(for: identity) {
            var next = storedLocations
            next[index].visibility = nil
            locations = next
        }
        return (identity, revision)
    }

    private func resolveVisibility(
        _ incoming: LocationVisibility?,
        version: Int?,
        for location: Location,
        since snapshot: VisibilitySnapshot,
        isList: Bool = false,
        isDetail: Bool = false
    ) -> (visibility: LocationVisibility?, version: Int?) {
        guard let identity = stateKey(for: location) else { return (nil, nil) }
        let cached = matchingIndex(for: identity).map { storedLocations[$0] } ?? location
        var state = visibilityStates[identity]
            ?? VisibilityState(revision: 0, visibility: cached.visibility, version: cached.visibilityVersion)
        if state.isUnconfirmed {
            guard state.revision <= snapshot.revision else { return (nil, state.version) }
            return resolveUnconfirmedVisibility(
                incoming, version: version, identity: identity, state: state,
                canConfirmFromDetail: isDetail && location.userSaveId != nil
                    && identity.userSaveID == location.userSaveId
                    && (cached.userSaveId == nil || cached.userSaveId == location.userSaveId)
            )
        }
        if state.revision > snapshot.revision {
            return (state.visibility, state.version)
        }
        if isList, state.visibility != incoming,
           version == nil || state.version == nil || version == state.version {
            let conflict = ReadConflict(
                knownVisibility: state.visibility,
                equalVersionConflict: version != nil && version == state.version
            )
            state.revision = visibilityRevision &+ 1
            state.visibility = nil
            state.isUnconfirmed = true
            state.readConflict = conflict
            visibilityStates[identity] = state
            visibilityRevision = state.revision
            return (nil, state.version)
        }
        let hasOlderVersion = state.version.map { (version ?? -1) < $0 } ?? false
        if hasOlderVersion {
            return (state.visibility, state.version)
        }
        if state.visibility != incoming || state.version != version {
            state.revision = visibilityRevision &+ 1
            state.visibility = incoming
            state.version = version
            visibilityStates[identity] = state
            visibilityRevision = state.revision
        }
        return (incoming, version)
    }

    private func resolveUnconfirmedVisibility(
        _ incoming: LocationVisibility?,
        version: Int?,
        identity: VisibilityIdentity,
        state initialState: VisibilityState,
        canConfirmFromDetail: Bool
    ) -> (visibility: LocationVisibility?, version: Int?) {
        var state = initialState
        if var conflict = state.readConflict, let version, version >= 0 {
            guard let knownVersion = state.version else { return (nil, nil) }
            let canResolveEqual = !conflict.equalVersionConflict && conflict.knownVisibility == incoming
            let ordered = version > knownVersion || (version == knownVersion && canResolveEqual)
            if canConfirmFromDetail, incoming?.isConfirmed == true, ordered {
                state.revision = visibilityRevision &+ 1
                state.visibility = incoming
                state.version = version
                state.isUnconfirmed = false
                state.readConflict = nil
                visibilityStates[identity] = state
                visibilityRevision = state.revision
                return (incoming, version)
            }
            if version > knownVersion {
                state.version = version
                conflict.knownVisibility = incoming
                conflict.equalVersionConflict = false
            } else if version == state.version, incoming != conflict.knownVisibility {
                conflict.equalVersionConflict = true
            } else {
                return (nil, state.version)
            }
            state.revision = visibilityRevision &+ 1
            state.readConflict = conflict
            visibilityStates[identity] = state
            visibilityRevision = state.revision
        } else if state.readConflict == nil, let version, version >= 0,
                  state.version.map({ version > $0 }) ?? true {
            state.version = version
            visibilityStates[identity] = state
            visibilityRevision &+= 1
        }
        return (nil, state.version)
    }

    private func cachedSaveID(for locationID: Int) -> Int? {
        let ids = Set(storedLocations.filter { $0.id == locationID }.compactMap(\.userSaveId))
        return ids.count == 1 ? ids.first : nil
    }

    /// Missing IDs fall back only to a unique cached or tracked save.
    private func stateKey(for location: Location) -> VisibilityIdentity? {
        let unknown = VisibilityIdentity(locationID: location.id, userSaveID: nil)
        if let saveID = location.userSaveId ?? cachedSaveID(for: location.id) {
            let identity = VisibilityIdentity(locationID: location.id, userSaveID: saveID)
            if visibilityStates[identity] != nil { return identity }
            if visibilityStates[unknown] != nil {
                let cachedID = cachedSaveID(for: location.id)
                if cachedID == nil || cachedID == saveID { return unknown }
            }
            return identity
        }
        let matches = visibilityStates.keys.filter { $0.locationID == location.id }
        if matches.count == 1 { return matches[0] }
        return matches.isEmpty ? unknown : nil
    }

    private func matchingIndex(for identity: VisibilityIdentity) -> Int? {
        if let index = storedLocations.firstIndex(where: {
            $0.id == identity.locationID && $0.userSaveId == identity.userSaveID
        }) { return index }
        let matches = storedLocations.indices.filter {
            let location = storedLocations[$0]
            return location.id == identity.locationID
                && (location.userSaveId == nil || identity.userSaveID == nil)
        }
        return matches.count == 1 ? matches.first : nil
    }

    private func replaceCached(_ location: Location, for identity: VisibilityIdentity) {
        guard let index = matchingIndex(for: identity) else { return }
        var next = storedLocations
        next[index] = location
        locations = next
    }
}

extension LocationRepository {
    /// Publish and cache the same reconciled response without suspending between them.
    func syncLocations(
        fetch: () async throws -> [Location],
        cache: ([Location]) throws -> Void
    ) async rethrows {
        let snapshot = visibilitySnapshot()
        if locations.isEmpty || isShowingCachedLocations {
            let refreshed = try await fetch()
            guard isCurrentVisibilitySnapshot(snapshot) else { return }
            applyRefreshedLocations(refreshed, since: snapshot)
            isShowingCachedLocations = false
            cacheUpdatedAt = Date()
        }
        try cache(locations)
    }
}
