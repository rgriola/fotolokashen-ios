import Foundation
import SwiftData
import Testing
@testable import fotolokashen

@Suite("Signed location photo URLs", .serialized)
struct SignedLocationPhotoURLTests {
    private let timestamp: Int64 = 2_000_000_000

    @Test("Accepts HTTPS URLs with a nonempty signature and integer timestamp")
    func acceptsValidSignedURL() throws {
        let value = signedURL(timestamp: timestamp)
        let now = Date(timeIntervalSince1970: TimeInterval(timestamp))
        let expectedExpiry = Date(timeIntervalSince1970: TimeInterval(timestamp + 3_600))

        let url = try #require(SignedLocationPhotoURL.validatedURL(from: value, now: now))

        #expect(url.absoluteString == value)
        #expect(SignedLocationPhotoURL.expirationDate(for: value) == expectedExpiry)
    }

    @Test("Rejects a signed URL at its expiration boundary")
    func rejectsExpiredSignedURL() {
        let value = signedURL(timestamp: timestamp)
        let expiry = Date(timeIntervalSince1970: TimeInterval(timestamp + 3_600))

        #expect(SignedLocationPhotoURL.validatedURL(from: value, now: expiry) == nil)
    }

    @Test("Rejects unsigned, malformed, and non-HTTPS URLs", arguments: [
        "https://images.example.test/photo.jpg",
        "https://images.example.test/photo.jpg?ik-s=&ik-t=2000000000",
        "https://images.example.test/photo.jpg?ik-s=%20%20&ik-t=2000000000",
        "https://images.example.test/photo.jpg?ik-s=sig&ik-t=not-an-integer",
        "https://images.example.test/photo.jpg?ik-s=sig&ik-t=2000000000&ik-t=2000000001",
        "https://images.example.test/photo.jpg?ik-s=sig&ik-s=other&ik-t=2000000000",
        "http://images.example.test/photo.jpg?ik-s=sig&ik-t=2000000000",
        "https:///photo.jpg?ik-s=sig&ik-t=2000000000",
        "not a URL"
    ])
    func rejectsInvalidSignedURL(_ value: String) {
        let now = Date(timeIntervalSince1970: TimeInterval(timestamp))

        #expect(SignedLocationPhotoURL.validatedURL(from: value, now: now) == nil)
    }

    @Test("Location photo URL accessors never synthesize URLs from the ImageKit path")
    func accessorsDoNotConstructURLsFromPath() throws {
        let photo = LocationPhoto(
            id: 11,
            imagekitFilePath: "/private/path/photo.jpg",
            isPrimary: true,
            url: "http://images.example.test/original.jpg?ik-s=sig&ik-t=2000000000",
            thumbnailUrl: "https://images.example.test/thumb.jpg",
            sizes: PhotoSizes(
                thumbnail: "https://images.example.test/thumb.jpg?ik-s=sig&ik-t=bad",
                card: "http://images.example.test/card.jpg?ik-s=sig&ik-t=2000000000",
                gallery: nil,
                full: "https://images.example.test/full.jpg?ik-t=2000000000"
            )
        )

        #expect(photo.thumbnailURL == nil)
        #expect(photo.cardURL == nil)
        #expect(photo.galleryURL == nil)
        #expect(photo.fullURL == nil)
    }

    @Test("Backward-decodes a location photo with URL and sizes fields omitted")
    func decodesLegacyPhotoWithoutURLFields() throws {
        let data = Data(
            #"{"id":12,"imagekitFilePath":"/private/path/legacy.jpg","isPrimary":true}"#.utf8
        )
        let photo = try JSONDecoder().decode(LocationPhoto.self, from: data)

        #expect(photo.url == nil)
        #expect(photo.thumbnailUrl == nil)
        #expect(photo.sizes == nil)
        #expect(photo.thumbnailURL == nil)
        #expect(photo.cardURL == nil)
        #expect(photo.galleryURL == nil)
        #expect(photo.fullURL == nil)
    }

