import Foundation
import Testing
@testable import fotolokashen

/// Phase 3: share-link visibility warnings.
@Suite("Share visibility warning")
@MainActor
struct ShareVisibilityWarningTests {
    private func unconfirmed() throws -> LocationVisibility {
        try JSONDecoder().decode(LocationVisibility.self, from: Data(#""future-value""#.utf8))
    }

    @Test("Public locations share without a warning", arguments: [true, false])
    func publicHasNoWarning(isOwner: Bool) {
        #expect(ShareVisibilityWarning.warning(for: .public, isOwner: isOwner) == nil)
    }

    @Test("Private locations warn that only the owner can view")
    func privateWarns() throws {
        let owner = try #require(ShareVisibilityWarning.warning(for: .private, isOwner: true))
        #expect(owner.title == "Private Location")
        #expect(owner.message.hasPrefix("Only you can view"))
        #expect(owner.severity == .warning)
        #expect(owner.style == .alert)

        let viewer = try #require(ShareVisibilityWarning.warning(for: .private, isOwner: false))
        #expect(viewer.message.hasPrefix("Only the owner can view"))
    }

    @Test("People I Follow locations warn about the follow and sign-in requirement")
    func followingWarns() throws {
        let owner = try #require(ShareVisibilityWarning.warning(for: .following, isOwner: true))
        #expect(owner.title == "People I Follow")
        #expect(owner.message.contains("people you follow"))
        #expect(owner.message.contains("signed in"))

        let viewer = try #require(ShareVisibilityWarning.warning(for: .following, isOwner: false))
        #expect(viewer.title == "People the Owner Follows")
        #expect(viewer.message.contains("people the owner follows"))
    }

    @Test("Missing or unconfirmed visibility warns instead of assuming Public", arguments: [true, false])
    func unknownWarns(isOwner: Bool) throws {
        for visibility in [nil, try unconfirmed()] {
            let warning = try #require(ShareVisibilityWarning.warning(for: visibility, isOwner: isOwner))
            #expect(warning.title == "Visibility Unconfirmed")
            #expect(warning.severity == .warning)
        }
    }
}
