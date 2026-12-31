import Foundation

/// Shared response models and errors for API requests.
nonisolated struct ErrorResponse: Codable {
    let error: String
    let code: String?
}

nonisolated struct MeResponse: Codable {
    let user: User
}

nonisolated struct SuccessResponse: Codable {
    let success: Bool?
    let message: String?
}

nonisolated struct APIRequestOptions<Body: Encodable & Sendable>: Sendable {
    let path: String
    let method: String
    let body: Body?
    let authenticated: Bool
    var allowRetry: Bool
    let retryingAfterRefresh: Bool
    let useTransientSession: Bool
    let requestContext: AuthRequestContext?
    let isConsentProbe: Bool
    let requiresConsent: Bool
    let headers: [String: String]
}

enum APIError: Error, LocalizedError {
    case invalidResponse
    case unauthorized
    case forbidden
    case notFound
    case rateLimited(retryNotBefore: Date)
    case decodingFailed(Error)
    case apiError(String, String?)
    case unknownError(Int)

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            return "Invalid response from server"
        case .unauthorized:
            return "Authentication required. Please log in again."
        case .forbidden:
            return "You don't have permission to access this resource"
        case .notFound:
            return "Resource not found"
        case .rateLimited(let retryNotBefore):
            let seconds = max(1, Int(ceil(retryNotBefore.timeIntervalSinceNow)))
            if seconds >= 60 {
                let minutes = Int(ceil(Double(seconds) / 60))
                return "Too many requests. Try again in \(minutes) minute\(minutes == 1 ? "" : "s")."
            }
            return "Too many requests. Try again in \(seconds) second\(seconds == 1 ? "" : "s")."
        case .decodingFailed(let error):
            return "Failed to decode response: \(error.localizedDescription)"
        case .apiError(let message, _):
            return message
        case .unknownError(let code):
            return "Unknown error (\(code))"
        }
    }

    static func retryNotBefore(from header: String?, now: Date = Date()) -> Date {
        let fallback = now.addingTimeInterval(60)
        guard let header = header?.trimmingCharacters(in: .whitespacesAndNewlines),
              !header.isEmpty else {
            return fallback
        }

        if let seconds = TimeInterval(header), seconds >= 0 {
            return now.addingTimeInterval(min(seconds, 7 * 24 * 60 * 60))
        }

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = formatter.date(from: header), date > now else {
            return fallback
        }
        return min(date, now.addingTimeInterval(7 * 24 * 60 * 60))
    }
}
