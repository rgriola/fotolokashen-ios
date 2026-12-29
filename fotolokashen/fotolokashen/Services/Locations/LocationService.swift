import CoreLocation
import Foundation
import Observation
import OSLog
import UIKit

private nonisolated struct SiteAssessmentAvailabilityResponse: Decodable {
    let siteAssessmentEnabled: Bool
}

/// Social saver IDs are user IDs, not user-save IDs.
nonisolated enum SiteAssessmentSource: Sendable {
    case saved
    case publicLocation(saverID: Int)
    case friend(saverID: Int)
}

nonisolated enum SiteAssessmentAccessError: LocalizedError {
    case invalidLocationID
    case invalidSaverID

    var errorDescription: String? {
        switch self {
        case .invalidLocationID: "Invalid location identifier."
        case .invalidSaverID: "Invalid location saver identifier."
        }
    }
}

/// A null assessment may be absent or redacted; it does not prove access.
/// Snapshots are read projections, not change-only PATCH bodies.
nonisolated struct SocialAssessmentSnapshot: Decodable, Sendable {
    let siteAssessment: SiteAssessment?

    private enum CodingKeys: String, CodingKey { case siteAssessment }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        siteAssessment = try container.decode(ValidatedSiteAssessment?.self, forKey: .siteAssessment)?.value
    }
}

nonisolated struct SavedAssessmentSnapshot: Decodable, Sendable {
    let siteAssessment: SiteAssessment?
    let contactPerson: String?
    let contactPhone: String?
    let entryPoint: String?
    let parking: String?
    let access: String?
    let operatingHours: String?

    private enum CodingKeys: String, CodingKey {
        case siteAssessment, contactPerson, contactPhone, entryPoint, parking, access, operatingHours
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        siteAssessment = try container.decode(ValidatedSiteAssessment?.self, forKey: .siteAssessment)?.value
        contactPerson = try container.decode(String?.self, forKey: .contactPerson)
        contactPhone = try container.decode(String?.self, forKey: .contactPhone)
        entryPoint = try container.decode(String?.self, forKey: .entryPoint)
        parking = try container.decode(String?.self, forKey: .parking)
        access = try container.decode(String?.self, forKey: .access)
        operatingHours = try container.decode(String?.self, forKey: .operatingHours)
    }
}

nonisolated enum SiteAssessmentAccessSnapshot: Sendable {
    case saved(SavedAssessmentSnapshot)
    case social(SocialAssessmentSnapshot)
}

private nonisolated struct ValidatedSiteAssessment: Decodable {
    let value: SiteAssessment

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case lighting, power, facilities, camera, parking, lodging, access, entryPoint, operatingHours
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        for key in CodingKeys.allCases {
            _ = try container.decode(String?.self, forKey: key)
        }
        value = try SiteAssessment(from: decoder)
    }
}

/// Service for managing locations (CRUD operations)
@Observable
@MainActor
final class LocationService {
    
    // MARK: - Singleton
    
    static let shared = LocationService()
    
    // MARK: - Observable Properties
    
    var isLoading = false
    
    // MARK: - Properties
    
    private let apiClient: APIClient
    private let photoUploadService = PhotoUploadService()
    private let config = ConfigLoader.shared
    private let geocodingService = GeocodingService.shared

    init(apiClient: APIClient = .shared) {
        self.apiClient = apiClient
    }
    
    // MARK: - Geocoding (delegates to GeocodingService)
    
    /// Get address from coordinates
    func getAddress(latitude: Double, longitude: Double) async throws -> String {
        try await geocodingService.getAddress(latitude: latitude, longitude: longitude)
    }
    
    /// Get full geocoded address data from coordinates
    func getGeocodedAddress(latitude: Double, longitude: Double) async throws -> GeocodedAddress {
        try await geocodingService.getGeocodedAddress(latitude: latitude, longitude: longitude)
    }
    
    // MARK: - Create Location
    
