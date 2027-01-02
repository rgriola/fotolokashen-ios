//
//  LocationDraftContent.swift
//  fotolokashen
//
//  Codable snapshot of an unsaved Create Location form.
//

import CoreLocation
import Foundation

nonisolated struct DraftCoordinate: Codable, Equatable {
    var latitude: Double
    var longitude: Double
    var altitude: Double

    init(_ location: CLLocation) {
        latitude = location.coordinate.latitude
        longitude = location.coordinate.longitude
        altitude = location.altitude
    }

    var location: CLLocation {
        CLLocation(
            coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude),
            altitude: altitude,
            horizontalAccuracy: 0,
            verticalAccuracy: 0,
            timestamp: Date()
        )
    }
}

nonisolated struct LocationDraftForm: Codable, Equatable {
    var name = ""
    var type = "BROLL"
    var productionNotes = ""
    var tags: [String] = []
    var tagInput = ""
    var parking = ""
    var entryPoint = ""
    var access = ""
    var operatingHours = ""
    var contactPerson = ""
    var contactPhone = ""
    var permitCostText = "0.00"
    var restrictions = ""
    var assessmentLighting = ""
    var assessmentPower = ""
    var assessmentFacilities = ""
    var assessmentCamera = ""
    var assessmentLodging = ""
    var productionDate: Date?
    var hasProductionDate = false
    var selectedCoordinate: DraftCoordinate?
    var photoCoordinate: DraftCoordinate?
    var address: GeocodedAddress?

    var displayTitle: String {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        let fallback = address?.formattedAddress.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return fallback.isEmpty ? "Title TBD" : fallback
    }

    /// True when the user typed or chose something worth keeping without photos.
    var hasUserInput: Bool {
        let text = [
            name, productionNotes, tagInput, parking, entryPoint, access, operatingHours,
            contactPerson, contactPhone, restrictions, assessmentLighting, assessmentPower,
            assessmentFacilities, assessmentCamera, assessmentLodging
        ]
        return text.contains { !$0.isEmpty } || !tags.isEmpty || hasProductionDate
            || permitCostText != "0.00" || type != "BROLL"
    }
}

/// Proof that a photo's file reached storage, kept until it is attached.
nonisolated struct UploadReceipt: Codable, Equatable {
    var upload: SecureUploadDetails
    var stagedAt: Date
}

nonisolated struct LocationDraftPhoto: Codable, Equatable, Identifiable {
    let id: UUID
    var source: PhotoSource
    var exif: EXIFMetadata?
    var caption: String?
    var receipt: UploadReceipt?
}

extension LocationDraftPhoto {
    init(_ photo: PipelinePhoto) {
        self.init(id: photo.id, source: photo.source, exif: photo.exifMetadata, caption: photo.caption)
    }
}

nonisolated struct LocationDraftContent: Codable, Equatable {
    var form: LocationDraftForm
    var photos: [LocationDraftPhoto]
    /// Set once the location exists; `photos` then holds only unconfirmed uploads.
    var uploadLocationId: Int?

    var isWorthKeeping: Bool {
        !photos.isEmpty || form.hasUserInput
    }
}
