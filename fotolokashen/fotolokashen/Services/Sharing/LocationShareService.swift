import Foundation

/// API models and operations for temporary, revocable location share links.
nonisolated struct LocationShareService: Sendable {
    #if DEBUG
    static let shared = LocationShareService(client: .shared, localBackendURL: ConfigLoader.shared.backendURL)
    #else
    static let shared = LocationShareService(client: .shared)
    #endif

    private let client: APIClient
    private let localBackendURL: URL?

    init(client: APIClient, localBackendURL: URL? = nil) {
        self.client = client
        self.localBackendURL = localBackendURL
    }

    var usesLocalSharing: Bool {
        #if DEBUG
        return localBackendURL.flatMap(ShareLinkURLValidator.localBackendComponents) != nil
        #else
        return false
        #endif
    }

    func create(locationID: Int) async throws -> CreatedLocationShare {
        let response: CreateLocationShareResponse = try await client.post(
            "/api/locations/\(locationID)/share",
            authenticated: true
        )
        let url = try ShareLinkURLValidator.validate(response.shareUrl, localBackendURL: localBackendURL)
        return CreatedLocationShare(shareId: response.shareId, url: url, expiresAt: response.expiresAt)
    }

    func list(locationID: Int) async throws -> [ManagedLocationShare] {
        let response: LocationShareListResponse = try await client.get(
            "/api/locations/\(locationID)/share",
            authenticated: true
        )
        return response.shares
    }

    func management(locationID: Int) async throws -> LocationShareListing {
        let response: LocationShareManagementResponse = try await client.get(
            "/api/locations/\(locationID)/share",
            authenticated: true
        )
        return LocationShareListing(
            shares: response.shares,
            visibilityPolicy: response.visibilityPolicy,
            canCreateShare: response.canCreateShare,
            shareBlockReason: response.shareBlockReason
        )
    }

    func visibilityPolicy(locationID: Int) async throws -> LocationVisibilityPolicy {
        let listing = try await management(locationID: locationID)
        guard let policy = listing.visibilityPolicy else {
            throw LocationShareServiceError.visibilityPolicyUnavailable
        }
        return policy
    }

    func revoke(locationID: Int, shareID: Int) async throws {
        let response: RevokeLocationShareResponse = try await client.delete(
            "/api/locations/\(locationID)/share/\(shareID)",
            authenticated: true
        )
        guard response.success else {
            throw LocationShareServiceError.revokeFailed
        }
    }

    func resolve(token: String) async throws -> PublicSharedLocation {
        let share = try await resolve(token: token, authenticated: false)
        guard share.view == .preview else {
            throw LocationShareServiceError.invalidShareResponse
        }
        return share
    }

    func resolveForAuthenticatedViewer(token: String) async throws -> PublicSharedLocation {
        try await resolve(token: token, authenticated: true)
    }

    private func resolve(token: String, authenticated: Bool) async throws -> PublicSharedLocation {
        guard ShareLinkURLValidator.isValidToken(token) else {
            throw LocationShareServiceError.invalidToken
        }
        let response: PublicLocationShareResponse = try await client.getTransient(
            "/api/share/\(token)",
            authenticated: authenticated
        )
        return response.share
    }
}

nonisolated struct CreatedLocationShare: Sendable {
    let shareId: Int
    let url: URL
    let expiresAt: String
}

nonisolated struct ManagedLocationShare: Codable, Identifiable, Equatable, Sendable {
    let shareId: Int
    let createdAt: String
    let expiresAt: String

    var id: Int { shareId }
}

nonisolated struct LocationShareListing: Sendable {
    let shares: [ManagedLocationShare]
    var visibilityPolicy: LocationVisibilityPolicy?
    var canCreateShare: Bool?
    let shareBlockReason: LocationShareBlockReason?

    init(
        shares: [ManagedLocationShare],
        visibilityPolicy: LocationVisibilityPolicy? = nil,
        canCreateShare: Bool? = nil,
        shareBlockReason: LocationShareBlockReason? = nil
    ) {
        self.shares = shares
        self.visibilityPolicy = visibilityPolicy
        self.canCreateShare = canCreateShare
        self.shareBlockReason = shareBlockReason
    }
}

