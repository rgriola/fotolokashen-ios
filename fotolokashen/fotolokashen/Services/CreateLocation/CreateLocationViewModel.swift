//
//  CreateLocationViewModel.swift
//  fotolokashen
//
//  Phase 2a-4: form state + sanitization + geocoding + multi-photo save pipeline
//  for `CreateLocationView`.
//
//  Behavior parity: 1:1 extraction of `loadAddress`, `saveLocation`, and
//  `uploadRemainingPhotos` from the original view, plus the inline `stripURLs`
//  / state-abbreviation / short-zip helpers. The view continues to own
//  `PhotoPickerViewModel` (`photoViewModel`) and passes it into `save(using:)`
//  so the upload progress state remains driven by that pipeline VM.
//

import CoreLocation
import Foundation
import Observation
import SwiftUI
import UIKit

enum SiteAssessmentAvailabilityState: Equatable {
    case loading
    case available
    case unavailable
    case failed(String)
}

@Observable
@MainActor
final class CreateLocationViewModel {

    // MARK: - Published Form State

    var locationName: String = ""
    var locationType: String = "BROLL"
    var productionNotes: String = ""
    var tags: [String] = []
    var tagInput: String = ""
    var parking: String = ""
    var entryPoint: String = ""
    var access: String = ""
    var operatingHours: String = ""
    var contactPerson: String = ""
    var contactPhone: String = ""
    var permitCostText = "0.00"
    var restrictions: String = ""
    var assessmentLighting = ""
    var assessmentPower = ""
    var assessmentFacilities = ""
    var assessmentCamera = ""
    var assessmentLodging = ""
    private(set) var tagError: String?

    var productionDate: Date?
    var hasProductionDate: Bool = false
    private(set) var siteAssessmentAvailability: SiteAssessmentAvailabilityState = .loading

    var isSiteAssessmentAvailable: Bool {
        siteAssessmentAvailability == .available
    }

    // MARK: - Published Geocoding State

    var isLoadingAddress: Bool = true
    var geocodedAddressData: GeocodedAddress?
    private(set) var addressError: String?
    private(set) var selectedLocation: CLLocation?
    @ObservationIgnored private var addressRequestID = UUID()

    // MARK: - Published GPS Spread

    var spreadResult: GPSSpreadAnalyzer.SpreadResult?

    // MARK: - Published Save State

    var createdLocation: Location?
    var showingSuccess: Bool = false
    private(set) var photoUploadIncomplete = false

    // MARK: - Static / Constant

    static let nameLimit = 50
    static let productionNotesLimit = 2000
    static let shortFieldLimit = 200
    static let operatingHoursLimit = 500
    static let contactPersonLimit = 100
    static let contactPhoneLimit = 50
    static let restrictionsLimit = 2000
    static let siteAssessmentFieldLimit = 2000
    static let tagCountLimit = 20
    static let tagLengthLimit = 25

    /// ECMAScript `\s`, matching the web tag control's trim and character rules.
    private static let tagWhitespace = CharacterSet(
        charactersIn: "\t\n\u{000B}\u{000C}\r \u{00A0}\u{1680}"
            + "\u{2000}\u{2001}\u{2002}\u{2003}\u{2004}\u{2005}"
            + "\u{2006}\u{2007}\u{2008}\u{2009}\u{200A}"
            + "\u{2028}\u{2029}\u{202F}\u{205F}\u{3000}\u{FEFF}"
    )

    /// True from the first Save tap until the save finishes. Owned here (not read from
    /// the nested `locationService`) so the view re-renders and repeat taps are ignored.
    private(set) var isSaving = false

    // MARK: - Dependencies

    let photoLocation: CLLocation?
    let locationService: LocationService
    private let addressLookup: @MainActor (Double, Double) async throws -> GeocodedAddress
    private let siteAssessmentAvailabilityLookup: @MainActor () async throws -> Bool

