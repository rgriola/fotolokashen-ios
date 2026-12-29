import Foundation

/// Short, user-facing wording for who can see a saved location.
enum ShareVisibilityWarning {
    static func audienceMessage(for visibility: LocationVisibility, policy: LocationVisibilityPolicy) -> String {
        switch visibility.value {
        case .public: "Anyone can see this."
        case .private: "Private locations cannot be shared or viewed."
        case .following: policy.followingAudienceDescription
        }
    }
}
