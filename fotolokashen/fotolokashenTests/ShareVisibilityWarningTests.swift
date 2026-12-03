@testable import fotolokashen
import Foundation
import Testing

/// Phase 4: disclose that bearer links bypass normal visibility until expiration.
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
        #expect(ShareVisibilityWarning.publicDisclosure.contains("7 days"))
    }

    @Test("Private locations warn that link viewers don't need to sign in")
    func privateWarns() throws {
        let warning = try #require(ShareVisibilityWarning.warning(for: .private))
        #expect(warning.title == "Private Location")
        #expect(warning.message == ShareVisibilityWarning.publicDisclosure)
        #expect(warning.severity == .warning)
        #expect(warning.style == .alert)
    }

    @Test("Following locations warn that link viewers don't need to sign in")
    func followingWarns() throws {
        let warning = try #require(ShareVisibilityWarning.warning(for: .following))
        #expect(warning.title == "People I Follow")
        #expect(warning.message == ShareVisibilityWarning.publicDisclosure)
    }

    @Test("Missing or unconfirmed visibility warns instead of assuming Public")
    func unknownWarns() throws {
        let unconfirmedVisibility = try unconfirmed()
        for visibility in [nil, unconfirmedVisibility] {
            let warning = try #require(ShareVisibilityWarning.warning(for: visibility))
            #expect(warning.title == "Visibility Unconfirmed")
            #expect(warning.message.contains("without signing in"))
            #expect(warning.severity == .warning)
        }
    }
}
