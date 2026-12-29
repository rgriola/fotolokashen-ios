import Foundation
import Observation

@Observable
@MainActor
final class LocationShareManagementModel {
    private let locationID: Int
    private var visibility: LocationVisibility?
    private let service: LocationShareService
    private let repository: LocationRepository
    private let loadSave: @MainActor (Int) async throws -> UserSaveDetailResponse
    private let saveID: Int?
    private var location: Location?
    private let onVisibilityChanged: @MainActor (Location?) -> Void
    private var visibilityVersion: Int?
    private var highestVerifiedVersion: Int?
    @ObservationIgnored private var sessionID: UUID?
    @ObservationIgnored private var userID: Int?
    @ObservationIgnored private var sessionIsCurrent: @MainActor () -> Bool = { true }
    @ObservationIgnored private var listGeneration = 0
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var createTask: Task<Void, Never>?
    @ObservationIgnored private var revokeTasks: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    @ObservationIgnored private var visibilityTask: Task<Void, Never>?
    // Keep successful revocations as tombstones for this model's lifetime. Even a
    // later refresh can return a snapshot taken before the revoke completed.
    @ObservationIgnored private var revokedShareIDs: Set<Int> = []
    private(set) var links: [ManagedLocationShare] = []
    private(set) var isLoading = false
    private(set) var isCreating = false
    private(set) var revokingShareIDs: Set<Int> = []
    private var verifiedShareURL: URL?
    var shareURL: URL? {
        guard sessionID != nil, sessionIsCurrent(), hasVerifiedListing, !isLoading, !isCreating,
              !isSavingVisibility, draftVisibility == verifiedVisibility,
              location.map({ !repository.requiresVisibilityConfirmation(for: $0) }) ?? true,
              revokingShareIDs.isEmpty, let currentShareID,
              !revokedShareIDs.contains(currentShareID),
              links.contains(where: {
                  $0.shareId == currentShareID && Self.date($0.expiresAt).map { $0 > Date() } == true
              }) else { return nil }
        return verifiedShareURL
    }
    private(set) var isShareSheetPresented = false
    private(set) var presentationID: UUID?
    private(set) var errorMessage: String?
    private(set) var visibilityPolicy: LocationVisibilityPolicy?
    private(set) var canCreateShare: Bool?
    private(set) var shareBlockReason: LocationShareBlockReason?
    private(set) var verifiedVisibility: LocationVisibility?
    private(set) var hasVerifiedListing = false
    private(set) var draftVisibility: LocationVisibility?
    private(set) var isSavingVisibility = false
    private(set) var audienceChangedDuringReload = false
    private var currentShareID: Int?

    var usesLocalSharing: Bool { service.usesLocalSharing }

    var canSelectVisibility: Bool {
        sessionID != nil && sessionIsCurrent() && location != nil && hasVerifiedListing &&
            verifiedVisibility?.isConfirmed == true && visibilityPolicy != nil &&
            !isLoading && !isSavingVisibility && !isCreating && revokingShareIDs.isEmpty
    }

    var canSaveVisibility: Bool {
        canSelectVisibility && draftVisibility?.isConfirmed == true &&
            (draftVisibility != verifiedVisibility ||
             location.map { repository.requiresVisibilityConfirmation(for: $0) } == true)
    }

    var audiencePickerAccessibilityValue: String {
        guard let draftVisibility, draftVisibility.isConfirmed else {
            return "Unconfirmed. The saved audience has not been confirmed."
        }
        let title = audienceTitle(for: draftVisibility)
        let isUnsavedDraft = draftVisibility != visibility
        if isSavingVisibility {
            return "\(title). Saving; not yet confirmed."
        }
        if location.map({ repository.requiresVisibilityConfirmation(for: $0) }) == true {
            return "\(title). The saved audience is unconfirmed; reload before changing it."
        }
        if isLoading {
            return isUnsavedDraft
                ? "\(title). Unsaved draft; the saved audience is being rechecked."
                : "\(title). The saved audience is being rechecked."
        }
        if !hasVerifiedListing {
            return isUnsavedDraft
                ? "\(title). Unsaved draft; the saved audience could not be verified."
                : "\(title). The saved audience could not be verified."
        }
        if draftVisibility != verifiedVisibility {
            if audienceChangedDuringReload {
                return "\(title). Not saved. The saved audience changed during reload; review before saving."
            }
            return "\(title). Not saved. Save audience to apply this selection."
        }
        return "\(title). Saved audience."
    }

