import Kingfisher
import SwiftUI

/// Public profile view for viewing another user's profile
/// Shows banner, avatar, bio, follow button, follower/following counts, and public locations
struct PublicProfileView: View {
    let username: String

    @Environment(\.scenePhase) private var scenePhase
    @Environment(AuthService.self) private var authService
    private let followService = FollowService.shared
    @State private var profile: PublicUser?
    @State private var followStatus: FollowStatus?
    @State private var followersCount: Int = 0
    @State private var followingCount: Int = 0
    @State private var locationAccess = ProfileLocationAccess()
    @State private var isLoadingProfile = true
    @State private var isTogglingFollow = false
    @State private var errorMessage: String?
    @State private var showFollowers = false
    @State private var showFollowing = false
    @State private var selectedLocation: SocialLocation?
    @State private var locationIDToRestoreFocus: Int?
    @AccessibilityFocusState private var focusedLocationID: Int?

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                // Banner + Avatar Header
                headerSection

                // Profile Info
                if let profile = profile {
                    profileInfoSection(profile)
                }

                // Stats & Follow Button
                if profile != nil {
                    statsSection
                }

                Divider()
                    .padding(.vertical, 8)

                // Public Locations
                locationsSection
            }
        }
        .navigationTitle("@\(username)")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await loadProfile()
        }
        .task(id: [scenePhase == .active, authService.legalConsentState == .allowed]) {
            guard scenePhase == .active else {
                locationAccess.hide()
                return
            }
            guard authService.legalConsentState == .allowed else { return }
            while !Task.isCancelled {
                let request = Task {
                    await locationAccess.check(username: username)
                }
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    request.cancel()
                    break
                }
                request.cancel()
            }
        }
        .onDisappear {
            locationAccess.hide()
        }
        .onChange(of: locationAccess.revision) {
            if let selectedLocation,
               !locationAccess.locations.contains(where: { $0.id == selectedLocation.id }) {
                self.selectedLocation = nil
            }
        }
        .refreshable {
            await loadProfile()
        }
        .sheet(isPresented: $showFollowers) {
            NavigationStack {
                FollowListView(username: username, mode: .followers)
                    .navigationTitle("Followers")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showFollowers = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showFollowing) {
            NavigationStack {
                FollowListView(username: username, mode: .following)
                    .navigationTitle("Following")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showFollowing = false }
                        }
                    }
            }
        }
        .sheet(
            item: $selectedLocation,
            onDismiss: restoreLocationAccessibilityFocus
        ) { socialLocation in
            LocationDetailSheet(
                locationDetailView: LocationDetailView(
                    socialLocation: socialLocation,
                    ownerUsername: username,
                    ownerDisplayName: profile?.name ?? username,
                    source: followStatus?.isFollowing == true && followStatus?.requestPending != true
                        ? .friend : .publicLocation,
                    saverID: profile?.id
                )
            )
        }
        .overlay {
            if isLoadingProfile {
                ProgressView("Loading profile...")
            }
        }
        .alert("Unable to complete request", isPresented: Binding(
            get: { errorMessage != nil },
            set: { if !$0 { errorMessage = nil } }
        )) {
            Button("OK", role: .cancel) { errorMessage = nil }
        } message: {
            Text(errorMessage ?? "")
        }
    }

    // MARK: - Header Section

    private var headerSection: some View {
        ZStack(alignment: .leading) {
            // Banner
            ProfileBannerView(bannerURL: profile?.bannerURL)

            // Avatar
            ProfileAvatarView(
                avatarURL: profile?.avatarURL,
                initials: profile?.initials ?? String(username.prefix(1)).uppercased()
            )
            .padding(.leading, 16)
        }
    }

    // MARK: - Profile Info Section

    private func profileInfoSection(_ profile: PublicUser) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(profile.name)
                .font(.title3)
                .fontWeight(.bold)

            Text("@\(profile.username)")
                .font(.subheadline)
                .foregroundStyle(Color.secondary)

            if let bio = profile.bio, !bio.isEmpty {
                Text(bio)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                    .lineLimit(3)
                    .padding(.top, 2)
            }

            if let joinedAt = profile.joinedAt {
                HStack(spacing: 4) {
                    Image(systemName: AppIcons.calendar)
                        .font(.caption2)
                    Text("Joined \(formatJoinDate(joinedAt))")
                        .font(.caption)
                }
                .foregroundStyle(Color.secondary)
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 12)
    }

    // MARK: - Stats Section

    private var statsSection: some View {
        VStack(spacing: 10) {
            ProfileStatsRow {
                // Spots
                ProfileStatItem(count: profile?.publicLocationCount ?? 0, label: "Spots")

                ProfileStatDivider()

                // Followers
                Button {
                    showFollowers = true
                } label: {
                    ProfileStatItem(count: followersCount, label: "Followers")
                }
                .buttonStyle(.plain)

                ProfileStatDivider()

                // Following
                Button {
                    showFollowing = true
                } label: {
                    ProfileStatItem(count: followingCount, label: "Following")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .frame(maxWidth: .infinity, alignment: .leading)

            // Follow Button
            if followStatus != nil {
                followButton
                    .padding(.horizontal, 16)
            }
        }
    }

    private var followButton: some View {
        let isPending = followStatus?.requestPending == true
        let active = followStatus?.isFollowing == true || isPending
        return Button {
            Task {
                await toggleFollow()
            }
        } label: {
            HStack {
                if isTogglingFollow {
                    ProgressView()
                        .progressViewStyle(.circular)
                        .tint(active ? .primary : .white)
                        .scaleEffect(0.8)
                } else {
                    Image(systemName: active ? AppIcons.personBadgeMinus : AppIcons.followAdd)
                    Text(isPending ? "Requested - Cancel" : (active ? "Following" : "Follow"))
                }
            }
            .font(.subheadline)
            .fontWeight(.semibold)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(active ? Color(.systemGray5) : Color.brand)
            .foregroundStyle(active ? Color.primary : Color.white)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .disabled(isTogglingFollow)
        .padding(.top, 4)
    }

    // MARK: - Locations Section

    private var locationsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Public Locations")
                    .font(.subheadline)
                    .fontWeight(.semibold)
                if !locationAccess.locations.isEmpty {
                    Text("\(locationAccess.locations.count)")
                        .font(.caption)
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.brand)
                        .clipShape(Capsule())
                }
                Spacer()
            }
            .padding(.horizontal, 16)

            if locationAccess.isChecking {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if let error = locationAccess.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
            } else if locationAccess.locations.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: AppIcons.mappinSlash)
                        .font(.title2)
                        .foregroundStyle(Color.secondary)
                    Text("No public locations")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
            } else {
                LazyVGrid(columns: [
                    GridItem(.flexible(), spacing: 6),
                    GridItem(.flexible(), spacing: 6)
                ], spacing: 6) {
                    ForEach(locationAccess.locations) { socialLocation in
                        Button {
                            locationIDToRestoreFocus = socialLocation.id
                            selectedLocation = socialLocation
                        } label: {
                            locationCard(socialLocation)
                        }
                        .buttonStyle(.plain)
                        .accessibilityFocused($focusedLocationID, equals: socialLocation.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 16)
            }
        }
    }

    private func locationCard(_ socialLocation: SocialLocation) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // Thumbnail
            if let thumbnailUrl = socialLocation.location.thumbnailUrl,
               let url = URL(string: thumbnailUrl) {
                KFImage(url)
                    .cacheMemoryOnly()
                    .resizable()
                    .placeholder {
                        Rectangle()
                            .fill(Color(.systemGray5))
                            .overlay(
                                Image(systemName: AppIcons.photo)
                                    .foregroundStyle(Color.secondary)
                            )
                    }
                    .onFailureView {
                        Image(systemName: AppIcons.photo)
                            .foregroundStyle(Color.secondary)
                    }
                    .fade(duration: 0.2)
                    .scaledToFill()
                    .frame(height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            } else if let staticMapUrl = StaticMapHelper.thumbnailMapURL(
                latitude: socialLocation.location.lat,
                longitude: socialLocation.location.lng
            ) {
                // Show static map when no photo available
                KFImage(staticMapUrl)
                    .resizable()
                    .placeholder {
                        Rectangle()
                            .fill(Color(.systemGray5))
                            .overlay(ProgressView())
                    }
                    .fade(duration: 0.2)
                    .scaledToFill()
                    .frame(height: 88)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        // Subtle map indicator badge
                        Image(systemName: AppIcons.mapFill)
                            .font(.caption2)
                            .foregroundStyle(Color.white)
                            .padding(4)
                            .background(Color.black.opacity(0.5))
                            .clipShape(Circle())
                        .padding(4),
                    alignment: .topTrailing
                )
            } else {
                // Fallback if static map URL fails
                Rectangle()
                    .fill(Color(.systemGray5))
                    .frame(height: 88)
                    .overlay(
                        Image(systemName: AppIcons.mapPin)
                            .font(.title3)
                            .foregroundStyle(Color.secondary)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            // Name
            Text(socialLocation.location.name)
                .font(.caption)
                .fontWeight(.medium)
                .lineLimit(1)

            // Location type badge
            if let type = socialLocation.location.type {
                Text(type)
                    .font(.caption2)
                    .foregroundStyle(Color.secondary)
                    .lineLimit(1)
            }
        }
    }

    private func restoreLocationAccessibilityFocus() {
        guard let locationID = locationIDToRestoreFocus else { return }
        focusedLocationID = locationID
        locationIDToRestoreFocus = nil
    }

    // MARK: - Actions

    private func loadProfile() async {
        isLoadingProfile = true
        errorMessage = nil
        followStatus = nil
        locationAccess.hide()
        selectedLocation = nil

        do {
            // Load profile, follow status, and counts in parallel
            async let profileTask = followService.getPublicProfile(username: username)
            async let statusTask = followService.getFollowStatus(username: username)
            async let followersTask = followService.getFollowers(username: username, page: 1, limit: 1)
            async let followingTask = followService.getFollowing(username: username, page: 1, limit: 1)

            let (loadedProfile, loadedStatus, followersResp, followingResp) = try await (
                profileTask, statusTask, followersTask, followingTask
            )

            profile = loadedProfile
            followStatus = loadedStatus
            followersCount = followersResp.pagination.total
            followingCount = followingResp.pagination.total

            isLoadingProfile = false

            // Load locations after profile
            await loadLocations()
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("PublicProfileView", "Profile loading failed")
            }
            #endif
            errorMessage = error.localizedDescription
            isLoadingProfile = false
        }
    }

    private func loadLocations() async {
        guard scenePhase == .active else { return }
        await locationAccess.check(username: username)
    }

    private func toggleFollow() async {
        guard let currentStatus = followStatus else { return }
        isTogglingFollow = true

        do {
            if currentStatus.isFollowing || currentStatus.requestPending == true {
                _ = try await followService.unfollow(username: username)
                followStatus = FollowStatus(isFollowing: false, isFollowedBy: currentStatus.isFollowedBy, followedAt: nil, requestPending: false, approvalRequired: currentStatus.approvalRequired)
                if currentStatus.isFollowing {
                    followersCount = max(0, followersCount - 1)
                }
                locationAccess.hide()
                selectedLocation = nil
            } else {
                let response = try await followService.follow(username: username)
                guard response.success, response.status == nil || response.status == "pending" else {
                    throw APIError.apiError("Unexpected follow response. Please refresh and try again.", nil)
                }
                let pending = response.status == "pending"
                followStatus = FollowStatus(
                    isFollowing: !pending,
                    isFollowedBy: currentStatus.isFollowedBy,
                    followedAt: response.followedAt,
                    requestPending: pending,
                    approvalRequired: currentStatus.approvalRequired
                )
                if !pending { followersCount += 1 }
            }
            await loadLocations()
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("PublicProfileView", "Follow action failed")
            }
            #endif
            errorMessage = error.localizedDescription
        }

        isTogglingFollow = false
    }

    // MARK: - Helpers

    private func formatJoinDate(_ dateString: String) -> String {
        // Try ISO8601 with fractional seconds first
        let isoFormatter = ISO8601DateFormatter()
        isoFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = isoFormatter.date(from: dateString) {
            return joinDateDisplay(date)
        }
        // Fallback to standard ISO8601
        isoFormatter.formatOptions = [.withInternetDateTime]
        if let date = isoFormatter.date(from: dateString) {
            return joinDateDisplay(date)
        }
        return dateString
    }

    private func joinDateDisplay(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: date)
    }
}
