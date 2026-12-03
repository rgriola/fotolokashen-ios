import Foundation

nonisolated enum SignedLocationPhotoURL {
    static let lifetimeSeconds: Int64 = 3_600

    static func validatedURL(from value: String?, now: Date = Date()) -> URL? {
        guard let parsed = parse(value), parsed.expiresAt > now else {
            return nil
        }
        return parsed.url
    }

    static func expirationDate(for value: String?) -> Date? {
        parse(value)?.expiresAt
    }

    private static func parse(_ value: String?) -> (url: URL, expiresAt: Date)? {
        guard let value,
              let components = URLComponents(string: value),
              components.scheme?.lowercased() == "https",
              let host = components.host,
              !host.isEmpty,
              let signatureItems = components.queryItems?.filter({ $0.name == "ik-s" }),
              signatureItems.count == 1,
              let signature = signatureItems[0].value,
              !signature.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let timestampItems = components.queryItems?.filter({ $0.name == "ik-t" }),
              timestampItems.count == 1,
              let timestampValue = timestampItems[0].value,
              let timestamp = Int64(timestampValue),
              let url = components.url else {
            return nil
        }

        let (expiryTimestamp, overflow) = timestamp.addingReportingOverflow(lifetimeSeconds)
        guard !overflow else { return nil }
        return (url, Date(timeIntervalSince1970: TimeInterval(expiryTimestamp)))
    }
}
