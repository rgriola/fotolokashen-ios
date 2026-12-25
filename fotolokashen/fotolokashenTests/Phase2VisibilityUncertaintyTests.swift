import Foundation
import Observation
import SwiftUI
import Testing
@testable import fotolokashen

@Suite("Phase 2 visibility uncertainty")
struct Phase2VisibilityUncertaintyTests {
    @Test("An edit without a visibility request needs no returned confirmation", arguments: [
        ("missing", ""),
        ("null", "null"),
        ("public", #""public""#),
        ("private", #""private""#),
        ("following", #""following""#),
        ("legacy", #""unlisted""#),
        ("malformed", "true")
    ])
    @MainActor
    func noVisibilityRequest(_ label: String, _ returnedJSON: String) throws {
        let updated = try updatedLocation(returnedVisibilityJSON: returnedJSON)

        #expect(EditLocationViewModel.confirmsVisibility(nil, in: updated), "\(label)")
    }

    @Test("A matching confirmed visibility confirms the request", arguments: [
        (LocationVisibility.public, #""public""#),
        (LocationVisibility.private, #""private""#),
        (LocationVisibility.following, #""following""#)
    ])
    @MainActor
    func matchingVisibility(_ requested: LocationVisibility, _ returnedJSON: String) throws {
        let updated = try updatedLocation(returnedVisibilityJSON: returnedJSON)
        let confirmed = try #require(updated.confirmedVisibility)
        try #require(confirmed == requested)

        #expect(EditLocationViewModel.confirmsVisibility(requested, in: updated))
    }

    @Test("A different confirmed visibility does not confirm the request", arguments: [
        (LocationVisibility.public, LocationVisibility.private),
        (LocationVisibility.public, LocationVisibility.following),
        (LocationVisibility.private, LocationVisibility.public),
        (LocationVisibility.private, LocationVisibility.following),
        (LocationVisibility.following, LocationVisibility.public),
        (LocationVisibility.following, LocationVisibility.private)
    ])
    @MainActor
    func mismatchedVisibility(_ requested: LocationVisibility, _ returned: LocationVisibility) throws {
        let updated = try updatedLocation(returnedVisibilityJSON: "\"\(returned.rawValue)\"")
        let confirmed = try #require(updated.confirmedVisibility)
        try #require(confirmed == returned)

        #expect(!EditLocationViewModel.confirmsVisibility(requested, in: updated))
    }

    @Test("Missing or null visibility cannot confirm a request", arguments: [
        ("missing", ""),
        ("null", "null")
    ])
    @MainActor
    func absentVisibility(_ label: String, _ returnedJSON: String) throws {
        let updated = try updatedLocation(returnedVisibilityJSON: returnedJSON)
        try #require(updated.visibility == nil, "\(label)")
        try #require(updated.confirmedVisibility == nil, "\(label)")

        for requested in [LocationVisibility.public, .private, .following] {
            #expect(
                !EditLocationViewModel.confirmsVisibility(requested, in: updated),
                "\(label) must not confirm \(requested.rawValue)"
            )
        }
    }

    @Test("Legacy and malformed values cannot confirm a request, including Private", arguments: [
        ("legacy unlisted", #""unlisted""#),
        ("legacy followers", #""followers""#),
        ("unknown", #""future-value""#),
        ("uppercase", #""PRIVATE""#),
        ("whitespace", #"" private""#),
        ("empty string", #""""#),
        ("boolean", "true"),
        ("number", "42"),
        ("array", #"["private"]"#),
        ("object", #"{"visibility":"private"}"#)
    ])
    @MainActor
    func unconfirmedVisibility(_ label: String, _ returnedJSON: String) throws {
        let updated = try updatedLocation(returnedVisibilityJSON: returnedJSON)
        let fallback = try #require(updated.visibility, "\(label)")
        #expect(fallback.value == .private, "\(label)")
        #expect(fallback.rawValue == "private", "\(label)")
        try #require(!fallback.isConfirmed, "\(label)")
        #expect(fallback != .private, "\(label)")
        try #require(updated.confirmedVisibility == nil, "\(label)")

        for requested in [LocationVisibility.public, .private, .following] {
            #expect(
                !EditLocationViewModel.confirmsVisibility(requested, in: updated),
                "\(label) must not confirm \(requested.rawValue)"
            )
        }
    }

    @Test("Invalidation makes only the matching cached save unknown", arguments: [
        LocationVisibility.public, .private, .following
    ])
    @MainActor
    func invalidationPreservesOtherSave(_ visibility: LocationVisibility) throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: visibility)
        let other = cachedLocation(id: 102, saveID: 202, visibility: .following)
        let repository = LocationRepository()
        repository.replaceLocations([target, other])

        repository.invalidateVisibility(for: target)

        try #require(repository.locations.count == 2)
        let invalidated = repository.locations[0]
        let unchanged = repository.locations[1]
        try expectSameFieldsExceptVisibility(invalidated, target)
        #expect(invalidated.visibility?.isConfirmed != true)
        #expect(invalidated.confirmedVisibility == nil)
        try expectSameFieldsExceptVisibility(unchanged, other)
        #expect(unchanged.visibility == other.visibility)
        #expect(unchanged.confirmedVisibility == .following)
    }

    @Test("Invalidation does not affect a replacement save for the same location")
    @MainActor
    func staleSaveDoesNotInvalidateReplacement() throws {
        let stale = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let replacement = cachedLocation(id: 101, saveID: 202, visibility: .public)
        let repository = LocationRepository()
        repository.replaceLocations([replacement])

        repository.invalidateVisibility(for: stale)

        try #require(repository.locations.count == 1)
        let unchanged = try #require(repository.locations.first)
        try expectSameFieldsExceptVisibility(unchanged, replacement)
        #expect(unchanged.visibility == .public)
        #expect(unchanged.confirmedVisibility == .public)
    }

    @Test("Invalidation notifies list observers despite ID-only location equality")
    @MainActor
    func invalidationNotifiesListObserver() async throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let before = repository.locations

        await confirmation("Saved-location list changed", expectedCount: 1) { confirmed in
            withObservationTracking {
                _ = repository.locations
            } onChange: {
                confirmed()
            }
            repository.invalidateVisibility(for: target)
        }

        let invalidated = try #require(repository.locations.first)
        #expect(before == repository.locations) // Location equality compares IDs only.
        #expect(before.first?.confirmedVisibility == .public)
        #expect(invalidated.visibility?.isConfirmed != true)
        #expect(invalidated.confirmedVisibility == nil)
    }

    @Test("An explicit visibility PATCH immediately hides only the affected save")
    @MainActor
    func patchStartMakesVisibilityUnconfirmed() async throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let other = cachedLocation(id: 102, saveID: 202, visibility: .following)
        let repository = LocationRepository()
        repository.replaceLocations([target, other])
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        let otherDetail = LocationDetailViewModel(location: other, mode: .owner, repository: repository)
        #expect(detail.locationVisibility == .private)

        await confirmation("Detail audience changed", expectedCount: 1) { confirmed in
            withObservationTracking {
                _ = detail.locationVisibility
            } onChange: {
                confirmed()
            }
            _ = repository.beginVisibilityUpdate(for: target, requested: .private)
        }

        let cachedTarget = try #require(repository.locations.first(where: { $0.id == target.id }))
        let cachedOther = try #require(repository.locations.first(where: { $0.id == other.id }))
        #expect(cachedTarget.visibility == nil)
        #expect(detail.currentLocation.visibility == nil)
        #expect(detail.locationVisibility == nil)
        #expect(repository.requiresVisibilityConfirmation(for: target))
        #expect(cachedOther.confirmedVisibility == .following)
        #expect(otherDetail.locationVisibility == .following)
        #expect(!repository.requiresVisibilityConfirmation(for: other))
    }

    @Test("A nonmatching PATCH response leaves Private unconfirmed", arguments: [
        ("missing", ""),
        ("null", "null"),
        ("different audience", #""public""#),
        ("legacy Private fallback", #""unlisted""#),
        ("malformed Private fallback", "true")
    ])
    @MainActor
    func nonmatchingPatchRemainsUnconfirmed(_ label: String, _ returnedJSON: String) throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let update = repository.beginVisibilityUpdate(for: target, requested: .private)
        let response = try updatedLocation(returnedVisibilityJSON: returnedJSON)

        let result = try #require(repository.completeVisibilityUpdate(response, for: update))
        let cached = try #require(repository.locations.first)
        #expect(result.visibility == nil, "\(label)")
        #expect(cached.visibility == nil, "\(label)")
        #expect(repository.requiresVisibilityConfirmation(for: target), "\(label)")
    }

    @Test("The requested audience from a different save cannot confirm the PATCH", arguments: [
        (101, 203), // Same location, different save.
        (102, 201)  // Same save ID, different location.
    ])
    @MainActor
    func wrongIdentityCannotConfirm(_ id: Int, _ saveID: Int) throws {
        let label = "location \(id), save \(saveID)"
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let update = repository.beginVisibilityUpdate(for: target, requested: .private)
        let unrelated = cachedLocation(id: id, saveID: saveID, visibility: .private)

        let result = repository.completeVisibilityUpdate(unrelated, for: update)
        let cached = try #require(repository.locations.first)
        #expect(result?.visibility == nil, "\(label)")
        #expect(cached.id == target.id, "\(label)")
        #expect(cached.userSaveId == target.userSaveId, "\(label)")
        #expect(cached.visibility == nil, "\(label)")
        #expect(repository.requiresVisibilityConfirmation(for: target), "\(label)")
    }

    @Test("Earlier and later list, photo, and detail reads cannot confirm uncertain Private", arguments: [
        ("timeout", false),
        ("mismatch", true)
    ])
    @MainActor
    func readsCannotConfirmFailedOrPendingPatch(_ outcome: String, _ hasMismatch: Bool) throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let other = cachedLocation(id: 102, saveID: 202, visibility: .following)
        let repository = LocationRepository()
        repository.replaceLocations([target, other])
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        let beforePatch = repository.visibilitySnapshot()
        let update = repository.beginVisibilityUpdate(for: target, requested: .private)
        var listResponse = target
        listResponse.caption = "Refreshed list"
        let photoResponse = try privateLocationWithPhoto()
        try #require(listResponse.confirmedVisibility == .private)
        try #require(photoResponse.confirmedVisibility == .private)

        for (phase, completed) in [("in flight", false), ("after completion", true)] {
            if completed {
                if hasMismatch {
                    var mismatch = target
                    mismatch.visibility = .public
                    let result = repository.completeVisibilityUpdate(mismatch, for: update)
                    #expect(result?.visibility == nil)
                } else {
                    // A nil completion models a timeout without a timer.
                    #expect(repository.completeVisibilityUpdate(nil, for: update) == nil)
                }
            }
            let laterRead = repository.visibilitySnapshot()
            for (started, snapshot) in [("before PATCH", beforePatch), ("later", laterRead)] {
                let context = "\(outcome), \(phase), \(started)"
                repository.applyRefreshedLocations([listResponse, other], since: snapshot)
                let listLocation = try #require(repository.locations.first(where: { $0.id == target.id }))
                #expect(listLocation.caption == "Refreshed list", "\(context)")
                #expect(listLocation.visibility == nil, "\(context)")

                repository.applyPhotoRefresh(photoResponse, for: target, since: snapshot)
                let photoLocation = try #require(repository.locations.first(where: { $0.id == target.id }))
                #expect(photoLocation.photos?.map(\.id) == [401], "\(context)")
                #expect(photoLocation.visibility == nil, "\(context)")

                let detailVisibility = repository.applyDetailVisibility(.private, for: target, since: snapshot)
                #expect(detailVisibility == nil, "\(context)")
                let detailLocation = try #require(repository.locations.first(where: { $0.id == target.id }))
                #expect(detailLocation.visibility == nil, "\(context)")
                #expect(detail.locationVisibility == nil, "\(context)")
                #expect(repository.requiresVisibilityConfirmation(for: target), "\(context)")
                #expect(
                    repository.locations.first(where: { $0.id == other.id })?.confirmedVisibility == .following,
                    "\(context)"
                )
            }
        }
    }

    @Test("An exact retry confirms visibility and older reads cannot undo it")
    @MainActor
    func exactRetryRestoresConfirmation() throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        let beforePatch = repository.visibilitySnapshot()
        let failed = repository.beginVisibilityUpdate(for: target, requested: .private)
        #expect(repository.completeVisibilityUpdate(nil, for: failed) == nil)
        #expect(detail.locationVisibility == nil)

        let retry = repository.beginVisibilityUpdate(for: target, requested: .private)
        let duringRetry = repository.visibilitySnapshot()
        var matchingResponse = target
        matchingResponse.visibility = .private
        matchingResponse.visibilityVersion = 1
        let result = try #require(repository.completeVisibilityUpdate(matchingResponse, for: retry))

        #expect(result.confirmedVisibility == .private)
        #expect(repository.locations.first?.confirmedVisibility == .private)
        #expect(detail.locationVisibility == .private)
        #expect(detail.currentLocation.visibilityVersion == 1)
        #expect(!repository.requiresVisibilityConfirmation(for: target))

        repository.applyRefreshedLocations([target], since: beforePatch)
        #expect(repository.locations.first?.confirmedVisibility == .private)
        var oldPhotoResponse = try privateLocationWithPhoto()
        oldPhotoResponse.visibility = .public
        repository.applyPhotoRefresh(oldPhotoResponse, for: target, since: duringRetry)
        #expect(repository.locations.first?.photos?.map(\.id) == [401])
        #expect(repository.locations.first?.confirmedVisibility == .private)
        #expect(repository.applyDetailVisibility(.public, for: target, since: duringRetry) == .private)
        #expect(detail.locationVisibility == .private)
    }

    @Test("Unversioned overlapping PATCH responses cannot falsely confirm visibility", arguments: [
        ("older response first", false),
        ("newer response first", true)
    ])
    @MainActor
    func overlappingPatches(_ label: String, _ newerFirst: Bool) throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let older = repository.beginVisibilityUpdate(for: target, requested: .private)
        let newer = repository.beginVisibilityUpdate(for: target, requested: .following)
        var newerResponse = target
        newerResponse.visibility = .following

        if newerFirst {
            let result = repository.completeVisibilityUpdate(newerResponse, for: newer)
            #expect(result?.visibility == nil, "\(label)")
            #expect(repository.requiresVisibilityConfirmation(for: target), "\(label)")
            let stale = repository.completeVisibilityUpdate(target, for: older)
            #expect(stale?.visibility == nil, "\(label)")
            #expect(repository.locations.first?.visibility == nil, "\(label)")
            #expect(repository.requiresVisibilityConfirmation(for: target), "\(label)")
        } else {
            let stale = repository.completeVisibilityUpdate(target, for: older)
            #expect(stale?.visibility == nil, "\(label)")
            #expect(repository.locations.first?.visibility == nil, "\(label)")
            #expect(repository.requiresVisibilityConfirmation(for: target), "\(label)")
            let result = repository.completeVisibilityUpdate(newerResponse, for: newer)
            #expect(result?.visibility == nil, "\(label)")
        }

        #expect(repository.locations.first?.visibility == nil, "\(label)")
        #expect(repository.requiresVisibilityConfirmation(for: target), "\(label)")
        let retry = repository.beginVisibilityUpdate(for: target, requested: .following)
        newerResponse.visibilityVersion = 1
        let confirmed = try #require(repository.completeVisibilityUpdate(newerResponse, for: retry))
        #expect(confirmed.confirmedVisibility == .following, "\(label)")

        let replay = repository.completeVisibilityUpdate(target, for: older)
        #expect(replay?.visibility == nil, "\(label)")
        #expect(repository.locations.first?.confirmedVisibility == .following, "\(label)")
        #expect(!repository.requiresVisibilityConfirmation(for: target), "\(label)")
    }

    @Test("A version-fenced retry cannot be overwritten by a timed-out older write")
    @MainActor
    func timeoutThenDifferentAudienceRetry() throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let older = repository.beginVisibilityUpdate(for: target, requested: .public)
        #expect(repository.completeVisibilityUpdate(nil, for: older) == nil)

        let retry = repository.beginVisibilityUpdate(for: target, requested: .private)
        var response = target
        response.visibilityVersion = 1
        let confirmed = try #require(repository.completeVisibilityUpdate(response, for: retry))
        #expect(confirmed.confirmedVisibility == .private)
        #expect(confirmed.visibilityVersion == 1)

        var stale = target
        stale.visibility = .public
        #expect(repository.completeVisibilityUpdate(stale, for: older) == nil)
        let read = repository.visibilitySnapshot()
        repository.applyRefreshedLocations([stale], since: read)
        #expect(repository.locations.first?.confirmedVisibility == .private)
        #expect(repository.locations.first?.visibilityVersion == 1)
    }

    @Test("Only the expected successor version confirms a successful PATCH", arguments: [
        Optional<Int>.none, -1, 0, 2
    ])
    @MainActor
    func missingOrWrongWriteVersion(_ version: Int?) {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let update = repository.beginVisibilityUpdate(for: target, requested: .private)
        var response = target
        response.visibilityVersion = version

        let result = repository.completeVisibilityUpdate(response, for: update)

        #expect(result?.confirmedVisibility == nil)
        #expect(repository.locations.first?.confirmedVisibility == nil)
    }

    @Test("Missing or mismatched write preconditions are rejected before sending a PATCH", arguments: [
        (Optional<Int>.none, Optional(201)),
        (Optional(0), Optional<Int>.none),
        (Optional(0), Optional(202)),
        (Optional(-1), Optional(201))
    ])
    @MainActor
    func invalidWritePreconditions(_ version: Int?, _ saveID: Int?) async {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        var request = UpdateLocationRequest()
        request.visibility = .public
        request.expectedVisibilityVersion = version
        request.expectedUserSaveId = saveID

        let result = await repository.updateLocation(target, request: request)

        #expect(result == nil)
        #expect(!repository.errorMessage.isEmpty)
        #expect(repository.locations.first?.confirmedVisibility == .private)
        #expect(!repository.requiresVisibilityConfirmation(for: target))
    }
}

// Split to satisfy type_body_length; Swift Testing includes extension tests in the suite.
extension Phase2VisibilityUncertaintyTests {
    @Test("Sync publishes and caches reconciled visibility, not its stale response")
    @MainActor
    func staleSyncIsReconciledBeforeCaching() async throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        let (started, signal) = AsyncStream<Void>.makeStream()
        var pending: CheckedContinuation<[Location], Never>?
        var cached: [Location] = []
        let sync = Task {
            await repository.syncLocations {
                await withCheckedContinuation {
                    pending = $0
                    signal.yield(())
                }
            } cache: {
                cached = $0
            }
        }
        for await _ in started { break }
        repository.replaceLocations([target])
        let update = repository.beginVisibilityUpdate(for: target, requested: .private)
        var confirmed = target
        confirmed.visibility = .private
        confirmed.visibilityVersion = 1
        _ = repository.completeVisibilityUpdate(confirmed, for: update)
        pending?.resume(returning: [target])
        await sync.value

        #expect(repository.locations.first?.confirmedVisibility == .private)
        #expect(repository.locations.first?.visibilityVersion == 1)
        #expect(cached.first?.confirmedVisibility == .private)
        #expect(cached.first?.visibilityVersion == 1)
    }

    @Test("Sync from an earlier session neither publishes nor writes the cache")
    @MainActor
    func oldSessionSyncDoesNotCache() async {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        let (started, signal) = AsyncStream<Void>.makeStream()
        var pending: CheckedContinuation<[Location], Never>?
        var cacheWrites = 0
        let sync = Task {
            await repository.syncLocations {
                await withCheckedContinuation {
                    pending = $0
                    signal.yield(())
                }
            } cache: { _ in
                cacheWrites += 1
            }
        }
        for await _ in started { break }
        repository.clear()
        var current = target
        current.visibility = .following
        repository.replaceLocations([current])
        pending?.resume(returning: [target])
        await sync.value

        #expect(repository.locations.first?.confirmedVisibility == .following)
        #expect(cacheWrites == 0)
    }

    @Test("An old save's PATCH does not affect a replacement save for the same location")
    @MainActor
    func replacementSaveIsUnaffected() throws {
        let old = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let replacement = cachedLocation(id: 101, saveID: 203, visibility: .public)
        let other = cachedLocation(id: 102, saveID: 202, visibility: .following)
        let repository = LocationRepository()
        repository.replaceLocations([old, other])
        let update = repository.beginVisibilityUpdate(for: old, requested: .private)

        repository.replaceLocations([replacement, other])
        #expect(!repository.requiresVisibilityConfirmation(for: replacement))
        #expect(repository.locations.first?.confirmedVisibility == .public)

        _ = repository.completeVisibilityUpdate(old, for: update)

        let current = try #require(repository.locations.first(where: { $0.id == old.id }))
        let cachedOther = try #require(repository.locations.first(where: { $0.id == other.id }))
        #expect(current.userSaveId == replacement.userSaveId)
        #expect(current.confirmedVisibility == .public)
        #expect(!repository.requiresVisibilityConfirmation(for: replacement))
        #expect(cachedOther.confirmedVisibility == .following)
    }

    @Test("Clear rejects reads and PATCH responses from an earlier session")
    @MainActor
    func clearRejectsOldSessionResponses() throws {
        let old = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let other = cachedLocation(id: 102, saveID: 202, visibility: .public)
        let repository = LocationRepository()
        repository.replaceLocations([old])
        let oldDetail = LocationDetailViewModel(location: old, mode: .owner, repository: repository)
        let oldListRead = repository.visibilitySnapshot()
        let update = repository.beginVisibilityUpdate(for: old, requested: .private)
        let oldDetailRead = repository.visibilitySnapshot()
        let oldPhoto = try privateLocationWithPhoto()

        repository.clear()
        var newSession = old // Deliberately reuse both IDs across sessions.
        newSession.visibility = .following
        newSession.caption = "New session"
        repository.replaceLocations([newSession, other])

        repository.applyRefreshedLocations([old], since: oldListRead)
        #expect(repository.locations.count == 2)
        let afterList = try #require(repository.locations.first(where: { $0.id == old.id }))
        #expect(afterList.caption == "New session")
        #expect(afterList.confirmedVisibility == .following)

        repository.applyPhotoRefresh(oldPhoto, for: old, since: oldDetailRead)
        let afterPhoto = try #require(repository.locations.first(where: { $0.id == old.id }))
        #expect(afterPhoto.photos == nil)
        #expect(afterPhoto.confirmedVisibility == .following)
        #expect(repository.applyDetailVisibility(.private, for: old, since: oldDetailRead) == nil)
        let stalePatch = repository.completeVisibilityUpdate(old, for: update)
        #expect(stalePatch?.visibility == nil)
        #expect(repository.locations.first?.confirmedVisibility == .following)
        #expect(repository.locations.first?.caption == "New session")
        #expect(!repository.requiresVisibilityConfirmation(for: newSession))
        #expect(oldDetail.locationVisibility == nil)
    }

    @Test("A same-ID list refresh notifies observers about visibility changes")
    @MainActor
    func sameIDListRefreshNotifies() async throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let before = repository.locations
        let snapshot = repository.visibilitySnapshot()
        var refreshed = cachedLocation(id: 101, saveID: 201, visibility: .private)
        refreshed.visibilityVersion = 1

        await confirmation("Saved-location list changed", expectedCount: 1) { confirmed in
            withObservationTracking {
                _ = repository.locations
            } onChange: {
                confirmed()
            }
            repository.applyRefreshedLocations([refreshed], since: snapshot)
        }

        let current = try #require(repository.locations.first)
        #expect(before == repository.locations) // Location equality compares IDs only.
        #expect(before.first?.confirmedVisibility == .public)
        #expect(current.confirmedVisibility == .private)
    }

    @Test("A same-ID newer list refresh confirms Public without a detail fetch")
    @MainActor
    func sameIDListRefreshConfirmsPublic() async throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let before = repository.locations
        let initial = try #require(before.first)
        try #require(initial.confirmedVisibility == .private)
        try #require(initial.visibilityVersion == 0)
        let snapshot = repository.visibilitySnapshot()
        var refreshed = cachedLocation(id: 101, saveID: 201, visibility: .public)
        refreshed.visibilityVersion = 1

        await confirmation("Saved-location list changed", expectedCount: 1) { confirmed in
            withObservationTracking {
                _ = repository.locations
            } onChange: {
                confirmed()
            }
            repository.applyRefreshedLocations([refreshed], since: snapshot)
        }

        try #require(repository.locations.count == 1)
        let current = try #require(repository.locations.first)
        #expect(before == repository.locations) // Location equality compares IDs only.
        #expect(current.id == initial.id)
        #expect(current.userSaveId == initial.userSaveId)
        #expect(current.confirmedVisibility == .public)
        #expect(current.visibilityVersion == 1)
    }

    @Test("An unconfirmed edit keeps owner details unknown without refetching", arguments: [false, true])
    @MainActor
    func unconfirmedEditUpdatesDetail(_ hasMismatchedResponse: Bool) throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.replaceLocations([target])
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        let update = repository.beginVisibilityUpdate(for: target, requested: .private)
        var mismatch = target
        mismatch.visibility = .public
        mismatch.caption = "Updated metadata"

        let result = repository.completeVisibilityUpdate(hasMismatchedResponse ? mismatch : nil, for: update)
        if hasMismatchedResponse {
            let returned = try #require(result)
            #expect(returned.visibility == nil)
        } else {
            #expect(result == nil)
        }
        detail.markVisibilityUnconfirmed(updated: result)

        let expectedCaption: String? = hasMismatchedResponse ? "Updated metadata" : target.caption
        #expect(detail.currentLocation.caption == expectedCaption)
        #expect(detail.currentLocation.visibility == nil)
        #expect(detail.locationVisibility == nil)
        #expect(repository.requiresVisibilityConfirmation(for: target))
        #expect(!detail.isLoadingDetails)
        #expect(!detail.isLoadingPhotos)
    }

    @Test("A superseded detail reload returns without starting a reload")
    @MainActor
    func staleDetailReloadReturns() async {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let inlinePhoto = LocationPhoto(id: 401, imagekitFilePath: "/synthetic/401.jpg", isPrimary: true, sizes: nil)
        // The generation guard is shared with owner mode; inline data keeps the positive control offline.
        let detail = LocationDetailViewModel(
            location: target,
            mode: .readOnly(
                socialLocationId: nil,
                ownerUsername: "",
                ownerDisplayName: "Owner",
                inlinePhotos: [inlinePhoto],
                source: .friend,
                saverID: nil
            ),
            repository: LocationRepository()
        )
        var older = target
        older.caption = "Older edit"
        var newer = target
        newer.caption = "Newer edit"
        let stale = detail.recordEdited(older)
        let latest = detail.recordEdited(newer)
        #expect(stale != latest)

        await detail.reloadEdited(stale)

        #expect(detail.currentLocation.caption == "Newer edit")
        #expect(detail.photos.isEmpty)
        #expect(detail.isLoadingPhotos)
        #expect(detail.isLoadingDetails)

        await detail.reloadEdited(latest)
        #expect(detail.photos.map(\.id) == [401])
        #expect(!detail.isLoadingPhotos)
        #expect(!detail.isLoadingDetails)
        #expect(detail.currentLocation.caption == "Newer edit")

        detail.photos = []
        detail.isLoadingPhotos = true
        let invalidated = detail.recordEdited(newer)
        detail.markVisibilityUnconfirmed(updated: nil)
        await detail.reloadEdited(invalidated)
        #expect(detail.photos.isEmpty)
        #expect(!detail.isLoadingPhotos)
        #expect(!detail.isLoadingDetails)
    }

    @Test("Bindings from before and during a failed save stay stale after unlock")
    @MainActor
    func failedSaveRejectsStaleBindings() throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let edit = EditLocationViewModel(location: target)
        var nameSetterCalls = 0
        var visibilitySetterCalls = 0
        let rawName = Binding(
            get: { edit.locationName },
            set: {
                nameSetterCalls += 1
                edit.locationName = $0
            }
        )
        let rawVisibility = Binding(
            get: { edit.visibility },
            set: {
                visibilitySetterCalls += 1
                edit.visibility = $0
            }
        )
        let beforeName = edit.editableBinding(rawName)
        let beforeVisibility = edit.editableBinding(rawVisibility)
        beforeName.wrappedValue = "Snapshot name"
        let prepared = try #require(edit.beginSave())
        #expect(prepared.request.name == "Snapshot name")
        #expect(prepared.request.visibility == nil)
        #expect(edit.isSaving)
        #expect(!edit.canEdit)

        let duringName = edit.editableBinding(rawName)
        let duringVisibility = edit.editableBinding(rawVisibility)
        beforeName.wrappedValue = "Pre-save callback during save"
        duringName.wrappedValue = "In-flight callback during save"
        beforeVisibility.wrappedValue = .public
        duringVisibility.wrappedValue = .following
        #expect(nameSetterCalls == 1)
        #expect(visibilitySetterCalls == 0)

        // Finishing without a successful response models the failure/unlock path.
        edit.finishSave(prepared)
        #expect(!edit.isSaving)
        #expect(edit.canEdit)
        beforeName.wrappedValue = "Pre-save callback after failure"
        duringName.wrappedValue = "In-flight callback after failure"
        beforeVisibility.wrappedValue = .public
        duringVisibility.wrappedValue = .following
        #expect(nameSetterCalls == 1)
        #expect(visibilitySetterCalls == 0)
        #expect(edit.locationName == "Snapshot name")
        #expect(edit.visibility == .private)
        #expect(edit.makeUpdateRequest().visibility == nil)

        let freshName = edit.editableBinding(rawName)
        let freshVisibility = edit.editableBinding(rawVisibility)
        freshName.wrappedValue = "Fresh edit"
        freshVisibility.wrappedValue = .following
        #expect(nameSetterCalls == 2)
        #expect(visibilitySetterCalls == 1)
        #expect(edit.locationName == "Fresh edit")
        #expect(edit.visibility == .following)
        let retry = try #require(edit.beginSave())
        #expect(retry.request.name == "Fresh edit")
        #expect(retry.request.visibility == .following)
        edit.finishSave(retry)
    }

