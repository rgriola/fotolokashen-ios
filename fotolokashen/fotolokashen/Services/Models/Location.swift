import CoreLocation
import Foundation

/// Production dates represent Gregorian calendar days in UTC, not local instants.
nonisolated enum ProductionDate {
    /// The local Gregorian day, represented at midnight in the profile's UTC calendar.
    static func today(now: Date = Date(), timeZone: TimeZone = .current) -> Date {
        var localCalendar = Calendar(identifier: .gregorian)
        localCalendar.timeZone = timeZone
        let components = localCalendar.dateComponents([.year, .month, .day], from: now)
        return ProfileDate.calendar.date(from: components) ?? now
    }

    static func parse(_ value: String) -> Date? {
        ProfileDate.birthday(from: value)
    }

    static func canonical(_ date: Date) -> String {
        ProfileDate.canonical(date)
    }
}

/// Codable storage keeps Location's public Date API independent of decoder strategies.
nonisolated struct LocationProductionDate: Codable {
    let value: Date?

    init(_ value: Date?) {
        self.value = value
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            value = nil
        } else {
            let string = try container.decode(String.self)
            guard let date = ProductionDate.parse(string) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid production date")
            }
            value = date
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if let value {
            try container.encode(ProductionDate.canonical(value))
        } else {
            try container.encodeNil()
        }
    }
}

extension KeyedDecodingContainer {
    nonisolated func decode(_ type: LocationProductionDate.Type, forKey key: Key) throws -> LocationProductionDate {
        try decodeIfPresent(type, forKey: key) ?? LocationProductionDate(nil)
    }
}

extension KeyedEncodingContainer {
    nonisolated mutating func encode(_ value: LocationProductionDate, forKey key: Key) throws {
        try encodeIfPresent(value.value.map(ProductionDate.canonical), forKey: key)
    }
}

nonisolated struct SiteAssessment: Codable, Equatable, Sendable {
    var lighting: String? { didSet { clearedFields.remove(.lighting) } }
    var power: String? { didSet { clearedFields.remove(.power) } }
    var facilities: String? { didSet { clearedFields.remove(.facilities) } }
    var camera: String? { didSet { clearedFields.remove(.camera) } }
    var lodging: String? { didSet { clearedFields.remove(.lodging) } }
    var parking: String? { didSet { clearedFields.remove(.parking) } }
    var access: String? { didSet { clearedFields.remove(.access) } }
    var entryPoint: String? { didSet { clearedFields.remove(.entryPoint) } }
    var operatingHours: String? { didSet { clearedFields.remove(.operatingHours) } }

    private enum CodingKeys: String, CodingKey, CaseIterable {
        case lighting, power, facilities, camera, lodging, parking, access, entryPoint, operatingHours
    }

    private var clearedFields: Set<CodingKeys> = []

    init(
        lighting: String? = nil, power: String? = nil, facilities: String? = nil,
        camera: String? = nil, lodging: String? = nil, parking: String? = nil,
        access: String? = nil, entryPoint: String? = nil, operatingHours: String? = nil
    ) {
        self.lighting = lighting
        self.power = power
        self.facilities = facilities
        self.camera = camera
        self.lodging = lodging
        self.parking = parking
        self.access = access
        self.entryPoint = entryPoint
        self.operatingHours = operatingHours
    }

    mutating func clearLighting() { lighting = nil; clearedFields.insert(.lighting) }
    mutating func clearPower() { power = nil; clearedFields.insert(.power) }
    mutating func clearFacilities() { facilities = nil; clearedFields.insert(.facilities) }
    mutating func clearCamera() { camera = nil; clearedFields.insert(.camera) }
    mutating func clearLodging() { lodging = nil; clearedFields.insert(.lodging) }
    mutating func clearParking() { parking = nil; clearedFields.insert(.parking) }
    mutating func clearAccess() { access = nil; clearedFields.insert(.access) }
    mutating func clearEntryPoint() { entryPoint = nil; clearedFields.insert(.entryPoint) }
    mutating func clearOperatingHours() { operatingHours = nil; clearedFields.insert(.operatingHours) }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            lighting: try container.decodeIfPresent(String.self, forKey: .lighting),
            power: try container.decodeIfPresent(String.self, forKey: .power),
            facilities: try container.decodeIfPresent(String.self, forKey: .facilities),
            camera: try container.decodeIfPresent(String.self, forKey: .camera),
            lodging: try container.decodeIfPresent(String.self, forKey: .lodging),
            parking: try container.decodeIfPresent(String.self, forKey: .parking),
            access: try container.decodeIfPresent(String.self, forKey: .access),
            entryPoint: try container.decodeIfPresent(String.self, forKey: .entryPoint),
            operatingHours: try container.decodeIfPresent(String.self, forKey: .operatingHours)
        )
        for key in CodingKeys.allCases where container.contains(key) {
            if try container.decodeNil(forKey: key) { clearedFields.insert(key) }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        let fields: [(CodingKeys, String?)] = [
            (.lighting, lighting), (.power, power), (.facilities, facilities),
            (.camera, camera), (.lodging, lodging), (.parking, parking),
            (.access, access), (.entryPoint, entryPoint), (.operatingHours, operatingHours)
        ]
        for (key, value) in fields {
            if clearedFields.contains(key) {
                try container.encodeNil(forKey: key)
            } else {
                try container.encodeIfPresent(value, forKey: key)
            }
        }
    }
}

