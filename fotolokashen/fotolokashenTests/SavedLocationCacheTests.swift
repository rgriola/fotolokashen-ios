@testable import fotolokashen
import Foundation
import Kingfisher
import UIKit
import XCTest

@MainActor
final class SavedLocationCacheTests: XCTestCase {
    private var directory: URL!

    override func setUp() async throws {
        directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try FileManager.default.removeItem(at: directory)
    }

    private func location(_ id: Int) -> Location {
        var location = Location(
            id: id, name: "Saved spot", address: "123 Test St", latitude: 1, longitude: 2,
            type: "test", placeId: nil, createdAt: "2027-01-01T00:00:00Z",
            photosCount: nil, thumbnailUrl: nil
        )
        location.userSaveId = 10
        location.caption = "Owner's notes"
        location.tags = ["quiet"]
        location.photos = [LocationPhoto(id: 5, imagekitFilePath: "/photo.jpg", isPrimary: true,
                                        url: "https://example.test/photo.jpg?ik-s=old&ik-t=1")]
        return location
    }

    func testFullProjectionSurvivesStoreReopeningAndIsOwnerScoped() throws {
        try SavedLocationCache(directory: directory).save([location(1)], ownerId: 1)
        let reopened = SavedLocationCache(directory: directory)
        let restored = try XCTUnwrap(reopened.load(ownerId: 1))
        XCTAssertEqual(restored.locations.first?.caption, "Owner's notes")
        XCTAssertEqual(restored.locations.first?.tags, ["quiet"])
        XCTAssertEqual(restored.locations.first?.photos?.first?.imagekitFilePath, "/photo.jpg")
        XCTAssertEqual(restored.locations.first?.userSaveId, 10)
        XCTAssertNil(try reopened.load(ownerId: 2))
    }

    func testOwnerSwitchAndLogoutNeverOverwritePreviousSnapshot() throws {
        let cache = SavedLocationCache(directory: directory)
        try cache.save([location(1)], ownerId: 1)
        try cache.save([location(2)], ownerId: 2)
        let repository = LocationRepository(cache: cache)
        repository.activateOwner(1)
        XCTAssertEqual(repository.locations.map(\.id), [1])
        repository.activateOwner(2)
        XCTAssertEqual(repository.locations.map(\.id), [2])
        repository.clear()
        XCTAssertTrue(repository.locations.isEmpty)
        repository.activateOwner(1)
        XCTAssertEqual(repository.locations.map(\.id), [1])
    }

    func testSuccessfulEmptyRefreshAndLocalRemovalPersist() throws {
        let cache = SavedLocationCache(directory: directory)
        try cache.save([location(1)], ownerId: 1)
        let repository = LocationRepository(cache: cache)
        repository.activateOwner(1)
        repository.removeLocation(id: 1)
        XCTAssertEqual(try cache.load(ownerId: 1)?.locations.count, 0)
        repository.addLocation(location(2))
        repository.applyRefreshedLocations([], since: repository.visibilitySnapshot())
        XCTAssertEqual(try cache.load(ownerId: 1)?.locations.count, 0)
    }

    func testAccountDeletionOnlyPurgesThatOwner() throws {
        let cache = SavedLocationCache(directory: directory)
        try cache.save([location(1)], ownerId: 1)
        try cache.save([location(2)], ownerId: 2)
        try cache.delete(ownerId: 1)
        XCTAssertNil(try cache.load(ownerId: 1))
        XCTAssertEqual(try cache.load(ownerId: 2)?.locations.map(\.id), [2])
    }

    func testRotatingSignaturesKeepCacheKeyButTransformationsDoNot() throws {
        let first = try XCTUnwrap(URL(string: "https://example.test/p.jpg?tr=w-400&ik-s=old&ik-t=1"))
        let refreshed = try XCTUnwrap(URL(string: "https://example.test/p.jpg?tr=w-400&ik-s=new&ik-t=200"))
        let full = try XCTUnwrap(URL(string: "https://example.test/p.jpg?tr=w-1600&ik-s=new&ik-t=200"))
        XCTAssertEqual(OwnerPhotoCache.key(first), OwnerPhotoCache.key(refreshed))
        XCTAssertNotEqual(OwnerPhotoCache.key(first), OwnerPhotoCache.key(full))
        XCTAssertFalse(OwnerPhotoCache.key(first).contains("ik-s"))
    }

    func testDownloadedPhotoIsFoundOnDiskWithExpiredSignatureAndNotByAnotherOwner() async throws {
        let owner = -987654
        let otherOwner = -987655
        await OwnerPhotoCache.delete(ownerId: owner)
        await OwnerPhotoCache.delete(ownerId: otherOwner)
        let url = try XCTUnwrap(URL(string: "https://example.test/unique.jpg?ik-s=old&ik-t=1"))
        let cache = OwnerPhotoCache.cache(ownerId: owner)
        let image = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image {
            $0.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }

        func testOfflineLaunchOnlyReadsTheAccountBoundToCurrentCredentials() throws {
            var token: String? = "first-session"
            let cache = SavedLocationCache(directory: directory, refreshToken: { token })
            try cache.save([location(1)], ownerId: 1)
            XCTAssertEqual(try cache.offlineOwner(), 1)
            token = "second-session"
            XCTAssertNil(try cache.offlineOwner())
            try cache.save([location(2)], ownerId: 2)
            XCTAssertEqual(try cache.offlineOwner(), 2)
            token = nil
            XCTAssertNil(try cache.offlineOwner())
        }
        await withCheckedContinuation { continuation in
            cache.store(image, forKey: OwnerPhotoCache.key(url)) { _ in continuation.resume() }
        }
        cache.clearMemoryCache()
        XCTAssertEqual(OwnerPhotoCache.offlineURL([url.absoluteString], ownerId: owner), url)
        XCTAssertNil(OwnerPhotoCache.offlineURL([url.absoluteString], ownerId: otherOwner))
        await OwnerPhotoCache.delete(ownerId: owner)
        XCTAssertNil(OwnerPhotoCache.offlineURL([url.absoluteString], ownerId: owner))
        await OwnerPhotoCache.delete(ownerId: otherOwner)
    }
}
