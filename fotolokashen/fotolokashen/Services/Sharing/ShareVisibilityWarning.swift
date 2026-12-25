import Foundation

/// Describes the bearer-link access granted independently of location visibility.
enum ShareVisibilityWarning {

    static let publicDisclosure =
        "Link availability depends on the location's current visibility restrictions and creator privacy settings; even a nominally public location may be further restricted by a creator privacy ceiling. If a link is available to a viewer, the server may provide a preview. Full location details require an authenticated viewer authorized by the server; signing in alone does not guarantee access. For a following-restricted location, the applicable following relationship is required for the link to be available, not merely for full details. Private locations cannot be shared. A link lasts up to seven days. Photo URLs are signed for one hour. Access can change with location or account visibility."

    static func linkGuidance(for visibility: LocationVisibility?, policy: LocationVisibilityPolicy?) -> String {
        guard let visibility, visibility.isConfirmed else {
            return "Your saved location's visibility could not be confirmed. Refresh it before creating a link."
        }
        switch visibility.value {
        case .public:
            return "This location is public, but link availability can still depend on current creator privacy restrictions. If the link is available to a viewer, the server may provide a preview. Full location details require an authenticated viewer authorized by the server; signing in alone does not guarantee access. The link expires in 7 days. Photo URLs are signed for 1 hour."
        case .private:
            return "Private locations cannot be shared. Change the location access level to share."
        case .following:
            guard let policy else { return "The link audience could not be confirmed." }
            let relationship: String
            switch policy {
            case .peopleIFollow:
                relationship = "For each restricted owner other than yourself, you must follow them and they must follow you."
            case .followers:
                relationship = "You must follow every restricted owner other than yourself."
            case .approvedFollowers:
                relationship = "You must follow every restricted owner other than yourself. Additional approval or other restrictions may apply to full access."
            }
            return "Link availability depends on current restrictions. You must be signed in to access this following-restricted link. \(relationship) These relationships are required for link access, not merely for full details. If the link is available, the server may provide a preview. Full location details require an authenticated viewer authorized by the server; meeting the link requirements does not guarantee full access. The link expires in 7 days. Photo URLs are signed for 1 hour."
        }
    }

    static func warning(
        for visibility: LocationVisibility?,
        policy: LocationVisibilityPolicy? = nil
    ) -> AppError? {
        guard let visibility, visibility.isConfirmed else {
            return makeWarning(
                title: "Visibility Unconfirmed",
                message: "This location's normal visibility couldn't be confirmed. " + publicDisclosure
            )
        }
        switch visibility.value {
        case .public:
            return nil
        case .private:
            return makeWarning(
                title: "Private Location",
                message: publicDisclosure
            )
        case .following:
            guard let policy else {
                return makeWarning(
                    title: "Visibility Policy Unavailable",
                    message: "The audience for this saved location could not be confirmed. " + publicDisclosure
                )
            }
            return makeWarning(
                title: policy.followingAudienceTitle,
                message: publicDisclosure
            )
        }
    }

    private static func makeWarning(title: String, message: String) -> AppError {
        AppError(title: title, message: message, severity: .warning, style: .alert)
    }
}
