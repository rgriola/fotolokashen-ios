@testable import fotolokashen
import Foundation
import Testing

@Suite("Profile location access")
@MainActor
struct ProfileLocationAccessTests {
    @Test("A revoked location is removed on the next successful check")
    func revokedLocationIsRemoved() async {
        let source = MutableLoader()
        let access = ProfileLocationAccess { _ in try source.load() }

        await access.check(username: "owner")
        #expect(access.locations.count == 1)

        source.locations = []
        await access.check(username: "owner")
        #expect(access.locations.isEmpty)
        #expect(access.errorMessage == nil)
        #expect(!access.isChecking)
    }

    @Test("A failed check hides previously visible locations")
    func failureHidesLocations() async {
        let source = MutableLoader()
        let access = ProfileLocationAccess { _ in try source.load() }

        await access.check(username: "owner")
        source.fails = true
        await access.check(username: "owner")

        #expect(access.locations.isEmpty)
        #expect(access.errorMessage != nil)
        #expect(!access.isChecking)
    }

    @Test("Timeout hides locations and rejects a late response")
    func timeoutRejectsLateResponse() async throws {
        let source = SuspendedLoader()
        source.respondImmediately = true
        let access = ProfileLocationAccess(timeout: .milliseconds(50)) { _ in
            await source.load()
        }
        await access.check(username: "owner")
        #expect(access.locations.count == 1)
        source.respondImmediately = false
        let request = Task { await access.check(username: "owner") }
        while !source.isWaiting { await Task.yield() }

        try await Task.sleep(for: .milliseconds(150))
        #expect(access.locations.isEmpty)
        #expect(access.errorMessage != nil)
        #expect(!access.isChecking)

        source.resume(with: [location()])
        await request.value
        #expect(access.locations.isEmpty)
        #expect(access.errorMessage != nil)
    }

    @Test("Hiding while a request is in flight rejects its response")
    func hideRejectsLateResponse() async {
        let source = SuspendedLoader()
        let access = ProfileLocationAccess { _ in await source.load() }
        let request = Task { await access.check(username: "owner") }
        while !source.isWaiting { await Task.yield() }

        access.hide()
        source.resume(with: [location()])
        await request.value
        #expect(access.locations.isEmpty)
        #expect(access.isChecking)
    }
}

@MainActor
private final class MutableLoader {
    enum TestError: Error { case failed }
    var locations = [location()]
    var fails = false

    func load() throws -> [SocialLocation] {
        if fails { throw TestError.failed }
        return locations
    }
}

@MainActor
private final class SuspendedLoader {
    private var continuation: CheckedContinuation<[SocialLocation], Never>?
    var respondImmediately = false
    var isWaiting: Bool { continuation != nil }

    func load() async -> [SocialLocation] {
        if respondImmediately { return [location()] }
        return await withCheckedContinuation { continuation = $0 }
    }

    func resume(with locations: [SocialLocation]) {
        continuation?.resume(returning: locations)
        continuation = nil
    }
}

private func location() -> SocialLocation {
    SocialLocation(
        id: 1,
        caption: nil,
        savedAt: nil,
        location: SocialLocationDetail(
            id: 10, placeId: nil, name: "Restricted", address: nil,
            city: nil, state: nil, lat: 1, lng: 2, type: nil,
            rating: nil, photos: nil
        )
    )
}
