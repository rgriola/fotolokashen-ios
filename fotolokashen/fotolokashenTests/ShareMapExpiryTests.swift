@testable import fotolokashen
import Foundation
import Testing

@Suite("Shared map expiry")
@MainActor
struct ShareMapExpiryTests {
    private let epoch = Date(timeIntervalSince1970: 1_704_067_200) // 2024-01-01T00:00:00Z

    @Test("ISO 8601 expiry accepts fractional, whole seconds and offsets")
    func validDates() throws {
        #expect(ShareMapFlow.validExpiry("2024-01-01T00:00:01Z", now: epoch) == epoch.addingTimeInterval(1))
        let fractional = try #require(ShareMapFlow.validExpiry("2024-01-01T00:00:01.500Z", now: epoch))
        #expect(abs(fractional.timeIntervalSince(epoch) - 1.5) < 0.001)
        #expect(ShareMapFlow.validExpiry("2024-01-01T01:00:01+01:00", now: epoch) == epoch.addingTimeInterval(1))
    }

    @Test("Invalid, expired and exactly expired values fail closed")
    func invalidDates() {
        for value in ["", "later", "2024-01-01T00:00:01Zjunk", "2024-13-01T00:00:00Z",
                      "2024-01-01T00:00:00Z", "2023-12-31T23:59:59Z"] {
            #expect(ShareMapFlow.validExpiry(value, now: epoch) == nil)
        }
    }

    @Test("Expiry checks only remove the matching expired pin")
    func replacement() {
        let flow = ShareMapFlow()
        let old = ShareMapFlow.Pin(id: UUID(), latitude: 0, longitude: 0, name: "Old", expiresAt: epoch)
        let new = ShareMapFlow.Pin(
            id: UUID(), latitude: 1, longitude: 1, name: "New", expiresAt: epoch.addingTimeInterval(10)
        )
        flow.installPin(old)
        flow.installPin(new)
        flow.removeExpiredPin(id: old.id, now: epoch.addingTimeInterval(20))
        #expect(flow.pin?.id == new.id)
        flow.removeExpiredPin(id: new.id, now: epoch)
        #expect(flow.pin?.id == new.id)
        flow.removeExpiredPin(id: new.id, now: new.expiresAt)
        #expect(flow.pin?.id == nil)
    }
}
