@testable import fotolokashen
import Foundation
import Testing

/// Describes the server's verified link-access rules.
@Suite("Share visibility warning")
@MainActor
struct ShareVisibilityWarningTests {
    @Test("Audience messages are short and state who can see the location")
    func audienceMessages() {
        #expect(ShareVisibilityWarning.audienceMessage(for: .public, policy: .followers)
            == "Anyone can see this.")
        #expect(ShareVisibilityWarning.audienceMessage(for: .private, policy: .followers)
            == "Private locations cannot be shared or viewed.")
    }

    @Test("Following policies name their audience", arguments: [
        (LocationVisibilityPolicy.peopleIFollow, "People I follow", "People you follow can see this."),
        (.followers, "Your Followers", "People who follow you can see this."),
        (.approvedFollowers, "Your Approved Followers", "Followers you approve can see this.")
    ])
    func followingAudienceCopy(policy: LocationVisibilityPolicy, title: String, description: String) {
        #expect(policy.followingAudienceTitle == title)
        #expect(ShareVisibilityWarning.audienceMessage(for: .following, policy: policy) == description)
    }
}
