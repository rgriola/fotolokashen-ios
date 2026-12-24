import Foundation

/// Describes the bearer-link access granted independently of location visibility.
enum ShareVisibilityWarning {

    static let publicDisclosure =
        "Links for public locations can be viewed without signing in. Links for following locations require sign-in and the applicable relationships. Private locations cannot be shared. A link lasts up to seven days."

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