    @Test("Cached photo expiration follows the earliest signed URL timestamp")
    @MainActor
    func cachedPhotoExpirationUsesURLTimestamp() throws {
        let laterTimestamp = timestamp + 500
        let cached = makeCachedPhoto(
            id: -20_261_203,
            url: signedURL(timestamp: laterTimestamp),
            thumbnailURL: signedURL(timestamp: timestamp)
        )
        let expectedExpiry = Date(timeIntervalSince1970: TimeInterval(timestamp + 3_600))

        #expect(cached.expirationDate == expectedExpiry)
        #expect(!cached.isExpired)
    }

    @Test("Legacy unsigned cached URLs are expired without a signed expiry")
    @MainActor
    func legacyUnsignedCachedURLsAreExpired() throws {
        let cached = makeCachedPhoto(
            id: -20_261_204,
            url: "https://images.example.test/legacy.jpg",
            thumbnailURL: "https://images.example.test/legacy-thumb.jpg"
        )

        #expect(cached.expirationDate == nil)
        #expect(cached.isExpired)
    }

    @Test("Cached photo fetch excludes photos with expired signed URLs")
    @MainActor
    func cachedPhotoFetchExcludesExpiredURLs() throws {
        let manager = DataManager.shared
        let photoID = -20_261_208
        let locationID = -20_261_209
        try removePhotoFixture(id: photoID, from: manager)
        defer {
            #expect(throws: Never.self) {
                try removePhotoFixture(id: photoID, from: manager)
            }
        }

        let expired = makeCachedPhoto(
            id: photoID,
            locationId: locationID,
            url: signedURL(timestamp: 1_000_000),
            thumbnailURL: signedURL(timestamp: 1_000_000)
        )
        try manager.savePhoto(expired.toPhoto(), locationId: locationID)

        #expect(try manager.fetchPhotos(for: locationID).allSatisfy { $0.id != photoID })
    }

    @Test("Saving an existing cached photo replaces its signed URLs and expiry")
    @MainActor
    func updatingCachedPhotoReplacesURLAndTimestamp() throws {
        let manager = DataManager.shared
        let photoID = -20_261_205
        let locationID = -20_261_206
        try removePhotoFixture(id: photoID, from: manager)
        defer {
            #expect(throws: Never.self) {
                try removePhotoFixture(id: photoID, from: manager)
            }
        }

        let original = makeCachedPhoto(
            id: photoID,
            locationId: locationID,
            url: signedURL(timestamp: timestamp),
            thumbnailURL: signedURL(timestamp: timestamp)
        )
        try manager.savePhoto(original.toPhoto(), locationId: locationID)

        let updatedTimestamp = timestamp + 10_000
        let update = makeCachedPhoto(
            id: photoID,
            locationId: locationID,
            url: signedURL(timestamp: updatedTimestamp),
            thumbnailURL: signedURL(timestamp: updatedTimestamp)
        )
        try manager.savePhoto(update.toPhoto(), locationId: locationID)

        let saved = try #require(try manager.fetchPhotos(for: locationID).first { $0.id == photoID })
        let expectedExpiry = Date(timeIntervalSince1970: TimeInterval(updatedTimestamp + 3_600))
        #expect(saved.url == update.url)
        #expect(saved.thumbnailUrl == update.thumbnailUrl)
        #expect(saved.expirationDate == expectedExpiry)
    }

    private func signedURL(timestamp: Int64) -> String {
        "https://images.example.test/photo.jpg?ik-s=test-signature&ik-t=\(timestamp)"
    }

    @MainActor
    private func makeCachedPhoto(
        id: Int,
        locationId: Int = -20_261_207,
        url: String,
        thumbnailURL: String
    ) -> CachedPhoto {
        CachedPhoto(
            id: id,
            imagekitFilePath: "/private/path/\(id).jpg",
            url: url,
            thumbnailUrl: thumbnailURL,
            uploadedAt: "2026-12-03T00:00:00Z",
            locationId: locationId
        )
    }

    @MainActor
    private func removePhotoFixture(
        id: Int,
        from manager: DataManager
    ) throws {
        let predicate = #Predicate<CachedPhoto> { $0.id == id }
        let descriptor = FetchDescriptor<CachedPhoto>(predicate: predicate)
        let matchingPhotos = try manager.modelContext.fetch(descriptor)
        for photo in matchingPhotos {
            manager.modelContext.delete(photo)
        }
        try manager.modelContext.save()
    }
}
