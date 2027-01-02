import Foundation
import Observation
import OSLog
import SwiftUI

nonisolated struct PublicLocationContact: Decodable, Equatable, Sendable {
    let name: String?
    let role: String?
    let email: String?
    let phone: String?
    let notes: String?
}

nonisolated struct PublicLocationReadProjection: Decodable, Equatable, Sendable {
    let id: Int
    let contactPerson: String?
    let contactPhone: String?
    let contacts: [PublicLocationContact]

    private enum CodingKeys: String, CodingKey { case id, contactPerson, contactPhone, contacts }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(Int.self, forKey: .id)
        contactPerson = try container.decodeIfPresent(String.self, forKey: .contactPerson)
        contactPhone = try container.decodeIfPresent(String.self, forKey: .contactPhone)
        contacts = try container.decodeIfPresent([PublicLocationContact].self, forKey: .contacts) ?? []
    }
}

nonisolated struct PublicLocationReadResponse: Decodable, Sendable {
    let location: PublicLocationReadProjection
}

nonisolated struct ReadOnlyLocationProjection: Equatable, Sendable {
    let contactPerson: String?
    let contactPhone: String?
    let contacts: [PublicLocationContact]
    let siteAssessment: SiteAssessment?
    let publicLocationStatus: ReadOnlyProjectionEndpointStatus
    let siteAssessmentStatus: ReadOnlyProjectionEndpointStatus
}

/// Available includes successful empty contacts and a nil (absent or redacted) assessment.
nonisolated enum ReadOnlyProjectionEndpointStatus: Equatable, Sendable {
    case available
    case unavailable
    case failed
}

nonisolated enum ReadOnlyProjectionLoadState: Equatable, Sendable {
    case idle
    case loading
    case loaded
    case failed
}

nonisolated struct ReadOnlyLocationProjectionResponse: Sendable {
    let publicLocation: PublicLocationReadProjection?
    let siteAssessment: SiteAssessment?
    let publicLocationStatus: ReadOnlyProjectionEndpointStatus
    let siteAssessmentStatus: ReadOnlyProjectionEndpointStatus

    /// The optional defaults preserve existing callers: nil public data is unavailable,
    /// while a successful nil assessment is absent or redacted.
    init(
        publicLocation: PublicLocationReadProjection?,
        siteAssessment: SiteAssessment?,
        publicLocationStatus: ReadOnlyProjectionEndpointStatus? = nil,
        siteAssessmentStatus: ReadOnlyProjectionEndpointStatus = .available
    ) {
        let publicStatus = publicLocationStatus ?? (publicLocation == nil ? .unavailable : .available)
        // A public endpoint cannot succeed without a projection.
        let resolvedPublicStatus: ReadOnlyProjectionEndpointStatus =
            publicStatus == .available && publicLocation == nil ? .failed : publicStatus
        self.publicLocationStatus = resolvedPublicStatus
        self.siteAssessmentStatus = siteAssessmentStatus
        self.publicLocation = resolvedPublicStatus == .available ? publicLocation : nil
        self.siteAssessment = siteAssessmentStatus == .available ? siteAssessment : nil
    }
}

nonisolated struct ReadOnlyLocationProjectionRequest: Sendable {
    let id: UUID
    let generation: UInt64
    let locationID: Int
    let saverID: Int?
    let source: ReadOnlyLocationSource
    let authContext: AuthRequestContext?
}

@MainActor
protocol ReadOnlyLocationProjectionLoading: Sendable {
    func load(
        locationID: Int,
        saverID: Int?,
        source: ReadOnlyLocationSource
    ) async throws -> ReadOnlyLocationProjectionResponse
}

@MainActor
protocol LocationDetailPhotoDataSource {
    func fetchOwnerPhotos(locationID: Int) async throws -> [DetailPhoto]
    func fetchPublicLocations(username: String) async throws -> [SocialLocation]
}