    var audiencePickerAccessibilityHint: String {
        guard canSelectVisibility else {
            return "Reload links and visibility before changing the audience."
        }
        return draftVisibility == verifiedVisibility
            ? "Choose an audience, then save it to apply the change."
            : "This audience is not applied yet. Activate Save audience to apply it."
    }

    func selectVisibility(_ value: LocationVisibility?) {
        guard canSelectVisibility, value?.isConfirmed == true, value != draftVisibility else { return }
        draftVisibility = value
        audienceChangedDuringReload = false
        clearShare()
    }

    var canCreateLink: Bool {
        sessionID != nil && sessionIsCurrent() && !isLoading && !isCreating && !isSavingVisibility &&
            revokingShareIDs.isEmpty && hasVerifiedListing &&
            (draftVisibility == nil || draftVisibility == verifiedVisibility) &&
            (location.map { !repository.requiresVisibilityConfirmation(for: $0) } ?? true) &&
            verifiedVisibility?.isConfirmed == true &&
            verifiedVisibility?.value != .private &&
            visibilityPolicy != nil &&
            canCreateShare == true &&
            links.isEmpty
    }

    var shareAvailabilityDescription: String {
        if isLoading { return "Checking whether this location can be shared." }
        if isSavingVisibility { return "Saving the audience before sharing." }
        if draftVisibility != nil && draftVisibility != verifiedVisibility {
            return "Save or discard the audience change before creating a link."
        }
        if location.map({ repository.requiresVisibilityConfirmation(for: $0) }) == true {
            return "The audience is unconfirmed. Refresh the location before creating a link."
        }
        guard verifiedVisibility?.isConfirmed == true else {
            return "The saved-location audience could not be confirmed. Refresh the location before creating a link."
        }
        guard visibilityPolicy != nil, let canCreateShare else {
            return "Sharing availability could not be confirmed. Reload before creating a link."
        }
        guard canCreateShare else {
            switch shareBlockReason {
            case .some(.privateAccount):
                return "A private account cannot create a share link. Change your account visibility to enable sharing."
            case .some(.privateLocation):
                return "A private location cannot create a share link. Change its audience above."
            case .some(.notCreator):
                return "Only the location creator can create a share link."
            case .some(.unavailable), .none:
                return "Sharing is currently unavailable."
            }
        }
        if verifiedVisibility?.value == .private {
            return "The saved visibility and server availability do not match. Refresh the location before creating a link."
        }
        guard links.isEmpty else {
            return "Revoke existing links, or wait for them to expire."
        }
        return "Sharing availability is confirmed."
    }

    init(
        locationID: Int,
        visibility: LocationVisibility?,
        service: LocationShareService,
        saveID: Int? = nil,
        visibilityVersion: Int? = nil,
        location: Location? = nil,
        onVisibilityChanged: @escaping @MainActor (Location?) -> Void = { _ in },
        repository: LocationRepository = LocationStore.shared.repository,
        loadSave: @escaping @MainActor (Int) async throws -> UserSaveDetailResponse = { saveID in
            try await APIClient.shared.get("/api/locations/\(saveID)")
        }
    ) {
        self.locationID = locationID
        self.visibility = visibility
        self.service = service
        self.repository = repository
        self.saveID = saveID
        self.visibilityVersion = visibilityVersion
        self.highestVerifiedVersion = visibilityVersion
        self.loadSave = loadSave
        self.location = location
        self.onVisibilityChanged = onVisibilityChanged
    }

