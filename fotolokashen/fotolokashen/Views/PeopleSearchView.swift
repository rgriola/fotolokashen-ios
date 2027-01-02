import Kingfisher
import SwiftUI

/// People search and discovery view with tabs for Followers, Following, and Discover
///
// REVIEW: Architecture improvements:
// 1. SearchUserRow and UserRowView are nearly identical components — merge into one reusable view.
// 2. Three tab contents (DiscoverTab, MyFollowersTab, MyFollowingTab) are ~150 lines each —
//    extract to separate files to reduce this file from ~520 to ~200 lines.
// 3. No VoiceOver announcements when search results load or are empty.
struct PeopleSearchView: View {
    @Environment(AuthService.self) private var authService
    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(\.scenePhase) private var scenePhase
    @AccessibilityFocusState private var requestsButtonFocused: Bool
    private let followService = FollowService.shared
    private let followRequestBadge = FollowRequestBadgeState.shared
    @State private var selectedTab = 0
    @State private var approvalEnabled = false
    @State private var approvalCheckFailed = false
    @State private var showRequests = false
    @State private var approvalError: String?
    @State private var availabilityCheckID = UUID()

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Tab picker
                Picker("", selection: $selectedTab) {
                    Text("Followers").tag(0)
                    Text("Following").tag(1)
                    Text("Discover").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                // Tab content
                switch selectedTab {
                case 0:
                    MyFollowersTab(canRemove: approvalEnabled)
                case 1:
                    MyFollowingTab()
                case 2:
                    DiscoverTab()
                default:
                    EmptyView()
                }
            }
            .navigationTitle("People")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if approvalEnabled {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            showRequests = true
                        } label: {
                            if let count = followRequestBadge.count, count > 0 {
                                Text("Requests (\(count))")
                                    .fixedSize(horizontal: false, vertical: true)
                            } else {
                                Text("Requests")
                            }
                        }
                        .accessibilityLabel(requestsAccessibilityLabel)
                        .accessibilityHint("Shows pending follow requests.")
                        .accessibilityFocused($requestsButtonFocused)
                    }
                } else if approvalCheckFailed {
                    ToolbarItem(placement: .primaryAction) {
                        Button("Retry Requests") {
                            Task { await checkApprovalAvailability() }
                        }
                    }
                }
            }
            .sheet(isPresented: $showRequests, onDismiss: {
                requestsButtonFocused = true
            }) {
                NavigationStack {
                    FollowRequestsView()
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showRequests = false }
                            }
                        }
                }
            }
            .task(id: availabilityKey) {
                await checkApprovalAvailability()
            }
            .alert("Unable to check follow requests", isPresented: Binding(
                get: { approvalError != nil },
                set: { if !$0 { approvalError = nil } }
            )) {
                Button("OK", role: .cancel) { approvalError = nil }
            } message: {
                Text(approvalError ?? "")
            }
        }

    }

    private var requestsAccessibilityLabel: String {
        guard let count = followRequestBadge.count, count > 0 else { return "Requests" }
        return count == 1 ? "Requests, 1 pending follow request"
            : "Requests, \(count) pending follow requests"
    }

    private struct AvailabilityKey: Equatable {
        let allowed: Bool
        let username: String?
        let session: UUID
        let owner: UUID
        let identity: UUID
        let connectivity: UUID
    }

    private var availabilityKey: AvailabilityKey {
        AvailabilityKey(
            allowed: scenePhase == .active && networkMonitor.isConnected &&
                authService.isProtectedWorkAllowed(authService.requestContext()),
            username: authService.currentUser?.username,
            session: authService.sessionGeneration,
            owner: authService.ownerGeneration,
            identity: authService.authenticationIdentity,
            connectivity: networkMonitor.connectivityGeneration
        )
    }

    private func checkApprovalAvailability() async {
        let id = UUID()
        availabilityCheckID = id
        approvalEnabled = false
        approvalCheckFailed = false
        let key = availabilityKey
        let context = authService.requestContext()
        guard key.allowed, let username = key.username, !Task.isCancelled,
              APIClient.isRegisteredTokenRefresher(authService) else { return }
        do {
            let status = try await APIClient.$originatingSession.withValue(context.session) {
                try await APIClient.$originatingRequestContext.withValue(context) {
                    try await followService.getFollowStatus(username: username)
                }
            }
            guard availabilityCheckID == id, availabilityKey == key,
                  APIClient.isRegisteredTokenRefresher(authService),
                  authService.isProtectedWorkAllowed(context) else { return }
            guard !Task.isCancelled else {
                followRequestBadge.recordFailure(.availability, authService: authService)
                return
            }
            approvalEnabled = status.approvalRequired == true
            if approvalEnabled {
                if followRequestBadge.clearFailure(.availability, authService: authService) {
                    Task { await followRequestBadge.refresh(authService: authService) }
                }
            } else {
                followRequestBadge.recordFailure(.availability, authService: authService)
            }
        } catch {
            guard availabilityCheckID == id, availabilityKey == key,
                  APIClient.isRegisteredTokenRefresher(authService),
                  authService.isProtectedWorkAllowed(context) else { return }
            followRequestBadge.recordFailure(.availability, authService: authService)
            guard !Task.isCancelled else { return }
            approvalCheckFailed = true
            approvalError = error.localizedDescription
        }
    }
}

