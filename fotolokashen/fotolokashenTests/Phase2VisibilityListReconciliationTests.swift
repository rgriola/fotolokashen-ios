// List reconciliation and insertion/deletion race regressions.
@testable import fotolokashen
import Foundation
import Observation
import Testing

extension Phase2VisibilityUncertaintyTests {
    @Test("An in-flight list cannot remove a newly inserted save")
    @MainActor
    func listStartedBeforeCreatePreservesInsertion() throws {
        let repository = LocationRepository()
        let old = cachedLocation(id: 102, saveID: 202, visibility: .private)
        repository.replaceLocations([old])
        let snapshot = repository.visibilitySnapshot()
        let created = cachedLocation(id: 101, saveID: 201, visibility: .public)
        repository.addLocation(created)

        repository.applyRefreshedLocations([old], since: snapshot)

        #expect(repository.locations.map(\.id) == [101, 102])
        #expect(repository.locations.first?.confirmedVisibility == .public)
        let laterSnapshot = repository.visibilitySnapshot()
        repository.applyRefreshedLocations([old], since: laterSnapshot)
        #expect(repository.locations.map(\.id) == [102])
    }

    @Test("An in-flight list cannot overwrite a newly inserted save's visibility")
    @MainActor
    func listStartedBeforeCreatePreservesVisibility() {
        let repository = LocationRepository()
        let snapshot = repository.visibilitySnapshot()
        let created = cachedLocation(id: 101, saveID: 201, visibility: .public)
        repository.addLocation(created)
        var stale = created
        stale.visibility = .private
        stale.visibilityVersion = nil

        repository.applyRefreshedLocations([stale], since: snapshot)

        #expect(repository.locations.count == 1)
        #expect(repository.locations.first?.confirmedVisibility == .public)
        #expect(repository.locations.first?.visibilityVersion == 0)
        #expect(!repository.requiresVisibilityConfirmation(for: created))
    }

    @Test("Conflicting equal or missing versions make a fresh list value uncertain", arguments: [
        (Optional(0), Optional(LocationVisibility.private)),
        (Optional<Int>.none, Optional(LocationVisibility.private)),
        (Optional(0), Optional<LocationVisibility>.none),
        (Optional<Int>.none, Optional<LocationVisibility>.none)
    ])
    @MainActor
    func conflictingListVisibility(_ version: Int?, _ visibility: LocationVisibility?) async throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(target)
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        var incoming = target
        incoming.visibility = visibility
        incoming.visibilityVersion = version
        let snapshot = repository.visibilitySnapshot()

        await confirmation("Detail visibility changed", expectedCount: 1) { confirmed in
            withObservationTracking {
                _ = detail.locationVisibility
            } onChange: {
                confirmed()
            }
            repository.applyRefreshedLocations([incoming], since: snapshot)
        }