    func locationAudienceDescription(for visibility: LocationVisibility?) -> String {
        let saveIsUncertain = location.map {
            repository.requiresVisibilityConfirmation(for: $0)
        } ?? false
        let isUnsavedDraft = visibility != nil && visibility != self.visibility
        if let statusDescription = audienceVerificationDescription(
            isUnsavedDraft: isUnsavedDraft,
            saveIsUncertain: saveIsUncertain
        ) {
            return statusDescription
        }
        guard let visibility, visibility.isConfirmed else {
            return "The saved-location audience is unconfirmed. Who can view this location is unknown."
        }

        let description: String
        switch visibility.value {
        case .public:
            description = "Anyone can view this saved location, subject to other access restrictions."
        case .private:
            description = "Only you can view this saved location, subject to other access restrictions."
        case .following:
            guard let visibilityPolicy else {
                return "The following-audience policy is unconfirmed. Who can view this saved location is unknown."
            }
            description = visibilityPolicy.followingAudienceDescription
                .replacingOccurrences(of: ".", with: ", subject to other access restrictions.")
        }

        if verifiedVisibility == visibility {
            return description
        }

        let conditionalDescription = String(description.prefix(1)).lowercased()
            + String(description.dropFirst())
        if audienceChangedDuringReload {
            return "The saved audience changed during reload. Your selection is still not saved. If you save this audience, \(conditionalDescription)"
        }
        return "Not saved. If you save this audience, \(conditionalDescription)"
    }

    private func audienceVerificationDescription(
        isUnsavedDraft: Bool,
        saveIsUncertain: Bool
    ) -> String? {
        if isSavingVisibility {
            return "The saved audience is being changed. The new audience is not confirmed yet."
        }
        if saveIsUncertain {
            return "The saved audience could not be confirmed. Who can view this location is unknown; reload before changing it."
        }
        if isLoading {
            return isUnsavedDraft
                ? "The saved audience is being rechecked. Your selection remains an unsaved draft and has not been applied."
                : "The saved audience is being rechecked. Who can view this location is not confirmed until reload finishes."
        }
        if !hasVerifiedListing {
            return isUnsavedDraft
                ? "The saved audience could not be verified. Your selection remains an unsaved draft; reload to confirm current access before saving."
                : "The saved audience could not be verified. Who can view this location is unknown; reload before changing it."
        }
        return nil
    }

    private func audienceTitle(for visibility: LocationVisibility) -> String {
        switch visibility.value {
        case .private: "Private"
        case .following: visibilityPolicy?.followingAudienceTitle ?? "Following"
        case .public: "Public"
        }
    }

    func activate(userID: Int? = nil, sessionIsCurrent: @escaping @MainActor () -> Bool = { true }) {
        guard sessionID == nil else { return }
        sessionID = UUID()
        self.userID = userID
        self.sessionIsCurrent = sessionIsCurrent
        loadLinks()
    }

    func deactivate() {
        sessionID = nil
        listGeneration += 1
        listTask?.cancel()
        listTask = nil
        createTask?.cancel()
        createTask = nil
        visibilityTask?.cancel()
        visibilityTask = nil
        for task in revokeTasks.values { task.cancel() }
        revokeTasks.removeAll()
        expiryTask?.cancel()
        expiryTask = nil
        isLoading = false
        isCreating = false
        isSavingVisibility = false
        draftVisibility = nil
        audienceChangedDuringReload = false
        visibilityPolicy = nil
        canCreateShare = nil
        shareBlockReason = nil
        revokingShareIDs.removeAll()
        verifiedShareURL = nil
        isShareSheetPresented = false
        presentationID = nil
        currentShareID = nil
        verifiedVisibility = nil
        hasVerifiedListing = false
        links = []
        revokedShareIDs.removeAll()
        userID = nil
        highestVerifiedVersion = visibilityVersion
        sessionIsCurrent = { false }
        errorMessage = nil
    }

