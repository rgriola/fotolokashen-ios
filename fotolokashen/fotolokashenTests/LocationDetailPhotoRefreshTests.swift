@testable import fotolokashen
import Foundation
import Testing

@Suite("Location detail photo refresh")
struct LocationDetailPhotoRefreshTests: LocationDetailTestFixtures {
    @Test("Navigation recovery discards stale photos and keeps access closed when refresh fails")
    @MainActor
    func navigationRecoveryClearsStalePhotosOnFailure() async {
        var original = makeLocation(id: 745, saveID: 906)
        original.photos = [makeLocationPhoto(id: 1, timestamp: 4_102_444_800)]
        let repository = LocationRepository()
        repository.markUncertainEdit(for: original)
        let viewModel = LocationDetailViewModel(
            location: original,
            mode: .owner,
            repository: repository,
            saveDetailsLoader: { _ in throw RecoveryTestError.refreshFailed }
        )
        viewModel.photos = [makeDetailPhoto(id: 1, timestamp: 4_102_444_800)]

        await viewModel.loadUserSaveDetails()

        #expect(!viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.photos.isEmpty)
        #expect(viewModel.currentLocation.photos == nil)
        #expect(!viewModel.isLoadingDetails)
    }

    @Test("Navigation recovery reloads the authorized details and photos")
    @MainActor
    func navigationRecoveryLoadsFreshDetailsAndPhotos() async {
        let original = makeLocation(id: 746, saveID: 907)
        let updated = Location(
            id: 746, name: "Server state", address: "1 Test Way",
            latitude: 40.7, longitude: -73.9, type: "BROLL",
            createdAt: "2026-12-03T00:00:00Z", photosCount: nil,
            thumbnailUrl: nil, userSaveId: 907
        )
        let details = UserSaveWithLocation(
            id: 907, userId: 301, locationId: 746, location: updated,
            savedAt: nil, color: nil, isFavorite: nil, personalRating: nil,
            caption: nil, tags: nil, visibility: .public
        )
        let repository = LocationRepository()
        repository.locations = [original]
        repository.markUncertainEdit(for: original)
        let freshPhoto = makeDetailPhoto(id: 2, timestamp: 4_102_444_800)
        let source = FakePhotoDataSource(ownerPhotos: [freshPhoto])
        let viewModel = LocationDetailViewModel(
            location: original,
            mode: .owner,
            repository: repository,
            photoDataSource: source,
            saveDetailsLoader: { _ in UserSaveDetailResponse(userSave: details) }
        )
        viewModel.photos = [makeDetailPhoto(id: 1, timestamp: 4_102_444_800)]

        await viewModel.loadUserSaveDetails()

        #expect(viewModel.hasVerifiedSavedLocationAccess)
        #expect(viewModel.currentLocation.name == "Server state")
        #expect(repository.locations.first?.name == "Server state")
        #expect(source.ownerLocationIDs == [746])
        #expect(viewModel.photos.map(\.id) == [2])
    }
    @Test("Owner refresh fetches the requested location and replaces expired signed URLs")
    @MainActor
    func ownerRefreshReplacesExpiredPhotoURLs() async {
        let locationID = 741
        let expired = makeDetailPhoto(id: 1, timestamp: 1_000_000_000)
        let refreshed = makeDetailPhoto(id: 1, timestamp: 4_102_444_800)
        let source = FakePhotoDataSource(ownerPhotos: [refreshed])
        let viewModel = LocationDetailViewModel(
            location: makeLocation(id: locationID),
            mode: .owner,
            repository: LocationRepository(),
            photoDataSource: source
        )
        viewModel.photos = [expired]

        await viewModel.refreshExpiredPhotos()

        #expect(source.ownerLocationIDs == [locationID])
        #expect(source.publicUsernames.isEmpty)
        #expect(viewModel.photos.map(\.url) == [refreshed.url])
        #expect(viewModel.photos.first?.url != expired.url)
    }

    @Test("Read-only refresh uses public user locations and applies the matching location photos")
    @MainActor
    func readOnlyRefreshUsesMatchingPublicLocation() async {
        let locationID = 902
        let username = "photo-owner"
        let inlineExpired = makeLocationPhoto(id: 2, timestamp: 1_000_000_000)
        let freshMatchingPhoto = makeLocationPhoto(id: 2, timestamp: 4_102_444_800)
        let unrelatedPhoto = makeLocationPhoto(id: 3, timestamp: 4_102_444_800)
        let source = FakePhotoDataSource(publicLocations: [
            makeSocialLocation(id: locationID + 1, photos: [unrelatedPhoto]),
            makeSocialLocation(id: locationID, photos: [freshMatchingPhoto])
        ])
        let viewModel = LocationDetailViewModel(
            location: makeLocation(id: locationID),
            mode: .readOnly(
                socialLocationId: locationID,
                ownerUsername: username,
                ownerDisplayName: "Photo Owner",
                inlinePhotos: [inlineExpired],
                source: .publicLocation,
                saverID: nil
            ),
            repository: LocationRepository(),
            photoDataSource: source
        )
        // Model the expired inline photos already displayed by the detail view.
        viewModel.photos = DetailPhoto.fromLocationPhotos([inlineExpired])

        await viewModel.refreshExpiredPhotos()

        #expect(source.publicUsernames == [username])
        #expect(source.ownerLocationIDs.isEmpty)
        #expect(viewModel.photos.map(\.id) == [freshMatchingPhoto.id])
        #expect(viewModel.photos.map(\.url) == [freshMatchingPhoto.url])
        #expect(viewModel.photos.first?.url != inlineExpired.url)
    }

    @Test("Read-only profile photo captions survive decoding and refresh")
    @MainActor
    func readOnlyRefreshPreservesPhotoCaptions() async throws {
        let json = """
        {"locations":[{"id":42,"caption":"Location caption","savedAt":null,
          "location":{"id":902,"name":"Spot","lat":40.7,"lng":-73.9,
            "photos":[{"id":2,"imagekitFilePath":"/synthetic/photo.jpg",
              "isPrimary":true,"caption":"Photo caption",
              "sizes":{"gallery":"https://images.example.test/photo.jpg?ik-s=test&ik-t=4102444800"}},
              {"id":3,"imagekitFilePath":"/synthetic/no-caption.jpg","isPrimary":false},
              {"id":4,"imagekitFilePath":"/synthetic/null-caption.jpg","caption":null}]}}]}
        """
        let response = try JSONDecoder().decode(UserLocationsResponse.self, from: Data(json.utf8))
        let source = FakePhotoDataSource(publicLocations: response.locations)
        let viewModel = LocationDetailViewModel(
            location: makeLocation(id: 902),
            mode: .readOnly(
                socialLocationId: 902,
                ownerUsername: "photo-owner",
                ownerDisplayName: "Photo Owner",
                inlinePhotos: [],
                source: .publicLocation,
                saverID: nil
            ),
            repository: LocationRepository(),
            photoDataSource: source
        )

        await viewModel.loadPhotos()

        #expect(source.publicUsernames == ["photo-owner"])
        #expect(viewModel.photos.map(\.caption) == ["Photo caption", nil, nil])
        #expect(viewModel.photos.first?.galleryURL?.absoluteString
            == "https://images.example.test/photo.jpg?ik-s=test&ik-t=4102444800")
    }

}
