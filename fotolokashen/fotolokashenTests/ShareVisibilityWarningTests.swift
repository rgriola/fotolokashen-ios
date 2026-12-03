@testable import fotolokashen
import Foundation
import Testing

/// Phase 4: disclose that bearer links bypass normal visibility until expiration or revocation.
@Suite("Share visibility warning")
@MainActor
struct ShareVisibilityWarningTests {
    private func unconfirmed() throws -> LocationVisibility {
        try JSONDecoder().decode(LocationVisibility.self, from: Data(#""future-value""#.utf8))
    }

    @Test("Public locations do not require a restrictive warning but disclose link access")
    func publicHasNoWarning() {
        #expect(ShareVisibilityWarning.warning(for: .public) == nil)
        #expect(ShareVisibilityWarning.publicDisclosure.contains("without signing in"))
        #expect(ShareVisibilityWarning.publicDisclosure.contains("up to 7 days"))
        #expect(ShareVisibilityWarning.publicDisclosure.contains("about an hour"))
        #expect(ShareVisibilityWarning.publicDisclosure.contains(ShareVisibilityWarning.photoAccessDisclosure))
    }

    @Test("Photo access disclosure does not promise revocation of unsigned originals")
    func photoAccessRemainsPossibleIndefinitely() {
        let disclosure = ShareVisibilityWarning.photoAccessDisclosure
        #expect(disclosure.contains("Signed photo links typically expire after about an hour"))
        #expect(disclosure.contains("revoking or expiring a share link does NOT guarantee"))
        #expect(disclosure.contains("photos become inaccessible"))
        #expect(disclosure.contains("Raw ImageKit URLs"))
        #expect(disclosure.contains("previously obtained original photo URLs"))
        #expect(disclosure.contains("may remain accessible indefinitely"))
        #expect(disclosure.contains("until additional restrictions on unsigned access are enabled"))
    }

    @Test("Private locations warn that bearer access bypasses normal visibility")
    func privateWarns() throws {
        let warning = try #require(ShareVisibilityWarning.warning(for: .private))
        #expect(warning.title == "Private Location")
        #expect(warning.message.contains("even if its normal visibility is restricted"))
        #expect(warning.message.contains("without signing in"))
        #expect(warning.message.contains("up to 7 days"))
        #expect(warning.message.contains("until you revoke it"))
        #expect(warning.message.contains(ShareVisibilityWarning.photoAccessDisclosure))
        #expect(warning.severity == .warning)
        #expect(warning.style == .alert)
    }

    @Test("Following locations warn that link viewers bypass normal visibility")
    func followingWarns() throws {
        let warning = try #require(ShareVisibilityWarning.warning(for: .following))
        #expect(warning.title == "People I Follow")
        #expect(warning.message.contains("even if its normal visibility is restricted"))
        #expect(warning.message.contains(ShareVisibilityWarning.photoAccessDisclosure))
    }

    @Test("Missing or unconfirmed visibility warns instead of assuming Public")
    func unknownWarns() throws {
        let unconfirmedVisibility = try unconfirmed()
        for visibility in [nil, unconfirmedVisibility] {
            let warning = try #require(ShareVisibilityWarning.warning(for: visibility))
            #expect(warning.title == "Visibility Unconfirmed")
            #expect(warning.message.contains("without signing in"))
            #expect(warning.message.contains(ShareVisibilityWarning.photoAccessDisclosure))
            #expect(warning.severity == .warning)
        }
    }
}
