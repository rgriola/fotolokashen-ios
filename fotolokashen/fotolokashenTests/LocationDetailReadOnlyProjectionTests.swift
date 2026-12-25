@testable import fotolokashen
import Foundation
import Testing

@Suite("Location detail read-only projections")
struct LocationDetailReadOnlyProjectionTests: LocationDetailTestFixtures {
    @Test("Projection messages distinguish failures, unavailable sources, and redactions")
    @MainActor
    func projectionFailureMessages() {
        #expect(ReadOnlyProjectionMessages.contacts(.available) == nil)
        #expect(ReadOnlyProjectionMessages.contacts(.failed) != nil)
        #expect(ReadOnlyProjectionMessages.assessment(.failed, hasAssessment: false)
            == "Site assessment could not be loaded.")
        #expect(ReadOnlyProjectionMessages.assessment(.unavailable, hasAssessment: false)
            == "Site assessment is unavailable for this location.")
        #expect(ReadOnlyProjectionMessages.assessment(.available, hasAssessment: false)
            == "Site assessment is not available or has not been shared.")
        #expect(ReadOnlyProjectionMessages.assessment(.available, hasAssessment: true) == nil)
    }

    @Test("Public read projections require matching IDs and never use feed fallbacks")
    @MainActor
    func publicReadProjectionRequiresMatchingLocationAndFreshFields() throws {
        let feedLocation = try decodedLocation(
            id: 931,
            contactPerson: "Cached private contact",
            contactPhone: "555-0100",
            assessment: ["lighting": "Cached assessment"],
            extra: ["details": "Feed details are not public projection"]
        )
        let viewModel = LocationDetailViewModel(
            location: feedLocation,
            mode: .readOnly(
                socialLocationId: 88,
                ownerUsername: "saver",
                ownerDisplayName: "Saver",
                inlinePhotos: [],
                source: .publicLocation,
                saverID: 932
            ),
            repository: LocationRepository()
        )
        #expect(viewModel.readOnlyProjection == nil)
        let mismatched = try publicLocationProjection(
            id: 999, contactPerson: "Should not show", contactPhone: "212-555-0123",
            contacts: [["name": "Private"]]
        )
        let first = try #require(viewModel.beginReadOnlyProjectionRequest())
        #expect(viewModel.completeReadOnlyProjection(
            ReadOnlyLocationProjectionResponse(
                publicLocation: mismatched,
                siteAssessment: SiteAssessment(lighting: "Fresh assessment")
            ),
            for: first
        ))
        #expect(viewModel.readOnlyProjection?.contactPerson == nil)
        #expect(viewModel.readOnlyProjection?.contactPhone == nil)
        #expect(viewModel.readOnlyProjection?.contacts.isEmpty == true)
        #expect(viewModel.readOnlyProjection?.siteAssessment?.lighting == "Fresh assessment")

        let redacted = try publicLocationProjection(
            id: 931, contactPerson: nil, contactPhone: nil, contacts: []
        )
        let refresh = try #require(viewModel.beginReadOnlyProjectionRequest())
        #expect(viewModel.completeReadOnlyProjection(
            ReadOnlyLocationProjectionResponse(publicLocation: redacted, siteAssessment: nil),
            for: refresh
        ))
        #expect(viewModel.readOnlyProjection?.contactPerson == nil)
        #expect(viewModel.readOnlyProjection?.contacts.isEmpty == true)
        #expect(viewModel.readOnlyProjection?.siteAssessment == nil)
        #expect(viewModel.currentLocation.contactPerson == "Cached private contact")
        #expect(viewModel.currentLocation.siteAssessment != .unavailable)
        #expect(viewModel.currentLocation.details == "Feed details are not public projection")
    }

    @Test("Friend projections accept authorized public contacts and reject stale reads")
    @MainActor
    func friendProjectionHidesPublicFieldsAndRejectsLateResponses() throws {
        let viewModel = LocationDetailViewModel(
            location: makeLocation(id: 941),
            mode: .readOnly(
                socialLocationId: 89,
                ownerUsername: "friend",
                ownerDisplayName: "Friend",
                inlinePhotos: [],
                source: .friend,
                saverID: 942
            ),
            repository: LocationRepository()
        )
        let publicFields = try publicLocationProjection(
            id: 941, contactPerson: "Public endpoint contact",
            contactPhone: "212-555-0123", contacts: [["name": "Contact"]]
        )
        let stale = try #require(viewModel.beginReadOnlyProjectionRequest())
        let current = try #require(viewModel.beginReadOnlyProjectionRequest())
        #expect(!viewModel.completeReadOnlyProjection(
            ReadOnlyLocationProjectionResponse(
                publicLocation: publicFields,
                siteAssessment: SiteAssessment(power: "Friend assessment")
            ),
            for: stale
        ))
        #expect(viewModel.completeReadOnlyProjection(
            ReadOnlyLocationProjectionResponse(
                publicLocation: publicFields,
                siteAssessment: SiteAssessment(power: "Friend assessment")
            ),
            for: current
        ))
        #expect(viewModel.readOnlyProjection?.contactPerson == "Public endpoint contact")
        #expect(viewModel.readOnlyProjection?.contactPhone == "212-555-0123")
        #expect(viewModel.readOnlyProjection?.contacts.count == 1)
        #expect(viewModel.readOnlyProjection?.siteAssessment?.power == "Friend assessment")

        let failed = try #require(viewModel.beginReadOnlyProjectionRequest())
        #expect(viewModel.completeReadOnlyProjection(nil, for: failed))
        #expect(viewModel.readOnlyProjection == nil)
        let inactive = try #require(viewModel.beginReadOnlyProjectionRequest())
        viewModel.invalidateReadOnlyProjection()
        #expect(!viewModel.completeReadOnlyProjection(
            ReadOnlyLocationProjectionResponse(publicLocation: nil, siteAssessment: nil),
            for: inactive
        ))
        #expect(viewModel.readOnlyProjection == nil)
    }

    @Test("Refresh forwards the verified saver user ID and explicit provenance")
    @MainActor
    func readOnlyRefreshForwardsSourceAndSaverID() async {
        let response = ReadOnlyLocationProjectionResponse(
            publicLocation: nil,
            siteAssessment: SiteAssessment(lighting: "Verified")
        )
        let loader = FakeReadOnlyProjectionLoader(response: response)
        let viewModel = LocationDetailViewModel(
            location: makeLocation(id: 951),
            mode: .readOnly(
                socialLocationId: 9501,
                ownerUsername: "profile",
                ownerDisplayName: "Profile",
                inlinePhotos: [],
                source: .friend,
                saverID: 952
            ),
            repository: LocationRepository(),
            readOnlyProjectionLoader: loader
        )

        await viewModel.refreshReadOnlyProjection()
        #expect(loader.locationIDs == [951])
        #expect(loader.saverIDs == [952])
        #expect(loader.sources == [.friend])
        #expect(viewModel.readOnlyProjection?.siteAssessment?.lighting == "Verified")
    }

}

