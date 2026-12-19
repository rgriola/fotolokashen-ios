import Foundation
import Observation

@Observable
@MainActor
final class VerifiedLocationAccess<Location, Input> {
    private(set) var locations: [Location] = []
    private(set) var isChecking = true
    private(set) var errorMessage: String?
    private(set) var revision: UInt64 = 0

    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private let timeout: Duration
    @ObservationIgnored private let load: @MainActor (Input) async throws -> [Location]

    init(
        timeout: Duration = .seconds(10),
        load: @escaping @MainActor (Input) async throws -> [Location]
    ) {
        self.timeout = timeout
        self.load = load
    }

    func hide() {
        generation &+= 1
        locations = []
        isChecking = true
        errorMessage = nil
        revision &+= 1
    }

    func check(_ input: Input) async {
        guard !Task.isCancelled else { return }
        generation &+= 1
        let current = generation
        isChecking = locations.isEmpty
        errorMessage = nil

        let watchdog = Task { @MainActor in
            do {
                try await Task.sleep(for: timeout)
            } catch {
                return
            }
            guard generation == current else { return }
            fail("Location access verification timed out.")
        }
        defer { watchdog.cancel() }

        do {
            let result = try await load(input)
            guard generation == current, !Task.isCancelled else { return }
            locations = result
            isChecking = false
            revision &+= 1
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            fail("Couldn't verify location access. Try again.")
        }
    }

    private func fail(_ message: String) {
        generation &+= 1
        locations = []
        isChecking = false
        errorMessage = message
        revision &+= 1
    }

}

extension VerifiedLocationAccess where Location == MapSocialLocation {
    func contains(_ location: MapSocialLocation) -> Bool {
        guard let userID = location.user?.id else { return false }
        return locations.contains { $0.id == location.id && $0.user?.id == userID }
    }
}

typealias ProfileLocationAccess = VerifiedLocationAccess<SocialLocation, String>

extension VerifiedLocationAccess where Location == SocialLocation, Input == String {
    convenience init(timeout: Duration = .seconds(10)) {
        self.init(timeout: timeout) { username in
            try await FollowService.shared.getUserLocations(username: username, page: 1, limit: 50).locations
        }
    }

    func check(username: String) async {
        await check(username)
    }
}

typealias MapHandoffAccess = VerifiedLocationAccess<SocialLocation, ReadOnlyLocationContext>

extension VerifiedLocationAccess where Location == SocialLocation, Input == ReadOnlyLocationContext {
    convenience init(timeout: Duration = .seconds(10)) {
        self.init(timeout: timeout) { context in
            try await Self.loadHandoff(context) { username, page in
                try await FollowService.shared.getUserLocations(username: username, page: page, limit: 100)
            }
        }
    }

    static func loadHandoff(
        _ context: ReadOnlyLocationContext,
        fetchPage: @MainActor (String, Int) async throws -> UserLocationsResponse
    ) async throws -> [SocialLocation] {
        guard !context.ownerUsername.isEmpty else { throw APIError.invalidResponse }
        var page = 1
        while true {
            try Task.checkCancellation()
            let response = try await fetchPage(context.ownerUsername, page)
            if let match = response.locations.first(where: { $0.location.id == context.location.id }) {
                return [match]
            }
            guard let pagination = response.pagination, pagination.page == page else {
                throw APIError.invalidResponse
            }
            guard page < pagination.totalPages else { return [] }
            page += 1
        }
    }
}
