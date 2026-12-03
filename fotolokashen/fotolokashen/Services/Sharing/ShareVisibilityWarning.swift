import Foundation

/// Describes the bearer-link access granted independently of location visibility.
enum ShareVisibilityWarning {
    static let photoAccessDisclosure =
        "Signed photo links typically expire after about an hour, but revoking or expiring a share link does NOT "
        + "guarantee that photos become inaccessible. Raw ImageKit URLs or previously obtained original photo URLs "
        + "may remain accessible indefinitely until additional restrictions on unsigned access are enabled."

    static let publicDisclosure =
        "Anyone with this link can view the location without signing in, even if its normal visibility is restricted, "
        + "for up to 7 days or until you revoke it. " + photoAccessDisclosure

    static func warning(for visibility: LocationVisibility?) -> AppError? {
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
            return makeWarning(
                title: "People I Follow",
                message: publicDisclosure
            )
        }
    }

    private static func makeWarning(title: String, message: String) -> AppError {
        AppError(title: title, message: message, severity: .warning, style: .alert)
    }
}
