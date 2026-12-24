@testable import fotolokashen
import XCTest

extension APIClientTests {
    func testShareManagementFailsClosedAndLabelsConfirmedAudiences() async {
        let cases: [(String, Bool, String)] = [
            (#","visibilityPolicy":"people_i_follow""#, true, "You and people you follow can view this saved location."),
            (#","visibilityPolicy":"followers""#, true, "You and people who follow you can view this saved location."),
            (#","visibilityPolicy":"approved_followers""#, true, "You and people you approved to follow you can view this saved location."),
            ("", false, "Saved-location audience: unavailable until the current policy is confirmed."),
            (#","visibilityPolicy":null"#, false, "Saved-location audience: unavailable until the current policy is confirmed."),
            (#","visibilityPolicy":"future_policy""#, false, "Saved-location audience: unavailable until the current policy is confirmed.")
        ]
        for (field, allowed, audience) in cases {
            URLProtocolStub.stub(
                json: #"{"shares":[],"canCreateShare":true\#(field)}"#,
                statusCode: 200
            )
            let model = LocationShareManagementModel(
                locationID: 42, visibility: .following, service: LocationShareService(client: client)
            )
            let loaded = expectation(description: "management response \(field)")
            let waiter = ObservationWaiter(model, \.isLoading, fulfilling: loaded) { !$0 }
            model.activate()
            await fulfillment(of: [loaded], timeout: 2)
            waiter.cancel()
            XCTAssertEqual(model.canCreateLink, allowed, field)
            XCTAssertTrue(model.locationAudienceDescription(for: .following).contains(audience), field)
            if !allowed {
                XCTAssertTrue(model.shareAvailabilityDescription.contains("could not be confirmed"), field)
                let count = URLProtocolStub.requestCount
                model.createLink()
                XCTAssertEqual(URLProtocolStub.requestCount, count, field)
                XCTAssertNil(model.shareURL)
            }
            model.deactivate()
        }
    }

    private func waitForShareList(_ model: LocationShareManagementModel, activate: Bool = false) async {
        let loaded = expectation(description: "share management loaded")
        let waiter = ObservationWaiter(model, \.isLoading, fulfilling: loaded) { !$0 }
        if activate {
            model.activate()
        } else {
            model.loadLinks(force: true)
        }
        await fulfillment(of: [loaded], timeout: 2)
        waiter.cancel()
    }

    private func waitForShareRevoke(_ model: LocationShareManagementModel, id: Int) async {
        let finished = expectation(description: "share \(id) revoke finished")
        model.revoke(shareID: id)
        XCTAssertTrue(model.revokingShareIDs.contains(id))
        XCTAssertFalse(model.canCreateLink)
        // Register after the synchronous insertion, before the revoke task can run.
        let waiter = ObservationWaiter(model, \.revokingShareIDs, fulfilling: finished) { !$0.contains(id) }
        await fulfillment(of: [finished], timeout: 2)
        waiter.cancel()
    }

    func testCreatedShareRemainsBlockingAcrossStaleListingsUntilRevoked() async {
        let emptyListing = #"{"shares":[],"visibilityPolicy":"followers","canCreateShare":true}"#
        let listingWithCreated = #"{"shares":[{"shareId":7,"createdAt":"2026-12-01T12:00:00Z","expiresAt":"2099-12-09T12:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#
        URLProtocolStub.stub(json: emptyListing, statusCode: 200)
        let model = LocationShareManagementModel(
            locationID: 42, visibility: .following, service: LocationShareService(client: client)
        )
        defer { model.deactivate() }
        await waitForShareList(model, activate: true)
        XCTAssertTrue(model.canCreateLink)

        URLProtocolStub.stub(
            json: #"{"shareId":7,"shareUrl":"https://fotolokashen.com/s/test_token","expiresAt":"2099-12-09T12:00:00Z"}"#,
            statusCode: 200
        )
        let created = expectation(description: "share creation finished")
        model.createLink()
        XCTAssertTrue(model.isCreating)
        let waiter = ObservationWaiter(model, \.isCreating, fulfilling: created) { !$0 }
        await fulfillment(of: [created], timeout: 2)
        waiter.cancel()
        XCTAssertNotNil(model.shareURL)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        model.finishSharing()

        URLProtocolStub.stub(json: emptyListing, statusCode: 200)
        await waitForShareList(model)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        XCTAssertFalse(model.canCreateLink)
        let count = URLProtocolStub.requestCount
        model.createLink()
        XCTAssertEqual(URLProtocolStub.requestCount, count)
        XCTAssertFalse(model.isCreating)

        URLProtocolStub.stub(json: listingWithCreated, statusCode: 200)
        await waitForShareList(model)
        XCTAssertEqual(model.links.map(\.shareId), [7])

        URLProtocolStub.stub(json: emptyListing, statusCode: 200)
        await waitForShareList(model)
        XCTAssertEqual(model.links.map(\.shareId), [7])
        XCTAssertFalse(model.canCreateLink)

        URLProtocolStub.stub(json: #"{"success":true,"revokedAt":"2026-12-23T16:00:00.000Z"}"#, statusCode: 200)
        await waitForShareRevoke(model, id: 7)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertTrue(model.canCreateLink)

        URLProtocolStub.stub(json: listingWithCreated, statusCode: 200)
        await waitForShareList(model)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertTrue(model.canCreateLink)
    }

    func testExistingSharesBlockCreationUntilAllRevokedAndStaleListsStayFiltered() async {
        let listing = #"{"shares":[{"shareId":8,"createdAt":"2026-12-01T12:00:00Z","expiresAt":"2099-12-01T12:00:00Z"},{"shareId":9,"createdAt":"2026-12-02T12:00:00Z","expiresAt":"2099-12-02T12:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#
        URLProtocolStub.stub(json: listing, statusCode: 200)
        let model = LocationShareManagementModel(
            locationID: 42, visibility: .following, service: LocationShareService(client: client)
        )
        defer { model.deactivate() }
        await waitForShareList(model, activate: true)

        XCTAssertEqual(model.canCreateShare, true)
        XCTAssertEqual(model.links.map(\.shareId), [8, 9])
        XCTAssertFalse(model.canCreateLink)
        XCTAssertTrue(model.shareAvailabilityDescription.contains("Revoke existing links"))
        XCTAssertTrue(model.shareAvailabilityDescription.contains("expire"))
        XCTAssertTrue(model.shareAvailabilityDescription.contains("reopen"))
        let count = URLProtocolStub.requestCount
        model.createLink()
        XCTAssertFalse(model.isCreating)
        XCTAssertEqual(URLProtocolStub.requestCount, count)
        XCTAssertNil(model.shareURL)

        URLProtocolStub.stub(json: #"{"success":true,"revokedAt":"2026-12-23T16:00:00.000Z"}"#, statusCode: 200)
        await waitForShareRevoke(model, id: 8)
        XCTAssertEqual(model.links.map(\.shareId), [9])
        XCTAssertFalse(model.canCreateLink)

        URLProtocolStub.stub(json: listing, statusCode: 200)
        await waitForShareList(model)
        XCTAssertEqual(model.links.map(\.shareId), [9])
        XCTAssertFalse(model.canCreateLink)

        URLProtocolStub.stub(json: #"{"success":true,"revokedAt":"2026-12-23T16:00:00.000Z"}"#, statusCode: 200)
        await waitForShareRevoke(model, id: 9)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertTrue(model.canCreateLink)

        URLProtocolStub.stub(json: listing, statusCode: 200)
        await waitForShareList(model)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertTrue(model.canCreateLink)

        URLProtocolStub.stub(
            json: #"{"shares":[{"shareId":8,"createdAt":"2026-12-01T12:00:00Z","expiresAt":"2099-12-01T12:00:00Z"},{"shareId":10,"createdAt":"2026-12-03T12:00:00Z","expiresAt":"2099-12-03T12:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#,
            statusCode: 200
        )
        await waitForShareList(model)
        XCTAssertEqual(model.links.map(\.shareId), [10])
        XCTAssertFalse(model.canCreateLink)
    }

    func testFailedShareRevokeKeepsCreationBlocked() async {
        let listing = #"{"shares":[{"shareId":8,"createdAt":"2026-12-01T12:00:00Z","expiresAt":"2099-12-01T12:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#
        URLProtocolStub.stub(json: listing, statusCode: 200)
        let model = LocationShareManagementModel(
            locationID: 42, visibility: .following, service: LocationShareService(client: client)
        )
        defer { model.deactivate() }
        await waitForShareList(model, activate: true)
        URLProtocolStub.stub(json: #"{"success":false,"revokedAt":"2026-12-23T16:00:00.000Z"}"#, statusCode: 200)
        await waitForShareRevoke(model, id: 8)

        XCTAssertEqual(model.links.map(\.shareId), [8])
        XCTAssertEqual(model.errorMessage, "Unable to revoke this share link. Try again.")
        XCTAssertFalse(model.canCreateLink)
        let count = URLProtocolStub.requestCount
        model.createLink()
        XCTAssertFalse(model.isCreating)
        XCTAssertEqual(URLProtocolStub.requestCount, count)
        URLProtocolStub.stub(json: listing, statusCode: 200)
        await waitForShareList(model)
        XCTAssertEqual(model.links.map(\.shareId), [8])
        XCTAssertFalse(model.canCreateLink)
    }

    func testRevokingLastShareDoesNotOverrideServerAvailabilityOrPolicy() async {
        URLProtocolStub.stub(
            json: #"{"shares":[{"shareId":8,"createdAt":"2026-12-01T12:00:00Z","expiresAt":"2099-12-01T12:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":false,"shareBlockReason":"private_account"}"#,
            statusCode: 200
        )
        let model = LocationShareManagementModel(
            locationID: 42, visibility: .following, service: LocationShareService(client: client)
        )
        defer { model.deactivate() }
        await waitForShareList(model, activate: true)
        XCTAssertEqual(model.shareAvailabilityDescription, "A private account cannot create a share link.")
        URLProtocolStub.stub(json: #"{"success":true,"revokedAt":"2026-12-23T16:00:00.000Z"}"#, statusCode: 200)
        await waitForShareRevoke(model, id: 8)
        XCTAssertTrue(model.links.isEmpty)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertEqual(model.canCreateShare, false)

        URLProtocolStub.stub(json: #"{"shares":[],"canCreateShare":true}"#, statusCode: 200)
        await waitForShareList(model)
        XCTAssertFalse(model.canCreateLink)
        XCTAssertTrue(model.shareAvailabilityDescription.contains("could not be confirmed"))

        URLProtocolStub.stub(json: #"{"error":"unavailable"}"#, statusCode: 503)
        await waitForShareList(model)
        XCTAssertFalse(model.canCreateLink)

        URLProtocolStub.stub(
            json: #"{"shares":[],"visibilityPolicy":"followers","canCreateShare":true}"#,
            statusCode: 200
        )
        await waitForShareList(model)
        XCTAssertTrue(model.canCreateLink)
    }

    func testRevokingLastShareDoesNotOverrideSavedLocationPrivacy() async {
        let cases: [(LocationVisibility?, String)] = [
            (nil, "audience could not be confirmed"),
            (.private, "visibility and server availability do not match")
        ]
        for (visibility, description) in cases {
            URLProtocolStub.stub(
                json: #"{"shares":[{"shareId":8,"createdAt":"2026-12-01T12:00:00Z","expiresAt":"2099-12-01T12:00:00Z"}],"visibilityPolicy":"followers","canCreateShare":true}"#,
                statusCode: 200
            )
            let model = LocationShareManagementModel(
                locationID: 42, visibility: visibility, service: LocationShareService(client: client)
            )
            await waitForShareList(model, activate: true)
            URLProtocolStub.stub(json: #"{"success":true,"revokedAt":"2026-12-23T16:00:00.000Z"}"#, statusCode: 200)
            await waitForShareRevoke(model, id: 8)
            XCTAssertTrue(model.links.isEmpty)
            XCTAssertFalse(model.canCreateLink)
            XCTAssertTrue(model.shareAvailabilityDescription.contains(description))
            model.deactivate()
        }
    }
}
