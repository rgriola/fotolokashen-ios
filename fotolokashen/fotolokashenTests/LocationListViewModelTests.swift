@testable import fotolokashen
import XCTest

/// Unit tests for `LocationListViewModel`'s pure merge/dedupe logic that combines
/// own locations with friends'/public locations for the "My Spots" list.
final class LocationListViewModelTests: XCTestCase {

    // MARK: - Helpers

    @MainActor
    private func makeLocation(id: Int, name: String = "Own", type: String = "BROLL") -> Location {
        Location(
            id: id,
            name: name,
            address: "123 Main St",
            latitude: 40.7128,
            longitude: -74.0060,
            type: type,
            placeId: "place-\(id)",
            createdAt: "2026-01-16T12:00:00Z",
            photosCount: 0,
            thumbnailUrl: nil
        )
    }

    @MainActor
    private func makeSocialLocation(
        id: Int, name: String = "Social", username: String = "friend1", userID: Int = 99
    ) -> MapSocialLocation {
        MapSocialLocation(
            id: id,
            placeId: "place-\(id)",
            name: name,
            address: "456 Side St",
            city: "Brooklyn",
            state: "NY",
            lat: 40.7,
            lng: -73.9,
            type: "BROLL",
            rating: nil,
            caption: nil,
            tags: nil,
            savedAt: "2026-01-15T12:00:00Z",
            user: SocialLocationUser(id: userID, username: username, firstName: "Friend", lastName: "One", avatar: nil)
        )
    }

    // MARK: - Tests

    @MainActor
    func testMergeReturnsEmptyForEmptyInputs() {
        let result = LocationListViewModel.mergeLocations(own: [], friends: [], public: [])
        XCTAssertTrue(result.isEmpty)
    }

    @MainActor
    func testMergeOwnOnlyPreservesOrderAndSource() {
        let own = [makeLocation(id: 1, name: "A"), makeLocation(id: 2, name: "B")]

        let result = LocationListViewModel.mergeLocations(own: own, friends: [], public: [])

        XCTAssertEqual(result.map { $0.id }, [1, 2])
        XCTAssertTrue(result.allSatisfy { $0.source == .own })
    }

    @MainActor
    func testMergeAppendsFriendsThenPublicAfterOwn() {
        let own = [makeLocation(id: 1)]
        let friends = [makeSocialLocation(id: 2)]
        let publicLocations = [makeSocialLocation(id: 3)]

        let result = LocationListViewModel.mergeLocations(own: own, friends: friends, public: publicLocations)

        XCTAssertEqual(result.map { $0.id }, [1, 2, 3])
        XCTAssertEqual(result.map { $0.source }, [.own, .friend, .public])
    }