    /// Create a new location with photo using geocoded address data
    func createLocation(
        name: String,
        type: String,
        latitude: Double,
        longitude: Double,
        geocodedAddress: GeocodedAddress,
        photo: UIImage,
        photoLocation: CLLocation?,
        photoExif: EXIFMetadata? = nil,
        details: String? = nil,          // Location details (free-text from iOS form)
        productionDate: Date? = nil,     // Optional production/filming date
        productionNotes: String? = nil,
        tags: [String]? = nil,
        indoorOutdoor: String? = nil,
        parking: String? = nil,
        entryPoint: String? = nil,
        access: String? = nil,
        operatingHours: String? = nil,
        contactPerson: String? = nil,
        contactPhone: String? = nil,
        permitRequired: Bool? = nil,
        permitCost: Double? = nil,
        restrictions: String? = nil,
        siteAssessment: SiteAssessment? = nil,
        siteAssessmentEnabled: Bool = false
    ) async throws -> (location: Location, photoUploadFailed: Bool) {
        isLoading = true
        
        do {
            #if DEBUG
            Log.debug("Creating location", logger: Log.locations)
            #endif

            // Step 1: Create location with full address data
            let createRequest = Self.makeCreateRequest(
                name: name,
                type: type,
                latitude: latitude,
                longitude: longitude,
                geocodedAddress: geocodedAddress,
                details: details,
                productionDate: productionDate,
                productionNotes: productionNotes,
                tags: tags,
                indoorOutdoor: indoorOutdoor,
                parking: parking,
                entryPoint: entryPoint,
                access: access,
                operatingHours: operatingHours,
                contactPerson: contactPerson,
                contactPhone: contactPhone,
                permitRequired: permitRequired,
                permitCost: permitCost,
                restrictions: restrictions,
                siteAssessment: siteAssessment,
                siteAssessmentEnabled: siteAssessmentEnabled
            )
            
            let response: CreateLocationResponse = try await apiClient.post(
                "/api/locations",
                body: createRequest
            )
            
            var location = response.userSave.unwrappedLocation
            let userSaveId = response.userSave.id  // Store UserSave ID for fetching later
            
            #if DEBUG
            Log.debug("Location created", logger: Log.locations)
            #endif
            
            // Step 2: Upload photo to the location
            var photoUploadFailed = false
            do {
                _ = try await photoUploadService.uploadPhoto(
                    image: photo,
                    locationId: location.id,
                    location: photoLocation,
                    caption: nil,
                    exifMetadata: photoExif
                )
                
                #if DEBUG
                Log.debug("Photo uploaded", logger: Log.photos)
                #endif
                
            } catch {
                photoUploadFailed = true
                Log.photos.error("Location created but photo upload failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            }

            if !photoUploadFailed {
                // A failed refresh does not mean that the photo upload failed.
                do {
                    location = try await fetchLocation(userSaveId: userSaveId)
                } catch {
                    Log.locations.error("Created location refresh failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
                }
            }

            isLoading = false
            return (location, photoUploadFailed)
            
        } catch {
            isLoading = false
            
            Log.locations.error("Create location failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            
            throw error
        }
    }
    
    static func makeCreateRequest(
        name: String,
        type: String,
        latitude: Double,
        longitude: Double,
        geocodedAddress: GeocodedAddress,
        details: String?,
        productionDate: Date?,
        productionNotes: String? = nil,
        tags: [String]? = nil,
        indoorOutdoor: String? = nil,
        parking: String? = nil,
        entryPoint: String? = nil,
        access: String? = nil,
        operatingHours: String? = nil,
        contactPerson: String? = nil,
        contactPhone: String? = nil,
        permitRequired: Bool? = nil,
        permitCost: Double? = nil,
        restrictions: String? = nil,
        siteAssessment: SiteAssessment? = nil,
        siteAssessmentEnabled: Bool = false
    ) -> CreateLocationRequest {
        var request = CreateLocationRequest(
            placeId: geocodedAddress.placeId,
            name: name,
            address: geocodedAddress.formattedAddress,
            latitude: latitude,
            longitude: longitude,
            type: type,
            notes: nil,
            rating: nil,
            productionDate: productionDate.map(ProductionDate.canonical),
            details: details,
            street: geocodedAddress.street,
            city: geocodedAddress.city,
            state: geocodedAddress.state,
            zipcode: geocodedAddress.zipcode,
            number: geocodedAddress.streetNumber
        )
        request.productionNotes = productionNotes
        let optionalText: (String?) -> String? = { value in
            guard let value,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return value
        }
        request.tags = tags?.isEmpty == true ? nil : tags
        request.indoorOutdoor = indoorOutdoor
        request.parking = optionalText(parking)
        request.entryPoint = optionalText(entryPoint)
        request.access = optionalText(access)
        request.operatingHours = optionalText(operatingHours)
        request.contactPerson = optionalText(contactPerson)
        request.contactPhone = optionalText(contactPhone)
        request.permitRequired = permitRequired
        request.permitCost = permitCost
        request.restrictions = optionalText(restrictions)
        request.siteAssessment = siteAssessmentEnabled ? siteAssessment : nil
        return request
    }

    // MARK: - Fetch Locations

    /// Checks the global feature gate, not permission to read or edit a specific location.
    func fetchSiteAssessmentAvailability() async throws -> Bool {
        do {
            let response: SiteAssessmentAvailabilityResponse = try await apiClient.get("/api/locations?limit=1")
            return response.siteAssessmentEnabled
        } catch {
            Log.locations.error("Assessment availability check failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            throw error
        }
    }

    /// Fetches a fresh projection; consumers must invalidate it when access or the session changes.
    func fetchSiteAssessmentAccess(
        locationID: Int,
        source: SiteAssessmentSource
    ) async throws -> SiteAssessmentAccessSnapshot {
        guard (1...Int(Int32.max)).contains(locationID) else {
            throw SiteAssessmentAccessError.invalidLocationID
        }

        let query: String
        switch source {
        case .saved:
            query = "source=user"
        case .publicLocation(let saverID), .friend(let saverID):
            guard (1...Int(Int32.max)).contains(saverID) else {
                throw SiteAssessmentAccessError.invalidSaverID
            }
            if case .publicLocation = source {
                query = "source=public&saver=\(saverID)"
            } else {
                query = "source=friend&saver=\(saverID)"
            }
        }
        let path = "/api/locations/\(locationID)/assessment-access?\(query)"
        let context = APIClient.currentRequestContext()
        do {
            let result: SiteAssessmentAccessSnapshot
            switch source {
            case .saved:
                let snapshot: SavedAssessmentSnapshot = try await apiClient.get(path)
                result = .saved(snapshot)
            case .publicLocation, .friend:
                let snapshot: SocialAssessmentSnapshot = try await apiClient.get(path)
                result = .social(snapshot)
            }
            try Task.checkCancellation()
            guard APIClient.protectedWorkAllowed(context) else { throw CancellationError() }
            return result
        } catch {
            Log.locations.error("Assessment access check failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            throw error
        }
    }

    /// Fetches currently authorized read-only fields. Public contacts and social assessment remain separate
    /// server projections; neither is derived from the sparse feed model.
    func fetchReadOnlyProjection(
        locationID: Int,
        saverID: Int?,
        source: ReadOnlyLocationSource
    ) async throws -> ReadOnlyLocationProjectionResponse {
        guard (1...Int(Int32.max)).contains(locationID) else {
            throw SiteAssessmentAccessError.invalidLocationID
        }
        let context = APIClient.currentRequestContext()
        return try await Self.loadReadOnlyProjections(
            saverID: saverID, source: source,
            checkAllowed: {
                try Task.checkCancellation()
                guard APIClient.protectedWorkAllowed(context) else { throw CancellationError() }
            },
            loadPublic: {
                let response: PublicLocationReadResponse = try await APIClient.$originatingRequestContext.withValue(context) {
                    try await self.apiClient.get("/api/locations/public/\(locationID)")
                }
                return response.location
            },
            loadAssessment: { assessmentSource in
                let snapshot = try await APIClient.$originatingRequestContext.withValue(context) {
                    try await self.fetchSiteAssessmentAccess(locationID: locationID, source: assessmentSource)
                }
                guard case .social(let social) = snapshot else { throw APIError.invalidResponse }
                return social.siteAssessment
            }
        )
    }

    /// A failure of either projection must not suppress the other. The
    /// originating session is checked even when an endpoint throws.
    static func loadReadOnlyProjections(
        saverID: Int?,
        source: ReadOnlyLocationSource,
        checkAllowed: () throws -> Void,
        loadPublic: () async throws -> PublicLocationReadProjection,
        loadAssessment: (SiteAssessmentSource) async throws -> SiteAssessment?
    ) async throws -> ReadOnlyLocationProjectionResponse {
        try Task.checkCancellation()
        try checkAllowed()
        var publicLocation: PublicLocationReadProjection?
        var publicStatus: ReadOnlyProjectionEndpointStatus = .available
        do {
            publicLocation = try await loadPublic()
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
            try Task.checkCancellation()
            Log.locations.error("Public location projection failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            try checkAllowed()
            publicStatus = .failed
        }
        try Task.checkCancellation()
        try checkAllowed()

        var assessment: SiteAssessment?
        var assessmentStatus: ReadOnlyProjectionEndpointStatus = .unavailable
        if let saverID, (1...Int(Int32.max)).contains(saverID) {
            let assessmentSource: SiteAssessmentSource = switch source {
            case .publicLocation: .publicLocation(saverID: saverID)
            case .friend: .friend(saverID: saverID)
            }
            do {
                assessment = try await loadAssessment(assessmentSource)
                assessmentStatus = .available
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw error }
                try Task.checkCancellation()
                Log.locations.error("Social assessment projection failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
                try checkAllowed()
                assessmentStatus = .failed
            }
        }
        try Task.checkCancellation()
        try checkAllowed()
        return ReadOnlyLocationProjectionResponse(
            publicLocation: publicLocation,
            siteAssessment: assessment,
            publicLocationStatus: publicStatus,
            siteAssessmentStatus: assessmentStatus
        )
    }
    
    /// Fetch a single location by UserSave ID
    func fetchLocation(userSaveId: Int) async throws -> Location {
        if config.enableDebugLogging {
            Log.debug("Fetching location", logger: Log.locations)
        }
        
        do {
            let response: UserSaveDetailResponse = try await apiClient.get("/api/locations/\(userSaveId)")
            
            if config.enableDebugLogging {
                Log.debug("Fetched location", logger: Log.locations)
            }
            
            return response.userSave.unwrappedLocation
        } catch {
            Log.locations.error("Fetch location failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            throw error
        }
    }
    
    /// Fetch all locations for the current user
    func fetchLocations() async throws -> [Location] {
        if config.enableDebugLogging {
            dlog("LocationService", "Fetching locations...")
        }
        
        do {
            let response: LocationsResponse = try await apiClient.get("/api/locations")
            
            // Unwrap locations from UserSave objects
            let locations = response.unwrappedLocations
            
            if config.enableDebugLogging {
                dlog("LocationService", "Fetched \(locations.count) locations")
            }
            
            return locations
        } catch {
            Log.locations.error("Fetch locations failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            throw error
        }
    }
    
    // MARK: - Delete Location
    
    /// Delete a location by UserSave ID
    func deleteLocation(userSaveId: Int) async throws {
        if config.enableDebugLogging {
            Log.debug("Deleting location", logger: Log.locations)
        }
        
        do {
            let _: EmptyResponse = try await apiClient.delete("/api/locations/\(userSaveId)")
            
            if config.enableDebugLogging {
                dlog("LocationService", "Location deleted successfully")
            }
        } catch {
            Log.locations.error("Delete location failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            throw error
        }
    }

    // MARK: - Update Location

    /// Update a location via PATCH /api/locations/{locationId}
    /// Uses the Location ID (not UserSave ID). Handles both Location and UserSave fields.
    func updateLocation(locationId: Int, request: UpdateLocationRequest) async throws -> Location {
        #if DEBUG
        if config.enableDebugLogging {
            Log.debug("Updating location", logger: Log.locations)
        }
        #endif

        isLoading = true
        defer { isLoading = false }

        do {
            let response: UpdateLocationResponse = try await apiClient.patch(
                "/api/locations/\(locationId)",
                body: request
            )

            #if DEBUG
            if config.enableDebugLogging {
                Log.debug("Location updated successfully", logger: Log.locations)
            }
            #endif

            return response.unwrappedLocation
        } catch {
            Log.locations.error("Update location failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            throw error
        }
    }

    nonisolated struct VisibilityRequest: Encodable, Sendable {
        let visibility: LocationVisibility
        let expectedVisibilityVersion: Int
        let expectedVisibilityPolicy: LocationVisibilityPolicy
    }

    nonisolated struct VisibilityResponse: Decodable, Sendable {
        let success: Bool
        let visibility: LocationVisibility
        let visibilityVersion: Int
    }

    func updateSaveVisibility(
        saveID: Int, visibility: LocationVisibility, version: Int, policy: LocationVisibilityPolicy
    ) async throws -> VisibilityResponse {
        try await apiClient.patch(
            "/api/v1/locations/\(saveID)/visibility",
            body: VisibilityRequest(
                visibility: visibility, expectedVisibilityVersion: version, expectedVisibilityPolicy: policy
            )
        )
    }

    // MARK: - Delete Photo

    /// Delete a photo by its ID via DELETE /api/photos/{photoId}
    func deletePhoto(photoId: Int) async throws {
        #if DEBUG
        if config.enableDebugLogging {
            Log.debug("Deleting photo", logger: Log.photos)
        }
        #endif

        do {
            let _: EmptyResponse = try await apiClient.delete("/api/photos/\(photoId)")

            #if DEBUG
            if config.enableDebugLogging {
                dlog("LocationService", "Photo deleted successfully")
            }
            #endif
        } catch {
            Log.photos.error("Delete photo failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
            throw error
        }
    }
}

// MARK: - Errors

enum LocationServiceError: Error, LocalizedError {
    case invalidURL
    case geocodingFailed
    case noResults

    var errorDescription: String? {
        switch self {
        case .invalidURL:
            return "Invalid geocoding URL"
        case .geocodingFailed:
            return "Failed to get address from coordinates"
        case .noResults:
            return "No address found for these coordinates"
        }
    }
}