nonisolated enum LocationVisibilityPolicy: String, Codable, Sendable {
    case peopleIFollow = "people_i_follow"
    case followers
    case approvedFollowers = "approved_followers"

    var followingAudienceTitle: String {
        switch self {
        case .peopleIFollow: return "People You Follow"
        case .followers: return "Your Followers"
        case .approvedFollowers: return "Your Approved Followers"
        }
    }

    var followingAudienceDescription: String {
        switch self {
        case .peopleIFollow: return "You and people you follow can view this saved location."
        case .followers: return "You and people who follow you can view this saved location."
        case .approvedFollowers: return "You and people you approved to follow you can view this saved location."
        }
    }
}

nonisolated enum LocationShareBlockReason: String, Codable, Sendable {
    case privateAccount = "private_account"
    case privateLocation = "private_location"
    case notCreator = "not_creator"
    case unavailable
}

nonisolated struct PublicSharedLocation: Decodable, Equatable, Sendable {
    nonisolated enum View: String, Decodable, Sendable {
        case preview
        case full
    }

    let view: View
    let name: String
    let address: String?
    let lat: Double?
    let lng: Double?
    let type: String?
    let photos: [PublicSharedPhoto]
    let expiresAt: String
    let details: String?
    let caption: String?
    let productionNotes: String?
    let access: String?
    let entryPoint: String?
    let parking: String?
    let bestTimeOfDay: String?
    let indoorOutdoor: String?
    let operatingHours: String?
    let permitRequired: Bool?
    let permitCost: Double?
    let restrictions: String?
    let productionDate: String?
    let contactPerson: String?
    let contactPhone: String?
    let contacts: [PublicShareContact]
    let siteAssessment: SiteAssessment?

    // Preview fields are deliberately projected separately from authenticated details.
    private enum CodingKeys: String, CodingKey {
        case view, name, address, lat, lng, type, photos, expiresAt
        case details, caption, productionNotes, access, entryPoint, parking
        case bestTimeOfDay, indoorOutdoor, operatingHours, permitRequired, permitCost, restrictions, productionDate
        case contactPerson, contactPhone, contacts, siteAssessment
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        view = try container.decode(View.self, forKey: .view)
        name = try container.decode(String.self, forKey: .name)
        address = try container.decodeIfPresent(String.self, forKey: .address)
        photos = try container.decode([PublicSharedPhoto].self, forKey: .photos)
        expiresAt = try container.decode(String.self, forKey: .expiresAt)
        productionNotes = try container.decodeIfPresent(String.self, forKey: .productionNotes)
        guard view == .full else {
            guard photos.count <= 1, photos.allSatisfy(\.isPrimary) else {
                throw DecodingError.dataCorruptedError(
                    forKey: .photos, in: container, debugDescription: "Invalid share preview photos"
                )
            }
            lat = nil
            lng = nil
            type = nil
            details = nil
            caption = nil
            access = nil
            entryPoint = nil
            parking = nil
            bestTimeOfDay = nil
            indoorOutdoor = nil
            operatingHours = nil
            permitRequired = nil
            permitCost = nil
            restrictions = nil
            productionDate = nil
            contactPerson = nil
            contactPhone = nil
            contacts = []
            siteAssessment = nil
            return
        }
        lat = try container.decode(Double.self, forKey: .lat)
        lng = try container.decode(Double.self, forKey: .lng)
        type = try container.decodeIfPresent(String.self, forKey: .type)
        details = try container.decodeIfPresent(String.self, forKey: .details)
        caption = try container.decodeIfPresent(String.self, forKey: .caption)
        access = try container.decodeIfPresent(String.self, forKey: .access)
        entryPoint = try container.decodeIfPresent(String.self, forKey: .entryPoint)
        parking = try container.decodeIfPresent(String.self, forKey: .parking)
        bestTimeOfDay = try container.decodeIfPresent(String.self, forKey: .bestTimeOfDay)
        indoorOutdoor = try container.decodeIfPresent(String.self, forKey: .indoorOutdoor)
        operatingHours = try container.decodeIfPresent(String.self, forKey: .operatingHours)
        permitRequired = try container.decode(Bool.self, forKey: .permitRequired)
        permitCost = try container.decode(Double?.self, forKey: .permitCost)
        restrictions = try container.decodeIfPresent(String.self, forKey: .restrictions)
        productionDate = try container.decodeIfPresent(String.self, forKey: .productionDate)
        contactPerson = try container.decode(String?.self, forKey: .contactPerson)
        contactPhone = try container.decode(String?.self, forKey: .contactPhone)
        contacts = try container.decode([PublicShareContact].self, forKey: .contacts)
        siteAssessment = try container.decodeIfPresent(ShareAssessmentSnapshot.self, forKey: .siteAssessment)?.value
    }
}