// MARK: - Discover Tab

private struct DiscoverTab: View {
    private let followService = FollowService.shared
    @State private var searchText = ""
    @State private var searchResults: [SearchUser] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var searchTask: Task<Void, Never>?

    var body: some View {
        VStack(spacing: 0) {
            // Search bar
            HStack {
                Image(systemName: AppIcons.search)
                    .foregroundStyle(Color.secondary)

                TextField("Search by username, name, or city...", text: $searchText)
                    .textFieldStyle(.plain)
                    .textInputAutocapitalization(.none)
                    .disableAutocorrection(true)
                    .onChange(of: searchText) { _, newValue in
                        // Debounced search
                        searchTask?.cancel()
                        searchTask = Task {
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            guard !Task.isCancelled else { return }
                            if newValue.count >= 2 {
                                await search(query: newValue)
                            } else if newValue.isEmpty {
                                searchResults = []
                                hasSearched = false
                            }
                        }
                    }

                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                        searchResults = []
                        hasSearched = false
                    } label: {
                        Image(systemName: AppIcons.closeCircle)
                            .foregroundStyle(Color.secondary)
                    }
                    .accessibilityLabel("Clear people search")
                }
            }
            .padding(10)
            .background(Color(.systemGray6))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .padding(.horizontal, 16)
            .padding(.vertical, 8)

            // Results
            if isSearching {
                ProgressView("Searching...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if searchResults.isEmpty && hasSearched {
                VStack(spacing: 12) {
                    Image(systemName: AppIcons.personSlash)
                        .font(.system(size: 40))
                        .foregroundStyle(Color.secondary)
                    Text("No users found")
                        .font(.headline)
                        .foregroundStyle(Color.secondary)
                    Text("Try a different search term")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if searchResults.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: AppIcons.peopleCircle)
                        .font(.system(size: 40))
                        .foregroundStyle(Color.secondary)
                    Text("Find People")
                        .font(.headline)
                        .foregroundStyle(Color.secondary)
                    Text("Search by username, name, or city")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(searchResults) { user in
                        NavigationLink(value: user.username) {
                            SearchUserRow(user: user)
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationDestination(for: String.self) { username in
            PublicProfileView(username: username)
        }
    }

    private func search(query: String) async {
        guard query.count >= 2 else { return }
        isSearching = true
        hasSearched = true

        do {
            let response = try await followService.searchUsers(query: query)
            searchResults = response.results
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("DiscoverTab", "User search failed")
            }
            #endif
        }

        isSearching = false
    }
}

// MARK: - Search User Row

private struct SearchUserRow: View {
    let user: SearchUser

    var body: some View {
        HStack(spacing: 12) {
            // Avatar
            if let avatarURL = user.avatarURL {
                KFImage(avatarURL)
                    .resizable()
                    .placeholder {
                        avatarPlaceholder
                    }
                    .onFailureView {
                        EmptyView()
                    }
                    .fade(duration: 0.2)
                    .scaledToFill()
                    .frame(width: 48, height: 48)
                    .clipShape(Circle())
            } else {
                avatarPlaceholder
            }

            // Info
            VStack(alignment: .leading, spacing: 2) {
                Text(user.name)
                    .font(.body)
                    .fontWeight(.medium)

                Text("@\(user.username)")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)

                if let bio = user.bio, !bio.isEmpty {
                    Text(bio)
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                        .lineLimit(1)
                }

                if let location = user.locationString, !location.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: AppIcons.mappin)
                            .font(.caption2)
                        Text(location)
                            .font(.caption2)
                    }
                    .foregroundStyle(Color.secondary)
                }
            }