    init(
        photoLocation: CLLocation?,
        locationService: LocationService? = nil,
        addressLookup: (@MainActor (Double, Double) async throws -> GeocodedAddress)? = nil,
        siteAssessmentAvailabilityLookup: (@MainActor () async throws -> Bool)? = nil
    ) {
        self.photoLocation = photoLocation
        self.selectedLocation = photoLocation
        // Construct inside MainActor init body to satisfy Swift 6 isolation.
        let service = locationService ?? LocationService()
        self.locationService = service
        self.addressLookup = addressLookup ?? { latitude, longitude in
            try await service.getGeocodedAddress(latitude: latitude, longitude: longitude)
        }
        self.siteAssessmentAvailabilityLookup = siteAssessmentAvailabilityLookup ?? {
            try await service.fetchSiteAssessmentAvailability()
        }
    }

    // MARK: - Drafts

    var draftForm: LocationDraftForm {
        LocationDraftForm(
            name: locationName,
            type: locationType,
            productionNotes: productionNotes,
            tags: tags,
            tagInput: tagInput,
            parking: parking,
            entryPoint: entryPoint,
            access: access,
            operatingHours: operatingHours,
            contactPerson: contactPerson,
            contactPhone: contactPhone,
            permitCostText: permitCostText,
            restrictions: restrictions,
            assessmentLighting: assessmentLighting,
            assessmentPower: assessmentPower,
            assessmentFacilities: assessmentFacilities,
            assessmentCamera: assessmentCamera,
            assessmentLodging: assessmentLodging,
            productionDate: productionDate,
            hasProductionDate: hasProductionDate,
            selectedCoordinate: selectedLocation.map(DraftCoordinate.init),
            photoCoordinate: photoLocation.map(DraftCoordinate.init),
            address: geocodedAddressData
        )
    }

    func restore(_ form: LocationDraftForm) {
        locationName = form.name
        locationType = form.type
        productionNotes = form.productionNotes
        tags = form.tags
        tagInput = form.tagInput
        parking = form.parking
        entryPoint = form.entryPoint
        access = form.access
        operatingHours = form.operatingHours
        contactPerson = form.contactPerson
        contactPhone = form.contactPhone
        permitCostText = form.permitCostText
        restrictions = form.restrictions
        assessmentLighting = form.assessmentLighting
        assessmentPower = form.assessmentPower
        assessmentFacilities = form.assessmentFacilities
        assessmentCamera = form.assessmentCamera
        assessmentLodging = form.assessmentLodging
        productionDate = form.productionDate
        hasProductionDate = form.hasProductionDate
        selectedLocation = form.selectedCoordinate?.location
        geocodedAddressData = form.address
        isLoadingAddress = form.address == nil
    }

    // MARK: - Validation

    /// True when the form has the minimum required fields and at least one photo.
    func canSave(photoCount: Int) -> Bool {
        nameValidationMessage == nil
            && !hasPendingTagInput
            && productionNotes.utf16.count <= Self.productionNotesLimit
            && textFieldsAreWithinLimits
            && permitCostIsValid
            && selectedLocation != nil
            && photoCount > 0
            && !photoUploadIncomplete
    }

