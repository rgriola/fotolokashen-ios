import CoreLocation
import XCTest
@testable import fotolokashen

nonisolated final class MapPlaceSearchServiceTests: XCTestCase {
    private static func respond(_ request: URLRequest, _ json: String, status: Int = 200) -> (Data, URLResponse) {
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        return (Data(json.utf8), response)
    }

    @MainActor
    func testSuggestionsAndResolvedAddressComeFromGoogle() async throws {
        let service = MapPlaceSearchService(apiKey: "test", debounce: .zero) { request in
            if request.url!.path.hasSuffix(":autocomplete") {
                return Self.respond(request, """
                {"suggestions":[{"placePrediction":{"placeId":"abc","structuredFormat":
                {"mainText":{"text":"Observatory"},"secondaryText":{"text":"Los Angeles"}}}}]}
                """)
            }
            return Self.respond(request, """
            {"id":"abc","formattedAddress":"2800 E Observatory Rd","location":{"latitude":34.1,"longitude":-118.3},
            "addressComponents":[{"longText":"California","shortText":"CA","types":["administrative_area_level_1"]}]}
            """)
        }

        service.queryFragment = "Obs"
        await service.suggestionTask?.value
        let suggestion = try XCTUnwrap(service.suggestions.first)
        XCTAssertEqual(suggestion.title, "Observatory")

        let place = try await service.resolve(suggestion)
        XCTAssertEqual(place.address.placeId, "abc")
        XCTAssertEqual(place.address.state, "CA")
        XCTAssertEqual(place.coordinate.latitude, 34.1)
    }

    @MainActor
    func testFailureShowsMessageAndClearRemovesIt() async {
        let service = MapPlaceSearchService(apiKey: "test", debounce: .zero) { request in
            Self.respond(request, "{}", status: 403)
        }

        service.queryFragment = "Park"
        await service.suggestionTask?.value
        XCTAssertNotNil(service.errorMessage)

        service.clear()
        XCTAssertNil(service.errorMessage)
        XCTAssertNil(service.suggestionTask)
    }

    @MainActor
    func testClearingDuringResolveDiscardsTheResult() async {
        let (started, startedContinuation) = AsyncStream.makeStream(of: Void.self)
        let (release, releaseContinuation) = AsyncStream.makeStream(of: Void.self)
        let service = MapPlaceSearchService(apiKey: "test") { request in
            startedContinuation.yield()
            for await _ in release { break }
            return Self.respond(request, #"{"id":"abc","location":{"latitude":1,"longitude":2}}"#)
        }

        let resolve = Task {
            try await service.resolve(PlaceSuggestion(placeId: "abc", title: "Park", subtitle: ""))
        }
        for await _ in started { break }
        service.clear()
        releaseContinuation.yield()

        do {
            _ = try await resolve.value
            XCTFail("Expected the cancelled search to be discarded")
        } catch {
            XCTAssertTrue(error is CancellationError)
        }
    }
}
