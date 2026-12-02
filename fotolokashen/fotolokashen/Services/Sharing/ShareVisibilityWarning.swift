import Foundation

/// Decides whether sharing a location link needs a visibility warning.
///
/// Share links only open for people allowed by the save's visibility, so
/// Private, People I Follow, and unconfirmed saves warn before sharing.
/// Unconfirmed visibility is never treated as Public.
enum ShareVisibilityWarning {
    static func warning(for visibility: LocationVisibility?, isOwner: Bool) -> AppError? {
        guard let visibility, visibility.isConfirmed else {
            return makeWarning(
                title: "Visibility Unconfirmed",
                message: "This location's visibility couldn't be confirmed. "
                    + "People you share this link with may not be able to open it."
            )
        }
        switch visibility.value {
        case .public:
            return nil
        case .private:
            return makeWarning(
                title: "Private Location",
                message: (isOwner ? "Only you can view this location. " : "Only the owner can view this location. ")
                    + "People you share this link with won't be able to open it."
            )
        case .following:
            return makeWarning(
                title: isOwner ? "People I Follow" : "People the Owner Follows",
                message: (isOwner
                    ? "Only people you follow can view this location, and they must be signed in. "
                    : "Only people the owner follows can view this location, and they must be signed in. ")
                    + "Anyone else won't be able to open this link."
            )
        }
    }

    private static func makeWarning(title: String, message: String) -> AppError {
        AppError(title: title, message: message, severity: .warning, style: .alert)
    }
}
