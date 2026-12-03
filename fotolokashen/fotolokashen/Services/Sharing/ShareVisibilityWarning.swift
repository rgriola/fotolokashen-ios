import Foundation

/// Describes the bearer-link access granted independently of location visibility.
enum ShareVisibilityWarning {

    
    
    static let publicDisclosure =
        "This link can be viewed by anyone without signing in. It is good for 7 days."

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