    func locationChanged(visibility: LocationVisibility?, version: Int?) {
        guard self.visibility != visibility || visibilityVersion != version else { return }
        // The repository clears visibility before this model's own PATCH so
        // cached views cannot present stale access while the write is pending.
        if isSavingVisibility, visibility == nil, version == visibilityVersion { return }
        self.visibility = visibility
        visibilityVersion = version
        invalidateOutstandingWork()
        loadLinks(force: true)
    }

    func returnedToForeground() {
        guard sessionID != nil, sessionIsCurrent() else { return }
        expireLinks()
        // A foreground return may follow changes on another device.
        if !isCreating && revokingShareIDs.isEmpty { loadLinks(force: true) }
    }

    private func invalidateOutstandingWork() {
        if sessionID != nil { sessionID = UUID() }
        listGeneration += 1
        listTask?.cancel()
        createTask?.cancel()
        visibilityTask?.cancel()
        visibilityTask = nil
        for task in revokeTasks.values { task.cancel() }
        listTask = nil
        createTask = nil
        revokeTasks.removeAll()
        isLoading = false
        isCreating = false
        isSavingVisibility = false
        draftVisibility = nil
        audienceChangedDuringReload = false
        revokingShareIDs.removeAll()
        verifiedVisibility = nil
        visibilityPolicy = nil
        canCreateShare = nil
        hasVerifiedListing = false
        verifiedShareURL = nil
        currentShareID = nil
        isShareSheetPresented = false
        presentationID = nil
    }

    func loadLinks(force: Bool = false) {
        guard let sessionID, sessionIsCurrent(), !isCreating, !isSavingVisibility, revokingShareIDs.isEmpty,
              force || !isLoading else { return }
        listTask?.cancel()
        listGeneration += 1
        let generation = listGeneration
        let repositorySnapshot = repository.visibilitySnapshot()
        let previousVisibility = verifiedVisibility ?? visibility
        let previousVersion = visibilityVersion
        let previousPolicy = visibilityPolicy
        let pendingDraft = draftVisibility.flatMap { $0 != visibility ? $0 : nil }
        isShareSheetPresented = false
        presentationID = nil
        visibilityPolicy = nil
        canCreateShare = nil
        shareBlockReason = nil
        verifiedVisibility = nil
        hasVerifiedListing = false
        isLoading = true
        listTask = Task {
            defer {
                if self.sessionID == sessionID, generation == listGeneration {
                    isLoading = false
                    listTask = nil
                }
            }
            guard self.sessionID == sessionID, sessionIsCurrent(),
                  generation == listGeneration, !Task.isCancelled else { return }

            do {
                let (confirmed, version, result) = try await verifyState()
                guard self.sessionID == sessionID, sessionIsCurrent(),
                      generation == listGeneration, !Task.isCancelled else { return }
                let reconciledLocation = try reconcileVisibility(
                    confirmed, version: version, since: repositorySnapshot
                )
                let saveIsUncertain = location.map {
                    repository.requiresVisibilityConfirmation(for: $0)
                } ?? false
                let refreshed = result.shares.filter { !revokedShareIDs.contains($0.shareId) }
                let previousExpiry = currentShareID
                    .flatMap { id in links.first(where: { $0.shareId == id }) }
                    .flatMap { Self.date($0.expiresAt) }
                if let currentShareID,
                   !refreshed.contains(where: { $0.shareId == currentShareID &&
                       Self.date($0.expiresAt) == previousExpiry }) ||
                    confirmed != previousVisibility || version != previousVersion ||
                    result.visibilityPolicy != previousPolicy || result.canCreateShare != true {
                    clearShare()
                }
                // This verified, authenticated no-store listing replaces local state.
                // A tentative create remains unverified until a subsequent listing.
                links = refreshed
                visibility = confirmed
                verifiedVisibility = confirmed
                draftVisibility = saveIsUncertain ? nil : (pendingDraft ?? confirmed)
                audienceChangedDuringReload = pendingDraft != nil &&
                    (confirmed != previousVisibility || version != previousVersion ||
                     result.visibilityPolicy != previousPolicy)
                visibilityVersion = version
                highestVerifiedVersion = version
                visibilityPolicy = result.visibilityPolicy
                canCreateShare = result.canCreateShare
                shareBlockReason = result.shareBlockReason
                hasVerifiedListing = true
                errorMessage = nil
                if let reconciledLocation,
                   previousVisibility != confirmed || previousVersion != version {
                    var updated = reconciledLocation
                    updated.visibility = confirmed
                    updated.visibilityVersion = version
                    self.location = updated
                    onVisibilityChanged(updated)
                }
                expireLinks()
            } catch {
                guard self.sessionID == sessionID, sessionIsCurrent(),
                      generation == listGeneration, !Task.isCancelled else { return }
                clearShare()
                errorMessage = Self.message(for: error, action: "load share links")
            }
        }
    }

