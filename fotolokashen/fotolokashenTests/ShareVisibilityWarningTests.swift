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

    @Test("Disclosure makes link availability and preview conditional on current restrictions")
    func linkDisclosureDescribesVisibilityRules() {
        let disclosure = ShareVisibilityWarning.publicDisclosure
        let lowercased = disclosure.lowercased()
        #expect(lowercased.contains("link availability depends on the location's current visibility restrictions"))
        #expect(lowercased.contains("creator privacy ceiling"))
        #expect(lowercased.contains("if a link is available to a viewer, the server may provide a preview"))
        #expect(lowercased.contains("full location details require an authenticated viewer authorized by the server"))
        #expect(lowercased.contains("signing in alone does not guarantee access"))
        #expect(lowercased.contains("the applicable following relationship is required for the link to be available"))
        #expect(lowercased.contains("private locations cannot be shared"))
        #expect(lowercased.contains("up to seven days"))
        #expect(!lowercased.contains("anyone can open"))
        #expect(!lowercased.contains("unauthorized viewers receive only a preview"))
    }

    @Test("Public link guidance does not promise link availability or preview")
    func publicLinkGuidanceDescribesAuthorization() {
        let guidance = ShareVisibilityWarning.linkGuidance(for: .public, policy: nil).lowercased()
        #expect(guidance.contains("link availability can still depend on current creator privacy restrictions"))
        #expect(guidance.contains("if the link is available to a viewer, the server may provide a preview"))
        #expect(guidance.contains("full location details require an authenticated viewer authorized by the server"))
        #expect(guidance.contains("signing in alone does not guarantee access"))
        #expect(guidance.contains("expires in 7 days"))
        #expect(!guidance.contains("anyone can open"))
        #expect(!guidance.contains("receive only a preview"))
    }

    @Test("Following link guidance requires the applicable relationship for link access",
          arguments: [
            (LocationVisibilityPolicy.peopleIFollow,
             "for each restricted owner other than yourself, you must follow them and they must follow you."),
            (.followers, "you must follow every restricted owner other than yourself."),
            (.approvedFollowers, "you must follow every restricted owner other than yourself.")
          ])
    func followingLinkGuidanceRequiresRelationshipForLinkAccess(
        policy: LocationVisibilityPolicy,
        relationship: String
    ) {
        let guidance = ShareVisibilityWarning.linkGuidance(for: .following, policy: policy).lowercased()
        #expect(guidance.contains("link availability depends on current restrictions"))
        #expect(guidance.contains("you must be signed in to access this following-restricted link"))
        #expect(guidance.contains(relationship))
        #expect(guidance.contains("if the link is available, the server may provide a preview"))
        #expect(guidance.contains("full location details require an authenticated viewer authorized by the server"))
        #expect(guidance.contains("these relationships are required for link access, not merely for full details"))
        #expect(guidance.contains("meeting the link requirements does not guarantee full access"))
        if policy == .approvedFollowers {
            #expect(guidance.contains("additional approval or other restrictions may apply to full access"))
            #expect(!guidance.contains("only signed-in viewers in the applicable audience"))
        }
        #expect(!guidance.contains("unauthorized viewers receive only a preview"))
        #expect(!guidance.contains("for full location details, the server requires"))
        #expect(guidance.contains("expires in 7 days"))
    }

    @Test("Private and unconfirmed link guidance remain restrictive")
    func privateAndUnconfirmedLinkGuidance() throws {
        #expect(ShareVisibilityWarning.linkGuidance(for: .private, policy: nil)
            == "Private locations cannot be shared. Change the location access level to share.")
        #expect(ShareVisibilityWarning.linkGuidance(for: nil, policy: nil)
            .contains("visibility could not be confirmed"))
        #expect(ShareVisibilityWarning.linkGuidance(for: try unconfirmed(), policy: .followers)
            .contains("visibility could not be confirmed"))
        #expect(ShareVisibilityWarning.linkGuidance(for: .following, policy: nil)
            == "The link audience could not be confirmed.")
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
