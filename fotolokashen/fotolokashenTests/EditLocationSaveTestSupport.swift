import Foundation
@testable import fotolokashen

final class PhotoSaveFixture {
    let original: Location
    var patchResult: Location
    var refreshResult: Location?
    var failedPhoto: Int?
    var failedUpdate = false
    var updateFailureMessage: String? = "PATCH failed"
    var calls: [String] = []
    var deleteLocationVersions: [Int?] = []
    var request: UpdateLocationRequest?
    var pausePatch = false
    var patchGate: CheckedContinuation<Void, Never>?
    var onPatchStarted: (@MainActor () -> Void)?
    var photoResponse: PhotosResponse?
    var fetchedLocationIDs: [Int] = []

    private enum FixtureError: Error {
        case missingPhotoResponse
    }

    init() throws {
        func location(visibility: String, version: Int, photos: String) throws -> Location {
            let json = """
            {"userSave":{"id":201,"userId":301,"locationId":101,
             "visibility":"\(visibility)","visibilityVersion":\(version),
             "location":{"id":101,"name":"Spot","lat":1,"lng":2,
             "createdAt":"2026-01-01T00:00:00Z","photos":[\(photos)]}}}
            """
            return try JSONDecoder().decode(UserSaveDetailResponse.self, from: Data(json.utf8))
                .userSave.unwrappedLocation
        }
        let first = #"{"id":9,"imagekitFilePath":"a"}"#
        let second = #"{"id":10,"imagekitFilePath":"b"}"#
        let third = #"{"id":11,"imagekitFilePath":"c"}"#
        original = try location(visibility: "following", version: 7, photos: "\(first),\(second),\(third)")
        patchResult = try location(visibility: "private", version: 8, photos: "\(first),\(second),\(third)")
        refreshResult = try location(visibility: "private", version: 8, photos: third)
    }

    func makePhotoResponse(primaryIDs: Set<Int>) throws -> PhotosResponse {
        let json = """
        {"photos":[
          {"id":11,"imagekitFilePath":"c","caption":"Target","isPrimary":\(primaryIDs.contains(11))},
          {"id":9,"imagekitFilePath":"a","caption":"Primary","isPrimary":\(primaryIDs.contains(9))},
          {"id":10,"imagekitFilePath":"b","caption":"Secondary","isPrimary":\(primaryIDs.contains(10))},
          {"id":12,"imagekitFilePath":"d","caption":"Unchanged","isPrimary":\(primaryIDs.contains(12))}
        ],"pagination":{"page":1,"limit":100,"total":4,"totalPages":1}}
        """
        return try JSONDecoder().decode(PhotosResponse.self, from: Data(json.utf8))
    }

    @MainActor
    func makeEditor(photoAdditionOperations: EditorPhotoAddModel.Operations? = nil) -> EditLocationViewModel {
        EditLocationViewModel(location: original, saveOperations: .init(
            policy: { _ in
                self.calls.append("policy")
                return .followers
            },
            update: { _, request in
                self.calls.append("patch")
                self.request = request
                if self.pausePatch {
                    await withCheckedContinuation { continuation in
                        self.patchGate = continuation
                        self.onPatchStarted?()
                    }
                }
                return self.failedUpdate ? nil : self.patchResult
            },
            deletePhoto: { id, location in
                self.calls.append("delete:\(id)")
                self.deleteLocationVersions.append(location.visibilityVersion)
                return id != self.failedPhoto
            },
            refresh: { _ in
                self.calls.append("refresh")
                return self.refreshResult
            },
            updateError: { self.failedUpdate ? self.updateFailureMessage : nil }
        ), photoAdditionOperations: photoAdditionOperations, fetchPhotos: { locationID in
            self.fetchedLocationIDs.append(locationID)
            guard let response = self.photoResponse else { throw FixtureError.missingPhotoResponse }
            return response
        })
    }
}