    private func privateLocationWithPhoto() throws -> Location {
        let json = """
        {
          "id": 101,
          "name": "Refreshed photo location",
          "lat": 1,
          "lng": 2,
          "createdAt": "2026-01-01T00:00:00Z",
          "userSaveId": 201,
          "visibility": "private",
          "photos": [{"id": 401, "imagekitFilePath": "/synthetic/401.jpg"}]
        }
        """
        return try JSONDecoder().decode(Location.self, from: Data(json.utf8))
    }

    func detailResponse(
        for location: Location, visibility: LocationVisibility, version: Int?, saveID: Int = 201
    ) -> UserSaveWithLocation {
        UserSaveWithLocation(
            id: saveID, userId: 301, locationId: location.id, location: location,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil, caption: nil,
            tags: nil, visibility: visibility, visibilityVersion: version
        )
    }

    // The per-save field must override even a nested, previously private location.
    // An empty fragment means the field is omitted; "null" is explicit JSON null.
    private func updatedLocation(returnedVisibilityJSON: String) throws -> Location {
        let visibilityField = returnedVisibilityJSON.isEmpty
            ? ""
            : ", \"visibility\": \(returnedVisibilityJSON)"
        let json = """
        {
          "location": {
            "id": 101,
            "name": "Synthetic location",
            "lat": 1,
            "lng": 2,
            "createdAt": "2026-01-01T00:00:00Z",
            "visibility": "private"
          },
          "userSave": {
            "id": 201,
            "userId": 301,
            "locationId": 101\(visibilityField)
          }
        }
        """
        return try JSONDecoder().decode(UpdateLocationResponse.self, from: Data(json.utf8)).unwrappedLocation
    }

