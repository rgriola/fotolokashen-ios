import Testing
@testable import fotolokashen

@MainActor
private final class FakePermissions: PermissionAuthorizing {
    var states: [AppPermission: PermissionState]
    var requested: [AppPermission] = []

    init(_ states: [AppPermission: PermissionState]) {
        self.states = states
    }

    func state(of permission: AppPermission) -> PermissionState {
        states[permission] ?? .notAsked
    }

    func request(_ permission: AppPermission) async {
        requested.append(permission)
        states[permission] = .off
    }
}

@MainActor
struct AppPermissionsTests {
    @Test func asksInOrderAndContinuesAfterADecline() async {
        let permissions = FakePermissions([:])

        await permissions.requestUnasked()

        #expect(permissions.requested == [.camera, .photos, .location])
        #expect(!permissions.hasUnaskedPermission)
    }

    @Test func skipsPermissionsTheUserAlreadyAnswered() async {
        let permissions = FakePermissions([.camera: .on, .photos: .off])
        #expect(permissions.hasUnaskedPermission)

        await permissions.requestUnasked()

        #expect(permissions.requested == [.location])
    }
}
