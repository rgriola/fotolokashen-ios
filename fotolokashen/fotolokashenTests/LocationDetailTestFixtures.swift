@testable import fotolokashen
import Foundation
import Testing

protocol LocationDetailTestFixtures {}

extension LocationDetailTestFixtures {
    func publicLocationProjection(
        id: Int,
        contactPerson: String?,
        contactPhone: String?,
        contacts: [[String: String]]
    ) throws -> PublicLocationReadProjection {
        var payload: [String: Any] = ["id": id, "contacts": contacts]
        if let contactPerson {
            payload["contactPerson"] = contactPerson
        } else {
            payload["contactPerson"] = NSNull()
        }
        if let contactPhone {
            payload["contactPhone"] = contactPhone
        } else {
            payload["contactPhone"] = NSNull()
        }
        return try JSONDecoder().decode(
            PublicLocationReadProjection.self,
            from: JSONSerialization.data(withJSONObject: payload)
        )
    }

    func decodedLocation(
        id: Int,
        contactPerson: Any?,
        contactPhone: Any?,
        assessment: [String: String]?,
        userSaveID: Int? = nil,
        extra: [String: Any] = [:]
    ) throws -> Location {
        var payload: [String: Any] = [
            "id": id,
            "name": "Authorized detail",
            "address": "1 Test Way",
            "lat": 40.7,
            "lng": -73.9,
            "type": "BROLL",
            "createdAt": "2026-12-03T00:00:00Z"
        ]
        if let contactPerson { payload["contactPerson"] = contactPerson }
        if let contactPhone { payload["contactPhone"] = contactPhone }
        if let assessment { payload["siteAssessment"] = assessment }
        if let userSaveID { payload["userSaveId"] = userSaveID }
        payload.merge(extra) { _, newValue in newValue }
        let data = try JSONSerialization.data(withJSONObject: payload)
        return try JSONDecoder().decode(Location.self, from: data)
    }

    func expectedLocalizedTimestamp(_ value: String) -> String? {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = parser.date(from: value) ?? {
            parser.formatOptions = [.withInternetDateTime]
            return parser.date(from: value)
        }()
        guard let date else { return nil }
        return DateFormatter.localizedString(from: date, dateStyle: .medium, timeStyle: .short)
    }

    @MainActor
    func makeLocation(id: Int, saveID: Int? = nil) -> Location {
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

    func makeDetailPhoto(id: Int, timestamp: Int64) -> DetailPhoto {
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

    func makeLocationPhoto(id: Int, timestamp: Int64) -> LocationPhoto {
        LocationPhoto(
            id: id,
            imagekitFilePath: "/synthetic/photo-\(id).jpg",
            isPrimary: true,
            url: signedURL(timestamp: timestamp),
            thumbnailUrl: signedURL(timestamp: timestamp)
        )
    }

    func makeSocialLocation(id: Int, photos: [LocationPhoto]) -> SocialLocation {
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

    func signedURL(timestamp: Int64) -> String {
        "https://images.example.test/photo.jpg?ik-s=test-signature&ik-t=\(timestamp)"
    }
}

enum RecoveryTestError: Error {
    case refreshFailed
}

actor DetailReadGate {
    private let response: UserSaveDetailResponse
    private var started = false
    private var startedWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?
    private(set) var callCount = 0

    init(response: UserSaveDetailResponse) {
        self.response = response
    }

    func load() async -> UserSaveDetailResponse {
        callCount += 1
        if callCount > 1 { return response }
        started = true
        startedWaiter?.resume()
        startedWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
        return response
    }

    func waitUntilStarted() async {
        if started { return }
        await withCheckedContinuation { startedWaiter = $0 }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

@MainActor
final class FakePhotoDataSource: LocationDetailPhotoDataSource {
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

@MainActor
final class FakeReadOnlyProjectionLoader: ReadOnlyLocationProjectionLoading {
    let response: ReadOnlyLocationProjectionResponse
    private(set) var locationIDs: [Int] = []
    private(set) var saverIDs: [Int?] = []
    private(set) var sources: [ReadOnlyLocationSource] = []

    init(response: ReadOnlyLocationProjectionResponse) { self.response = response }

    func load(
        locationID: Int, saverID: Int?, source: ReadOnlyLocationSource
    ) async throws -> ReadOnlyLocationProjectionResponse {
        locationIDs.append(locationID)
        saverIDs.append(saverID)
        sources.append(source)
        return response
    }
}

@MainActor
final class DelayedReadOnlyProjectionLoader: ReadOnlyLocationProjectionLoading {
    private(set) var callCount = 0
    private var startedWaiter: CheckedContinuation<Void, Never>?
    private var releaseWaiter: CheckedContinuation<Void, Never>?

    func load(
        locationID: Int, saverID: Int?, source: ReadOnlyLocationSource
    ) async throws -> ReadOnlyLocationProjectionResponse {
        callCount += 1
        startedWaiter?.resume()
        startedWaiter = nil
        await withCheckedContinuation { releaseWaiter = $0 }
        return .init(publicLocation: nil, siteAssessment: SiteAssessment(lighting: "Delayed"))
    }

    func waitUntilStarted() async {
        if callCount > 0 { return }
        await withCheckedContinuation { startedWaiter = $0 }
    }

    func release() {
        releaseWaiter?.resume()
        releaseWaiter = nil
    }
}

@MainActor
final class ProjectionTestAuth: TokenRefreshing {
    private var context = AuthRequestContext(session: UUID(), consentRevision: UUID())
    var allowed = true
    func rotate() { context = AuthRequestContext(session: UUID(), consentRevision: UUID()) }
    func requestContext() -> AuthRequestContext { context }
    func isCurrentSession(_ context: AuthRequestContext) -> Bool { context.session == self.context.session }
    func isProtectedWorkAllowed(_ context: AuthRequestContext) -> Bool {
        allowed && isCurrentSession(context) && context.consentRevision == self.context.consentRevision
    }
    func refreshAccessTokenForRetry(staleAccessToken: String?) async throws {}
    func requireLegalConsent(for context: AuthRequestContext) {}
    func handleRejectedRefresh(_ error: Error, context: AuthRequestContext, staleAccessToken: String?) {}
}