private nonisolated struct ShareAssessmentSnapshot: Decodable {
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

nonisolated struct PublicShareContact: Decodable, Equatable, Sendable {
    let name: String
    let role: String?
    let email: String?
    let phone: String?
    let notes: String?
}

nonisolated struct PublicSharedPhoto: Decodable, Equatable, Sendable, Identifiable {
    let id: Int
    let url: String
    let expiresAt: String
    let isPrimary: Bool
}

nonisolated struct CreateLocationShareResponse: Decodable, Sendable {
    let shareId: Int
    let shareUrl: String
    let expiresAt: String
}

private nonisolated struct LocationShareListResponse: Decodable, Sendable {
    let shares: [ManagedLocationShare]
}

private nonisolated struct LocationShareManagementResponse: Decodable, Sendable {
    let shares: [ManagedLocationShare]
    let visibilityPolicy: LocationVisibilityPolicy?
    let canCreateShare: Bool?
    let shareBlockReason: LocationShareBlockReason?
}

private nonisolated struct RevokeLocationShareResponse: Decodable, Sendable {
    let success: Bool
    let revokedAt: String
}

nonisolated struct PublicLocationShareResponse: Decodable, Sendable {
    let share: PublicSharedLocation
}

enum LocationShareServiceError: Error {
    case invalidToken
    case invalidShareURL
    case invalidShareResponse
    case revokeFailed
    case visibilityPolicyUnavailable
}

nonisolated enum ShareLinkURLValidator {
    static func validate(_ value: String, localBackendURL: URL? = nil) throws -> URL {
        guard var components = URLComponents(string: value),
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil,
              let token = token(inPercentEncodedPath: components.percentEncodedPath),
              isValidToken(token) else {
            throw LocationShareServiceError.invalidShareURL
        }

        #if DEBUG
        if let localBackendURL, let backend = localBackendComponents(localBackendURL) {
            let host = components.host?.lowercased()
            guard components.scheme?.lowercased() == "http",
                  (components.port ?? 80) == (backend.port ?? 80),
                  host == backend.host?.lowercased() || host == "localhost" || host == "127.0.0.1" else {
                throw LocationShareServiceError.invalidShareURL
            }
            components.host = backend.host
            components.port = backend.port
            guard let url = components.url else { throw LocationShareServiceError.invalidShareURL }
            return url
        }
        #endif

        guard components.scheme?.lowercased() == "https",
              components.host?.lowercased() == "fotolokashen.com",
              components.port == nil || components.port == 443,
              let url = components.url else {
            throw LocationShareServiceError.invalidShareURL
        }
        return url
    }

    #if DEBUG
    static func localBackendComponents(_ url: URL) -> URLComponents? {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              components.scheme?.lowercased() == "http",
              let host = components.host?.lowercased(),
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              components.path.isEmpty || components.path == "/" else { return nil }
        if host == "localhost" || host.hasSuffix(".local") { return components }
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        let octets = parts.compactMap { Int($0) }
        guard octets.count == 4, octets.allSatisfy({ (0...255).contains($0) }) else { return nil }
        let isPrivate = octets[0] == 10 || octets[0] == 127 ||
            (octets[0] == 172 && (16...31).contains(octets[1])) ||
            (octets[0] == 192 && octets[1] == 168)
        return isPrivate ? components : nil
    }
    #endif

    static func isValidToken(_ token: String) -> Bool {
        guard (1...256).contains(token.utf8.count) else { return false }
        return token.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) ||
                (48...57).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private static func token(inPercentEncodedPath path: String) -> String? {
        let prefix = "/s/"
        guard path.hasPrefix(prefix) else { return nil }
        let token = String(path.dropFirst(prefix.count))
        guard !token.isEmpty, !token.contains("/") else { return nil }
        return token
    }
}
