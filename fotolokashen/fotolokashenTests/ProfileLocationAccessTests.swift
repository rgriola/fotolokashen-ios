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

    @Test("An already cancelled request cannot invalidate a current result")
    func cancelledCheckDoesNotInvalidateCurrentResult() async {
        let source = MutableLoader()
        let access = ProfileLocationAccess { _ in try source.load() }
        await access.check(username: "owner")
        let revision = access.revision
        let cancelled = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            await access.check(username: "owner")
        }
        await cancelled.value
        #expect(access.locations.count == 1)
        #expect(access.revision == revision)
    }

    @Test("Map handoff verifies the owner and shared location across pages")
    func handoffChecksCorrectLocationAcrossPages() async throws {
        let context = ReadOnlyLocationContext(
            socialLocation: location(saveID: 999, locationID: 10),
            ownerUsername: "owner",
            ownerDisplayName: "Owner"
        )
        var requests: [(String, Int)] = []
        let result = try await MapHandoffAccess.loadHandoff(context) { username, page in
            requests.append((username, page))
            return UserLocationsResponse(
                locations: page == 1
                    ? [location(saveID: 10, locationID: 99)]
                    : [location(saveID: 42, locationID: 10)],
                pagination: PaginationInfo(total: 2, page: page, limit: 1, totalPages: 2, hasMore: page == 1)
            )
        }

        #expect(requests.map(\.0) == ["owner", "owner"])
        #expect(requests.map(\.1) == [1, 2])
        #expect(result.map(\.id) == [42])
        #expect(result.first?.location.id == 10)
    }

    @Test("A missing map handoff location is denied after the last page")
    func missingHandoffIsDenied() async throws {
        let context = ReadOnlyLocationContext(
            socialLocation: location(), ownerUsername: "owner", ownerDisplayName: "Owner"
        )
        let result = try await MapHandoffAccess.loadHandoff(context) { _, page in
            UserLocationsResponse(
                locations: [location(saveID: 10, locationID: 99)],
                pagination: PaginationInfo(total: 1, page: page, limit: 100, totalPages: 1, hasMore: false)
            )
        }
        #expect(result.isEmpty)
    }

    @Test("A map handoff loses access after its owner removes the save")
    func revokedHandoffIsRemoved() async {
        let context = ReadOnlyLocationContext(
            socialLocation: location(), ownerUsername: "owner", ownerDisplayName: "Owner"
        )
        var visible = true
        let access = MapHandoffAccess { input in
            try await MapHandoffAccess.loadHandoff(input) { _, page in
                UserLocationsResponse(
                    locations: visible ? [location()] : [],
                    pagination: PaginationInfo(total: visible ? 1 : 0, page: page, limit: 100, totalPages: visible ? 1 : 0, hasMore: false)
                )
            }
        }
        await access.check(context)
        #expect(access.locations.count == 1)
        visible = false
        await access.check(context)
        #expect(access.locations.isEmpty)
        #expect(!access.isChecking)
    }

    @Test("A later-page verification failure hides a previously allowed handoff")
    func handoffPageFailureHidesLocation() async {
        let context = ReadOnlyLocationContext(
            socialLocation: location(), ownerUsername: "owner", ownerDisplayName: "Owner"
        )
        var failSecondPage = false
        let access = MapHandoffAccess { input in
            try await MapHandoffAccess.loadHandoff(input) { _, page in
                if page == 2 && failSecondPage { throw APIError.invalidResponse }
                return UserLocationsResponse(
                    locations: page == 2 ? [location()] : [],
                    pagination: PaginationInfo(total: 2, page: page, limit: 1, totalPages: 2, hasMore: page == 1)
                )
            }
        }
        await access.check(context)
        #expect(access.locations.count == 1)
        failSecondPage = true
        await access.check(context)
        #expect(access.locations.isEmpty)
        #expect(access.errorMessage != nil)
    }

    @Test("Map handoff rejects missing pagination and owner identity")
    func handoffRejectsIncompleteEvidence() async {
        let context = ReadOnlyLocationContext(
            socialLocation: location(), ownerUsername: "owner", ownerDisplayName: "Owner"
        )
        do {
            _ = try await MapHandoffAccess.loadHandoff(context) { _, _ in
                UserLocationsResponse(locations: [], pagination: nil)
            }
            Issue.record("Missing pagination must fail verification")
        } catch {
            #expect(error is APIError)
        }

        let noOwner = ReadOnlyLocationContext(
            socialLocation: location(), ownerUsername: "", ownerDisplayName: ""
        )
        do {
            _ = try await MapHandoffAccess.loadHandoff(noOwner) { _, _ in
                Issue.record("A missing owner must not trigger a request")
                return UserLocationsResponse(locations: [], pagination: nil)
            }
            Issue.record("A missing owner must fail verification")
        } catch {
            #expect(error is APIError)
        }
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

private func location(saveID: Int = 1, locationID: Int = 10) -> SocialLocation {
    SocialLocation(
        id: saveID,
        caption: nil,
        savedAt: nil,
        location: SocialLocationDetail(
            id: locationID, placeId: nil, name: "Restricted", address: nil,
            city: nil, state: nil, lat: 1, lng: 2, type: nil,
            rating: nil, photos: nil
        )
    )
}