            Spacer()

            Image(systemName: AppIcons.forward)
                .font(.caption)
                .foregroundStyle(Color.secondary)
        }
        .padding(.vertical, 4)
    }

    private var avatarPlaceholder: some View {
        Circle()
            .fill(Color.brand.opacity(0.2))
            .frame(width: 48, height: 48)
            .overlay(
                Text(user.initials)
                    .font(.subheadline)
                    .fontWeight(.bold)
                    .foregroundStyle(Color.brand)
            )
    }
}

// MARK: - My Following Tab

private struct MyFollowingTab: View {
    @Environment(AuthService.self) private var authService
    private let followService = FollowService.shared
    @State private var users: [FollowListUser] = []
    @State private var isLoading = true
    @State private var currentPage = 1
    @State private var hasMore = true

    var body: some View {
        Group {
            if isLoading && users.isEmpty {
                ProgressView("Loading...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if users.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: AppIcons.people)
                        .font(.system(size: 40))
                        .foregroundStyle(Color.secondary)
                    Text("Not following anyone yet")
                        .font(.headline)
                        .foregroundStyle(Color.secondary)
                    Text("Discover people to follow in the Discover tab")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 40)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(users) { user in
                        NavigationLink(value: user.username) {
                            UserRowView(user: user)
                        }
                    }

                    if hasMore {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .onAppear {
                            Task { await loadMore() }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationDestination(for: String.self) { username in
            PublicProfileView(username: username)
        }
        .task {
            await loadInitial()
        }
    }

    private func loadInitial() async {
        guard let username = authService.currentUser?.username else { return }
        isLoading = true

        do {
            let response = try await followService.getFollowing(username: username, page: 1)
            users = response.following
            hasMore = response.pagination.hasMore
            currentPage = 1
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("MyFollowingTab", "Following list load failed")
            }
            #endif
        }

        isLoading = false
    }

    private func loadMore() async {
        guard let username = authService.currentUser?.username, hasMore else { return }
        let nextPage = currentPage + 1

        do {
            let response = try await followService.getFollowing(username: username, page: nextPage)
            users.append(contentsOf: response.following)
            hasMore = response.pagination.hasMore
            currentPage = nextPage
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("MyFollowingTab", "Following list pagination failed")
            }
            #endif
        }
    }
}

// MARK: - My Followers Tab

private struct MyFollowersTab: View {
    let canRemove: Bool
    @Environment(AuthService.self) private var authService
    private let followService = FollowService.shared
    @State private var users: [FollowListUser] = []
    @State private var isLoading = true
    @State private var currentPage = 1
    @State private var hasMore = true
    @State private var removing: FollowListUser?
    @State private var actionError: String?

    var body: some View {
        Group {
            if isLoading && users.isEmpty {
                ProgressView("Loading...")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if users.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: AppIcons.peopleSlash)
                        .font(.system(size: 40))
                        .foregroundStyle(Color.secondary)
                    Text("No followers yet")
                        .font(.headline)
                        .foregroundStyle(Color.secondary)
                    Text("Share your profile to get followers")
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List {
                    ForEach(users) { user in
                        NavigationLink(value: user.username) {
                            UserRowView(user: user)
                        }
                        .swipeActions {
                            if canRemove {
                                Button("Remove", role: .destructive) {
                                    removing = user
                                }
                            }
                        }
                    }

                    if hasMore {
                        HStack {
                            Spacer()
                            ProgressView()
                            Spacer()
                        }
                        .onAppear {
                            Task { await loadMore() }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
        .navigationDestination(for: String.self) { username in
            PublicProfileView(username: username)
        }
        .task {
            await loadInitial()
        }
        .confirmationDialog("Remove this follower?", isPresented: Binding(
            get: { removing != nil },
            set: { if !$0 { removing = nil } }
        ), titleVisibility: .visible) {
            if let user = removing {
                Button("Remove @\(user.username)", role: .destructive) {
                    Task {
                        do {
                            try await followService.removeFollower(username: user.username)
                            users.removeAll { $0.id == user.id }
                        } catch {
                            actionError = error.localizedDescription
                        }
                        removing = nil
                    }
                }
            }
        } message: {
            Text("They will no longer have follower access to your locations.")
        }
        .alert("Unable to remove follower", isPresented: Binding(
            get: { actionError != nil },
            set: { if !$0 { actionError = nil } }
        )) {
            Button("OK", role: .cancel) { actionError = nil }
        } message: {
            Text(actionError ?? "")
        }
    }
}

private struct FollowRequestsView: View {
    @Environment(AuthService.self) private var authService
    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let followService = FollowService.shared
    private let followRequestBadge = FollowRequestBadgeState.shared
    @State private var requests: [IncomingFollowRequest] = []
    @State private var nextCursor: Int?
    @State private var isLoading = false
    @State private var resolution: Resolution?
    @State private var errorMessage: String?

    private struct Resolution: Equatable {
        let id: Int
        let approve: Bool
    }

    var body: some View {
        List {
            if isLoading && requests.isEmpty {
                ProgressView("Loading requests...")
            } else if requests.isEmpty && nextCursor == nil && errorMessage == nil {
                Text("No pending follow requests")
                    .foregroundStyle(.secondary)
            }
            ForEach(requests) { request in
                VStack(alignment: .leading, spacing: 8) {
                    Text("@\(request.requester.username)")
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                    let layout = dynamicTypeSize >= .accessibility1
                        ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                        : AnyLayout(HStackLayout(spacing: 8))
                    layout {
                        Button("Approve") {
                            startResolution(Resolution(id: request.id, approve: true))
                        }
                        .buttonStyle(.borderedProminent)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityLabel("Approve follow request from @\(request.requester.username)")
                        .accessibilityHint("Approves this follow request.")
                        Button("Reject", role: .destructive) {
                            startResolution(Resolution(id: request.id, approve: false))
                        }
                        .buttonStyle(.bordered)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .accessibilityLabel("Reject follow request from @\(request.requester.username)")
                        .accessibilityHint("Rejects this follow request.")
                    }
                    .disabled(resolution != nil)
                }
                .accessibilityElement(children: .contain)
            }
            if nextCursor != nil {
                Button("Load More") {
                    Task { await loadPage(reset: false) }
                }
                .disabled(isLoading)
            }
            if let errorMessage {
                Text(errorMessage).foregroundStyle(.secondary)
                Button("Retry") { Task { await loadPage(reset: true) } }
            }
        }
        .navigationTitle("Follow Requests")
        .task { await loadPage(reset: true) }
        .refreshable { await loadPage(reset: true) }
    }

    private func startResolution(_ action: Resolution) {
        guard resolution == nil else { return }
        resolution = action
        // Dismissing and reopening the sheet must neither cancel nor restart
        // a mutation whose server outcome is still pending.
        Task {
            await resolve(action)
            if resolution == action { resolution = nil }
        }
    }

    private func loadPage(reset: Bool) async {
        guard !isLoading else { return }
        let context = authService.requestContext()
        let owner = authService.ownerGeneration
        let identity = authService.authenticationIdentity
        let connectivity = networkMonitor.connectivityGeneration
        let requestsRevision = followRequestBadge.requestsRevision
        guard scenePhase == .active, networkMonitor.isConnected,
              APIClient.isRegisteredTokenRefresher(authService),
              authService.isProtectedWorkAllowed(context), !Task.isCancelled else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await APIClient.$originatingSession.withValue(context.session) {
                try await APIClient.$originatingRequestContext.withValue(context) {
                    try await followService.getFollowRequests(cursor: reset ? nil : nextCursor)
                }
            }
            guard scenePhase == .active, networkMonitor.isConnected,
                  networkMonitor.connectivityGeneration == connectivity,
                  followRequestBadge.requestsRevision == requestsRevision,
                  authService.ownerGeneration == owner, authService.authenticationIdentity == identity,
                  APIClient.isRegisteredTokenRefresher(authService),
                  authService.isProtectedWorkAllowed(context) else { return }
            guard !Task.isCancelled else {
                followRequestBadge.recordFailure(.requests, authService: authService)
                return
            }
            requests = reset ? page.requests : requests + page.requests
            nextCursor = page.nextCursor
            errorMessage = nil
            if followRequestBadge.clearFailure(.requests, authService: authService) {
                Task { await followRequestBadge.refresh(authService: authService) }
            }
        } catch {
            guard scenePhase == .active, networkMonitor.isConnected,
                  networkMonitor.connectivityGeneration == connectivity,
                  followRequestBadge.requestsRevision == requestsRevision,
                  authService.ownerGeneration == owner, authService.authenticationIdentity == identity,
                  APIClient.isRegisteredTokenRefresher(authService),
                  authService.isProtectedWorkAllowed(context) else { return }
            followRequestBadge.recordFailure(.requests, authService: authService)
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }

    private func resolve(_ action: Resolution) async {
        let context = authService.requestContext()
        let owner = authService.ownerGeneration
        let identity = authService.authenticationIdentity
        let connectivity = networkMonitor.connectivityGeneration
        guard scenePhase == .active, networkMonitor.isConnected,
              authService.isProtectedWorkAllowed(context), !Task.isCancelled,
              let token = followRequestBadge.beginMutation(authService: authService) else { return }

        let result: Result<Void, Error>
        do {
            try await APIClient.$originatingSession.withValue(context.session) {
                try await APIClient.$originatingRequestContext.withValue(context) {
                    try await followService.resolveFollowRequest(id: action.id, approve: action.approve)
                }
            }
            result = .success(())
        } catch {
            result = .failure(error)
        }
        let current = !Task.isCancelled && scenePhase == .active && networkMonitor.isConnected &&
              networkMonitor.connectivityGeneration == connectivity &&
              authService.ownerGeneration == owner && authService.authenticationIdentity == identity &&
              APIClient.isRegisteredTokenRefresher(authService) &&
              authService.isProtectedWorkAllowed(context)
        let succeeded: Bool
        if case .success = result {
            succeeded = current
        } else {
            succeeded = false
        }
        let canRefresh = followRequestBadge.endMutation(token, succeeded: succeeded, authService: authService)
        guard current else { return }
        switch result {
        case .success:
            requests.removeAll { $0.id == action.id }
            errorMessage = nil
            followRequestBadge.clearFailure(.requests, authService: authService)
            if canRefresh {
                Task { await followRequestBadge.refresh(authService: authService) }
            }
        case .failure(let error):
            errorMessage = error.localizedDescription
        }
    }
}

private extension MyFollowersTab {
    func loadInitial() async {
        guard let username = authService.currentUser?.username else { return }
        isLoading = true

        do {
            let response = try await followService.getFollowers(username: username, page: 1)
            users = response.followers
            hasMore = response.pagination.hasMore
            currentPage = 1
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("MyFollowersTab", "Followers list load failed")
            }
            #endif
        }

        isLoading = false
    }

    func loadMore() async {
        guard let username = authService.currentUser?.username, hasMore else { return }
        let nextPage = currentPage + 1

        do {
            let response = try await followService.getFollowers(username: username, page: nextPage)
            users.append(contentsOf: response.followers)
            hasMore = response.pagination.hasMore
            currentPage = nextPage
        } catch {
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("MyFollowersTab", "Followers list pagination failed")
            }
            #endif
        }
    }
}
