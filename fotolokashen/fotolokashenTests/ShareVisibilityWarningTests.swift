@testable import fotolokashen
import Foundation
import Testing

/// Describes the server's verified link-access rules.
@Suite("Share visibility warning")
@MainActor
struct ShareVisibilityWarningTests {
    private func unconfirmed() throws -> LocationVisibility {
        try JSONDecoder().decode(LocationVisibility.self, from: Data(#""future-value""#.utf8))
    }

    @Test("Public locations do not require a restrictive warning")
    func publicHasNoWarning() {
        #expect(ShareVisibilityWarning.warning(for: .public) == nil)
    }

    @Test("Link disclosure conditions access on location visibility")
    func linkDisclosureDescribesVisibilityRules() {
        let disclosure = ShareVisibilityWarning.publicDisclosure
        let lowercased = disclosure.lowercased()
        #expect(lowercased.contains("links for public locations can be viewed without signing in"))
        #expect(lowercased.contains("links for following locations require sign-in"))
        #expect(lowercased.contains("applicable relationships"))
        #expect(lowercased.contains("private locations cannot be shared"))
        #expect(lowercased.contains("up to seven days"))
        #expect(!lowercased.contains("all links can be viewed without signing in"))
    }

    @Test("Private locations warn with the link disclosure")
    func privateWarns() throws {
        let warning = try #require(ShareVisibilityWarning.warning(for: .private))
        #expect(warning.title == "Private Location")
        #expect(warning.message == ShareVisibilityWarning.publicDisclosure)
        #expect(warning.severity == .warning)
        #expect(warning.style == .alert)
    }

    @Test("Following warnings name the policy's audience", arguments: [
        (LocationVisibilityPolicy.peopleIFollow, "People You Follow",
         "You and people you follow can view this saved location."),
        (.followers, "Your Followers",
         "You and people who follow you can view this saved location."),
        (.approvedFollowers, "Your Approved Followers",
         "You and people you approved to follow you can view this saved location.")
    ])
    func followingWarns(policy: LocationVisibilityPolicy, title: String, description: String) throws {
        let warning = try #require(ShareVisibilityWarning.warning(for: .following, policy: policy))
        #expect(warning.title == title)
        #expect(warning.message == ShareVisibilityWarning.publicDisclosure)
        #expect(policy.followingAudienceTitle == title)
        #expect(policy.followingAudienceDescription == description)
    }

    @Test("Following without a policy warns that the audience is unavailable")
    func missingPolicyWarns() throws {
        let warning = try #require(ShareVisibilityWarning.warning(for: .following))
        #expect(warning.title == "Visibility Policy Unavailable")
        #expect(warning.message.contains("could not be confirmed"))
        #expect(warning.message.contains(ShareVisibilityWarning.publicDisclosure))
    }

    @Test("Missing or unconfirmed visibility warns instead of assuming Public")
    func unknownWarns() throws {
        let unconfirmedVisibility = try unconfirmed()
        for visibility in [nil, unconfirmedVisibility] {
            let warning = try #require(ShareVisibilityWarning.warning(for: visibility))
            #expect(warning.title == "Visibility Unconfirmed")
            #expect(warning.message.contains(ShareVisibilityWarning.publicDisclosure))
            #expect(warning.severity == .warning)
        }
    }
}