@Suite("Location detail projection lifecycle")
struct LocationDetailProjectionLifecycleTests: LocationDetailTestFixtures {
    @Test("A redacted assessment is not reported as an endpoint failure")
    @MainActor
    func redactedAssessmentRemainsAvailable() async throws {
        let contact = try publicLocationProjection(id: 951, contactPerson: nil, contactPhone: nil, contacts: [])
        let response = try await LocationService.loadReadOnlyProjections(
            saverID: 952, source: .friend, checkAllowed: {},
            loadPublic: { contact }, loadAssessment: { _ in nil }
        )
        #expect(response.siteAssessment == nil)
        #expect(response.siteAssessmentStatus == .available)
    }

    @Test("Projection endpoints fail independently and assessment uses the requested saver source")
    @MainActor
    func independentReadOnlyProjections() async throws {
        let contact = try publicLocationProjection(
            id: 951, contactPerson: "Public", contactPhone: nil, contacts: []
        )
        var friendSaver: Int?
        let assessmentOnly = try await LocationService.loadReadOnlyProjections(
            saverID: 952, source: .friend, checkAllowed: {},
            loadPublic: { throw RecoveryTestError.refreshFailed },
            loadAssessment: { source in
                if case .friend(let saver) = source { friendSaver = saver }
                return SiteAssessment(lighting: "Friend")
            }
        )
        #expect(assessmentOnly.publicLocation == nil)
        #expect(assessmentOnly.publicLocationStatus == .failed)
        #expect(assessmentOnly.siteAssessmentStatus == .available)
        #expect(assessmentOnly.siteAssessment?.lighting == "Friend")
        #expect(friendSaver == 952)

        var publicSaver: Int?
        let contactOnly = try await LocationService.loadReadOnlyProjections(
            saverID: 952, source: .publicLocation, checkAllowed: {},
            loadPublic: { contact },
            loadAssessment: { source in
                if case .publicLocation(let saver) = source { publicSaver = saver }
                throw RecoveryTestError.refreshFailed
            }
        )
        #expect(contactOnly.publicLocation?.contactPerson == "Public")
        #expect(contactOnly.siteAssessment == nil)
        #expect(contactOnly.publicLocationStatus == .available)
        #expect(contactOnly.siteAssessmentStatus == .failed)
        #expect(publicSaver == 952)

        for invalidSaver in [nil, 0, -1, Int(Int32.max) + 1] as [Int?] {
            var assessmentCalled = false
            let result = try await LocationService.loadReadOnlyProjections(
                saverID: invalidSaver, source: .friend, checkAllowed: {},
                loadPublic: { contact },
                loadAssessment: { _ in
                    assessmentCalled = true
                    return nil
                }
            )
            #expect(result.publicLocation?.contactPerson == "Public")
            #expect(result.siteAssessmentStatus == .unavailable)
            #expect(!assessmentCalled)
        }

        var allowed = true
        var assessmentCalled = false
        do {
            _ = try await LocationService.loadReadOnlyProjections(
                saverID: 952, source: .friend,
                checkAllowed: { if !allowed { throw CancellationError() } },
                loadPublic: {
                    allowed = false
                    throw RecoveryTestError.refreshFailed
                },
                loadAssessment: { _ in
                    assessmentCalled = true
                    return nil
                }
            )
            Issue.record("Invalidated session should cancel the projection")
        } catch is CancellationError {
            #expect(!assessmentCalled)
        }
    }

