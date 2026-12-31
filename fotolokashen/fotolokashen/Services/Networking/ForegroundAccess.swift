import Foundation
import SwiftUI

/// System alerts, permission prompts and Control Center only make the scene
/// inactive. Only a real trip to the background requires a consent recheck.
struct ForegroundRecheckGate {
    private var wasBackgrounded = false

    mutating func shouldRecheck(on phase: ScenePhase) -> Bool {
        switch phase {
        case .background:
            wasBackgrounded = true
            return false
        case .active:
            defer { wasBackgrounded = false }
            return wasBackgrounded
        default:
            return false
        }
    }
}

/// Keeps an already admitted session's screens alive while consent is being
/// rechecked or can't be verified (no signal), so unsaved work survives.
/// Service requests stay blocked meanwhile.
struct ProtectedContentAdmission {
    private var admittedSession: UUID?

    mutating func update(allowed: Bool, state: LegalConsentState, session: UUID) {
        if allowed {
            admittedSession = session
        } else if state != .checking && state != .unavailable {
            admittedSession = nil
        }
    }

    func showsContent(allowed: Bool, state: LegalConsentState, session: UUID) -> Bool {
        allowed || ((state == .checking || state == .unavailable) && admittedSession == session)
    }
}
