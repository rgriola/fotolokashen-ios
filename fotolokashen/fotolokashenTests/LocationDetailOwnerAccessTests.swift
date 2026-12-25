@testable import fotolokashen
import Foundation
import Testing

@Suite("Location detail owner access")
struct LocationDetailOwnerAccessTests: LocationDetailTestFixtures {
    @Test("Owner detail requires a matching server response and hides access failures")
    @MainActor
    func ownerDetailRequiresVerifiedSaveAccess() throws {
        let location = makeLocation(id: 741, saveID: 901)
        let viewModel = LocationDetailViewModel(
            location: location,
            mode: .owner,
            repository: LocationRepository()
        )

        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        let initialRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        #expect(viewModel.completeUserSaveDetails(
            UserSaveWithLocation(
                id: 901, userId: 301, locationId: 741, location: location,
                savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
                caption: nil, tags: nil, visibility: .public
            ),
            for: initialRequest
        ))
        #expect(viewModel.hasVerifiedSavedLocationAccess)

        let refreshRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        #expect(viewModel.completeUserSaveDetails(nil, for: refreshRequest))
        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.userSaveDetails == nil)
    }

    @Test("A stale save response cannot reauthorize an owner detail")
    @MainActor
    func staleSaveResponseCannotRestoreAccess() throws {
        let location = makeLocation(id: 742, saveID: 902)
        let viewModel = LocationDetailViewModel(
            location: location,
            mode: .owner,
            repository: LocationRepository()
        )
        let staleRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        let currentRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        let details = UserSaveWithLocation(
            id: 902, userId: 301, locationId: 742, location: location,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )

        #expect(!viewModel.completeUserSaveDetails(details, for: staleRequest))
        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.completeUserSaveDetails(details, for: currentRequest))
        #expect(viewModel.hasVerifiedSavedLocationAccess)
    }

    @Test("An uncertain edit hides stale data until a matching fresh detail is read")
    @MainActor
    func uncertainEditRequiresFreshDetail() throws {
        let original = makeLocation(id: 743, saveID: 903)
        let repository = LocationRepository()
        repository.locations = [original]
        let viewModel = LocationDetailViewModel(location: original, mode: .owner, repository: repository)
        let staleDetails = UserSaveWithLocation(
            id: 903, userId: 301, locationId: 743, location: original,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        let initialRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        #expect(viewModel.completeUserSaveDetails(staleDetails, for: initialRequest))
        #expect(viewModel.hasVerifiedSavedLocationAccess)
        let staleRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        viewModel.photos = [makeDetailPhoto(id: 1, timestamp: 4_102_444_800)]
        viewModel.recordUnconfirmedEdit()

        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.photos.isEmpty)
        #expect(!viewModel.completeUserSaveDetails(staleDetails, for: staleRequest))

        let failedRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        #expect(viewModel.completeUserSaveDetails(nil, for: failedRequest))
        #expect(!viewModel.hasVerifiedSavedLocationAccess)

        let mismatchRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        let mismatch = UserSaveWithLocation(
            id: 904, userId: 301, locationId: 743, location: original,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        #expect(viewModel.completeUserSaveDetails(mismatch, for: mismatchRequest))
        #expect(!viewModel.hasVerifiedSavedLocationAccess)

        let refreshed = Location(
            id: 743, name: "Updated location", address: "1 Test Way",
            latitude: 40.7, longitude: -73.9, type: "BROLL",
            createdAt: "2026-12-03T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 903
        )
        let freshDetails = UserSaveWithLocation(
            id: 903, userId: 301, locationId: 743, location: refreshed,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: ["updated"], visibility: .public
        )
        let freshRequest = try #require(viewModel.beginUserSaveDetailsRequest())
        #expect(viewModel.completeUserSaveDetails(freshDetails, for: freshRequest))
        #expect(viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.currentLocation.name == "Updated location")
        #expect(viewModel.currentLocation.tags == ["updated"])
        #expect(repository.locations.first?.name == "Updated location")
        #expect(repository.locations.first?.tags == ["updated"])
    }

    @Test("Uncertain edits require a fresh detail after navigating away")
    @MainActor
    func uncertainEditSurvivesNavigation() throws {
        let original = makeLocation(id: 744, saveID: 904)
        let otherSave = makeLocation(id: 744, saveID: 905)
        let repository = LocationRepository()
        repository.locations = [original, otherSave]
        let first = LocationDetailViewModel(location: original, mode: .owner, repository: repository)
        let openBeforeEdit = LocationDetailViewModel(location: original, mode: .owner, repository: repository)
        let staleDetails = UserSaveWithLocation(
            id: 904, userId: 301, locationId: 744, location: original,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        let initialRequest = try #require(openBeforeEdit.beginUserSaveDetailsRequest())
        #expect(openBeforeEdit.completeUserSaveDetails(staleDetails, for: initialRequest))
        #expect(openBeforeEdit.hasVerifiedSavedLocationAccess)
        let staleRequest = try #require(openBeforeEdit.beginUserSaveDetailsRequest())
        first.recordUnconfirmedEdit()
        #expect(!openBeforeEdit.hasVerifiedSavedLocationAccess)
        #expect(!openBeforeEdit.completeUserSaveDetails(staleDetails, for: staleRequest))
        #expect(!openBeforeEdit.hasVerifiedSavedLocationAccess)
        #expect(repository.uncertainEditRevision(for: otherSave) == nil)

        let reopened = LocationDetailViewModel(location: original, mode: .owner, repository: repository)
        let updated = Location(
            id: 744, name: "Server state", address: "1 Test Way",
            latitude: 40.7, longitude: -73.9, type: "BROLL",
            createdAt: "2026-12-03T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 904
        )
        let details = UserSaveWithLocation(
            id: 904, userId: 301, locationId: 744, location: updated,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: ["fresh"], visibility: .public
        )
        let request = try #require(reopened.beginUserSaveDetailsRequest())
        #expect(reopened.completeUserSaveDetails(details, for: request))
        #expect(reopened.hasVerifiedSavedLocationAccess)
        #expect(reopened.currentLocation.name == "Server state")
        #expect(reopened.currentLocation.tags == ["fresh"])
        #expect(repository.locations.first?.name == "Server state")

        let reopenedAgain = LocationDetailViewModel(location: original, mode: .owner, repository: repository)
        let secondRequest = try #require(reopenedAgain.beginUserSaveDetailsRequest())
        first.recordUnconfirmedEdit()
        #expect(!reopenedAgain.hasVerifiedSavedLocationAccess)
        #expect(!reopenedAgain.completeUserSaveDetails(details, for: secondRequest))
        let latestRequest = try #require(reopenedAgain.beginUserSaveDetailsRequest())
        #expect(reopenedAgain.completeUserSaveDetails(details, for: latestRequest))
        #expect(reopenedAgain.currentLocation.name == "Server state")
        repository.clear()
        #expect(repository.uncertainEditRevision(for: original) == nil)
        #expect(!reopened.hasVerifiedSavedLocationAccess)
    }
}

@Suite("Location detail owner lifecycle")
struct LocationDetailOwnerLifecycleTests: LocationDetailTestFixtures {
    @Test("An older owner projection cannot undo a newer redaction in another view")
    @MainActor
    func overlappingOwnerReadsKeepRedaction() async throws {
        let authorized = try decodedLocation(
            id: 920, contactPerson: "Private contact", contactPhone: "555-0100",
            assessment: ["lighting": "Private assessment"], userSaveID: 921
        )
        let redacted = try decodedLocation(
            id: 920, contactPerson: NSNull(), contactPhone: NSNull(),
            assessment: nil, userSaveID: 921
        )
        let oldDetails = UserSaveWithLocation(
            id: 921, userId: 922, locationId: 920, location: authorized,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        let newDetails = UserSaveWithLocation(
            id: 921, userId: 922, locationId: 920, location: redacted,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        let gate = DetailReadGate(response: UserSaveDetailResponse(userSave: oldDetails))
        let repository = LocationRepository()
        repository.locations = [authorized]
        let older = LocationDetailViewModel(
            location: authorized, mode: .owner, repository: repository,
            saveDetailsLoader: { _ in await gate.load() }
        )
        let newer = LocationDetailViewModel(
            location: authorized, mode: .owner, repository: repository,
            saveDetailsLoader: { _ in UserSaveDetailResponse(userSave: newDetails) }
        )
        let otherLocation = makeLocation(id: 920, saveID: 926)
        let other = LocationDetailViewModel(location: otherLocation, mode: .owner, repository: repository)
        let otherRead = try #require(other.beginUserSaveDetailsRequest())
        let otherDetails = UserSaveWithLocation(
            id: 926, userId: 922, locationId: 920, location: otherLocation,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .private
        )

        let olderTask = Task { await older.loadUserSaveDetails() }
        await gate.waitUntilStarted()
        await newer.loadUserSaveDetails()
        #expect(newer.hasVerifiedSavedLocationAccess)
        #expect(newer.currentLocation.contactPerson == nil)
        #expect(repository.locations.first?.contactPerson == nil)
        #expect(other.completeUserSaveDetails(otherDetails, for: otherRead))

        await gate.release()
        await olderTask.value

        #expect(!older.hasVerifiedSavedLocationAccess)
        #expect(older.userSaveDetails == nil)
        #expect(!older.isLoadingDetails)
        #expect(newer.currentLocation.contactPhone == nil)
        #expect(newer.currentLocation.siteAssessment == .unavailable)
        #expect(repository.locations.first?.contactPerson == nil)
        #expect(repository.locations.first?.contactPhone == nil)
        #expect(repository.locations.first?.siteAssessment == .unavailable)
    }

    @Test("Inactive scene rejects delayed edit reloads until an active refresh")
    @MainActor
    func inactiveSceneRejectsEditReloads() async throws {
        let location = makeLocation(id: 923, saveID: 924)
        let responseLocation = Location(
            id: 923, name: "Server projection", address: "1 Test Way",
            latitude: 40.7, longitude: -73.9, type: "BROLL",
            createdAt: "2026-12-03T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 924
        )
        let details = UserSaveWithLocation(
            id: 924, userId: 925, locationId: 923, location: responseLocation,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        let gate = DetailReadGate(response: UserSaveDetailResponse(userSave: details))
        let repository = LocationRepository()
        repository.locations = [location]
        let viewModel = LocationDetailViewModel(
            location: location, mode: .owner, repository: repository,
            sceneInitiallyActive: false,
            saveDetailsLoader: { _ in await gate.load() }
        )
        #expect(viewModel.beginUserSaveDetailsRequest() == nil)
        viewModel.activateSavedLocationAccessRefresh()
        let edit = viewModel.recordEdited(location)
        let pendingReload = Task { await viewModel.reloadEdited(edit) }
        await gate.waitUntilStarted()
        viewModel.invalidateSavedLocationAccess()

        await gate.release()
        await pendingReload.value
        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.userSaveDetails == nil)

        let inactiveEdit = viewModel.recordEdited(location)
        await viewModel.reloadEdited(inactiveEdit)
        await viewModel.loadUserSaveDetails()
        #expect(await gate.callCount == 1)
        #expect(viewModel.beginUserSaveDetailsRequest() == nil)
        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.userSaveDetails == nil)
        #expect(repository.locations.first?.name == location.name)

        viewModel.activateSavedLocationAccessRefresh()
        await viewModel.reloadEdited(inactiveEdit)
        await viewModel.reloadEdited(edit)
        #expect(await gate.callCount == 1)
        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        let delayedEdit = viewModel.recordEdited(location)
        viewModel.invalidateSavedLocationAccess()
        viewModel.activateSavedLocationAccessRefresh()
        await viewModel.reloadEdited(delayedEdit)
        #expect(await gate.callCount == 1)
        await viewModel.loadUserSaveDetails()
        #expect(await gate.callCount == 2)
        #expect(viewModel.hasVerifiedSavedLocationAccess)
        #expect(repository.locations.first?.name == "Server projection")
    }

    @Test("A newer failed detail read still fences an older response")
    @MainActor
    func failedNewerReadFencesOlderResponse() throws {
        let location = makeLocation(id: 927, saveID: 928)
        let repository = LocationRepository()
        let older = LocationDetailViewModel(location: location, mode: .owner, repository: repository)
        let newer = LocationDetailViewModel(location: location, mode: .owner, repository: repository)
        let oldRequest = try #require(older.beginUserSaveDetailsRequest())
        let newRequest = try #require(newer.beginUserSaveDetailsRequest())
        let details = UserSaveWithLocation(
            id: 928, userId: 929, locationId: 927, location: location,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        #expect(newer.completeUserSaveDetails(nil, for: newRequest))
        #expect(!older.completeUserSaveDetails(details, for: oldRequest))
        #expect(!older.hasVerifiedSavedLocationAccess)
        #expect(!newer.hasVerifiedSavedLocationAccess)
    }

    @Test("An uncertain edit callback after logout cannot revive the old session")
    @MainActor
    func uncertainEditAfterLogoutCannotStartRead() {
        let location = makeLocation(id: 748, saveID: 909)
        let repository = LocationRepository()
        let viewModel = LocationDetailViewModel(location: location, mode: .owner, repository: repository)
        repository.clear()

        viewModel.recordUnconfirmedEdit()

        #expect(viewModel.beginUserSaveDetailsRequest() == nil)
        #expect(repository.uncertainEditRevision(for: location) == nil)
    }

    @Test("An older recovery read cannot overwrite a newer detail response")
    @MainActor
    func overlappingRecoveryReadsKeepNewestResponse() throws {
        let original = makeLocation(id: 747, saveID: 908)
        let repository = LocationRepository()
        repository.locations = [original]
        repository.markUncertainEdit(for: original)
        let olderView = LocationDetailViewModel(location: original, mode: .owner, repository: repository)
        let newerView = LocationDetailViewModel(location: original, mode: .owner, repository: repository)
        let olderRead = try #require(olderView.beginUserSaveDetailsRequest())
        let newerRead = try #require(newerView.beginUserSaveDetailsRequest())
        let updated = Location(
            id: 747, name: "Newer server state", address: "1 Test Way",
            latitude: 40.7, longitude: -73.9, type: "BROLL",
            createdAt: "2026-12-03T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 908
        )
        let newerDetails = UserSaveWithLocation(
            id: 908, userId: 301, locationId: 747, location: updated,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        let olderDetails = UserSaveWithLocation(
            id: 908, userId: 301, locationId: 747, location: original,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        #expect(newerView.completeUserSaveDetails(newerDetails, for: newerRead))
        #expect(!olderView.completeUserSaveDetails(olderDetails, for: olderRead))
        #expect(!olderView.hasVerifiedSavedLocationAccess)
        #expect(repository.locations.first?.name == "Newer server state")
    }

}