    @Test("Missing saver still loads public contacts without trusting an assessment")
    @MainActor
    func readOnlyRefreshWithoutSaver() async throws {
        let contact = try publicLocationProjection(
            id: 953, contactPerson: "Public", contactPhone: nil, contacts: []
        )
        let loader = FakeReadOnlyProjectionLoader(response: .init(
            publicLocation: contact, siteAssessment: SiteAssessment(lighting: "Unverified")
        ))
        let viewModel = LocationDetailViewModel(
            location: makeLocation(id: 953),
            mode: .readOnly(socialLocationId: 1, ownerUsername: "friend", ownerDisplayName: "Friend",
                            inlinePhotos: [], source: .friend, saverID: nil),
            repository: LocationRepository(), readOnlyProjectionLoader: loader
        )
        await viewModel.refreshReadOnlyProjection()
        #expect(loader.saverIDs.count == 1 && loader.saverIDs[0] == nil)
        #expect(viewModel.readOnlyProjection?.contactPerson == "Public")
        #expect(viewModel.readOnlyProjection?.siteAssessment == nil)
    }

    @Test("Delayed projection cannot publish after session, context, inactivity, or cancellation")
    @MainActor
    func delayedReadOnlyProjectionIsFenced() async {
        for change in 0..<6 {
            let loader = DelayedReadOnlyProjectionLoader()
            let auth = ProjectionTestAuth()
            let location = makeLocation(id: 954)
            let viewModel = LocationDetailViewModel(
                location: location,
                mode: .readOnly(socialLocationId: 1, ownerUsername: "friend", ownerDisplayName: "Friend",
                                inlinePhotos: [], source: .friend, saverID: 955),
                repository: LocationRepository(), readOnlyProjectionLoader: loader,
                sceneInitiallyActive: false
            )
            // A delayed activation must not permit work while initially inactive.
            await viewModel.refreshReadOnlyProjection()
            #expect(loader.callCount == 0)
            viewModel.activateReadOnlyProjectionRefresh(authService: auth)
            let task = Task { await viewModel.refreshReadOnlyProjection() }
            await loader.waitUntilStarted()
            switch change {
            case 0: auth.rotate()
            case 1:
                viewModel.updateReadOnlyContext(ReadOnlyLocationContext(
                    id: 1, location: location, ownerUsername: "friend", ownerDisplayName: "Friend",
                    photos: [], source: .friend, saverID: 956
                ))
            case 2: viewModel.invalidateReadOnlyProjection()
            case 3: task.cancel()
            case 4: auth.allowed = false
            default: _ = viewModel.beginReadOnlyProjectionRequest()
            }
            loader.release()
            await task.value
            #expect(viewModel.readOnlyProjection == nil)
        }
    }

