import CoreLocation
import Foundation
import Observation

nonisolated struct PlaceSuggestion: Identifiable, Hashable {
    let placeId: String
    let title: String
    let subtitle: String

    var id: String { placeId }
}

nonisolated struct ResolvedPlace {
    let coordinate: CLLocationCoordinate2D
    let address: GeocodedAddress
}

/// Searches Google Places (New) for the map search bar. Distinct from LocationStore's search,
/// which only searches the user's own saved Location records.
@Observable
@MainActor
final class MapPlaceSearchService {
    typealias Transport = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private(set) var suggestions: [PlaceSuggestion] = []
    var queryFragment: String = "" {
        didSet {
            guard queryFragment != oldValue else { return }
            queryDidChange()
        }
    }
    private(set) var isSearching = false
    private(set) var errorMessage: String?

    @ObservationIgnored private(set) var suggestionTask: Task<Void, Never>?
    @ObservationIgnored private var resolveID: UUID?
    /// Google bills the keystrokes and the following details lookup as one session.
    @ObservationIgnored private var sessionToken = UUID().uuidString
    @ObservationIgnored private let apiKey: String
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let transport: Transport

    init(
        apiKey: String? = nil,
        debounce: Duration = .milliseconds(300),
        transport: @escaping Transport = { try await URLSession.shared.data(for: $0) }
    ) {
        self.apiKey = apiKey ?? ConfigLoader.shared.googleMapsAPIKey
        self.debounce = debounce
        self.transport = transport
    }

    func clear() {
        queryFragment = ""
        queryDidChange()
    }

    /// Resolves a tapped suggestion to a coordinate and address.
    /// Throws `CancellationError` if the search changed while waiting.
    func resolve(_ suggestion: PlaceSuggestion) async throws -> ResolvedPlace {
        suggestionTask?.cancel()
        let requestID = UUID()
        resolveID = requestID
        isSearching = true
        let token = sessionToken
        sessionToken = UUID().uuidString
        defer {
            if resolveID == requestID {
                isSearching = false
                resolveID = nil
            }
        }

        var components = URLComponents(string: "https://places.googleapis.com/v1/places/")
        components?.path += suggestion.placeId
        components?.queryItems = [URLQueryItem(name: "sessionToken", value: token)]
        guard let url = components?.url else { throw PlaceSearchError.unavailable }
        var request = authorizedRequest(url)
        request.setValue("id,formattedAddress,addressComponents,location", forHTTPHeaderField: "X-Goog-FieldMask")

        let place: PlaceDetails = try await send(request)
        guard resolveID == requestID else { throw CancellationError() }
        return place.resolved(fallbackAddress: [suggestion.title, suggestion.subtitle]
            .filter { !$0.isEmpty }
            .joined(separator: ", "))
    }

    private func queryDidChange() {
        suggestions = []
        errorMessage = nil
        resolveID = nil
        isSearching = false
        suggestionTask?.cancel()
        suggestionTask = nil

        let query = queryFragment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        suggestionTask = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            await self?.loadSuggestions(for: query)
        }
    }

    private func loadSuggestions(for query: String) async {
        do {
            guard let url = URL(string: "https://places.googleapis.com/v1/places:autocomplete") else { return }
            var request = authorizedRequest(url)
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(["input": query, "sessionToken": sessionToken])
            let response: AutocompleteResponse = try await send(request)
            guard !Task.isCancelled else { return }
            suggestions = response.suggestions?.compactMap(\.placePrediction?.suggestion) ?? []
        } catch {
            guard !Task.isCancelled else { return }
            dlog("MapPlaceSearchService", "Place suggestions failed")
            errorMessage = PlaceSearchError.unavailable.localizedDescription
        }
    }

    private func authorizedRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(apiKey, forHTTPHeaderField: "X-Goog-Api-Key")
        // Lets the key be restricted to this app in Google Cloud.
        request.setValue(Bundle.main.bundleIdentifier, forHTTPHeaderField: "X-Ios-Bundle-Identifier")
        return request
    }

    private func send<Response: Decodable>(_ request: URLRequest) async throws -> Response {
        let (data, response) = try await transport(request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw PlaceSearchError.unavailable }
        return try JSONDecoder().decode(Response.self, from: data)
    }
}

enum PlaceSearchError: Error, LocalizedError {
    case unavailable

    var errorDescription: String? {
        "Place search is unavailable. Try again, or tap the map to choose a location."
    }
}

// MARK: - Google responses

private nonisolated struct AutocompleteResponse: Decodable {
    struct Entry: Decodable {
        let placePrediction: Prediction?
    }

    struct Prediction: Decodable {
        struct Text: Decodable {
            let text: String
        }

        struct Format: Decodable {
            let mainText: Text
            let secondaryText: Text?
        }

        let placeId: String
        let structuredFormat: Format

        var suggestion: PlaceSuggestion {
            PlaceSuggestion(
                placeId: placeId,
                title: structuredFormat.mainText.text,
                subtitle: structuredFormat.secondaryText?.text ?? ""
            )
        }
    }

    let suggestions: [Entry]?
}

private nonisolated struct PlaceDetails: Decodable {
    struct Component: Decodable {
        let longText: String?
        let shortText: String?
        let types: [String]?
    }

    struct Point: Decodable {
        let latitude: Double
        let longitude: Double
    }

    let id: String
    let formattedAddress: String?
    let addressComponents: [Component]?
    let location: Point

    func resolved(fallbackAddress: String) -> ResolvedPlace {
        func component(_ type: String) -> Component? {
            addressComponents?.first { $0.types?.contains(type) == true }
        }

        return ResolvedPlace(
            coordinate: CLLocationCoordinate2D(latitude: location.latitude, longitude: location.longitude),
            address: GeocodedAddress(
                placeId: id,
                formattedAddress: formattedAddress ?? fallbackAddress,
                streetNumber: component("street_number")?.longText,
                street: component("route")?.longText,
                city: component("locality")?.longText,
                state: component("administrative_area_level_1")?.shortText,
                zipcode: component("postal_code")?.longText
            )
        )
    }
}
