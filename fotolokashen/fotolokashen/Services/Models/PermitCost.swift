import Foundation

nonisolated enum PermitCost {
    static func parse(_ text: String) -> Double? {
        let value = text.replacingOccurrences(of: ",", with: ".")
        guard value.range(of: #"^[0-9]+(\.[0-9]{1,2})?$"#, options: .regularExpression) != nil,
              let cost = Double(value), cost <= 99999.99 else { return nil }
        return cost
    }

    static func display(_ cost: Double?) -> String {
        guard let cost else { return "0.00" }
        let value = String(cost)
        guard parse(value) != nil else { return value }
        return String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), cost)
    }
}