    private func reconcileVisibility(
        _ confirmed: LocationVisibility,
        version: Int,
        since snapshot: LocationRepository.VisibilitySnapshot
    ) throws -> Location? {
        guard let location else { return nil }
        let reconciledVisibility = repository.applyDetailVisibility(
            confirmed, version: version, for: location, since: snapshot
        )
        let saveIsUncertain = repository.requiresVisibilityConfirmation(for: location)
        guard saveIsUncertain ||
              reconciledVisibility == confirmed &&
              repository.effectiveVisibilityVersion(for: location) == version else {
            throw VerificationError.changed
        }
        return saveIsUncertain ? nil : location
    }

}

extension LocationShareManagementModel {
    func saveVisibility() {
        guard canSaveVisibility, let sessionID, let location, let saveID,
              let requested = draftVisibility, let expected = verifiedVisibility,
              let version = visibilityVersion, let policy = visibilityPolicy else { return }
        let expectedLinks = Set(links.map(\.shareId))
        let snapshot = repository.visibilitySnapshot()
        isSavingVisibility = true
        errorMessage = nil
        clearShare()
        visibilityTask = Task {
            defer {
                if self.sessionID == sessionID {
                    isSavingVisibility = false
                    visibilityTask = nil
                }
            }
            do {
                let (current, currentVersion, listing) = try await verifyState()
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                guard repository.isCurrentVisibilitySnapshot(snapshot) else {
                    throw VerificationError.changed
                }
                guard current == expected, currentVersion == version,
                      listing.visibilityPolicy == policy,
                      Set(listing.shares.map(\.shareId)) == expectedLinks else {
                    throw VerificationError.changed
                }
                let updated = await repository.updateSaveVisibility(
                    location, saveID: saveID, visibility: requested, version: version, policy: policy
                )
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                guard repository.isCurrentVisibilitySnapshot(snapshot) else {
                    throw VerificationError.changed
                }
                guard let updated, updated.id == locationID, updated.userSaveId == saveID,
                      updated.confirmedVisibility == requested,
                      updated.visibilityVersion == version + 1,
                      !repository.requiresVisibilityConfirmation(for: updated) else {
                    draftVisibility = nil
                    verifiedVisibility = nil
                    hasVerifiedListing = false
                    onVisibilityChanged(nil)
                    let detail = updated == nil && !repository.errorMessage.isEmpty
                        ? "\(repository.errorMessage) " : ""
                    errorMessage = detail + "The audience change could not be confirmed. Refresh the location before choosing again; do not retry this change."
                    return
                }
                self.location = updated
                visibility = requested
                visibilityVersion = updated.visibilityVersion
                audienceChangedDuringReload = false
                highestVerifiedVersion = updated.visibilityVersion
                onVisibilityChanged(updated)
                isSavingVisibility = false
                visibilityTask = nil
                loadLinks(force: true)
            } catch {
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                draftVisibility = nil
                verifiedVisibility = nil
                hasVerifiedListing = false
                errorMessage = "The audience or active links changed or could not be verified. Reload and review before saving."
            }
        }
    }

}

