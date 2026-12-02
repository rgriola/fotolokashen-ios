import Foundation

/// A value snapshot detects profile hydration even though User equality only compares IDs.
nonisolated struct ProfileEditFields: Equatable {
    var userID: Int?
    var firstName = ""
    var lastName = ""
    var bio = ""
    var city = ""
    var state = ""
    var country = ""
    var dateOfBirth: String?

    mutating func hydrate(from source: Self?, previousSource: Self?) {
        guard let source else {
            self = Self()
            return
        }
        guard let previousSource, source.userID == previousSource.userID else {
            self = source
            return
        }
        let textFields: [WritableKeyPath<Self, String>] = [
            \.firstName, \.lastName, \.bio, \.city, \.state, \.country
        ]
        for field in textFields where self[keyPath: field] == previousSource[keyPath: field] {
            self[keyPath: field] = source[keyPath: field]
        }
        userID = source.userID
        dateOfBirth = source.dateOfBirth
    }
}

extension ProfileEditFields {
    init(user: User) {
        userID = user.id
        firstName = user.firstName ?? ""
        lastName = user.lastName ?? ""
        bio = user.bio ?? ""
        city = user.city ?? ""
        state = user.state ?? ""
        country = user.country ?? ""
        dateOfBirth = user.dateOfBirth
    }
}