    @MainActor
    func testOwnLocationWinsOverDuplicateFriendId() {
        let own = [makeLocation(id: 5, name: "Mine")]
        let friends = [makeSocialLocation(id: 5, name: "Theirs")]

        let result = LocationListViewModel.mergeLocations(own: own, friends: friends, public: [])

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.source, .own)
        XCTAssertEqual(result.first?.location.name, "Mine")
    }

    @MainActor
    func testFriendWinsOverDuplicatePublicId() {
        let friends = [makeSocialLocation(id: 7, name: "FromFriend")]
        let publicLocations = [makeSocialLocation(id: 7, name: "FromPublic")]

        let result = LocationListViewModel.mergeLocations(own: [], friends: friends, public: publicLocations)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.source, .friend)
        XCTAssertEqual(result.first?.location.name, "FromFriend")
    }

    @MainActor
    func testDuplicateIdsWithinSameSourceListCollapseToOne() {
        let friends = [makeSocialLocation(id: 8, name: "First"), makeSocialLocation(id: 8, name: "Second")]

        let result = LocationListViewModel.mergeLocations(own: [], friends: friends, public: [])

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result.first?.location.name, "First")
    }

    @MainActor
    func testFriendPublicSourcedLocationsCarrySocialLocationForNavigation() {
        let friendSocial = makeSocialLocation(id: 10)
        let result = LocationListViewModel.mergeLocations(own: [], friends: [friendSocial], public: [])

        XCTAssertEqual(result.first?.socialLocation, friendSocial)
    }

    @MainActor
    func testSocialSaveDateIsNotReportedAsLocationCreationDate() throws {
        let social = makeSocialLocation(id: 10)
        let friend = try XCTUnwrap(
            LocationListViewModel.mergeLocations(own: [], friends: [social], public: []).first
        )
        let publicLocation = try XCTUnwrap(
            LocationListViewModel.mergeLocations(own: [], friends: [], public: [social]).first
        )
        let expected = try XCTUnwrap(ISO8601DateFormatter().date(from: try XCTUnwrap(social.savedAt)))

        for item in [friend, publicLocation] {
            XCTAssertEqual(item.location.savedAt, social.savedAt)
            XCTAssertNil(item.location.createdDate)
            XCTAssertEqual(item.dateForSorting, expected)
        }
        let context = ReadOnlyLocationContext(socialLocation: social)
        XCTAssertEqual(context.location.savedAt, social.savedAt)
        XCTAssertNil(context.location.createdDate)
    }

    @MainActor
    func testOwnSortingStillUsesCreationDateInsteadOfSaveDate() throws {
        var location = makeLocation(id: 1)
        location.savedAt = "2026-03-01T00:00:00Z"
        let own = try XCTUnwrap(
            LocationListViewModel.mergeLocations(own: [location], friends: [], public: []).first
        )

        XCTAssertEqual(own.dateForSorting, location.createdDate)
        XCTAssertNotEqual(own.dateForSorting, location.savedDate)
    }

    @MainActor
    func testMissingOrInvalidSocialSaveDateDoesNotInventSortDate() throws {
        for field in ["", #","savedAt":"not-a-date""#] {
            let json = #"{"id":10,"name":"Social","lat":40.7,"lng":-73.9\#(field)}"#
            let social = try JSONDecoder().decode(MapSocialLocation.self, from: Data(json.utf8))
            let item = try XCTUnwrap(
                LocationListViewModel.mergeLocations(own: [], friends: [social], public: []).first
            )
            XCTAssertNil(item.location.createdDate)
            XCTAssertNil(item.dateForSorting)
        }
    }

    @MainActor
    func testSocialAssessmentProjectionPreservesOmissionNullAndAuthorizedObject() throws {
        let cases: [(String, SiteAssessmentAvailability)] = [
            ("", .unavailable),
            (#","siteAssessment":null"#, .empty),
            (#","siteAssessment":{"lighting":"Morning"}"#, .available(SiteAssessment(lighting: "Morning")))
        ]

        for (field, expected) in cases {
            let json = #"{"id":10,"name":"Social","lat":40.7,"lng":-73.9\#(field)}"#
            let social = try JSONDecoder().decode(MapSocialLocation.self, from: Data(json.utf8))
            let encoded = try XCTUnwrap(
                JSONSerialization.jsonObject(with: JSONEncoder().encode(social)) as? [String: Any]
            )
            let friend = try XCTUnwrap(
                LocationListViewModel.mergeLocations(own: [], friends: [social], public: []).first
            )
            let publicLocation = try XCTUnwrap(
                LocationListViewModel.mergeLocations(own: [], friends: [], public: [social]).first
            )

            XCTAssertEqual(social.siteAssessment, expected)
            XCTAssertEqual(friend.location.siteAssessment, expected)
            XCTAssertEqual(publicLocation.location.siteAssessment, expected)
            XCTAssertEqual(ReadOnlyLocationContext(socialLocation: social).location.siteAssessment, expected)
            switch expected {
            case .unavailable: XCTAssertNil(encoded["siteAssessment"])
            case .empty: XCTAssertTrue(encoded["siteAssessment"] is NSNull)
            case .available:
                XCTAssertEqual((encoded["siteAssessment"] as? [String: Any])?["lighting"] as? String, "Morning")
            }
        }
    }

    func testMalformedSocialAssessmentIsRejected() {
        let json = #"{"id":10,"name":"Social","lat":40.7,"lng":-73.9,"siteAssessment":false}"#
        XCTAssertThrowsError(try JSONDecoder().decode(MapSocialLocation.self, from: Data(json.utf8)))
    }

    @MainActor
    func testSocialFeedPhotoShapesSurviveDecodingAndListProjection() throws {
        let json = """
        {"locations":[
          {"id":10,"name":"Friend","lat":40.7,"lng":-73.9,
           "photos":[{"id":42,"imagekitFilePath":"/friend.jpg","isPrimary":false,
             "sizes":{"thumbnail":"https://images.example.test/friend.jpg?ik-s=test&ik-t=4102444800"}}]},
          {"id":11,"name":"Public","lat":40.7,"lng":-73.9,
           "photos":[{"imagekitFilePath":"/public.jpg",
             "sizes":{"card":"https://images.example.test/public.jpg?ik-s=test&ik-t=4102444800"}}]},
          {"id":12,"name":"No photos","lat":40.7,"lng":-73.9,"photos":[]},
          {"id":13,"name":"Photos omitted","lat":40.7,"lng":-73.9}
        ]}
        """
        let response = try JSONDecoder().decode(MapSocialLocationsResponse.self, from: Data(json.utf8))
        let friend = try XCTUnwrap(response.locations.first)
        let publicLocation = response.locations[1]
        let friendPhoto = try XCTUnwrap(friend.photos?.first)
        let publicPhoto = try XCTUnwrap(publicLocation.photos?.first)

        XCTAssertEqual(friendPhoto.id, 42)
        XCTAssertEqual(friendPhoto.isPrimary, false)
        XCTAssertEqual(friendPhoto.sizes?.thumbnail, "https://images.example.test/friend.jpg?ik-s=test&ik-t=4102444800")
        XCTAssertNil(publicPhoto.id)
        XCTAssertNil(publicPhoto.isPrimary)
        XCTAssertEqual(publicPhoto.imagekitFilePath, "/public.jpg")
        XCTAssertEqual(publicPhoto.sizes?.card, "https://images.example.test/public.jpg?ik-s=test&ik-t=4102444800")
        XCTAssertEqual(response.locations[2].photos?.count, 0)
        XCTAssertNil(response.locations[3].photos)

        let items = LocationListViewModel.mergeLocations(own: [], friends: [friend], public: [publicLocation])
        XCTAssertEqual(items.first?.socialLocation?.photos?.first?.id, 42)
        XCTAssertEqual(items.last?.socialLocation?.photos?.first?.imagekitFilePath, "/public.jpg")
    }

    func testSocialFeedRejectsPhotoWithoutFilePath() {
        let json = #"{"locations":[{"id":10,"name":"Spot","lat":1,"lng":2,"photos":[{"id":42}]}]}"#
        XCTAssertThrowsError(try JSONDecoder().decode(MapSocialLocationsResponse.self, from: Data(json.utf8)))
    }

    @MainActor
    func testOwnSourcedLocationHasNoSocialLocation() {
        let result = LocationListViewModel.mergeLocations(own: [makeLocation(id: 1)], friends: [], public: [])

        XCTAssertNil(result.first?.socialLocation)
    }

    @MainActor
    func testRevalidationRequiresSameLocationAndOwner() async {
        let original = makeSocialLocation(id: 10, userID: 1)
        let otherOwner = makeSocialLocation(id: 10, userID: 2)
        let loader = SocialLoader(locations: [original])
        let model = LocationListViewModel(loadFriends: { try loader.load() })

        model.activate()
        await model.toggleFriends()
        XCTAssertTrue(model.canShow(original, from: .friend))
        loader.locations = [otherOwner]
        await model.refreshEnabledSources()

        XCTAssertFalse(model.canShow(original, from: .friend))
        XCTAssertTrue(model.canShow(otherOwner, from: .friend))
    }

    @MainActor
    func testFailedFriendRefreshHidesOnlyFriendsAndReportsError() async {
        let friend = makeSocialLocation(id: 1)
        let publicLocation = makeSocialLocation(id: 2)
        let loader = SocialLoader(locations: [friend])
        let model = LocationListViewModel(
            loadFriends: { try loader.load() },
            loadPublic: { [publicLocation] }
        )

        model.activate()
        await model.toggleFriends()
        await model.togglePublic()
        loader.fails = true
        await model.refreshEnabledSources()

        XCTAssertFalse(model.canShow(friend, from: .friend))
        XCTAssertTrue(model.canShow(publicLocation, from: .public))
        XCTAssertNotNil(model.friendsError)
        XCTAssertNil(model.publicError)
    }

    @MainActor
    func testHidingRejectsInFlightSocialResponse() async {
        let loader = SuspendedSocialLoader()
        let model = LocationListViewModel(loadFriends: { await loader.load() })
        model.activate()
        let request = Task { await model.toggleFriends() }
        while !loader.isWaiting { await Task.yield() }

        model.hideSocialLocations()
        loader.resume(with: [makeSocialLocation(id: 1)])
        await request.value

        XCTAssertTrue(model.friendLocations.isEmpty)
    }

    @MainActor
    func testSwitchingOffRejectsInFlightSocialResponse() async {
        let loader = SuspendedSocialLoader()
        let model = LocationListViewModel(loadFriends: { await loader.load() })
        model.activate()
        let request = Task { await model.toggleFriends() }
        while !loader.isWaiting { await Task.yield() }

        await model.toggleFriends()
        loader.resume(with: [makeSocialLocation(id: 1)])
        await request.value

        XCTAssertFalse(model.showFriends)
        XCTAssertTrue(model.friendLocations.isEmpty)
    }

    @MainActor
    func testInactiveFeedWaitsUntilReactivationToLoad() async {
        let location = makeSocialLocation(id: 1)
        let loader = SocialLoader(locations: [location])
        let model = LocationListViewModel(loadFriends: { try loader.load() })

        await model.toggleFriends()
        await model.refreshEnabledSources()
        XCTAssertTrue(model.friendLocations.isEmpty)

        model.activate()
        await model.refreshEnabledSources()
        XCTAssertTrue(model.canShow(location, from: .friend))
    }
}

@MainActor
private final class SocialLoader {
    enum Failure: Error { case unavailable }
    var locations: [MapSocialLocation]
    var fails = false

    init(locations: [MapSocialLocation]) {
        self.locations = locations
    }

    func load() throws -> [MapSocialLocation] {
        if fails { throw Failure.unavailable }
        return locations
    }
}

@MainActor
private final class SuspendedSocialLoader {
    private var continuation: CheckedContinuation<[MapSocialLocation], Never>?
    var isWaiting: Bool { continuation != nil }

    func load() async -> [MapSocialLocation] {
        await withCheckedContinuation { continuation = $0 }
    }

    func resume(with locations: [MapSocialLocation]) {
        continuation?.resume(returning: locations)
        continuation = nil
    }
}