extension LocationShareManagementModel {
    func createLink() {
        guard let sessionID, !isCreating, shareURL == nil, canCreateLink else { return }
        let expectedVisibility = verifiedVisibility
        let expectedVersion = visibilityVersion
        let expectedPolicy = visibilityPolicy
        isCreating = true
        errorMessage = nil
        createTask = Task {
            defer {
                if self.sessionID == sessionID {
                    isCreating = false
                    createTask = nil
                }
            }
            guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }

            do {
                let created = try await service.create(locationID: locationID)
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                guard created.shareId > 0, let expiry = Self.date(created.expiresAt), expiry > Date() else {
                    throw VerificationError.invalidResponse
                }
                let link = ManagedLocationShare(
                    shareId: created.shareId,
                    createdAt: ISO8601DateFormatter().string(from: Date()),
                    expiresAt: created.expiresAt
                )
                links.removeAll { $0.shareId == link.shareId }
                links.append(link)
                expireLinks()
                // Creation may have raced a visibility or account change. Never present
                // the bearer URL until both the save and management state are rechecked.
                let (confirmed, version, listing) = try await verifyState()
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                guard confirmed == expectedVisibility, version == expectedVersion,
                      listing.visibilityPolicy == expectedPolicy, listing.canCreateShare == true,
                      !revokedShareIDs.contains(link.shareId),
                      let listed = listing.shares.first(where: { $0.shareId == link.shareId }),
                      Self.date(listed.expiresAt) == expiry,
                      expiry > Date() else {
                    throw VerificationError.changed
                }
                links = listing.shares.filter { !revokedShareIDs.contains($0.shareId) }
                expireLinks()
                guard expiry > Date(), links.contains(where: { $0.shareId == link.shareId }) else {
                    throw VerificationError.changed
                }
                verifiedVisibility = confirmed
                hasVerifiedListing = true
                currentShareID = link.shareId
                verifiedShareURL = created.url
                presentationID = UUID()
                isShareSheetPresented = true
            } catch {
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                verifiedVisibility = nil
                canCreateShare = nil
                hasVerifiedListing = false
                clearShare()
                errorMessage = Self.message(for: error, action: "create a share link")
            }
        }
    }

    func revoke(shareID: Int) {
        guard let sessionID, sessionIsCurrent(), hasVerifiedListing, !isCreating, !isLoading, !isSavingVisibility,
              revokingShareIDs.isEmpty, links.contains(where: { $0.shareId == shareID }),
              !revokedShareIDs.contains(shareID),
              revokingShareIDs.insert(shareID).inserted else { return }
        errorMessage = nil
        revokeTasks[shareID] = Task {
            defer {
                if self.sessionID == sessionID {
                    revokingShareIDs.remove(shareID)
                    revokeTasks[shareID] = nil
                }
            }
            guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }

            do {
                try await service.revoke(locationID: locationID, shareID: shareID)
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                revokedShareIDs.insert(shareID)
                links.removeAll { $0.shareId == shareID }
                if currentShareID == shareID { clearShare() }
                expireLinks()
                revokingShareIDs.remove(shareID)
                revokeTasks[shareID] = nil
                loadLinks(force: true)
            } catch {
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                verifiedVisibility = nil
                canCreateShare = nil
                hasVerifiedListing = false
                clearShare()
                errorMessage = Self.message(for: error, action: "revoke this share link")
            }
        }
    }

    func finishSharing(ifMatching url: URL? = nil, presentationID: UUID? = nil) {
        if let url, shareURL != url { return }
        if let presentationID, self.presentationID != presentationID { return }
        isShareSheetPresented = false
        self.presentationID = nil
    }

    func presentShareSheet() {
        guard sessionIsCurrent(), hasVerifiedListing, let currentShareID,
              links.contains(where: { $0.shareId == currentShareID }),
              shareURL != nil else { return }
        expireLinks()
        if shareURL != nil {
            presentationID = UUID()
            isShareSheetPresented = true
        }
    }

    private func clearShare() {
        verifiedShareURL = nil
        currentShareID = nil
        isShareSheetPresented = false
        presentationID = nil
    }

    private enum VerificationError: Error {
        case invalidResponse
        case changed
    }

    private func verifyState() async throws -> (LocationVisibility, Int, LocationShareListing) {
        guard let saveID, saveID > 0, let userID, let sessionID, sessionIsCurrent()
        else { throw VerificationError.invalidResponse }
        let before = try await loadSave(saveID)
        try Task.checkCancellation()
        guard self.sessionID == sessionID, sessionIsCurrent() else { throw CancellationError() }
        let listing = try await service.management(locationID: locationID)
        try Task.checkCancellation()
        guard self.sessionID == sessionID, sessionIsCurrent() else { throw CancellationError() }
        let after = try await loadSave(saveID)
        try Task.checkCancellation()
        guard self.sessionID == sessionID, sessionIsCurrent() else { throw CancellationError() }
        let first = before.userSave
        let last = after.userSave
        guard first.id == saveID, last.id == saveID,
              first.userId == userID, last.userId == userID,
              first.locationId == locationID, last.locationId == locationID,
              let value = last.visibility, value.isConfirmed,
              first.visibility == value,
              let version = last.visibilityVersion, version >= 0,
              first.visibilityVersion == version,
              visibilityVersion.map({ version >= $0 }) ?? true,
              highestVerifiedVersion.map({ version >= $0 }) ?? true,
              listing.visibilityPolicy != nil, let canCreate = listing.canCreateShare,
              !(value.value == .private && canCreate),
              Set(listing.shares.map(\.shareId)).count == listing.shares.count,
              listing.shares.allSatisfy({
                  $0.shareId > 0 && Self.date($0.createdAt) != nil && Self.date($0.expiresAt) != nil
              }) else { throw VerificationError.invalidResponse }
        return (value, version, listing)
    }

    private static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func expireLinks() {
        expiryTask?.cancel()
        let now = Date()
        let expired = Set(links.filter { Self.date($0.expiresAt).map { $0 <= now } ?? false }.map(\.shareId))
        links.removeAll { expired.contains($0.shareId) }
        if let currentShareID, expired.contains(currentShareID) { clearShare() }
        guard let sessionID, let next = links.compactMap({ Self.date($0.expiresAt) }).min() else {
            expiryTask = nil
            return
        }
        let seconds = max(0, min(next.timeIntervalSinceNow, 86_400))
        expiryTask = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
            expireLinks()
        }
    }

    private static func message(for error: Error, action: String) -> String {
        if let shareError = error as? LocationShareServiceError, case .invalidShareURL = shareError {
            return "The server returned an unsupported share-link address. Reload to review or revoke any link that was created."
        }
        if let api = error as? APIError {
            switch api {
            case .unauthorized: return "Sign in again to manage share links."
            case .forbidden: return "Access denied. Sharing may have been disabled or your permissions may have changed."
            case .notFound: return "The location or share link is unavailable. Refresh and try again."
            case .rateLimited: return api.localizedDescription
            case .apiError(let message, let code) where code == "ACTIVE_SHARE_LINK_EXISTS":
                return message
            case .decodingFailed, .invalidResponse:
                return "The server returned an invalid response. Sharing could not be confirmed."
            case .unknownError(let status) where status >= 500:
                return "The sharing server could not complete the request. Reload and try again."
            default: break
            }
        }
        if error is VerificationError {
            return "Sharing or visibility could not be confirmed. Reload and review before trying again."
        }
        if error is URLError { return "Could not connect to the server. Check your connection and reload." }
        return "Unable to \(action). Reload and try again."
    }

    func dismissError() {
        errorMessage = nil
    }
}