    func cachedLocation(id: Int, saveID: Int, visibility: LocationVisibility) -> Location {
        Location(
            id: id,
            name: "Cached location \(id)",
            address: "Synthetic address",
            latitude: 1,
            longitude: 2,
            type: "OTHER",
            placeId: "place-\(id)",
            createdAt: "2026-01-01T00:00:00Z",
            photosCount: nil,
            thumbnailUrl: nil,
            userSaveId: saveID,
            productionNotes: "Production notes \(id)",
            details: "Details \(id)",
            city: "Example City",
            color: "#123456",
            isFavorite: true,
            personalRating: 4.5,
            caption: "Caption \(saveID)",
            tags: ["tag-\(saveID)"],
            visibility: visibility,
            visibilityVersion: 0
        )
    }

    // Location's Equatable conformance compares only IDs.
    private func expectSameFieldsExceptVisibility(_ actual: Location, _ expected: Location) throws {
        #expect(actual.id == expected.id)
        #expect(actual.userSaveId == expected.userSaveId)
        #expect(actual.name == expected.name)
        #expect(actual.address == expected.address)
        #expect(actual.latitude == expected.latitude)
        #expect(actual.longitude == expected.longitude)
        #expect(actual.type == expected.type)
        #expect(actual.placeId == expected.placeId)
        #expect(actual.createdAt == expected.createdAt)
        #expect(actual.color == expected.color)
        #expect(actual.isFavorite == expected.isFavorite)
        #expect(actual.personalRating == expected.personalRating)
        #expect(actual.caption == expected.caption)
        #expect(actual.tags == expected.tags)

        var actualWithoutVisibility = actual
        var expectedWithoutVisibility = expected
        actualWithoutVisibility.visibility = nil
        expectedWithoutVisibility.visibility = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let actualData = try encoder.encode(actualWithoutVisibility)
        let expectedData = try encoder.encode(expectedWithoutVisibility)
        #expect(actualData == expectedData)
    }
}
