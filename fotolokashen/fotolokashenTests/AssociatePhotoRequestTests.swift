import CoreLocation
@testable import fotolokashen
import XCTest

/// Verifies the JSON body sent to POST /api/locations/{id}/photos preserves
/// EXIF metadata and keeps the CLLocation-first GPS fallback behaviour.
final class AssociatePhotoRequestTests: XCTestCase {

    private static let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    private static let baseKeys: Set<String> = ["fileId", "filePath", "url", "thumbnailUrl", "width", "height", "caption"]
    private static let gpsKeys: Set<String> = ["gpsLatitude", "gpsLongitude", "gpsAltitude"]
    private static let exifKeys: Set<String> = [
        "dateTaken", "cameraMake", "cameraModel", "lensMake", "lensModel", "iso",
        "focalLength", "aperture", "shutterSpeed", "exposureMode", "whiteBalance",
        "flash", "orientation", "colorSpace"
    ]

    private func fullExif() -> EXIFMetadata {
        var exif = EXIFMetadata()
        exif.latitude = 10.5
        exif.longitude = -20.25
        exif.altitude = 30.0
        exif.cameraMake = "Apple"
        exif.cameraModel = "iPhone 16 Pro"
        exif.lensMake = "Apple"
        exif.lensModel = "Main Camera"
        exif.iso = 125
        exif.focalLength = "6.8mm"
        exif.aperture = "f/1.8"
        exif.shutterSpeed = "1/120"
        exif.exposureMode = "Auto"
        exif.whiteBalance = "Auto"
        exif.flash = "Off"
        exif.colorSpace = "sRGB"
        exif.orientation = 6
        exif.dateTaken = Self.fixedDate
        return exif
    }

    private func makeRequest(location: CLLocation?, exif: EXIFMetadata?) -> AssociatePhotoRequest {
        AssociatePhotoRequest.make(
            upload: SecureUploadDetails(
                fileId: "file-1",
                filePath: "/photos/file-1.jpg",
                url: "https://cdn.example.com/file-1.jpg",
                thumbnailUrl: "https://cdn.example.com/file-1-thumb.jpg",
                width: 4032,
                height: 3024
            ),
            caption: "Caption",
            location: location,
            exif: exif
        )
    }

    private func encode(_ request: AssociatePhotoRequest) throws -> [String: Any] {
        let data = try JSONEncoder().encode(request)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func sampleLocation() -> CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: 1.25, longitude: 2.5),
            altitude: 99.0,
            horizontalAccuracy: 5,
            verticalAccuracy: 5,
            timestamp: Self.fixedDate
        )
    }

    func testFullExifEncodesAllFieldsAndFallsBackToExifGPS() throws {
        let json = try encode(makeRequest(location: nil, exif: fullExif()))

        XCTAssertEqual(json["dateTaken"] as? String, ISO8601DateFormatter().string(from: Self.fixedDate))
        XCTAssertEqual(json["cameraMake"] as? String, "Apple")
        XCTAssertEqual(json["cameraModel"] as? String, "iPhone 16 Pro")
        XCTAssertEqual(json["lensMake"] as? String, "Apple")
        XCTAssertEqual(json["lensModel"] as? String, "Main Camera")
        XCTAssertEqual(json["iso"] as? Int, 125)
        XCTAssertEqual(json["focalLength"] as? String, "6.8mm")
        XCTAssertEqual(json["aperture"] as? String, "f/1.8")
        XCTAssertEqual(json["shutterSpeed"] as? String, "1/120")
        XCTAssertEqual(json["exposureMode"] as? String, "Auto")
        XCTAssertEqual(json["whiteBalance"] as? String, "Auto")
        XCTAssertEqual(json["flash"] as? String, "Off")
        XCTAssertEqual(json["orientation"] as? Int, 6)
        XCTAssertEqual(json["colorSpace"] as? String, "sRGB")

        XCTAssertEqual(json["gpsLatitude"] as? Double, 10.5)
        XCTAssertEqual(json["gpsLongitude"] as? Double, -20.25)
        XCTAssertEqual(json["gpsAltitude"] as? Double, 30.0)
        XCTAssertEqual(Set(json.keys), Self.baseKeys.union(Self.gpsKeys).union(Self.exifKeys))
    }

    func testCLLocationGPSWinsOverExifGPS() throws {
        let json = try encode(makeRequest(location: sampleLocation(), exif: fullExif()))

        XCTAssertEqual(json["gpsLatitude"] as? Double, 1.25)
        XCTAssertEqual(json["gpsLongitude"] as? Double, 2.5)
        XCTAssertEqual(json["gpsAltitude"] as? Double, 99.0)
        XCTAssertEqual(json["cameraMake"] as? String, "Apple")
        XCTAssertEqual(json["cameraModel"] as? String, "iPhone 16 Pro")
        XCTAssertEqual(json["iso"] as? Int, 125)
    }

    func testNilExifWithLocationOmitsExifKeys() throws {
        let json = try encode(makeRequest(location: sampleLocation(), exif: nil))

        XCTAssertEqual(Set(json.keys), Self.baseKeys.union(Self.gpsKeys))
        XCTAssertEqual(json["gpsLatitude"] as? Double, 1.25)
    }

    func testNilExifAndNilLocationOmitsGPSAndExifKeys() throws {
        let json = try encode(makeRequest(location: nil, exif: nil))

        XCTAssertEqual(Set(json.keys), Self.baseKeys)
    }
}