@MainActor
private struct APIClientLocationDetailPhotoDataSource: LocationDetailPhotoDataSource {
    func fetchOwnerPhotos(locationID: Int) async throws -> [DetailPhoto] {
        let response: PhotosResponse = try await APIClient.shared.get(
            "/api/locations/\(locationID)/photos"
        )
        return response.photos
    }

    func fetchPublicLocations(username: String) async throws -> [SocialLocation] {
        let response: UserLocationsResponse = try await APIClient.shared.get(
            "/api/v1/users/\(username)/locations",
            authenticated: true
        )
        return response.locations
    }
}

@MainActor
private struct APIReadOnlyLocationProjectionDataSource: ReadOnlyLocationProjectionLoading {
    func load(
        locationID: Int,
        saverID: Int?,
        source: ReadOnlyLocationSource
    ) async throws -> ReadOnlyLocationProjectionResponse {
        try await LocationService.shared.fetchReadOnlyProjection(
            locationID: locationID,
            saverID: saverID,
            source: source
        )
    }
}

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
            inlinePhotos: [LocationPhoto],
            source: ReadOnlyLocationSource,
            saverID: Int?
        )

        var isReadOnly: Bool {
            if case .readOnly = self { return true }
            return false
        }

        var ownerUsername: String? {
            if case .readOnly(_, let username, _, _, _, _) = self { return username }
            return nil
        }

        var ownerDisplayName: String? {
            if case .readOnly(_, _, let name, _, _, _) = self { return name }
            return nil
        }

        var socialLocationId: Int? {
            if case .readOnly(let id, _, _, _, _, _) = self { return id }
            return nil
        }

        var inlinePhotos: [LocationPhoto] {
            if case .readOnly(_, _, _, let photos, _, _) = self { return photos }
            return []
        }

        var readOnlySource: ReadOnlyLocationSource? {
            if case .readOnly(_, _, _, _, let source, _) = self { return source }
            return nil
        }

        var saverID: Int? {
            if case .readOnly(_, _, _, _, _, let id) = self { return id }
            return nil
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
            let idsChanged = storedPhotos.map(\.id) != newValue.map(\.id)
            let urlsChanged = storedPhotos.count != newValue.count
                || zip(storedPhotos, newValue).contains { pair in
                    pair.0.url != pair.1.url
                        || pair.0.thumbnailUrl != pair.1.thumbnailUrl
                        || pair.0.sizes != pair.1.sizes
                }
            if idsChanged || urlsChanged {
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
    private(set) var readOnlyProjection: ReadOnlyLocationProjection?
    private(set) var readOnlyProjectionLoadState: ReadOnlyProjectionLoadState = .idle
    private var isSavedLocationAccessVerified = false
    private var verifiedUncertainEditRevision: UInt64?
    var hasVerifiedSavedLocationAccess: Bool {
        isSavedLocationAccessVerified && hasCurrentSession
            && verifiedUncertainEditRevision == repository.uncertainEditRevision(for: storedLocation)
    }
    // MainActor-only generations reject stale responses and superseded edit reloads.
    @ObservationIgnored private var detailRequestGeneration: UInt64 = 0
    @ObservationIgnored private var appliedEditGeneration: UInt64 = 0
    @ObservationIgnored private var photoLoadGeneration: UInt64 = 0
    @ObservationIgnored private var requiresEditRefresh = false
    @ObservationIgnored private var isDetailSceneActive: Bool
    @ObservationIgnored private var detailLifecycleGeneration: UInt64 = 0
    @ObservationIgnored private var readOnlyProjectionGeneration: UInt64 = 0
    @ObservationIgnored private var readOnlyProjectionRequestID: UUID?
    @ObservationIgnored private var isReadOnlyProjectionSceneActive: Bool
    @ObservationIgnored private weak var readOnlyAuthService: (any TokenRefreshing)?
    @ObservationIgnored private var editLifecycleGeneration: UInt64?

    private static let photoRefreshRetryDelay: TimeInterval = 30
    private static let photoRefreshSafetyMargin: TimeInterval = 60

    nonisolated struct UserSaveDetailsRequest: Sendable {
        fileprivate let generation: UInt64
        fileprivate let lifecycleGeneration: UInt64
        fileprivate let readToken: UUID
        fileprivate let locationID: Int
        fileprivate let userSaveID: Int
        fileprivate let visibilitySnapshot: LocationRepository.VisibilitySnapshot
        fileprivate let uncertainEditRevision: UInt64?
        fileprivate let uncertainEditReadRevision: UInt64?
    }

    /// Keep the displayed value in sync with the current location's confirmation.
    var locationVisibility: LocationVisibility? { currentLocation.confirmedVisibility }

    // MARK: - Configuration

    private(set) var mode: Mode
    private let repository: LocationRepository
    private let photoDataSource: any LocationDetailPhotoDataSource
    private let readOnlyProjectionLoader: any ReadOnlyLocationProjectionLoading
    private let saveDetailsLoader: @Sendable (Int) async throws -> UserSaveDetailResponse
    private var hasCurrentSession: Bool {
        mode.isReadOnly || repository.isCurrentVisibilitySnapshot(storedVisibilitySnapshot)
    }

    // MARK: - Init

    init(
        location: Location,
        mode: Mode,
        repository: LocationRepository? = nil,
        photoDataSource: (any LocationDetailPhotoDataSource)? = nil,
        readOnlyProjectionLoader: (any ReadOnlyLocationProjectionLoading)? = nil,
        sceneInitiallyActive: Bool = true,
        saveDetailsLoader: @escaping @Sendable (Int) async throws -> UserSaveDetailResponse = { saveID in
            try await APIClient.shared.get("/api/locations/\(saveID)")
        }
    ) {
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
        self.photoDataSource = photoDataSource ?? APIClientLocationDetailPhotoDataSource()
        self.readOnlyProjectionLoader = readOnlyProjectionLoader ?? APIReadOnlyLocationProjectionDataSource()
        self.isDetailSceneActive = sceneInitiallyActive
        self.isReadOnlyProjectionSceneActive = sceneInitiallyActive
        self.saveDetailsLoader = saveDetailsLoader
    }

}

// MARK: - Read-only projections

extension LocationDetailViewModel {

    func invalidateReadOnlyProjection() {
        guard mode.isReadOnly else { return }
        isReadOnlyProjectionSceneActive = false
        readOnlyProjectionGeneration &+= 1
        readOnlyProjectionRequestID = nil
        readOnlyProjection = nil
        readOnlyProjectionLoadState = .idle
    }

    func activateReadOnlyProjectionRefresh(authService: (any TokenRefreshing)? = nil) {
        guard mode.isReadOnly else { return }
        if let authService { readOnlyAuthService = authService }
        isReadOnlyProjectionSceneActive = true
    }

    func updateReadOnlyContext(_ context: ReadOnlyLocationContext) {
        guard mode.isReadOnly else { return }
        let updatedMode = Mode.readOnly(
            socialLocationId: context.id,
            ownerUsername: context.ownerUsername,
            ownerDisplayName: context.ownerDisplayName,
            inlinePhotos: context.photos,
            source: context.source,
            saverID: context.saverID
        )
        guard mode != updatedMode || currentLocation.id != context.location.id else { return }
        invalidateReadOnlyProjection()
        mode = updatedMode
        currentLocation = context.location
        photoLoadGeneration &+= 1
        photos = DetailPhoto.fromLocationPhotos(context.photos)
        isLoadingPhotos = true
    }

    func refreshReadOnlyProjection() async {
        guard !Task.isCancelled else { return }
        guard let request = beginReadOnlyProjectionRequest() else {
            readOnlyProjection = nil
            readOnlyProjectionLoadState = .idle
            return
        }
        do {
            let loader = readOnlyProjectionLoader
            let response = try await withTimeout(seconds: 10) {
                try await loader.load(
                    locationID: request.locationID,
                    saverID: request.saverID,
                    source: request.source
                )
            }
            if Task.isCancelled {
                discardReadOnlyProjectionRequestIfCurrent(request)
                return
            }
            if !completeReadOnlyProjection(response, for: request) {
                discardReadOnlyProjectionRequestIfCurrent(request)
            }
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                discardReadOnlyProjectionRequestIfCurrent(request)
                return
            }
            guard isCurrentReadOnlyProjectionRequest(request) else {
                discardReadOnlyProjectionRequestIfCurrent(request)
                return
            }
            Log.locations.error("Read-only projection refresh failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            _ = completeReadOnlyProjection(nil, for: request)
        }
    }

    @discardableResult
    func completeReadOnlyProjection(
        _ response: ReadOnlyLocationProjectionResponse?,
        for request: ReadOnlyLocationProjectionRequest
    ) -> Bool {
        guard !Task.isCancelled, isCurrentReadOnlyProjectionRequest(request) else { return false }
        defer { readOnlyProjectionRequestID = nil }
        guard let response else {
            readOnlyProjection = nil
            readOnlyProjectionLoadState = .failed
            return true
        }
        let publicProjection: PublicLocationReadProjection?
        var publicStatus = response.publicLocationStatus
        if response.publicLocation?.id == request.locationID {
            publicProjection = response.publicLocation
        } else {
            publicProjection = nil
            if publicStatus == .available {
                publicStatus = .failed
                Log.locations.error("Public location projection failed; failure=invalidResponse")
            }
        }
        let assessment: SiteAssessment?
        let assessmentStatus: ReadOnlyProjectionEndpointStatus
        if let saverID = request.saverID, (1...Int(Int32.max)).contains(saverID) {
            assessment = response.siteAssessment
            assessmentStatus = response.siteAssessmentStatus
        } else {
            assessment = nil
            assessmentStatus = .unavailable
        }
        readOnlyProjection = ReadOnlyLocationProjection(
            contactPerson: publicProjection?.contactPerson,
            contactPhone: publicProjection?.contactPhone,
            contacts: publicProjection?.contacts ?? [],
            siteAssessment: assessment,
            publicLocationStatus: publicStatus,
            siteAssessmentStatus: assessmentStatus
        )
        readOnlyProjectionLoadState = .loaded
        return true
    }

    func beginReadOnlyProjectionRequest() -> ReadOnlyLocationProjectionRequest? {
        guard case .readOnly = mode, isReadOnlyProjectionSceneActive,
              !Task.isCancelled, (1...Int(Int32.max)).contains(currentLocation.id) else { return nil }
        let authContext = readOnlyAuthService?.requestContext()
        if let authService = readOnlyAuthService {
            guard let authContext, authService.isProtectedWorkAllowed(authContext) else { return nil }
        }
        readOnlyProjectionGeneration &+= 1
        let request = ReadOnlyLocationProjectionRequest(
            id: UUID(),
            generation: readOnlyProjectionGeneration,
            locationID: currentLocation.id,
            saverID: mode.saverID,
            source: mode.readOnlySource ?? .publicLocation,
            authContext: authContext
        )
        readOnlyProjectionRequestID = request.id
        readOnlyProjection = nil
        readOnlyProjectionLoadState = .loading
        return request
    }

    private func discardReadOnlyProjectionRequestIfCurrent(_ request: ReadOnlyLocationProjectionRequest) {
        guard request.generation == readOnlyProjectionGeneration,
              request.id == readOnlyProjectionRequestID else { return }
        readOnlyProjectionRequestID = nil
        readOnlyProjection = nil
        readOnlyProjectionLoadState = .idle
    }

    private func isCurrentReadOnlyProjectionRequest(
        _ request: ReadOnlyLocationProjectionRequest
    ) -> Bool {
        mode.isReadOnly
            && isReadOnlyProjectionSceneActive
            && (request.authContext.map { readOnlyAuthService?.isProtectedWorkAllowed($0) == true } ?? true)
            && request.generation == readOnlyProjectionGeneration
            && request.id == readOnlyProjectionRequestID
            && request.locationID == currentLocation.id
            && request.saverID == mode.saverID
            && request.source == mode.readOnlySource
    }

}

// MARK: - Photo loading and maintenance

extension LocationDetailViewModel {
    /// Loads owner photos, or read-only inline/public-profile photos.
    func loadPhotos() async {
        await loadPhotos(forEditGeneration: nil)
    }

    private func loadPhotos(
        forEditGeneration expected: UInt64?,
        useInlinePhotos: Bool = true
    ) async {
        if let expected, appliedEditGeneration != expected { return }
        photoLoadGeneration &+= 1
        let generation = photoLoadGeneration
        guard !Task.isCancelled else { return }

        if case .readOnly = mode {
            await loadReadOnlyPhotos(
                useInlinePhotos: useInlinePhotos,
                generation: generation,
                editGeneration: expected
            )
            return
        }

        // Owner mode
        if repository.ownerId != nil, !NetworkMonitor.shared.isConnected {
            photos = DetailPhoto.fromLocationPhotos(currentLocation.photos ?? [])
            isLoadingPhotos = false
            return
        }
        guard hasCurrentSession else {
            isLoadingPhotos = false
            return
        }
        let session = storedVisibilitySnapshot
        let editGeneration = appliedEditGeneration
        let locationId = currentLocation.id
        do {
            let fetchedPhotos = try await photoDataSource.fetchOwnerPhotos(locationID: locationId)
            guard !Task.isCancelled,
                  photoLoadGeneration == generation,
                  appliedEditGeneration == editGeneration,
                  repository.isCurrentVisibilitySnapshot(session) else { return }
            photos = fetchedPhotos
            repository.cachePhotos(fetchedPhotos, for: locationId)
            isLoadingPhotos = false
        } catch {
            guard !Task.isCancelled,
                  photoLoadGeneration == generation,
                  appliedEditGeneration == editGeneration,
                  repository.isCurrentVisibilitySnapshot(session) else { return }
            Log.locations.error("Owner photo refresh failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            photos = DetailPhoto.fromLocationPhotos(currentLocation.photos ?? [])
            isLoadingPhotos = false
        }
    }

    private func loadReadOnlyPhotos(
        useInlinePhotos: Bool,
        generation: UInt64,
        editGeneration: UInt64?
    ) async {
        guard case .readOnly(let socialId, let username, _, let inline, _, _) = mode else { return }
        if useInlinePhotos, !inline.isEmpty {
            guard isCurrentPhotoLoad(generation, editGeneration: editGeneration) else { return }
            let inlineDetails = DetailPhoto.fromLocationPhotos(inline)
            photos = inlineDetails
            isLoadingPhotos = false
            guard hasPhotosNeedingRefresh(in: inlineDetails)
                || hasPhotosWithoutUsableURLs(in: inlineDetails) else { return }
        }
        guard !username.isEmpty else {
            isLoadingPhotos = false
            return
        }
        await fetchPhotosFromPublicProfile(
            username: username,
            socialLocationId: socialId,
            generation: generation,
            editGeneration: editGeneration
        )
    }

    /// Fetches a user's public locations to hydrate absent photos or renew
    /// expired inline signed URLs.
    private func fetchPhotosFromPublicProfile(
        username: String,
        socialLocationId: Int?,
        generation: UInt64,
        editGeneration: UInt64?
    ) async {
        guard isCurrentPhotoLoad(generation, editGeneration: editGeneration) else { return }
        do {
            let locations = try await photoDataSource.fetchPublicLocations(username: username)

            guard isCurrentPhotoLoad(generation, editGeneration: editGeneration) else { return }
            let targetId = socialLocationId ?? currentLocation.id
            if let match = locations.first(where: { $0.location.id == targetId }) {
                photos = DetailPhoto.fromLocationPhotos(match.location.photos ?? [])
            } else {
                Log.locations.error("Public photo refresh failed; failure=locationNotFound")
            }
        } catch {
            guard isCurrentPhotoLoad(generation, editGeneration: editGeneration) else { return }
            Log.locations.error("Public photo refresh failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
        }
        isLoadingPhotos = false
    }

    /// Refreshes expired or soon-to-expire signed URLs. Read-only locations
    /// use their authenticated public-profile route; owners use the owner endpoint.
    func refreshExpiredPhotos() async {
        guard !Task.isCancelled,
              hasPhotosNeedingRefresh(in: photos) || hasPhotosWithoutUsableURLs(in: photos) else { return }
        await loadPhotos(forEditGeneration: nil, useInlinePhotos: false)
    }

    /// Keeps signed photo URLs fresh for the lifetime of a view task.
    /// Failed, stale, or still-expired refreshes are retried no more often
    /// than the bounded retry interval.
    func maintainPhotoURLsUntilCancelled() async {
        while !Task.isCancelled {
            if hasPhotosNeedingRefresh(in: photos) || hasPhotosWithoutUsableURLs(in: photos) {
                await refreshExpiredPhotos()
                guard !Task.isCancelled else { return }
                if hasPhotosNeedingRefresh(in: photos) || hasPhotosWithoutUsableURLs(in: photos) {
                    do {
                        try await sleepForPhotoMaintenance(Self.photoRefreshRetryDelay)
                    } catch {
                        return
                    }
                    continue
                }
            }

            guard let expiry = nextPhotoURLExpiry(in: photos) else {
                do {
                    try await sleepForPhotoMaintenance(Self.photoRefreshRetryDelay)
                } catch {
                    return
                }
                continue
            }

            let delay = max(0, expiry.timeIntervalSinceNow - Self.photoRefreshSafetyMargin)
            do {
                try await sleepForPhotoMaintenance(delay)
            } catch {
                return
            }
        }
    }

    private func isCurrentPhotoLoad(
        _ generation: UInt64,
        editGeneration: UInt64?
    ) -> Bool {
        !Task.isCancelled
            && photoLoadGeneration == generation
            && (editGeneration == nil || appliedEditGeneration == editGeneration)
    }

    private func hasPhotosNeedingRefresh(in photos: [DetailPhoto], now: Date = .now) -> Bool {
        photos.contains { photo in
            photoURLExpiryDates(for: photo).contains {
                $0.timeIntervalSince(now) <= Self.photoRefreshSafetyMargin
            }
        }
    }

    private func hasPhotosWithoutUsableURLs(in photos: [DetailPhoto]) -> Bool {
        photos.contains { photo in
            [
                photo.url,
                photo.thumbnailUrl,
                photo.sizes?.thumbnail,
                photo.sizes?.card,
                photo.sizes?.gallery,
                photo.sizes?.full
            ]
            .allSatisfy { SignedLocationPhotoURL.validatedURL(from: $0) == nil }
        }
    }

    private func nextPhotoURLExpiry(in photos: [DetailPhoto]) -> Date? {
        photos
            .flatMap(photoURLExpiryDates(for:))
            .min()
    }

    /// Expiry is derived from the signed strings backing the model's validated
    /// URL accessors; URLs are never synthesized from a file path.
    private func photoURLExpiryDates(for photo: DetailPhoto) -> [Date] {
        [
            photo.url,
            photo.thumbnailUrl,
            photo.sizes?.thumbnail,
            photo.sizes?.card,
            photo.sizes?.gallery,
            photo.sizes?.full
        ]
        .compactMap { SignedLocationPhotoURL.expirationDate(for: $0) }
    }

    private func sleepForPhotoMaintenance(_ seconds: TimeInterval) async throws {
        let boundedSeconds = min(max(seconds, 0), 86_400)
        let nanoseconds = UInt64(boundedSeconds * 1_000_000_000)
        try await Task.sleep(nanoseconds: nanoseconds)
    }

}

// MARK: - User save details

extension LocationDetailViewModel {

    /// Loads the wrapped `UserSave` payload (owner mode only). This response
    /// authorizes owner detail fields and provides creator information.
    func loadUserSaveDetails() async {
        let recoveringEdit = requiresEditRefresh
            || verifiedUncertainEditRevision != repository.uncertainEditRevision(for: currentLocation)
        let generation = appliedEditGeneration
        if recoveringEdit, hasCurrentSession {
            photoLoadGeneration &+= 1
            photos = []
            isLoadingPhotos = true
            var location = currentLocation
            location.photos = nil
            currentLocation = location
        }
        await loadUserSaveDetails(forEditGeneration: nil)
        if recoveringEdit, !requiresEditRefresh, hasVerifiedSavedLocationAccess {
            await loadPhotos(forEditGeneration: generation)
        }
    }

    func invalidateSavedLocationAccess() {
        guard !mode.isReadOnly else { return }
        isDetailSceneActive = false
        detailLifecycleGeneration &+= 1
        detailRequestGeneration &+= 1
        isSavedLocationAccessVerified = false
        userSaveDetails = nil
        isLoadingDetails = false
    }

    /// Called only by the active-scene refresh, before it starts a read.
    func activateSavedLocationAccessRefresh() {
        isDetailSceneActive = true
    }

    private func loadUserSaveDetails(forEditGeneration expected: UInt64?) async {
        if let expected, appliedEditGeneration != expected { return }
        guard let request = beginUserSaveDetailsRequest() else { return }
        do {
            let saveDetailsLoader = saveDetailsLoader
            let response: UserSaveDetailResponse = try await withTimeout(seconds: 10) {
                try await saveDetailsLoader(request.userSaveID)
            }
            guard !Task.isCancelled else { return }
            completeUserSaveDetails(response.userSave, for: request)
        } catch {
            guard !Task.isCancelled else { return }
            guard completeUserSaveDetails(nil, for: request) else { return }
            Log.locations.error("Owner detail refresh failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
        }
    }

    /// Begin and complete the same request separately so response ordering can
    /// be exercised without making a network request.
    func beginUserSaveDetailsRequest() -> UserSaveDetailsRequest? {
        detailRequestGeneration &+= 1
        guard !mode.isReadOnly, isDetailSceneActive, hasCurrentSession else {
            isSavedLocationAccessVerified = false
            userSaveDetails = nil
            isLoadingDetails = false
            return nil
        }
        guard let userSaveId = currentLocation.userSaveId else {
            isSavedLocationAccessVerified = false
            userSaveDetails = nil
            isLoadingDetails = false
            return nil
        }
        isLoadingDetails = true
        return UserSaveDetailsRequest(
            generation: detailRequestGeneration,
            lifecycleGeneration: detailLifecycleGeneration,
            readToken: repository.beginDetailRead(locationID: currentLocation.id, saveID: userSaveId),
            locationID: currentLocation.id,
            userSaveID: userSaveId,
            visibilitySnapshot: repository.visibilitySnapshot(),
            uncertainEditRevision: repository.uncertainEditRevision(for: currentLocation),
            uncertainEditReadRevision: repository.beginUncertainEditRead(for: currentLocation)
        )
    }

    /// A nil response represents a failed fetch, not a confirmed audience.
    @discardableResult
    func completeUserSaveDetails(
        _ details: UserSaveWithLocation?,
        for request: UserSaveDetailsRequest
    ) -> Bool {
        guard detailRequestGeneration == request.generation,
              isDetailSceneActive,
              detailLifecycleGeneration == request.lifecycleGeneration,
              currentLocation.id == request.locationID,
              currentLocation.userSaveId == request.userSaveID else { return false }
        defer { isLoadingDetails = false }
        guard repository.isCurrentVisibilitySnapshot(request.visibilitySnapshot) else {
            isSavedLocationAccessVerified = false
            userSaveDetails = nil
            return false
        }
        guard repository.isCurrentDetailRead(
            request.readToken, locationID: request.locationID, saveID: request.userSaveID
        ) else {
            isSavedLocationAccessVerified = false
            userSaveDetails = nil
            return false
        }
        guard repository.uncertainEditRevision(for: currentLocation) == request.uncertainEditRevision,
              repository.isCurrentUncertainEditRead(request.uncertainEditReadRevision, for: currentLocation) else {
            isSavedLocationAccessVerified = false
            userSaveDetails = nil
            return false
        }

        let validDetails = details.flatMap { details in
            details.id == request.userSaveID
                && details.locationId == request.locationID
                && details.location.id == request.locationID ? details : nil
        }
        isSavedLocationAccessVerified = validDetails != nil
        let visibility = repository.applyDetailVisibility(
            validDetails?.visibility,
            version: validDetails?.visibilityVersion,
            for: currentLocation,
            since: request.visibilitySnapshot
        )
        var location = currentLocation
        if let validDetails {
            // The owner detail endpoint is the authoritative, server-redacted
            // projection. Replace list/cached fields on every successful read,
            // not only after uncertain edits, so omitted or redacted values
            // cannot linger in the detail UI.
            location = repository.applyLocationUpdate(
                validDetails.unwrappedLocation, for: location, since: request.visibilitySnapshot
            )
            requiresEditRefresh = false
        }
        if validDetails != nil { verifiedUncertainEditRevision = request.uncertainEditRevision }
        location.visibility = visibility
        location.visibilityVersion = repository.effectiveVisibilityVersion(for: validDetails?.unwrappedLocation ?? location)
        currentLocation = location
        userSaveDetails = validDetails
        return true
    }

}

// MARK: - Edit Apply

extension LocationDetailViewModel {
    /// Hide stale data until an authorized detail read follows an uncertain save.
    @discardableResult
    func recordUnconfirmedEdit() -> UInt64 {
        detailRequestGeneration &+= 1
        appliedEditGeneration &+= 1
        photoLoadGeneration &+= 1
        editLifecycleGeneration = isDetailSceneActive ? detailLifecycleGeneration : nil
        guard hasCurrentSession else {
            isSavedLocationAccessVerified = false
            userSaveDetails = nil
            isLoadingDetails = false
            isLoadingPhotos = false
            return appliedEditGeneration
        }
        repository.markUncertainEdit(for: currentLocation)
        requiresEditRefresh = true
        isSavedLocationAccessVerified = false
        userSaveDetails = nil
        isLoadingDetails = isDetailSceneActive
        var location = currentLocation
        location.photos = nil
        currentLocation = location
        photos = []
        isLoadingPhotos = true
        return appliedEditGeneration
    }

    /// Record the edit synchronously, before scheduling its reload task.
    @discardableResult
    func recordEdited(_ updated: Location) -> UInt64 {
        detailRequestGeneration &+= 1
        appliedEditGeneration &+= 1
        photoLoadGeneration &+= 1
        editLifecycleGeneration = isDetailSceneActive ? detailLifecycleGeneration : nil
        let previous = storedLocation
        guard hasCurrentSession, updated.id == previous.id,
              updated.userSaveId == nil || previous.userSaveId == nil
                  || updated.userSaveId == previous.userSaveId else {
            isLoadingDetails = false
            return appliedEditGeneration
        }
        var result = updated
        if result.userSaveId == nil { result.userSaveId = previous.userSaveId }
        isLoadingDetails = isDetailSceneActive
        currentLocation = result
        return appliedEditGeneration
    }

    /// Only the latest recorded edit may start a detail or photo reload.
    func reloadEdited(_ generation: UInt64) async {
        guard appliedEditGeneration == generation, hasCurrentSession,
              mode.isReadOnly || (isDetailSceneActive && editLifecycleGeneration == detailLifecycleGeneration)
        else { return }
        await loadUserSaveDetails(forEditGeneration: generation)
        guard appliedEditGeneration == generation, hasCurrentSession,
              mode.isReadOnly || (isDetailSceneActive && editLifecycleGeneration == detailLifecycleGeneration),
              !requiresEditRefresh else { return }
        await loadPhotos(forEditGeneration: generation)
    }

    /// Keep a failed or mismatched edit unconfirmed without starting a refetch.
    func markVisibilityUnconfirmed(updated: Location?) {
        detailRequestGeneration &+= 1
        appliedEditGeneration &+= 1
        photoLoadGeneration &+= 1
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