nonisolated enum SiteAssessmentAvailability: Codable, Equatable, Sendable {
    case unavailable
    case empty
    case available(SiteAssessment)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .empty
        } else {
            self = .available(try container.decode(SiteAssessment.self))
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .unavailable:
            throw EncodingError.invalidValue(self, .init(
                codingPath: encoder.codingPath,
                debugDescription: "Unavailable site assessment must be omitted."
            ))
        case .empty:
            try container.encodeNil()
        case .available(let assessment):
            try container.encode(assessment)
        }
    }
}

extension KeyedDecodingContainer {
    nonisolated func decode(_ type: SiteAssessmentAvailability.Type, forKey key: Key) throws -> SiteAssessmentAvailability {
        guard contains(key) else { return .unavailable }
        return try decodeIfPresent(type, forKey: key) ?? .empty
    }
}

extension KeyedEncodingContainer {
    nonisolated mutating func encode(_ value: SiteAssessmentAvailability, forKey key: Key) throws {
        guard value != .unavailable else { return }
        try encodeIfPresent(value, forKey: key)
    }
}

/// Visibility of an individual save. Unknown or malformed values fail closed
/// without claiming that the server confirmed the private setting.
nonisolated struct LocationVisibility: Hashable, Codable, CaseIterable, Sendable {
    nonisolated enum Value: String, Codable, CaseIterable, Hashable, Sendable {
        case `public`
        case `private`
        /// The save owner follows the viewer.
        case following
    }

    let value: Value
    let isConfirmed: Bool

    var rawValue: String { value.rawValue }

    static let `public` = LocationVisibility(value: .public, isConfirmed: true)
    static let `private` = LocationVisibility(value: .private, isConfirmed: true)
    static let following = LocationVisibility(value: .following, isConfirmed: true)
    static let allCases: [LocationVisibility] = [.public, .private, .following]

    private init(value: Value, isConfirmed: Bool) {
        self.value = value
        self.isConfirmed = isConfirmed
    }

    init(from decoder: Decoder) throws {
        guard let rawValue = try? decoder.singleValueContainer().decode(String.self),
              let value = Value(rawValue: rawValue) else {
            self.init(value: .private, isConfirmed: false)
            return
        }
        self.init(value: value, isConfirmed: true)
    }

    func encode(to encoder: Encoder) throws {
        guard isConfirmed else {
            throw EncodingError.invalidValue(
                self,
                .init(
                    codingPath: encoder.codingPath,
                    debugDescription: "Cannot encode an unconfirmed location visibility."
                )
            )
        }
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

/// Location model matching backend API response
nonisolated struct Location: Codable, Identifiable {
        // MARK: - Extra Location Metadata (for detail panel)
        let bestTimeOfDay: String?
        let contactPerson: String?
        let contactPhone: String?
        let operatingHours: String?
        let permitCost: Double?
        let permitRequired: Bool?
        let restrictions: String?
    let id: Int
    let placeId: String?
    let name: String
    let address: String?
    let lat: Double
    let lng: Double
    let type: String?
    let notes: String?
    let rating: Double?
    private let productionDateValue: LocationProductionDate
    var productionDate: Date? { productionDateValue.value }
    let createdAt: String
    let lastModifiedAt: String?
    var photos: [LocationPhoto]?

    // MARK: - Production Detail Fields

    let productionNotes: String?
    let entryPoint: String?
    let parking: String?
    let access: String?
    let indoorOutdoor: String?
    let isPermanent: Bool?
    let details: String?         // Location details (free-text from iOS Create form)
    let siteAssessment: SiteAssessmentAvailability

    // MARK: - Address Components

    let street: String?
    let number: String?
    let city: String?
    let state: String?
    let zipcode: String?

    // MARK: - Mutable / UserSave Fields

    /// UserSave ID - used for delete/update operations (different from location id)
    var userSaveId: Int?
    /// When this particular save was added to the user's collection.
    var savedAt: String?
    /// User's custom color for this location
    var color: String?
    /// Whether the user has favorited this location
    var isFavorite: Bool?
    /// User's personal rating (separate from shared rating)
    var personalRating: Double?
    /// User's personal caption
    var caption: String?
    /// User's tags for this location
    var tags: [String]?
    /// User's visibility setting for this save
    var visibility: LocationVisibility?
    var visibilityVersion: Int?
    /// The server-confirmed visibility, if the value was present and supported.
    var confirmedVisibility: LocationVisibility? {
        guard let visibility, visibility.isConfirmed else { return nil }
        return visibility
    }

    // MARK: - Group Association

    /// Group ID — links this location to a LocationGroup (event/route/story)
    var groupId: Int?

    // MARK: - Creator (Owner)
    nonisolated struct Creator: Codable {
        let id: Int?
        let username: String?
        let email: String?
        let firstName: String?
        let lastName: String?
    }
    let creator: Creator?

    private enum CodingKeys: String, CodingKey {
        case bestTimeOfDay, contactPerson, contactPhone, operatingHours, permitCost, permitRequired, restrictions
        case id, placeId, name, address, lat, lng, type, notes, rating
        case productionDateValue = "productionDate"
        case createdAt, lastModifiedAt, photos, productionNotes, entryPoint, parking, access, indoorOutdoor, isPermanent, details, siteAssessment
        case street, number, city, state, zipcode, userSaveId, savedAt, color, isFavorite, personalRating, caption, tags
        case visibility, visibilityVersion, groupId, creator
    }

    /// Convenience initializer for creating locations with latitude/longitude
    init(
        id: Int,
        name: String,
        address: String,
        latitude: Double,
        longitude: Double,
        type: String,
        placeId: String? = nil,
        createdAt: String,
        photosCount: Int?,
        thumbnailUrl: String?,
        userSaveId: Int? = nil,
        productionDate: Date? = nil,
        productionNotes: String? = nil,
        entryPoint: String? = nil,
        parking: String? = nil,
        access: String? = nil,
        indoorOutdoor: String? = nil,
        isPermanent: Bool? = nil,
        details: String? = nil,
        street: String? = nil,
        number: String? = nil,
        city: String? = nil,
        state: String? = nil,
        zipcode: String? = nil,
        color: String? = nil,
        isFavorite: Bool? = nil,
        personalRating: Double? = nil,
        caption: String? = nil,
        tags: [String]? = nil,
        visibility: LocationVisibility? = nil,
        visibilityVersion: Int? = nil,
        creator: Creator? = nil,
        siteAssessment: SiteAssessmentAvailability = .unavailable,
        lastModifiedAt: String? = nil,
        savedAt: String? = nil
    ) {
        self.id = id
        self.name = name
        self.address = address
        self.lat = latitude
        self.lng = longitude
        self.type = type
        self.placeId = placeId
        self.createdAt = createdAt
        self.lastModifiedAt = lastModifiedAt
        self.photos = nil
        self.notes = nil
        self.rating = nil
        self.productionDateValue = LocationProductionDate(productionDate)
        self.userSaveId = userSaveId
        self.savedAt = savedAt
        self.productionNotes = productionNotes
        self.entryPoint = entryPoint
        self.parking = parking
        self.access = access
        self.indoorOutdoor = indoorOutdoor
        self.isPermanent = isPermanent
        self.details = details
        self.siteAssessment = siteAssessment
        self.street = street
        self.number = number
        self.city = city
        self.state = state
        self.zipcode = zipcode
        self.color = color
        self.isFavorite = isFavorite
        self.personalRating = personalRating
        self.caption = caption
        self.tags = tags
        self.visibility = visibility
        self.visibilityVersion = visibilityVersion
        self.creator = creator
        self.bestTimeOfDay = nil
        self.contactPerson = nil
        self.contactPhone = nil
        self.operatingHours = nil
        self.permitCost = nil
        self.permitRequired = nil
        self.restrictions = nil
    }

    /// Synthesizes a read-only `Location` from a friend's/public `MapSocialLocation`
    /// (My Spots list, map markers) so it can be displayed through the same views as owned locations.
    init(socialLocation: MapSocialLocation) {
        self.init(
            id: socialLocation.id,
            name: socialLocation.name,
            address: socialLocation.address ?? "",
            latitude: socialLocation.lat,
            longitude: socialLocation.lng,
            type: socialLocation.type ?? "OTHER",
            placeId: socialLocation.placeId,
            createdAt: "",
            photosCount: nil,
            thumbnailUrl: nil,
            city: socialLocation.city,
            state: socialLocation.state,
            caption: socialLocation.caption,
            tags: socialLocation.tags,
            visibility: socialLocation.visibility,
            creator: socialLocation.user.map {
                Creator(id: $0.id, username: $0.username, email: nil, firstName: $0.firstName, lastName: $0.lastName)
            },
            siteAssessment: socialLocation.siteAssessment,
            savedAt: socialLocation.savedAt
        )
    }

    /// Latitude (convenience property)
    var latitude: Double { lat }

    /// Longitude (convenience property)
    var longitude: Double { lng }

    /// Photo count (computed from photos array)
    var photosCount: Int? {
        photos?.count
    }

    /// Thumbnail URL (computed from first photo, optimized for list display)
    var thumbnailUrl: String? {
        guard let firstPhoto = photos?.first else { return nil }
        return firstPhoto.thumbnailURL?.absoluteString
    }

    /// Coordinate for use with MapKit/Google Maps
    var coordinate: CLLocationCoordinate2D {
        CLLocationCoordinate2D(latitude: lat, longitude: lng)
    }

    /// Location type display name
    var locationType: LocationType {
        LocationType(rawValue: type?.uppercased() ?? "") ?? .other
    }

    /// Has photos
    var hasPhotos: Bool {
        (photosCount ?? 0) > 0
    }

    /// Created date, accepting API timestamps with or without fractional seconds.
    var createdDate: Date? {
        Self.parseTimestamp(createdAt)
    }

    /// Date this location was saved, separate from the location's creation date.
    var savedDate: Date? {
        savedAt.flatMap(Self.parseTimestamp)
    }

    private static func parseTimestamp(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

// MARK: - Location Photo

/// Simplified photo model for location list
nonisolated struct LocationPhoto: Codable, Equatable, Hashable {
    let id: Int
    let imagekitFilePath: String
    let isPrimary: Bool?
    let url: String?
    let thumbnailUrl: String?
    let sizes: PhotoSizes?
    let caption: String?

    init(
        id: Int,
        imagekitFilePath: String,
        isPrimary: Bool?,
        url: String? = nil,
        thumbnailUrl: String? = nil,
        sizes: PhotoSizes? = nil,
        caption: String? = nil
    ) {
        self.id = id
        self.imagekitFilePath = imagekitFilePath
        self.isPrimary = isPrimary
        self.sizes = sizes
        self.url = url
        self.thumbnailUrl = thumbnailUrl
        self.caption = caption
    }

    enum CodingKeys: String, CodingKey {
        case id, imagekitFilePath, isPrimary, url, thumbnailUrl, sizes, caption
    }

    var thumbnailURL: URL? {
        SignedLocationPhotoURL.validatedURL(from: sizes?.thumbnail)
            ?? SignedLocationPhotoURL.validatedURL(from: thumbnailUrl)
            ?? SignedLocationPhotoURL.validatedURL(from: url)
    }

    var cardURL: URL? {
        SignedLocationPhotoURL.validatedURL(from: sizes?.card)
            ?? thumbnailURL
            ?? SignedLocationPhotoURL.validatedURL(from: url)
    }

    var galleryURL: URL? {
        SignedLocationPhotoURL.validatedURL(from: sizes?.gallery)
            ?? SignedLocationPhotoURL.validatedURL(from: url)
    }

    var fullURL: URL? {
        SignedLocationPhotoURL.validatedURL(from: sizes?.full)
            ?? SignedLocationPhotoURL.validatedURL(from: url)
    }
}

// MARK: - API Response Models

/// Response for fetching a single location (by UserSave ID)
nonisolated struct UserSaveDetailResponse: Codable {
    let userSave: UserSaveWithLocation
}

/// UserSave with full location details including photos
nonisolated struct UserSaveWithLocation: Codable {
    let id: Int
    let userId: Int
    let locationId: Int
    let location: Location
    let savedAt: String?
    let color: String?
    let isFavorite: Bool?
    let personalRating: Double?
    let caption: String?
    let tags: [String]?
    let visibility: LocationVisibility?
    var visibilityVersion: Int?

    /// Copy the per-save fields onto the underlying location.
    var unwrappedLocation: Location {
        var unwrapped = location
        unwrapped.userSaveId = id
        unwrapped.savedAt = savedAt
        unwrapped.color = color
        unwrapped.isFavorite = isFavorite
        unwrapped.personalRating = personalRating
        unwrapped.caption = caption
        unwrapped.tags = tags
        unwrapped.visibility = visibility
        unwrapped.visibilityVersion = visibilityVersion
        return unwrapped
    }
}

/// Response for fetching multiple locations
nonisolated struct LocationsResponse: Codable {
    let locations: [UserSaveWrapper]

    /// Unwrap the locations from UserSave objects, preserving userSaveId and UserSave fields
    var unwrappedLocations: [Location] {
        locations.map { wrapper in
            var location = wrapper.location
            location.userSaveId = wrapper.id  // Preserve the UserSave ID for delete/update operations
            location.savedAt = wrapper.savedAt
            location.color = wrapper.color
            location.isFavorite = wrapper.isFavorite
            location.personalRating = wrapper.personalRating
            location.caption = wrapper.caption
            location.tags = wrapper.tags
            location.visibility = wrapper.visibility
            location.visibilityVersion = wrapper.visibilityVersion
            return location
        }
    }
}

/// Wrapper for UserSave objects returned by GET /api/locations
nonisolated struct UserSaveWrapper: Codable {
    let id: Int
    let userId: Int
    let locationId: Int
    let location: Location
    let savedAt: String?
    let color: String?
    let isFavorite: Bool?
    let personalRating: Double?
    let caption: String?
    let tags: [String]?
    let visibility: LocationVisibility?
    var visibilityVersion: Int?
}

/// Empty response for delete operations
nonisolated struct EmptyResponse: Codable {
    // Empty struct for endpoints that return no data
}

// MARK: - Location Type

/// Location types matching the web app's 15 types (LocationTypeColors is source of truth for colors/icons)
nonisolated enum LocationType: String, Codable, CaseIterable {
    case broll = "BROLL"
    case story = "STORY"
    case interview = "INTERVIEW"
    case liveAnchor = "LIVE ANCHOR"
    case reporterLive = "REPORTER LIVE"
    case stakeout = "STAKEOUT"
    case drone = "DRONE"
    case scene = "SCENE"
    case event = "EVENT"
    case bathroom = "BATHROOM"
    case other = "OTHER"
    // Admin-only types
    case hq = "HQ"
    case bureau = "BUREAU"
    case remoteStaff = "REMOTE STAFF"
    case storage = "STORAGE"

    var displayName: String {
        rawValue
    }

    @MainActor
    var icon: String {
        LocationTypeColors.icon(for: rawValue)
    }

    /// Standard (non-admin) types
    static var standardTypes: [LocationType] {
        [.broll, .story, .interview, .liveAnchor, .reporterLive, .stakeout,
         .drone, .scene, .event, .bathroom, .other]
    }

    /// Admin-only types
    static var adminTypes: [LocationType] {
        [.hq, .bureau, .remoteStaff, .storage]
    }
}

// MARK: - Equatable

extension Location: Equatable {
    static func == (lhs: Location, rhs: Location) -> Bool {
        lhs.id == rhs.id
    }
}

// MARK: - Hashable

extension Location: Hashable {
    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}

// MARK: - Create Location Request

nonisolated struct CreateLocationRequest: Codable {
    let placeId: String
    let name: String
    let address: String
    let latitude: Double
    let longitude: Double
    let type: String?
    let notes: String?
    let rating: Double?
    let productionDate: String?  // ISO date string (YYYY-MM-DD)
    let details: String?         // Location details (free-text notes from iOS form)
    // Address components for database
    let street: String?
    let city: String?
    let state: String?
    let zipcode: String?
    var number: String?
    var productionNotes: String?
    var entryPoint: String?
    var parking: String?
    var access: String?
    var indoorOutdoor: String?
    var operatingHours: String?
    var contactPerson: String?
    var contactPhone: String?
    var permitRequired: Bool?
    var permitCost: Double?
    var restrictions: String?
    var tags: [String]?
    var isFavorite: Bool?
    var isPermanent: Bool?
    var siteAssessment: SiteAssessment?

    private enum CodingKeys: String, CodingKey {
        case placeId, name, address
        case latitude = "lat"
        case longitude = "lng"
        case type, notes, rating, productionDate, details, street, city, state, zipcode, number
        case productionNotes, entryPoint, parking, access, indoorOutdoor, operatingHours
        case contactPerson, contactPhone, permitRequired, permitCost, restrictions, tags
        case isFavorite, isPermanent, siteAssessment
    }
}

// MARK: - Create Location Response

nonisolated struct CreateLocationResponse: Codable {
    let userSave: UserSaveResponse
}

nonisolated struct UserSaveResponse: Codable {
    let id: Int
    let userId: Int
    let locationId: Int
    let location: Location
    var color: String?
    var isFavorite: Bool?
    var personalRating: Double?
    var caption: String?
    var tags: [String]?
    var visibility: LocationVisibility? = nil
    var visibilityVersion: Int?
    var savedAt: String?

    /// The per-save visibility is authoritative, including when it is absent.
    var unwrappedLocation: Location {
        var unwrapped = location
        unwrapped.userSaveId = id
        unwrapped.savedAt = savedAt
        unwrapped.color = color
        unwrapped.isFavorite = isFavorite
        unwrapped.personalRating = personalRating
        unwrapped.caption = caption
        unwrapped.tags = tags
        unwrapped.visibility = visibility
        unwrapped.visibilityVersion = visibilityVersion
        return unwrapped
    }
}

// MARK: - Update Location Request

/// Complete metadata for one existing photo in a location PATCH.
nonisolated struct PhotoMetadataUpdate: Codable {
    let id: Int
    let caption: String?
    let isPrimary: Bool

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(caption, forKey: .caption)
        try container.encode(isPrimary, forKey: .isPrimary)
    }
}

/// Request body for PATCH /api/locations/{id}
/// Combines Location fields AND UserSave fields in a single request
nonisolated struct UpdateLocationRequest: Codable {
    // Location fields (shared)
    var name: String?
    var rating: Double? { didSet { clearedFields.remove(.rating) } }
    var type: String?
    var productionDate: String? {  // YYYY-MM-DD; nil normally omits
        didSet { shouldClearProductionDate = false }
    }
    var productionNotes: String? { didSet { clearedFields.remove(.productionNotes) } }
    var entryPoint: String? { didSet { clearedFields.remove(.entryPoint) } }
    var parking: String? { didSet { clearedFields.remove(.parking) } }
    var access: String? { didSet { clearedFields.remove(.access) } }
    var indoorOutdoor: String? { didSet { clearedFields.remove(.indoorOutdoor) } }
    var isPermanent: Bool?
    var details: String? { didSet { clearedFields.remove(.details) } }       // Free-text "Details" field from iOS Create form
    var operatingHours: String? { didSet { clearedFields.remove(.operatingHours) } }
    var contactPerson: String? { didSet { clearedFields.remove(.contactPerson) } }
    var contactPhone: String? { didSet { clearedFields.remove(.contactPhone) } }
    var permitRequired: Bool?
    var permitCost: Double? {
        didSet { shouldClearPermitCost = false }
    }
    var restrictions: String? { didSet { clearedFields.remove(.restrictions) } }
    var siteAssessment: SiteAssessment?
    // Address components
    var street: String?
    var number: String?
    var city: String?
    var state: String?
    var zipcode: String?
    // UserSave fields (per-user)
    var tags: [String]? { didSet { clearedFields.remove(.tags) } }
    var isFavorite: Bool?
    var personalRating: Double?
    var color: String?
    var visibility: LocationVisibility?
    var expectedVisibilityVersion: Int?
    var expectedUserSaveId: Int?
    var expectedVisibilityPolicy: LocationVisibilityPolicy?
    var photos: [PhotoMetadataUpdate]?

    enum NullableField: Hashable {
        case rating, productionNotes, entryPoint, parking, access, indoorOutdoor, details, operatingHours, contactPerson, contactPhone, restrictions, tags
    }

    var clearedFields: Set<NullableField> = []
    var shouldClearProductionDate = false
    var shouldClearPermitCost = false

    mutating func clear(_ field: NullableField) {
        switch field {
        case .rating: rating = nil
        case .productionNotes: productionNotes = nil
        case .entryPoint: entryPoint = nil
        case .parking: parking = nil
        case .access: access = nil
        case .indoorOutdoor: indoorOutdoor = nil
        case .details: details = nil
        case .operatingHours: operatingHours = nil
        case .contactPerson: contactPerson = nil
        case .contactPhone: contactPhone = nil
        case .restrictions: restrictions = nil
        case .tags: tags = nil
        }
        clearedFields.insert(field)
    }

    mutating func clearProductionDate() {
        productionDate = nil
        shouldClearProductionDate = true
    }

    mutating func clearPermitCost() {
        permitCost = nil
        shouldClearPermitCost = true
    }

    private enum CodingKeys: String, CodingKey {
        case name, rating, type, productionDate, productionNotes, entryPoint, parking, access
        case indoorOutdoor, isPermanent, details, street, number, city, state, zipcode, tags
        case isFavorite, personalRating, color, visibility, expectedVisibilityVersion, expectedUserSaveId
        case expectedVisibilityPolicy, photos
        case operatingHours, contactPerson, contactPhone, permitRequired, permitCost, restrictions, siteAssessment
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(name, forKey: .name)
        if clearedFields.contains(.rating) {
            try container.encodeNil(forKey: .rating)
        } else {
            try container.encodeIfPresent(rating, forKey: .rating)
        }
        try container.encodeIfPresent(type, forKey: .type)
        if shouldClearProductionDate {
            try container.encodeNil(forKey: .productionDate)
        } else {
            try container.encodeIfPresent(productionDate, forKey: .productionDate)
        }
        if clearedFields.contains(.productionNotes) {
            try container.encodeNil(forKey: .productionNotes)
        } else {
            try container.encodeIfPresent(productionNotes, forKey: .productionNotes)
        }
        if clearedFields.contains(.entryPoint) {
            try container.encodeNil(forKey: .entryPoint)
        } else {
            try container.encodeIfPresent(entryPoint, forKey: .entryPoint)
        }
        if clearedFields.contains(.parking) {
            try container.encodeNil(forKey: .parking)
        } else {
            try container.encodeIfPresent(parking, forKey: .parking)
        }
        if clearedFields.contains(.access) {
            try container.encodeNil(forKey: .access)
        } else {
            try container.encodeIfPresent(access, forKey: .access)
        }
        if clearedFields.contains(.indoorOutdoor) {
            try container.encodeNil(forKey: .indoorOutdoor)
        } else {
            try container.encodeIfPresent(indoorOutdoor, forKey: .indoorOutdoor)
        }
        try container.encodeIfPresent(isPermanent, forKey: .isPermanent)
        if clearedFields.contains(.details) {
            try container.encodeNil(forKey: .details)
        } else {
            try container.encodeIfPresent(details, forKey: .details)
        }
        if clearedFields.contains(.operatingHours) {
            try container.encodeNil(forKey: .operatingHours)
        } else {
            try container.encodeIfPresent(operatingHours, forKey: .operatingHours)
        }
        if clearedFields.contains(.contactPerson) {
            try container.encodeNil(forKey: .contactPerson)
        } else {
            try container.encodeIfPresent(contactPerson, forKey: .contactPerson)
        }
        if clearedFields.contains(.contactPhone) {
            try container.encodeNil(forKey: .contactPhone)
        } else {
            try container.encodeIfPresent(contactPhone, forKey: .contactPhone)
        }
        try container.encodeIfPresent(permitRequired, forKey: .permitRequired)
        if shouldClearPermitCost {
            try container.encodeNil(forKey: .permitCost)
        } else {
            try container.encodeIfPresent(permitCost, forKey: .permitCost)
        }
        if clearedFields.contains(.restrictions) {
            try container.encodeNil(forKey: .restrictions)
        } else {
            try container.encodeIfPresent(restrictions, forKey: .restrictions)
        }
        try container.encodeIfPresent(siteAssessment, forKey: .siteAssessment)
        try container.encodeIfPresent(street, forKey: .street)
        try container.encodeIfPresent(number, forKey: .number)
        try container.encodeIfPresent(city, forKey: .city)
        try container.encodeIfPresent(state, forKey: .state)
        try container.encodeIfPresent(zipcode, forKey: .zipcode)
        if clearedFields.contains(.tags) {
            try container.encodeNil(forKey: .tags)
        } else {
            try container.encodeIfPresent(tags, forKey: .tags)
        }
        try container.encodeIfPresent(isFavorite, forKey: .isFavorite)
        try container.encodeIfPresent(personalRating, forKey: .personalRating)
        try container.encodeIfPresent(color, forKey: .color)
        try container.encodeIfPresent(visibility, forKey: .visibility)
        try container.encodeIfPresent(expectedVisibilityVersion, forKey: .expectedVisibilityVersion)
        try container.encodeIfPresent(expectedUserSaveId, forKey: .expectedUserSaveId)
        try container.encodeIfPresent(expectedVisibilityPolicy, forKey: .expectedVisibilityPolicy)
        try container.encodeIfPresent(photos, forKey: .photos)
    }
}

extension UpdateLocationRequest {
    nonisolated init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init()
        name = try container.decodeIfPresent(String.self, forKey: .name)
        rating = try container.decodeIfPresent(Double.self, forKey: .rating)
        if container.contains(.rating), try container.decodeNil(forKey: .rating) { clear(.rating) }
        type = try container.decodeIfPresent(String.self, forKey: .type)
        if container.contains(.productionDate), try container.decodeNil(forKey: .productionDate) {
            clearProductionDate()
        } else {
            productionDate = try container.decodeIfPresent(String.self, forKey: .productionDate)
        }
        productionNotes = try container.decodeIfPresent(String.self, forKey: .productionNotes)
        if container.contains(.productionNotes), try container.decodeNil(forKey: .productionNotes) { clear(.productionNotes) }
        entryPoint = try container.decodeIfPresent(String.self, forKey: .entryPoint)
        if container.contains(.entryPoint), try container.decodeNil(forKey: .entryPoint) { clear(.entryPoint) }
        parking = try container.decodeIfPresent(String.self, forKey: .parking)
        if container.contains(.parking), try container.decodeNil(forKey: .parking) { clear(.parking) }
        access = try container.decodeIfPresent(String.self, forKey: .access)
        if container.contains(.access), try container.decodeNil(forKey: .access) { clear(.access) }
        indoorOutdoor = try container.decodeIfPresent(String.self, forKey: .indoorOutdoor)
        if container.contains(.indoorOutdoor), try container.decodeNil(forKey: .indoorOutdoor) { clear(.indoorOutdoor) }
        isPermanent = try container.decodeIfPresent(Bool.self, forKey: .isPermanent)
        details = try container.decodeIfPresent(String.self, forKey: .details)
        if container.contains(.details), try container.decodeNil(forKey: .details) { clear(.details) }
        operatingHours = try container.decodeIfPresent(String.self, forKey: .operatingHours)
        if container.contains(.operatingHours), try container.decodeNil(forKey: .operatingHours) { clear(.operatingHours) }
        contactPerson = try container.decodeIfPresent(String.self, forKey: .contactPerson)
        if container.contains(.contactPerson), try container.decodeNil(forKey: .contactPerson) { clear(.contactPerson) }
        contactPhone = try container.decodeIfPresent(String.self, forKey: .contactPhone)
        if container.contains(.contactPhone), try container.decodeNil(forKey: .contactPhone) { clear(.contactPhone) }
        permitRequired = try container.decodeIfPresent(Bool.self, forKey: .permitRequired)
        if container.contains(.permitCost), try container.decodeNil(forKey: .permitCost) {
            clearPermitCost()
        } else {
            permitCost = try container.decodeIfPresent(Double.self, forKey: .permitCost)
        }
        restrictions = try container.decodeIfPresent(String.self, forKey: .restrictions)
        if container.contains(.restrictions), try container.decodeNil(forKey: .restrictions) { clear(.restrictions) }
        if container.contains(.siteAssessment) {
            siteAssessment = try container.decode(SiteAssessment.self, forKey: .siteAssessment)
        }
        street = try container.decodeIfPresent(String.self, forKey: .street)
        number = try container.decodeIfPresent(String.self, forKey: .number)
        city = try container.decodeIfPresent(String.self, forKey: .city)
        state = try container.decodeIfPresent(String.self, forKey: .state)
        zipcode = try container.decodeIfPresent(String.self, forKey: .zipcode)
        tags = try container.decodeIfPresent([String].self, forKey: .tags)
        if container.contains(.tags), try container.decodeNil(forKey: .tags) { clear(.tags) }
        isFavorite = try container.decodeIfPresent(Bool.self, forKey: .isFavorite)
        personalRating = try container.decodeIfPresent(Double.self, forKey: .personalRating)
        color = try container.decodeIfPresent(String.self, forKey: .color)
        visibility = try container.decodeIfPresent(LocationVisibility.self, forKey: .visibility)
        expectedVisibilityVersion = try container.decodeIfPresent(Int.self, forKey: .expectedVisibilityVersion)
        expectedUserSaveId = try container.decodeIfPresent(Int.self, forKey: .expectedUserSaveId)
        expectedVisibilityPolicy = try container.decodeIfPresent(
            LocationVisibilityPolicy.self,
            forKey: .expectedVisibilityPolicy
        )
        photos = try container.decodeIfPresent([PhotoMetadataUpdate].self, forKey: .photos)
    }
}

// MARK: - Update Location Response

/// Response from PATCH /api/locations/{id}
/// The backend returns { data: { location: {..., photos}, userSave: {...} } }
nonisolated struct UpdateLocationResponse: Codable {
    let location: Location
    let userSave: UpdatedUserSave?

    /// Overlay the returned per-save fields without inferring missing visibility.
    var unwrappedLocation: Location {
        var unwrapped = location
        if let userSave {
            unwrapped.userSaveId = userSave.id
            unwrapped.savedAt = userSave.savedAt
            unwrapped.color = userSave.color
            unwrapped.isFavorite = userSave.isFavorite
            unwrapped.personalRating = userSave.personalRating
            unwrapped.caption = userSave.caption
            unwrapped.tags = userSave.tags
            unwrapped.visibility = userSave.visibility
            unwrapped.visibilityVersion = userSave.visibilityVersion
        }
        return unwrapped
    }
}

/// UserSave portion of the PATCH response
nonisolated struct UpdatedUserSave: Codable {
    let id: Int
    let userId: Int
    let locationId: Int
    let tags: [String]?
    let isFavorite: Bool?
    let personalRating: Double?
    let color: String?
    let savedAt: String?
    let caption: String?
    let visibility: LocationVisibility?
    var visibilityVersion: Int?
}

// MARK: - Example JSON Response
/*
 PATCH /api/locations/{id} response:
 {
   "data": {
     "location": {
       "id": 456,
       "placeId": "photo-1234567890",
       "name": "Beautiful Sunset Spot",
       "address": "123 Main St, City, State",
       "lat": 37.7749,
       "lng": -122.4194,
       "type": "BROLL",
       "notes": "Great for golden hour",
       "rating": 4.5,
       "productionNotes": "Need permit for tripod",
       "entryPoint": "Side entrance",
       "parking": "Street parking available",
       "access": "Public",
       "indoorOutdoor": "outdoor",
       "isPermanent": true,
       "photos": [...]
     },
     "userSave": {
       "id": 789,
       "userId": 1,
       "locationId": 456,
       "tags": ["sunset", "golden-hour"],
       "isFavorite": true,
       "personalRating": 5.0,
       "color": "#FF5733"
     }
   }
 }
 */
