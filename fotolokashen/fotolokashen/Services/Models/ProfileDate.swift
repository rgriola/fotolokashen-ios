import Foundation

/// Profile calendar dates use Gregorian UTC, independent of the device's locale and time zone.
nonisolated enum ProfileDate {
    static var timeZone: TimeZone { .gmt }

    static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        calendar.timeZone = timeZone
        return calendar
    }

    /// A birthday is the wire calendar day, not the timestamp's instant in local time.
    static func birthday(from value: String?) -> Date? {
        guard let value else { return nil }
        if let date = dateOnly(value) { return date }
        guard timestamp(value) != nil else { return nil }
        return dateOnly(String(value.prefix(10)))
    }

    /// Joined timestamps display their UTC calendar day, including when the wire uses an offset.
    static func joined(from value: String?) -> Date? {
        guard let value else { return nil }
        return dateOnly(value) ?? timestamp(value)
    }

    static func canonical(_ date: Date) -> String {
        formatter("yyyy-MM-dd").string(from: date)
    }

    static func display(_ date: Date) -> String {
        formatter("M-d-yyyy").string(from: date)
    }

    static func spokenDate(_ date: Date, locale: Locale = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private static func formatter(_ format: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        formatter.isLenient = false
        return formatter
    }

    private static func dateOnly(_ value: String) -> Date? {
        guard value.range(of: #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}\z"#, options: .regularExpression) != nil else {
            return nil
        }
        let formatter = formatter("yyyy-MM-dd")
        guard let date = formatter.date(from: value), formatter.string(from: date) == value else { return nil }
        return date
    }

    private static func timestamp(_ value: String) -> Date? {
        // ISO8601DateFormatter alone accepts trailing text and normalizes some invalid days.
        let pattern = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?(?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])\z"#
        guard value.range(of: pattern, options: .regularExpression) != nil,
              dateOnly(String(value.prefix(10))) != nil else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)
    }
}

/// Keeps late profile hydration separate from a birthday the user has already edited.
nonisolated struct BirthdayDraft {
    private(set) var date: Date?
    private var sourceDay: String?
    private var wasEdited = false

    var hasChanges: Bool {
        date.map(ProfileDate.canonical) != sourceDay
    }

    var valueToSave: String? {
        hasChanges ? date.map(ProfileDate.canonical) : nil
    }

    mutating func hydrate(from value: String?) {
        let sourceDate = ProfileDate.birthday(from: value)
        sourceDay = sourceDate.map(ProfileDate.canonical)
        if !wasEdited { date = sourceDate }
    }

    mutating func select(_ date: Date) {
        self.date = date
        wasEdited = true
    }

    mutating func reset(from value: String?) {
        wasEdited = false
        hydrate(from: value)
    }
}
