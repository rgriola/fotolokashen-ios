import Foundation
import Observation

/// Owns the "My Spots" screen's friends/public toggle state and data, and merges
/// them with the user's own locations (from `LocationStore`) into a single,
/// deduplicated, source-tagged list for `LocationListView`.
@Observable
@MainActor
final class LocationListViewModel {

    private let friendsAccess: VerifiedLocationAccess<MapSocialLocation, Void>
    private let publicAccess: VerifiedLocationAccess<MapSocialLocation, Void>
    var friendLocations: [MapSocialLocation] { isActive ? friendsAccess.locations : [] }
    var publicLocations: [MapSocialLocation] { isActive ? publicAccess.locations : [] }
    private(set) var showFriends = false
    private(set) var showPublic = false
    private var isActive = false
    var isLoadingFriends: Bool { showFriends && friendsAccess.isChecking }
    var isLoadingPublic: Bool { showPublic && publicAccess.isChecking }
    var friendsError: String? { showFriends ? friendsAccess.errorMessage : nil }
    var publicError: String? { showPublic ? publicAccess.errorMessage : nil }

    init(
        loadFriends: @escaping @MainActor () async throws -> [MapSocialLocation] = {
            try await FollowService.shared.getFriendsLocations()
        },
        loadPublic: @escaping @MainActor () async throws -> [MapSocialLocation] = {
            try await FollowService.shared.getPublicLocations()
        }
    ) {
        friendsAccess = VerifiedLocationAccess { _ in try await loadFriends() }
        publicAccess = VerifiedLocationAccess { _ in try await loadPublic() }
    }

    /// Merges the user's own locations with the currently-enabled friends/public sources.
    func mergedLocations(own: [Location]) -> [LocationWithSource] {
        Self.mergeLocations(
            own: own,
            friends: showFriends ? friendLocations : [],
            public: showPublic ? publicLocations : []
        )
    }

    // MARK: - Toggling

    func toggleFriends() async {
        showFriends.toggle()
        if showFriends && isActive {
            await friendsAccess.check(())
        } else if !showFriends {
            friendsAccess.hide()
        }
    }

    func togglePublic() async {
        showPublic.toggle()
        if showPublic && isActive {
            await publicAccess.check(())
        } else if !showPublic {
            publicAccess.hide()
        }
    }

    /// Re-fetches only the currently-enabled sources (used by pull-to-refresh).
    func refreshEnabledSources() async {
        async let friendsRefresh: Void = refreshFriends()
        async let publicRefresh: Void = refreshPublic()
        _ = await (friendsRefresh, publicRefresh)
    }

    func activate() {
        if !isActive {
            friendsAccess.hide()
            publicAccess.hide()
        }
        isActive = true
    }

    func hideSocialLocations() {
        isActive = false
        friendsAccess.hide()
        publicAccess.hide()
    }

    private func refreshFriends() async {
        guard isActive && showFriends else { return }
        await friendsAccess.check(())
    }

    private func refreshPublic() async {
        guard isActive && showPublic else { return }
        await publicAccess.check(())
    }

    func canShow(_ location: MapSocialLocation, from source: LocationSource) -> Bool {
        guard isActive else { return false }
        switch source {
        case .friend: return showFriends && friendsAccess.contains(location)
        case .public: return showPublic && publicAccess.contains(location)
        case .own: return false
        }
    }

    // MARK: - Merge (pure, unit-testable)

    /// Own locations take precedence, then friends, then public — first occurrence of
    /// a given location id wins, matching the web app's already-shipped merge behavior.
    static func mergeLocations(
        own: [Location],
        friends: [MapSocialLocation],
        public publicLocations: [MapSocialLocation]
    ) -> [LocationWithSource] {
        var seen = Set<Int>()
        var result: [LocationWithSource] = []

        for location in own where seen.insert(location.id).inserted {
            result.append(LocationWithSource(location: location, source: .own, socialLocation: nil))
        }
        for social in friends where seen.insert(social.id).inserted {
            result.append(LocationWithSource(location: Location(socialLocation: social), source: .friend, socialLocation: social))
        }
        for social in publicLocations where seen.insert(social.id).inserted {
            result.append(LocationWithSource(location: Location(socialLocation: social), source: .public, socialLocation: social))
        }

        return result
    }
}
