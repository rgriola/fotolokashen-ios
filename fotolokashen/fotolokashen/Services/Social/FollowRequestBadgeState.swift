import Foundation
import Observation

/// Shared, in-memory count for incoming follow requests. A missing count means
/// unknown or unavailable, not zero; consumers decide how to render zero.
@Observable
@MainActor
final class FollowRequestBadgeState {
    static let shared = FollowRequestBadgeState()

    enum FailureSource: Hashable {
        case availability
        case requests
    }

    private struct AccessScope {
        let ownerID: Int
        let username: String
        let ownerGeneration: UUID
        let authenticationIdentity: UUID
        let context: AuthRequestContext
        let connectivityGeneration: UUID
    }

    private struct Snapshot {
        let count: Int
        let scope: AccessScope
    }

    private struct MutationScope: Equatable {
        let ownerID: Int
        let ownerGeneration: UUID
        let authenticationIdentity: UUID
        let session: UUID
    }

    private let followService: FollowService
    private let networkMonitor: NetworkMonitor
    private var authService: AuthService?
    private var snapshot: Snapshot?
    private var refreshID = UUID()
    private var active = false
    private var mutations: [UUID: MutationScope] = [:]
    private var failures: [FailureSource: MutationScope] = [:]
    private(set) var requestsRevision = UUID()

    init(
        followService: FollowService = .shared,
        networkMonitor: NetworkMonitor = .shared
    ) {
        self.followService = followService
        self.networkMonitor = networkMonitor
    }

    /// Nil whenever the value is not verified for the current access context.
    var count: Int? {
        guard let snapshot, let authService, isCurrent(snapshot.scope, authService: authService),
              !hasMutation(authService: authService),
              !hasFailure(authService: authService) else {
            return nil
        }
        return snapshot.count
    }

    /// Discard the count and invalidate any in-flight refresh.
    func invalidate() {
        refreshID = UUID()
        snapshot = nil
        authService = nil
    }

    /// The root owns this gate; background or unverified sessions cannot refresh.
    func setActive(_ active: Bool) {
        self.active = active
        if !active { invalidate() }
    }

    /// A token keeps polling out until this particular mutation has completed.
    /// Invalidating a session must not strand the gate for a different session.
    func beginMutation(authService: AuthService) -> UUID? {
        let context = authService.requestContext()
        guard active, networkMonitor.isConnected,
              APIClient.isRegisteredTokenRefresher(authService),
              authService.isProtectedWorkAllowed(context),
              let scope = mutationScope(authService: authService) else { return nil }
        let token = UUID()
        mutations[token] = scope
        requestsRevision = UUID()
        invalidate()
        return token
    }

    /// Returns whether a fresh count may be requested for the originating scope.
    func endMutation(_ token: UUID, succeeded: Bool, authService: AuthService) -> Bool {
        guard let scope = mutations.removeValue(forKey: token),
              mutationScope(authService: authService) == scope,
              APIClient.isRegisteredTokenRefresher(authService) else { return false }
        if !succeeded {
            failures[.requests] = scope
            requestsRevision = UUID()
        }
        invalidate()
        return succeeded
    }

    func recordFailure(_ source: FailureSource, authService: AuthService) {
        guard APIClient.isRegisteredTokenRefresher(authService),
              let scope = mutationScope(authService: authService) else { return }
        failures[source] = scope
        if source == .requests { requestsRevision = UUID() }
        invalidate()
    }

    @discardableResult
    func clearFailure(_ source: FailureSource, authService: AuthService) -> Bool {
        guard APIClient.isRegisteredTokenRefresher(authService),
              let scope = mutationScope(authService: authService),
              failures[source] == scope else { return false }
        failures.removeValue(forKey: source)
        return true
    }

    /// Call after consent is allowed, on foreground, and after a successful
    /// resolve. Overlapping refreshes are latest-started-wins.
    func refresh(authService: AuthService) async {
        guard active, !Task.isCancelled, APIClient.isRegisteredTokenRefresher(authService),
              !hasMutation(authService: authService),
              !hasFailure(authService: authService) else { return }
        invalidate()
        self.authService = authService
        let id = refreshID
        let context = authService.requestContext()
        guard let ownerID = authService.currentUser?.id,
              let username = authService.currentUser?.username,
              networkMonitor.isConnected,
              authService.isProtectedWorkAllowed(context) else { return }

        let scope = AccessScope(
            ownerID: ownerID,
            username: username,
            ownerGeneration: authService.ownerGeneration,
            authenticationIdentity: authService.authenticationIdentity,
            context: context,
            connectivityGeneration: networkMonitor.connectivityGeneration
        )

        do {
            let page = try await APIClient.$originatingSession.withValue(context.session) {
                try await APIClient.$originatingRequestContext.withValue(context) {
                    let status = try await followService.getFollowStatus(username: username)
                    guard !Task.isCancelled, id == refreshID,
                          isCurrent(scope, authService: authService),
                          status.approvalRequired == true else { return nil as FollowRequestPage? }
                    return try await followService.getFollowRequests()
                }
            }
            guard !Task.isCancelled, id == refreshID,
                  isCurrent(scope, authService: authService),
                  let page else { return }
            // Legacy responses are countable only when the first page is complete.
            guard let total = page.totalCount ?? (page.nextCursor == nil ? page.requests.count : nil),
                  total >= 0 else { return }
            snapshot = Snapshot(count: total, scope: scope)
        } catch {
            // The refresh started with an empty state; errors never expose a
            // stale count or disturb a newer refresh.
        }
    }

    private func isCurrent(_ value: AccessScope, authService: AuthService) -> Bool {
        active
            && networkMonitor.isConnected
            && networkMonitor.connectivityGeneration == value.connectivityGeneration
            && APIClient.isRegisteredTokenRefresher(authService)
            && authService.currentUser?.id == value.ownerID
            && authService.currentUser?.username == value.username
            && authService.ownerGeneration == value.ownerGeneration
            && authService.authenticationIdentity == value.authenticationIdentity
            && authService.isProtectedWorkAllowed(value.context)
    }

    private func mutationScope(authService: AuthService) -> MutationScope? {
        guard let ownerID = authService.currentUser?.id else { return nil }
        return MutationScope(
            ownerID: ownerID,
            ownerGeneration: authService.ownerGeneration,
            authenticationIdentity: authService.authenticationIdentity,
            session: authService.sessionGeneration
        )
    }

    private func hasMutation(authService: AuthService) -> Bool {
        guard let scope = mutationScope(authService: authService) else { return false }
        return mutations.values.contains(scope)
    }

    private func hasFailure(authService: AuthService) -> Bool {
        guard let scope = mutationScope(authService: authService) else { return false }
        return failures.values.contains(scope)
    }
}