    @Test("Map handoff keeps the save ID distinct from the saver user ID")
    @MainActor
    func mapContextPreservesFeedProvenanceIdentifiers() {
        let feedLocation = MapSocialLocation(
            id: 961,
            placeId: nil,
            name: "Feed location",
            address: nil,
            city: nil,
            state: nil,
            lat: 40.7,
            lng: -73.9,
            type: "BROLL",
            rating: nil,
            caption: nil,
            tags: nil,
            savedAt: nil,
            user: SocialLocationUser(
                id: 962,
                username: "saver",
                firstName: nil,
                lastName: nil,
                avatar: nil
            )
        )
        let context = ReadOnlyLocationContext(
            socialLocation: feedLocation,
            source: .friend,
            saverID: feedLocation.user?.id
        )

        #expect(context.id == 961)
        #expect(context.location.id == 961)
        #expect(context.saverID == 962)
        #expect(context.source == .friend)
    }

    @Test("Changing read-only provenance clears and rejects the previous projection")
    @MainActor
    func provenanceChangeInvalidatesReadOnlyRequest() throws {
        let location = MapSocialLocation(
            id: 971,
            placeId: nil,
            name: "Feed location",
            address: nil,
            city: nil,
            state: nil,
            lat: 40.7,
            lng: -73.9,
            type: "BROLL",
            rating: nil,
            caption: nil,
            tags: nil,
            savedAt: nil,
            user: SocialLocationUser(
                id: 972,
                username: "saver",
                firstName: nil,
                lastName: nil,
                avatar: nil
            )
        )
        let friendContext = ReadOnlyLocationContext(
            socialLocation: location, source: .friend, saverID: 972
        )
        let viewModel = LocationDetailViewModel(
            location: friendContext.location,
            mode: .readOnly(
                socialLocationId: friendContext.id,
                ownerUsername: friendContext.ownerUsername,
                ownerDisplayName: friendContext.ownerDisplayName,
                inlinePhotos: [],
                source: friendContext.source,
                saverID: friendContext.saverID
            ),
            repository: LocationRepository()
        )
        let priorRequest = try #require(viewModel.beginReadOnlyProjectionRequest())
        let publicContext = ReadOnlyLocationContext(
            socialLocation: location, source: .publicLocation, saverID: 972
        )
        viewModel.updateReadOnlyContext(publicContext)

        #expect(viewModel.readOnlyProjection == nil)
        #expect(!viewModel.completeReadOnlyProjection(
            ReadOnlyLocationProjectionResponse(
                publicLocation: nil,
                siteAssessment: SiteAssessment(lighting: "Stale friend data")
            ),
            for: priorRequest
        ))
        viewModel.activateReadOnlyProjectionRefresh()
        let request = try #require(viewModel.beginReadOnlyProjectionRequest())
        #expect(request.source == .publicLocation)
        #expect(request.saverID == 972)
    }

}
