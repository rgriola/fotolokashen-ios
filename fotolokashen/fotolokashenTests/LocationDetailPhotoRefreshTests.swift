@testable import fotolokashen
import Foundation
import Testing

@Suite("Location detail signed photo refresh")
struct LocationDetailPhotoRefreshTests {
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
                inlinePhotos: [inlineExpired]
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

    @MainActor
    private func makeLocation(id: Int, saveID: Int? = nil) -> Location {
        Location(
            id: id,
            name: "Synthetic location",
            address: "1 Test Way",
            latitude: 40.7,
            longitude: -73.9,
            type: "BROLL",
            createdAt: "2026-12-03T00:00:00Z",
            photosCount: nil,
            thumbnailUrl: nil,
            userSaveId: saveID
        )
    }

    private func makeDetailPhoto(id: Int, timestamp: Int64) -> DetailPhoto {
        DetailPhoto(
            id: id,
            imagekitFilePath: "/synthetic/photo-\(id).jpg",
            url: signedURL(timestamp: timestamp),
            thumbnailUrl: signedURL(timestamp: timestamp),
            sizes: nil,
            caption: nil,
            width: nil,
            height: nil,
            uploadedAt: nil,
            gpsLatitude: nil,
            gpsLongitude: nil,
            isPrimary: true,
            fileSize: nil,
            mimeType: nil
        )
    }

    private func makeLocationPhoto(id: Int, timestamp: Int64) -> LocationPhoto {
        LocationPhoto(
            id: id,
            imagekitFilePath: "/synthetic/photo-\(id).jpg",
            isPrimary: true,
            url: signedURL(timestamp: timestamp),
            thumbnailUrl: signedURL(timestamp: timestamp)
        )
    }

    private func makeSocialLocation(id: Int, photos: [LocationPhoto]) -> SocialLocation {
        SocialLocation(
            id: id,
            caption: nil,
            savedAt: nil,
            location: SocialLocationDetail(
                id: id,
                placeId: nil,
                name: "Synthetic location \(id)",
                address: nil,
                city: nil,
                state: nil,
                lat: 40.7,
                lng: -73.9,
                type: "BROLL",
                rating: nil,
                photos: photos
            )
        )
    }

    private func signedURL(timestamp: Int64) -> String {
        "https://images.example.test/photo.jpg?ik-s=test-signature&ik-t=\(timestamp)"
    }
}

@MainActor
private final class FakePhotoDataSource: LocationDetailPhotoDataSource {
    private let ownerPhotos: [DetailPhoto]
    private let publicLocations: [SocialLocation]
    private(set) var ownerLocationIDs: [Int] = []
    private(set) var publicUsernames: [String] = []

    init(
        ownerPhotos: [DetailPhoto] = [],
        publicLocations: [SocialLocation] = []
    ) {
        self.ownerPhotos = ownerPhotos
        self.publicLocations = publicLocations
    }

    func fetchOwnerPhotos(locationID: Int) async throws -> [DetailPhoto] {
        ownerLocationIDs.append(locationID)
        return ownerPhotos
    }

    func fetchPublicLocations(username: String) async throws -> [SocialLocation] {
        publicUsernames.append(username)
        return publicLocations
    }
}
