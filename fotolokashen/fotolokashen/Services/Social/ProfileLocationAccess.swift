import Foundation
import Observation

@Observable
@MainActor
final class ProfileLocationAccess {
    private(set) var locations: [SocialLocation] = []
    private(set) var isChecking = true
    private(set) var errorMessage: String?
    private(set) var revision: UInt64 = 0

    @ObservationIgnored private var generation: UInt64 = 0
    @ObservationIgnored private let timeout: Duration
    @ObservationIgnored private let load: @MainActor (String) async throws -> [SocialLocation]

    init(
        timeout: Duration = .seconds(10),
        load: @escaping @MainActor (String) async throws -> [SocialLocation] = { username in
            try await FollowService.shared.getUserLocations(username: username, page: 1, limit: 50).locations
        }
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

    func check(username: String) async {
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
            let result = try await load(username)
            guard generation == current, !Task.isCancelled else { return }
            locations = result
            isChecking = false
            revision &+= 1
        } catch {
            guard generation == current, !Task.isCancelled else { return }
            fail("Couldn't verify location access. Pull to refresh.")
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
