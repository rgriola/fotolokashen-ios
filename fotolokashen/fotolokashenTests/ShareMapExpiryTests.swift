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

    @Suite("Shared projection contract")
    struct SharedProjectionContractTests {
        private let full = """
        {"view":"full","name":"Pier","address":"Shore Road","lat":40,"lng":-73,"type":"Beach",
         "photos":[{"id":7,"url":"https://images.example.test/p?ik-s=fixture&ik-t=2000000000",
                    "expiresAt":"2033-05-18T03:33:20Z","isPrimary":true}],
         "expiresAt":"2033-05-18T05:00:00Z","details":"Details","productionNotes":"Notes",
         "permitRequired":false,"permitCost":null,"contactPerson":"Alex","contactPhone":null,
         "contacts":[{"name":"Sam","role":"Manager","email":"sam@example.test","phone":null,"notes":null}],
         "siteAssessment":{"lighting":"Bright","power":null,"facilities":null,"camera":null,
           "parking":null,"lodging":null,"access":null,"entryPoint":null,"operatingHours":null}}
        """

        @Test("Coordinate-free anonymous preview keeps only the preview projection")
        func previewRedactsFullFields() throws {
            let json = """
            {"view":"preview","name":"Pier","address":"Shore Road","productionNotes":"Notes",
             "lat":40,"lng":-73,"type":"Beach","details":"private","caption":"private",
             "access":"private","entryPoint":"private","parking":"private","bestTimeOfDay":"private",
             "indoorOutdoor":"private","operatingHours":"private","permitRequired":true,
             "permitCost":123,"restrictions":"private","productionDate":"2024-01-01",
             "contactPerson":"private","contactPhone":"private","contacts":[{"name":"private"}],
             "siteAssessment":{"lighting":"private"},"photos":[],"expiresAt":"2033-05-18T04:00:00Z"}
            """
            let preview = try JSONDecoder().decode(PublicSharedLocation.self, from: Data(json.utf8))
            #expect(preview.view == .preview)
            #expect(preview.address == "Shore Road")
            #expect(preview.productionNotes == "Notes")
            #expect(preview.lat == nil && preview.lng == nil && preview.type == nil)
            #expect(preview.details == nil && preview.caption == nil)
            #expect(preview.access == nil && preview.entryPoint == nil && preview.parking == nil)
            #expect(preview.bestTimeOfDay == nil && preview.indoorOutdoor == nil && preview.operatingHours == nil)
            #expect(preview.permitRequired == nil && preview.permitCost == nil)
            #expect(preview.restrictions == nil && preview.productionDate == nil)
            #expect(preview.contactPerson == nil && preview.contactPhone == nil)
            #expect(preview.contacts.isEmpty && preview.siteAssessment == nil)

            let coordinateFree = #"{"view":"preview","name":"Pier","photos":[],"expiresAt":"2033-05-18T04:00:00Z"}"#
            let minimal = try JSONDecoder().decode(PublicSharedLocation.self, from: Data(coordinateFree.utf8))
            #expect(minimal.lat == nil && minimal.lng == nil)
        }

        @Test("Full projection preserves server-authorized contacts, assessment and signed photo")
        func fullProjection() throws {
            let share = try JSONDecoder().decode(PublicSharedLocation.self, from: Data(full.utf8))
            #expect(share.view == .full)
            #expect(share.lat == 40 && share.lng == -73)
            #expect(share.contactPerson == "Alex")
            let contact = try #require(share.contacts.first)
            #expect(contact.name == "Sam" && contact.email == "sam@example.test")
            #expect(share.siteAssessment?.lighting == "Bright")
            let photo = try #require(share.photos.first)
            #expect(photo.expiresAt == "2033-05-18T03:33:20Z")
            #expect(photo.url.contains("ik-s=fixture"))
            #expect(share.expiresAt == "2033-05-18T05:00:00Z")
        }

        @Test("Incomplete full projection and incomplete assessment fail decoding")
        func incompleteFullProjection() throws {
            let source = try #require(JSONSerialization.jsonObject(with: Data(full.utf8)) as? [String: Any])
            for key in ["lat", "lng", "permitRequired", "permitCost", "contactPerson", "contactPhone", "contacts"] {
                var value = source
                value.removeValue(forKey: key)
                let data = try JSONSerialization.data(withJSONObject: value)
                #expect(throws: DecodingError.self, "Missing \(key)") {
                    try JSONDecoder().decode(PublicSharedLocation.self, from: data)
                }
            }
            var incomplete = source
            incomplete["siteAssessment"] = ["lighting": "Bright"]
            let data = try JSONSerialization.data(withJSONObject: incomplete)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(PublicSharedLocation.self, from: data)
            }
        }

        @Test("Photo and share expiries remain independent")
        func independentExpiries() throws {
            let share = try JSONDecoder().decode(PublicSharedLocation.self, from: Data(full.utf8))
            let photo = try #require(share.photos.first)
            let before = Date(timeIntervalSince1970: 1_999_999_999)
            let signedExpiry = Date(timeIntervalSince1970: 2_000_000_000)
            #expect(sharePhotoExpiry(photo, now: before) == signedExpiry)
            #expect(sharePhotoExpiry(photo, now: signedExpiry) == nil)
            #expect(ShareMapFlow.validExpiry(share.expiresAt, now: signedExpiry) != nil)
        }

        @Test("Photo expiry cannot substitute for link expiry or vice versa")
        func requiredExpiries() throws {
            let source = try #require(JSONSerialization.jsonObject(with: Data(full.utf8)) as? [String: Any])
            var noShareExpiry = source
            noShareExpiry.removeValue(forKey: "expiresAt")
            let noShareData = try JSONSerialization.data(withJSONObject: noShareExpiry)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(PublicSharedLocation.self, from: noShareData)
            }

            var noPhotoExpiry = source
            var photo = try #require((source["photos"] as? [[String: Any]])?.first)
            photo.removeValue(forKey: "expiresAt")
            noPhotoExpiry["photos"] = [photo]
            let noPhotoData = try JSONSerialization.data(withJSONObject: noPhotoExpiry)
            #expect(throws: DecodingError.self) {
                try JSONDecoder().decode(PublicSharedLocation.self, from: noPhotoData)
            }
        }
    }

    @Suite("Shared photo expiry")
    struct SharedPhotoExpiryTests {
        private let signedExpiry = Date(timeIntervalSince1970: 2_000_000_000)

        private func photo(
            url: String = "https://images.example.test/p?ik-s=fixture&ik-t=2000000000",
            expiresAt: String = "2033-05-18T05:00:00Z"
        ) -> PublicSharedPhoto {
            PublicSharedPhoto(id: 7, url: url, expiresAt: expiresAt, isPrimary: true)
        }

        @Test("A valid signed photo uses ik-t as its absolute expiry")
        func validSignedPhoto() throws {
            let expiry = try #require(sharePhotoExpiry(photo(), now: signedExpiry.addingTimeInterval(-1)))
            #expect(expiry == signedExpiry)
        }

        @Test("Exactly expired and expired ik-t fail closed even with a later response expiry",
              arguments: [0.0, 1.0, 3_600.0])
        func expiredSignedPhoto(offset: TimeInterval) {
            #expect(sharePhotoExpiry(photo(), now: signedExpiry.addingTimeInterval(offset)) == nil)
        }

        @Test("An earlier response expiry caps the signed photo lifetime")
        func earlierResponseExpiry() throws {
            let responseExpiry = signedExpiry.addingTimeInterval(-1)
            let value = photo(expiresAt: "2033-05-18T03:33:19Z")
            let expiry = try #require(sharePhotoExpiry(value, now: responseExpiry.addingTimeInterval(-1)))
            #expect(expiry == responseExpiry)
            #expect(sharePhotoExpiry(value, now: responseExpiry) == nil)
            #expect(sharePhotoExpiry(value, now: signedExpiry.addingTimeInterval(-0.5)) == nil)
        }

        @Test("Malformed and unsafe URLs or missing, invalid and duplicate signing fields fail closed",
              arguments: [
                "",
                "https://[",
                "/p?ik-s=fixture&ik-t=2000000000",
                "http://images.example.test/p?ik-s=fixture&ik-t=2000000000",
                "https:///p?ik-s=fixture&ik-t=2000000000",
                "https://user@images.example.test/p?ik-s=fixture&ik-t=2000000000",
                "https://user:password@images.example.test/p?ik-s=fixture&ik-t=2000000000",
                "https://images.example.test:444/p?ik-s=fixture&ik-t=2000000000",
                "https://images.example.test/p?ik-s=fixture&ik-t=2000000000#fragment",
                "https://images.example.test/p?ik-t=2000000000",
                "https://images.example.test/p?ik-s&ik-t=2000000000",
                "https://images.example.test/p?ik-s=&ik-t=2000000000",
                "https://images.example.test/p?ik-s=%20&ik-t=2000000000",
                "https://images.example.test/p?ik-s=fixture&ik-s=fixture&ik-t=2000000000",
                "https://images.example.test/p?ik-s=fixture",
                "https://images.example.test/p?ik-s=fixture&ik-t",
                "https://images.example.test/p?ik-s=fixture&ik-t=",
                "https://images.example.test/p?ik-s=fixture&ik-t=later",
                "https://images.example.test/p?ik-s=fixture&ik-t=2000000000.5",
                "https://images.example.test/p?ik-s=fixture&ik-t=0",
                "https://images.example.test/p?ik-s=fixture&ik-t=-1",
                "https://images.example.test/p?ik-s=fixture&ik-t=9223372036854775807",
                "https://images.example.test/p?ik-s=fixture&ik-t=2000000000&ik-t=2000000000"
              ])
        func invalidSignedPhoto(url: String) {
            #expect(sharePhotoExpiry(photo(url: url), now: signedExpiry.addingTimeInterval(-1)) == nil)
        }

        @Test("Missing, malformed, exactly expired and expired response expiry fail closed",
              arguments: ["", "later", "2033-05-18T03:33:20Zjunk",
                          "2033-05-18T03:33:19Z", "2033-05-18T03:33:18Z"])
        func invalidResponseExpiry(expiresAt: String) {
            #expect(sharePhotoExpiry(photo(expiresAt: expiresAt),
                                    now: signedExpiry.addingTimeInterval(-1)) == nil)
        }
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
