import Foundation
import Observation

/// A bearer intent and its resulting pin live only for this process/session.
@MainActor
@Observable
final class ShareMapFlow {
    enum Failure: Equatable {
        case unavailable
        case restricted
        case connectionOrServer

        var title: String {
            switch self {
            case .unavailable: "Shared Location Unavailable"
            case .restricted: "Location Access Restricted"
            case .connectionOrServer: "Couldn't Load Shared Location"
            }
        }

        var message: String {
            switch self {
            case .unavailable:
                "This share is invalid, expired, revoked, or has invalid location details."
            case .restricted:
                "Full location access could not be confirmed. Check your account and try the share link again."
            case .connectionOrServer:
                "There was a connection or server problem. Check your connection and try the share link again."
            }
        }
    }

    struct Intent: Equatable {
        let id: UUID
        let token: String
        var sheetDismissed = false
    }

    struct Pin: Identifiable {
        let id: UUID
        let latitude: Double
        let longitude: Double
        let name: String
        let expiresAt: Date
    }

    private(set) var intent: Intent?
    private(set) var pin: Pin?
    var failure: Failure?

    func begin(token: String) {
        cancel()
        intent = Intent(id: UUID(), token: token)
    }

    func sheetDidDismiss() {
        intent?.sheetDismissed = true
    }

    func cancel() {
        intent = nil
        pin = nil
        failure = nil
    }

    func removePin() {
        pin = nil
    }

    func installPin(_ pin: Pin) {
        self.pin = pin
    }

    /// An old expiry task must never remove a replacement pin.
    func removeExpiredPin(id: UUID, now: Date = Date()) {
        guard let pin, pin.id == id, pin.expiresAt <= now else { return }
        self.pin = nil
    }

    /// Resolve again for the current authenticated viewer. No owner record is loaded.
    func resolve(
        id: UUID,
        service: LocationShareService = .shared,
        sessionIsCurrent: () -> Bool
    ) async {
        guard !Task.isCancelled, let intent, intent.id == id,
              intent.sheetDismissed, sessionIsCurrent() else { return }
        do {
            let share = try await service.resolveForAuthenticatedViewer(token: intent.token)
            guard !Task.isCancelled, self.intent?.id == id, sessionIsCurrent() else { return }
            guard share.view == .full else {
                self.intent = nil
                failure = .restricted
                return
            }
            guard let latitude = share.lat, let longitude = share.lng,
                  Self.validCoordinate(latitude: latitude, longitude: longitude),
                  let expiry = Self.validExpiry(share.expiresAt, now: Date()) else {
                self.intent = nil
                failure = .unavailable
                return
            }
            installPin(Pin(id: id, latitude: latitude, longitude: longitude, name: share.name, expiresAt: expiry))
            self.intent = nil
        } catch {
            guard !Task.isCancelled, self.intent?.id == id, sessionIsCurrent() else { return }
            self.intent = nil
            if let failure = Self.failure(for: error) {
                self.failure = failure
            }
        }
    }

    static func failure(for error: Error) -> Failure? {
        if error is CancellationError || (error as? URLError)?.code == .cancelled {
            return nil
        }
        if let shareError = error as? LocationShareServiceError,
           case .invalidToken = shareError { return .unavailable }
        if let apiError = error as? APIError {
            switch apiError {
            case .notFound, .unknownError(410): return .unavailable
            default: break
            }
        }
        return .connectionOrServer
    }

    nonisolated static func validCoordinate(latitude: Double, longitude: Double) -> Bool {
        latitude.isFinite && longitude.isFinite &&
            (-90...90).contains(latitude) && (-180...180).contains(longitude)
    }

    nonisolated static func validExpiry(_ value: String, now: Date) -> Date? {
        let pattern = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}(\.[0-9]+)?(Z|[+-][0-9]{2}:[0-9]{2})\z"#
        guard value.range(of: pattern, options: .regularExpression) != nil else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        var date = formatter.date(from: value)
        if date == nil {
            formatter.formatOptions = [.withInternetDateTime]
            date = formatter.date(from: value)
        }
        guard let date, date > now else { return nil }
        return date
    }
}
