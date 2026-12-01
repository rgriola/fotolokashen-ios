import SwiftUI

/// Main Profile hub — shows user header, navigation menu, and logout.
/// Replaces the old dense edit-form approach with a clean list-style hub.
struct ProfileView: View {
    @Environment(AuthService.self) private var authService
    private let locationStore = LocationStore.shared

    // Social stats
    @State private var followersCount: Int = 0
    @State private var followingCount: Int = 0
    @State private var showFollowers = false
    @State private var showFollowing = false
    @State private var showingLogoutConfirmation = false

    var body: some View {
        NavigationStack {
            List {
                // ── Header (avatar, name, stats) ──────────────────────────
                Section {
                    profileHeaderRow
                }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)

                // ── App Settings ──────────────────────────────────────────
                Section("App Settings") {
                    NavigationLink {
                        AccountSecurityView()
                    } label: {
                        Label {
                            Text("Account & Security")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.lockShieldFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }

                    NavigationLink {
                        PrivacySettingsView()
                    } label: {
                        Label {
                            Text("Privacy Settings")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.eyeSlashFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }

                    NavigationLink {
                        NotificationPreferencesView()
                    } label: {
                        Label {
                            Text("Notification Preferences")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.bellFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }

                    NavigationLink {
                        PreferencesView()
                    } label: {
                        Label {
                            Text("Preferences")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.gearshapeFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }

                    NavigationLink {
                        PermissionsView()
                    } label: {
                        Label {
                            Text("Permissions")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.handRaisedFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }
                }

                // ── Support ───────────────────────────────────────────────
                Section("Support") {
                    Link(destination: URL(string: "\(ConfigLoader.shared.backendBaseURL)/help")!) {
                        Label {
                            Text("Help & FAQ")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.questionmarkCircleFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }

                    NavigationLink {
                        MemberSupportView()
                            .environment(authService)
                    } label: {
                        Label {
                            Text("Contact Support")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.envelopeFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }

                    NavigationLink {
                        AboutView()
                    } label: {
                        Label {
                            Text("About")
                                .foregroundStyle(Color.primary)
                        } icon: {
                            Image(systemName: AppIcons.infoCircleFill)
                                .foregroundStyle(Color.profileIcon)
                                .accessibilityHidden(true)
                        }
                    }
                }

                // ── Logout ────────────────────────────────────────────────
                Section {
                    Button(role: .destructive) {
                        showingLogoutConfirmation = true
                    } label: {
                        HStack {
                            Spacer()
                            Label("Log Out", systemImage: AppIcons.rectanglePortraitAndArrowRight)
                                .fontWeight(.semibold)
                            Spacer()
                        }
                    }
                }
            }
            .navigationTitle("Profile")
            .navigationBarTitleDisplayMode(.large)
            .task { await loadSocialStats() }
            .alert("Log Out", isPresented: $showingLogoutConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Log Out", role: .destructive) {
                    Task {
                        LocationStore.shared.clear()
                        await authService.logout()
                    }
                }
            } message: {
                Text("Are you sure you want to log out?")
            }
            .sheet(isPresented: $showFollowers) {
                if let username = authService.currentUser?.username {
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
            }
            .sheet(isPresented: $showFollowing) {
                if let username = authService.currentUser?.username {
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
            }
        }
    }

    // MARK: - Header Row

    private var profileHeaderRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Banner + Avatar
            ZStack(alignment: .leading) {
                ProfileBannerView(
                    bannerURL: authService.currentUser?.bannerURL,
                    hasBannerImage: authService.currentUser?.bannerImage != nil
                )

                ProfileAvatarView(
                    avatarURL: authService.currentUser?.avatarURL,
                    initials: authService.currentUser?.initials ?? "?"
                )
                .padding(.leading, 16)
            }

            // Name + Username
            if let user = authService.currentUser {
                VStack(alignment: .leading, spacing: 4) {
                    if let first = user.firstName, let last = user.lastName {
                        Text("\(first) \(last)")
                            .font(.title3)
                            .fontWeight(.bold)
                    } else if let first = user.firstName {
                        Text(first)
                            .font(.title3)
                            .fontWeight(.bold)
                    }
                    Text("@\(user.username)")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .padding(.leading, 16)
                .padding(.top, 12)
                .padding(.bottom, 12)
            }

            // Stats bar
            ProfileStatsRow {
                ProfileStatItem(count: locationStore.locations.count, label: "Spots")

                ProfileStatDivider()

                Button { showFollowers = true } label: {
                    ProfileStatItem(count: followersCount, label: "Followers")
                }
                .buttonStyle(.plain)

                ProfileStatDivider()

                Button { showFollowing = true } label: {
                    ProfileStatItem(count: followingCount, label: "Following")
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)

            Divider()
        }
    }

    // MARK: - Helpers

    private func loadSocialStats() async {
        guard let username = authService.currentUser?.username else { return }
        do {
            async let fTask = FollowService.shared.getFollowers(username: username, page: 1, limit: 1)
            async let gTask = FollowService.shared.getFollowing(username: username, page: 1, limit: 1)
            let (fResp, gResp) = try await (fTask, gTask)
            followersCount = fResp.pagination.total
            followingCount = gResp.pagination.total
        } catch {
            #if DEBUG
            dlog("ProfileView", "Social stats load failed")
            #endif
        }
    }

    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private var buildNumber: String {
        Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
    }
}

#Preview {
    ProfileView()
        .environment(AuthService())
        .environment(NetworkMonitor.shared)
}
