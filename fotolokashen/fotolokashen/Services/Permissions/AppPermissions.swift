import AVFoundation
import CoreLocation
import Photos

enum PermissionState: Equatable {
    case notAsked, on, off
}

/// Declaration order is the order in which first-login prompts appear.
enum AppPermission: CaseIterable {
    case camera, photos, location
}

@MainActor
protocol PermissionAuthorizing {
    func state(of permission: AppPermission) -> PermissionState
    func request(_ permission: AppPermission) async
}

extension PermissionAuthorizing {
    var hasUnaskedPermission: Bool {
        AppPermission.allCases.contains { state(of: $0) == .notAsked }
    }

    /// One prompt at a time; permissions the user already answered are skipped.
    func requestUnasked() async {
        for permission in AppPermission.allCases where state(of: permission) == .notAsked {
            await request(permission)
        }
    }
}

@MainActor
final class SystemPermissions: NSObject, PermissionAuthorizing {
    // Lazy: SwiftUI evaluates @State initial values on every parent update.
    private lazy var locationManager: CLLocationManager = {
        let manager = CLLocationManager()
        manager.delegate = self
        return manager
    }()
    private var locationContinuation: CheckedContinuation<Void, Never>?

    func state(of permission: AppPermission) -> PermissionState {
        switch permission {
        case .camera:
            switch AVCaptureDevice.authorizationStatus(for: .video) {
            case .notDetermined: .notAsked
            case .authorized: .on
            default: .off
            }
        case .photos:
            // The app only saves captures; picking photos needs no permission.
            switch PHPhotoLibrary.authorizationStatus(for: .addOnly) {
            case .notDetermined: .notAsked
            case .authorized, .limited: .on
            default: .off
            }
        case .location:
            switch locationManager.authorizationStatus {
            case .notDetermined: .notAsked
            case .authorizedWhenInUse, .authorizedAlways: .on
            default: .off
            }
        }
    }

    func request(_ permission: AppPermission) async {
        guard state(of: permission) == .notAsked else { return }
        switch permission {
        case .camera:
            _ = await AVCaptureDevice.requestAccess(for: .video)
        case .photos:
            _ = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        case .location:
            guard locationContinuation == nil else { return }
            await withCheckedContinuation { continuation in
                locationContinuation = continuation
                locationManager.requestWhenInUseAuthorization()
            }
        }
    }

    private func finishLocationRequest() {
        guard state(of: .location) != .notAsked else { return }
        locationContinuation?.resume()
        locationContinuation = nil
    }
}

extension SystemPermissions: CLLocationManagerDelegate {
    nonisolated func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        Task { @MainActor in finishLocationRequest() }
    }
}