        #expect(repository.locations.first?.confirmedVisibility == nil)
        #expect(repository.locations.first?.visibilityVersion == 0)
        #expect(detail.locationVisibility == nil)
        #expect(repository.requiresVisibilityConfirmation(for: target))
    }

    @Test("An agreeing unversioned list cannot erase a known version")
    @MainActor
    func agreeingUnversionedListPreservesVersion() {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(target)
        var incoming = target
        incoming.visibilityVersion = nil

        repository.applyRefreshedLocations([incoming], since: repository.visibilitySnapshot())

        #expect(repository.locations.first?.confirmedVisibility == .public)
        #expect(repository.locations.first?.visibilityVersion == 0)
        #expect(!repository.requiresVisibilityConfirmation(for: target))
    }

    @Test("A later matching versioned detail resolves an unversioned list conflict")
    @MainActor
    func detailResolvesReadConflict() throws {
        var target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        target.visibilityVersion = 2
        let repository = LocationRepository()
        repository.addLocation(target)
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        let beforeConflict = try #require(detail.beginUserSaveDetailsRequest())
        var incoming = target
        incoming.visibility = .private
        incoming.visibilityVersion = nil
        repository.applyRefreshedLocations([incoming], since: repository.visibilitySnapshot())
        #expect(repository.locations.first?.confirmedVisibility == nil)
        #expect(detail.locationVisibility == nil)

        let staleResponse = detailResponse(for: target, visibility: .public, version: 5)
        #expect(detail.completeUserSaveDetails(staleResponse, for: beforeConflict))
        #expect(repository.locations.first?.confirmedVisibility == nil)
        #expect(detail.locationVisibility == nil)

        let fresh = try #require(detail.beginUserSaveDetailsRequest())
        let response = detailResponse(for: target, visibility: .public, version: 2)
        #expect(detail.completeUserSaveDetails(response, for: fresh))
        #expect(repository.locations.first?.confirmedVisibility == .public)
        #expect(repository.locations.first?.visibilityVersion == 2)
        #expect(detail.locationVisibility == .public)
        #expect(!repository.requiresVisibilityConfirmation(for: target))
    }

    @Test("Unordered or mismatched details cannot resolve a read conflict", arguments: [
        ("missing version", Optional<Int>.none, 201),
        ("older version", Optional(1), 201),
        ("wrong save", Optional(3), 202)
    ])
    @MainActor
    func unorderedDetailKeepsReadConflict(_ label: String, _ version: Int?, _ saveID: Int) throws {
        var target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        target.visibilityVersion = 2
        let repository = LocationRepository()
        repository.addLocation(target)
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        var incoming = target
        incoming.visibility = .private
        incoming.visibilityVersion = nil
        repository.applyRefreshedLocations([incoming], since: repository.visibilitySnapshot())

        let request = try #require(detail.beginUserSaveDetailsRequest())
        let response = detailResponse(for: target, visibility: .public, version: version, saveID: saveID)
        #expect(detail.completeUserSaveDetails(response, for: request), "\(label)")
        #expect(repository.locations.first?.confirmedVisibility == nil, "\(label)")
        #expect(detail.locationVisibility == nil, "\(label)")
        #expect(repository.requiresVisibilityConfirmation(for: target), "\(label)")
    }

    @Test("Equal-version contradictory reads require a newer version")
    @MainActor
    func equalVersionConflictRequiresNewerDetail() throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(target)
        var conflicting = target
        conflicting.visibility = .private
        repository.applyRefreshedLocations([conflicting], since: repository.visibilitySnapshot())

        #expect(repository.applyDetailVisibility(.public, version: 0, for: target,
                                                  since: repository.visibilitySnapshot()) == nil)
        #expect(repository.requiresVisibilityConfirmation(for: target))
        #expect(repository.applyDetailVisibility(.public, version: 1, for: target,
                                                  since: repository.visibilitySnapshot()) == .public)
        #expect(repository.locations.first?.confirmedVisibility == .public)
    }

    @Test("An unknown retained version cannot be ordered against a detail version")
    @MainActor
    func unknownBaselineVersionRemainsUncertain() {
        var target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        target.visibilityVersion = nil
        let repository = LocationRepository()
        repository.addLocation(target)
        var incoming = target
        incoming.visibility = .private
        incoming.visibilityVersion = 2
        repository.applyRefreshedLocations([incoming], since: repository.visibilitySnapshot())

        #expect(repository.requiresVisibilityConfirmation(for: target))
        #expect(repository.applyDetailVisibility(.public, version: 3, for: target,
                                                  since: repository.visibilitySnapshot()) == nil)
        #expect(repository.locations.first?.visibilityVersion == nil)
        #expect(repository.requiresVisibilityConfirmation(for: target))
    }

    @Test("A detail contradicting the retained value at the same version stays uncertain")
    @MainActor
    func equalDetailContradictionRemainsUncertain() {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(target)
        var incoming = target
        incoming.visibility = .private
        incoming.visibilityVersion = nil
        repository.applyRefreshedLocations([incoming], since: repository.visibilitySnapshot())

        #expect(repository.applyDetailVisibility(.private, version: 0, for: target,
                                                  since: repository.visibilitySnapshot()) == nil)
        #expect(repository.applyDetailVisibility(.public, version: 0, for: target,
                                                  since: repository.visibilitySnapshot()) == nil)
        #expect(repository.requiresVisibilityConfirmation(for: target))
    }

    @Test("Versioned detail cannot clear an in-flight or failed write", arguments: [false, true])
    @MainActor
    func versionedDetailCannotClearWrite(_ failed: Bool) throws {
        let target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(target)
        let detail = LocationDetailViewModel(location: target, mode: .owner, repository: repository)
        var conflicting = target
        conflicting.visibility = .private
        conflicting.visibilityVersion = nil
        repository.applyRefreshedLocations([conflicting], since: repository.visibilitySnapshot())
        let update = repository.beginVisibilityUpdate(for: target, requested: .private)
        if failed { _ = repository.completeVisibilityUpdate(nil, for: update) }
        let request = try #require(detail.beginUserSaveDetailsRequest())
        #expect(detail.completeUserSaveDetails(detailResponse(for: target, visibility: .public, version: 1), for: request))
        #expect(repository.locations.first?.confirmedVisibility == nil)
        #expect(detail.locationVisibility == nil)
        #expect(repository.requiresVisibilityConfirmation(for: target))
    }

    @Test("Deleting an old save preserves its replacement and insertion tracking")
    @MainActor
    func deletionPreservesReplacement() async {
        let old = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let replacement = cachedLocation(id: 101, saveID: 202, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(old)
        let (started, signal) = AsyncStream<Void>.makeStream()
        var pending: CheckedContinuation<Void, Never>?
        let deletion = Task {
            await repository.deleteLocation(old) { _ in
                await withCheckedContinuation {
                    pending = $0
                    signal.yield(())
                }
            }
        }
        for await _ in started { break }
        let snapshot = repository.visibilitySnapshot()
        repository.addLocation(replacement)
        pending?.resume()
        #expect(await deletion.value)
        #expect(repository.locations.map(\.userSaveId) == [202])
        repository.applyRefreshedLocations([], since: snapshot)
        #expect(repository.locations.map(\.userSaveId) == [202])
    }

    @Test("A pre-deletion list cannot resurrect the deleted save")
    @MainActor
    func staleListCannotResurrectDeletedSave() async {
        let deleted = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let replacement = cachedLocation(id: 101, saveID: 202, visibility: .public)
        let other = cachedLocation(id: 102, saveID: 203, visibility: .following)
        let repository = LocationRepository()
        repository.addLocation(deleted)
        let stale = repository.visibilitySnapshot()

        #expect(await repository.deleteLocation(deleted) { _ in })
        repository.applyRefreshedLocations([deleted, replacement, other], since: stale)
        #expect(repository.locations.map(\.userSaveId) == [202, 203])
        #expect(repository.locations.map(\.confirmedVisibility) == [.public, .following])

        repository.applyRefreshedLocations([deleted], since: repository.visibilitySnapshot())
        #expect(repository.locations.map(\.userSaveId) == [201])
    }

    @Test("A pre-deletion list preserves a newer insertion of the same identity")
    @MainActor
    func staleListPreservesReinsertedIdentity() async {
        let original = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(original)
        let stale = repository.visibilitySnapshot()
        #expect(await repository.deleteLocation(original) { _ in })
        var inserted = original
        inserted.caption = "New save"
        repository.addLocation(inserted)
        var oldResponse = original
        oldResponse.visibility = .private

        repository.applyRefreshedLocations([oldResponse], since: stale)

        #expect(repository.locations.count == 1)
        #expect(repository.locations.first?.caption == "New save")
        #expect(repository.locations.first?.confirmedVisibility == .public)
        #expect(!repository.requiresVisibilityConfirmation(for: inserted))
    }

    @Test("A list started after deletion preserves a later reinsertion", arguments: [false, true])
    @MainActor
    func postDeletionListPreservesReinsertedIdentity(_ returnsOldSave: Bool) async {
        let original = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let other = cachedLocation(id: 102, saveID: 202, visibility: .following)
        let repository = LocationRepository()
        repository.addLocation(original)
        #expect(await repository.deleteLocation(original) { _ in })
        let snapshot = repository.visibilitySnapshot()
        var inserted = original
        inserted.caption = "New save"
        inserted.visibility = .public
        inserted.visibilityVersion = 1
        repository.addLocation(inserted)
        var stale = original
        stale.caption = "Old save"
        stale.visibilityVersion = 5

        repository.applyRefreshedLocations(returnsOldSave ? [stale, stale, other] : [other], since: snapshot)

        #expect(repository.locations.map(\.userSaveId) == [201, 202])
        #expect(repository.locations.first?.caption == "New save")
        #expect(repository.locations.first?.confirmedVisibility == .public)
        #expect(repository.locations.first?.visibilityVersion == 1)
        #expect(!repository.requiresVisibilityConfirmation(for: inserted))
        #expect(repository.effectiveVisibility(for: inserted) == .public)
    }

    @Test("A stale row cannot reconcile uncertainty for a later reinsertion")
    @MainActor
    func postDeletionListDoesNotReconcileReinsertedIdentity() async {
        let original = cachedLocation(id: 101, saveID: 201, visibility: .public)
        let repository = LocationRepository()
        repository.addLocation(original)
        var conflicting = original
        conflicting.visibility = .private
        conflicting.visibilityVersion = nil
        repository.applyRefreshedLocations([conflicting], since: repository.visibilitySnapshot())
        #expect(repository.requiresVisibilityConfirmation(for: original))
        #expect(await repository.deleteLocation(original) { _ in })
        let snapshot = repository.visibilitySnapshot()
        var inserted = original
        inserted.caption = "New save"
        repository.addLocation(inserted)
        #expect(repository.effectiveVisibilityVersion(for: inserted) == 0)
        var stale = conflicting
        stale.visibilityVersion = 5

        repository.applyRefreshedLocations([stale], since: snapshot)

        #expect(repository.locations.count == 1)
        #expect(repository.locations.first?.caption == "New save")
        #expect(repository.locations.first?.visibility == nil)
        #expect(repository.effectiveVisibilityVersion(for: inserted) == 0)
        #expect(repository.requiresVisibilityConfirmation(for: inserted))
    }

    @Test("Failed deletion and clearing do not suppress a fresh list")
    @MainActor
    func deletionTombstoneLifecycle() async {
        struct DeletionError: Error {}
        let target = cachedLocation(id: 101, saveID: 201, visibility: .private)
        let repository = LocationRepository()
        repository.addLocation(target)
        let beforeFailure = repository.visibilitySnapshot()
        #expect(!(await repository.deleteLocation(target) { _ in throw DeletionError() }))
        repository.applyRefreshedLocations([target], since: beforeFailure)
        #expect(repository.locations.map(\.userSaveId) == [201])

        let beforeClear = repository.visibilitySnapshot()
        #expect(await repository.deleteLocation(target) { _ in })
        repository.clear()
        repository.applyRefreshedLocations([target], since: beforeClear)
        #expect(repository.locations.isEmpty)
        repository.applyRefreshedLocations([target], since: repository.visibilitySnapshot())
        #expect(repository.locations.map(\.userSaveId) == [201])
    }

    @Test("A lower version or an older list cannot make newer visibility uncertain")
    @MainActor
    func staleListDoesNotCreateConflict() {
        var target = cachedLocation(id: 101, saveID: 201, visibility: .public)
        target.visibilityVersion = 2
        let repository = LocationRepository()
        repository.addLocation(target)
        let snapshot = repository.visibilitySnapshot()
        var stale = target
        stale.visibility = .private
        stale.visibilityVersion = 1
        repository.applyRefreshedLocations([stale], since: snapshot)
        #expect(repository.locations.first?.confirmedVisibility == .public)
        #expect(repository.locations.first?.visibilityVersion == 2)
        #expect(!repository.requiresVisibilityConfirmation(for: target))
    }

    @Test("Unversioned conflicting insertion cannot replace tracked versioned state")
    @MainActor
    func unversionedInsertionPreservesVersion() {
        let repository = LocationRepository()
        let original = cachedLocation(id: 101, saveID: 201, visibility: .public)
        repository.addLocation(original)
        var incoming = original
        incoming.visibility = .private
        incoming.visibilityVersion = nil

        repository.addLocation(incoming)

        #expect(repository.locations.first?.confirmedVisibility == nil)
        #expect(repository.locations.first?.visibilityVersion == 0)
        #expect(repository.requiresVisibilityConfirmation(for: original))
    }

}