    var nameValidationMessage: String? {
        if locationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "Location name is required."
        }
        let excess = locationName.utf16.count - Self.nameLimit
        guard excess > 0 else { return nil }
        let unit = excess == 1 ? "character" : "characters"
        return "\(Self.nameLimit)-character limit. (\(excess) \(unit) over)."
    }

    var hasPendingTagInput: Bool {
        !tagInput.trimmingCharacters(in: Self.tagWhitespace).isEmpty
    }

    func tagInputDidChange() {
        tagError = nil
    }

    var permitCostIsValid: Bool {
        parsedPermitCost != nil
    }

    var parsedPermitCost: Double? {
        PermitCost.parse(permitCostText)
    }

    func addTag() {
        let tag = tagInput.trimmingCharacters(in: Self.tagWhitespace)
        guard !tag.isEmpty else { return }
        if tags.contains(tag) {
            tagError = "Tags must be unique."
        } else if tags.count >= Self.tagCountLimit {
            tagError = "You can add up to \(Self.tagCountLimit) tags."
        } else if tag.utf16.count > Self.tagLengthLimit {
            tagError = "Each tag must be \(Self.tagLengthLimit) characters or fewer."
        } else if !Self.hasValidTagCharacters(tag) {
            tagError = "Tags may contain letters, numbers, spaces, and hyphens only."
        } else {
            tags.append(tag)
            tagInput = ""
            tagError = nil
        }
    }

    func removeTag(_ tag: String) {
        tags.removeAll { $0 == tag }
        tagError = nil
    }

    private var textFieldsAreWithinLimits: Bool {
        parking.utf16.count <= Self.shortFieldLimit
            && entryPoint.utf16.count <= Self.shortFieldLimit
            && access.utf16.count <= Self.shortFieldLimit
            && operatingHours.utf16.count <= Self.operatingHoursLimit
            && contactPerson.utf16.count <= Self.contactPersonLimit
            && contactPhone.utf16.count <= Self.contactPhoneLimit
            && restrictions.utf16.count <= Self.restrictionsLimit
            && (!isSiteAssessmentAvailable || assessmentFieldsAreWithinLimits)
    }

    private var assessmentFieldsAreWithinLimits: Bool {
        assessmentLighting.utf16.count <= Self.siteAssessmentFieldLimit
            && assessmentPower.utf16.count <= Self.siteAssessmentFieldLimit
            && assessmentFacilities.utf16.count <= Self.siteAssessmentFieldLimit
            && assessmentCamera.utf16.count <= Self.siteAssessmentFieldLimit
            && assessmentLodging.utf16.count <= Self.siteAssessmentFieldLimit
    }

    /// An availability failure affects assessment fields only; photo-first save
    /// validation and the rest of the create form remain usable.
    func loadSiteAssessmentAvailability() async {
        siteAssessmentAvailability = .loading
        do {
            let enabled = try await siteAssessmentAvailabilityLookup()
            try Task.checkCancellation()
            siteAssessmentAvailability = enabled ? .available : .unavailable
        } catch is CancellationError {
            siteAssessmentAvailability = .unavailable
        } catch {
            siteAssessmentAvailability = .failed(error.localizedDescription)
        }
    }

    /// Shared logistics inputs are reflected in the nested assessment without
    /// adding a second set of controls for those same values.
    private var createSiteAssessment: SiteAssessment? {
        guard isSiteAssessmentAvailable else { return nil }
        let optionalText: (String) -> String? = { value in
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        let assessment = SiteAssessment(
            lighting: optionalText(assessmentLighting),
            power: optionalText(assessmentPower),
            facilities: optionalText(assessmentFacilities),
            camera: optionalText(assessmentCamera),
            lodging: optionalText(assessmentLodging),
            parking: optionalText(parking),
            access: optionalText(access),
            entryPoint: optionalText(entryPoint),
            operatingHours: optionalText(operatingHours)
        )
        return [
            assessment.lighting, assessment.power, assessment.facilities,
            assessment.camera, assessment.lodging, assessment.parking,
            assessment.access, assessment.entryPoint, assessment.operatingHours
        ].contains(where: { $0 != nil }) ? assessment : nil
    }

    private static func hasValidTagCharacters(_ tag: String) -> Bool {
        tag.unicodeScalars.allSatisfy { scalar in
            switch scalar.value {
            case 45, 48...57, 65...90, 97...122:
                true
            default:
                tagWhitespace.contains(scalar)
            }
        }
    }

    /// Toggle handler for `hasProductionDate` — keeps `productionDate` in sync.
    func didChangeHasProductionDate(_ newValue: Bool) {
        if !newValue {
            productionDate = nil
        } else if productionDate == nil {
            productionDate = ProductionDate.today()
        }
    }

    // MARK: - GPS Spread

    /// Analyze GPS spread across the seeded photos. No-op if fewer than 2 photos.
    func analyzeSpread(photos: [PipelinePhoto]) {
        guard photos.count >= 2 else { return }
        spreadResult = GPSSpreadAnalyzer.analyze(photos: photos)
    }

    // MARK: - Geocoding

    /// Reverse-geocode the currently selected location.
    func loadAddress() async {
        guard let location = selectedLocation else {
            isLoadingAddress = false
            return
        }
        await geocode(location, requestID: addressRequestID)
    }

    /// Set the location used to create the saved location without changing the
    /// source photo's GPS/EXIF values used during photo upload.
    @discardableResult
    func selectLocation(
        coordinate: CLLocationCoordinate2D,
        address: GeocodedAddress? = nil
    ) -> Task<Void, Never>? {
        guard CLLocationCoordinate2DIsValid(coordinate),
              coordinate.latitude.isFinite,
              coordinate.longitude.isFinite else {
            addressError = "Choose a valid map location."
            return nil
        }

        let location = CLLocation(latitude: coordinate.latitude, longitude: coordinate.longitude)
        let requestID = UUID()
        addressRequestID = requestID
        selectedLocation = location
        geocodedAddressData = address
        addressError = nil
        isLoadingAddress = true
        return Task {
            await self.geocode(location, requestID: requestID)
        }
    }

    private func geocode(_ location: CLLocation, requestID: UUID) async {
        do {
            let geocoded = try await addressLookup(
                location.coordinate.latitude,
                location.coordinate.longitude
            )
            guard addressRequestID == requestID else { return }
            geocodedAddressData = geocoded
            isLoadingAddress = false
        } catch {
            guard addressRequestID == requestID else { return }
            addressError = error.localizedDescription
            #if DEBUG
            if ConfigLoader.shared.enableDebugLogging {
                dlog("CreateLocationViewModel", "Geocoding failed")
            }
            #endif
            isLoadingAddress = false
        }
    }

    // MARK: - Address Display Helpers

    /// Returns the 2-letter state abbreviation (uppercased), or nil if absent.
    /// Google returns shortName; Apple may return full name — we keep full names as-is.
    func stateAbbr(_ state: String?) -> String? {
        guard let s = state, !s.isEmpty else { return nil }
        if s.count == 2 { return s.uppercased() }
        return s
    }

    /// Strip ZIP+4 suffix and return a 5-digit ZIP, or nil.
    func shortZip(_ zip: String?) -> String? {
        guard let z = zip, !z.isEmpty else { return nil }
        let base = z.split(separator: "-").first.map(String.init) ?? z
        let digits = base.filter { $0.isNumber }
        guard digits.count >= 5 else { return digits.isEmpty ? nil : digits }
        return String(digits.prefix(5))
    }

    // MARK: - Sanitization

    /// Strips http://, https://, and www. URLs from a string. Defense-in-depth
    /// alongside the server's `sanitizeUserInput`.
    private func stripURLs(_ text: String) -> String {
        guard let regex = try? NSRegularExpression(
            pattern: #"https?://\S+|www\.\S+"#,
            options: .caseInsensitive
        ) else { return text }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: "")
            .trimmingCharacters(in: .whitespaces)
    }

    private func sanitizedName() -> String {
        stripURLs(
            locationName
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .components(separatedBy: .whitespaces)
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        )
    }

    // MARK: - Save

    /// Save the location and upload all photos.
    /// Drives `photoViewModel.isUploading` / `uploadProgress` for additional photos.
    /// Sets `createdLocation` and `showingSuccess` on success. The draft is
    /// removed as soon as the location exists so it can't be submitted twice.
    func save(using photoViewModel: PhotoPickerViewModel, draft: LocationDraftSession? = nil) async {
        guard !isSaving, canSave(photoCount: photoViewModel.photos.count) else { return }
        isSaving = true
        defer { isSaving = false }

        let name = sanitizedName()
        guard !name.isEmpty else { return }
        let notes = productionNotes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? nil : productionNotes

        #if DEBUG
        dlog("CreateLocation", "Saving location")
        #endif

        guard let location = selectedLocation else { return }

        let photos = photoViewModel.photos
        guard let firstPhoto = photos.first else { return }

        // Fall back to a coordinate-only "address" if reverse-geocoding failed.
        let geocodedAddress: GeocodedAddress
        if let existing = geocodedAddressData {
            geocodedAddress = existing
        } else {
            let coordinateString = String(
                format: "%.6f, %.6f",
                location.coordinate.latitude,
                location.coordinate.longitude
            )
            geocodedAddress = GeocodedAddress(
                placeId: "manual-\(UUID().uuidString)",
                formattedAddress: coordinateString,
                streetNumber: nil,
                street: nil,
                city: nil,
                state: nil,
                zipcode: nil
            )
        }

        draft?.submissionStarted()
        do {
            // Step 1: Create location with the first photo
            let result = try await locationService.createLocation(
                name: name,
                type: locationType,
                latitude: location.coordinate.latitude,
                longitude: location.coordinate.longitude,
                geocodedAddress: geocodedAddress,
                photo: firstPhoto.originalImage,
                photoLocation: photoLocation,
                photoExif: firstPhoto.exifMetadata,
                productionDate: hasProductionDate ? productionDate : nil,
                productionNotes: notes,
                tags: tags.isEmpty ? nil : tags,
                parking: parking,
                entryPoint: entryPoint,
                access: access,
                operatingHours: operatingHours,
                contactPerson: contactPerson,
                contactPhone: contactPhone,
                permitCost: parsedPermitCost,
                restrictions: restrictions,
                siteAssessment: createSiteAssessment,
                siteAssessmentEnabled: isSiteAssessmentAvailable
            )

            let createdLoc = result.location
            createdLocation = createdLoc
            draft?.finish()
            var uploadFailed = result.photoUploadFailed

            // Step 2: Upload remaining photos (2..N) using the pipeline VM's progress state.
            if photos.count > 1 {
                let remainingPhotos = Array(photos.dropFirst())
                let remainingFailed = await uploadRemainingPhotos(
                    remainingPhotos,
                    locationId: createdLoc.id,
                    location: photoLocation,
                    photoViewModel: photoViewModel
                )
                uploadFailed = uploadFailed || remainingFailed
            }

            if uploadFailed {
                photoUploadIncomplete = true
                return
            }
            #if DEBUG
            dlog("CreateLocation", "Location created")
            #endif

            showingSuccess = true
        } catch {
            draft?.submissionFailed(error)
            #if DEBUG
            dlog("CreateLocation", "Location creation failed")
            #endif
            ErrorPresenter.shared.present(
                message: "Couldn't create location: \(error.localizedDescription)"
            )
        }
    }

    /// Upload remaining photos sequentially, updating `photoViewModel.uploadProgress`.
    private func uploadRemainingPhotos(
        _ photos: [PipelinePhoto],
        locationId: Int,
        location: CLLocation?,
        photoViewModel: PhotoPickerViewModel
    ) async -> Bool {
        photoViewModel.isUploading = true
        photoViewModel.uploadProgress = 0.0
        defer { photoViewModel.isUploading = false }

        let uploader = PhotoUploadService()
        var uploadFailed = false
        let total = Double(photos.count)

        for (index, pipelinePhoto) in photos.enumerated() {
            do {
                _ = try await uploader.uploadPhoto(
                    image: pipelinePhoto.originalImage,
                    locationId: locationId,
                    location: location,
                    caption: pipelinePhoto.caption,
                    exifMetadata: pipelinePhoto.exifMetadata
                )
                photoViewModel.uploadProgress = Double(index + 1) / total

                #if DEBUG
                dlog("CreateLocation", "Photo upload completed")
                #endif
            } catch {
                uploadFailed = true
                #if DEBUG
                dlog("CreateLocation", "Photo upload failed")
                #endif
                // Continue with remaining photos
            }
        }

        return uploadFailed
    }
}
