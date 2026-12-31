import SwiftUI

/// Permissions — shows iOS permission status for GPS, Camera and saving to Photos.
/// Rows not yet asked show the system prompt; answered rows open iOS Settings.
/// Profile → App Settings → Permissions
struct PermissionsView: View {

    @Environment(\.scenePhase) private var scenePhase
    @State private var permissions = SystemPermissions()
    @State private var states: [AppPermission: PermissionState] = [:]

    var body: some View {
        Form {
            Section {
                row(
                    .location,
                    icon: AppIcons.locationFill,
                    label: "Location (GPS)",
                    description: "Used to show nearby locations on the map."
                )
                row(
                    .camera,
                    icon: AppIcons.cameraFill,
                    label: "Camera",
                    description: "Used to take photos for your profile and locations."
                )
                row(
                    .photos,
                    icon: AppIcons.photoFill,
                    label: "Save to Photos",
                    description: "Used to save photos you take to your library."
                )
            } header: {
                Text("App Permissions")
            } footer: {
                Text("Choosing photos from your library doesn’t need permission.")
            }
        }
        .navigationTitle("Permissions")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { refreshPermissions() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { refreshPermissions() }
        }
    }

    private func row(
        _ permission: AppPermission, icon: String, label: String, description: String
    ) -> some View {
        let state = states[permission] ?? .notAsked
        return PermissionRow(icon: icon, label: label, description: description, state: state) {
            if state == .notAsked {
                Task {
                    await permissions.request(permission)
                    refreshPermissions()
                }
            } else if let url = URL(string: UIApplication.openSettingsURLString) {
                UIApplication.shared.open(url)
            }
        }
    }

    // MARK: - Refresh

    private func refreshPermissions() {
        for permission in AppPermission.allCases {
            states[permission] = permissions.state(of: permission)
        }
    }
}

// MARK: - Permission Row

private struct PermissionRow: View {
    let icon: String
    let label: String
    let description: String
    let state: PermissionState
    let action: () -> Void

    private var isGranted: Bool { state == .on }

    private var statusText: String {
        switch state {
        case .notAsked: "Not asked"
        case .on: "On"
        case .off: "Off"
        }
    }

    private var statusColor: Color {
        switch state {
        case .notAsked: .secondary
        case .on: .green
        case .off: .red
        }
    }

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .body) private var iconColumnWidth: CGFloat = 24

    private var permissionIcon: some View {
        Image(systemName: icon)
            .font(.body)
            .foregroundStyle(isGranted ? Color.green : Color.secondary)
            .frame(minWidth: iconColumnWidth)
            .accessibilityHidden(true)
    }

    private var status: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(statusColor)
                .frame(width: 8, height: 8)
                .accessibilityHidden(true)

            Text(statusText)
                .font(.subheadline)
                .fontWeight(.medium)
                .foregroundStyle(statusColor)
        }
    }

    private var settingsIcon: some View {
        Image(systemName: AppIcons.arrowUpRightSquare)
            .font(.caption)
            .foregroundStyle(Color.secondary)
            .accessibilityHidden(true)
    }

    var body: some View {
        Button(action: action) {
            Group {
                if dynamicTypeSize >= .accessibility1 {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 12) {
                            permissionIcon
                            Text(label)
                                .foregroundStyle(Color.primary)
                                .font(.body)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Text(description)
                            .foregroundStyle(Color.secondary)
                            .font(.caption)
                            .fixedSize(horizontal: false, vertical: true)

                        HStack(spacing: 12) {
                            status
                            settingsIcon
                        }
                    }
                } else {
                    HStack(spacing: 12) {
                        permissionIcon

                        VStack(alignment: .leading, spacing: 2) {
                            Text(label)
                                .foregroundStyle(Color.primary)
                                .font(.body)
                            Text(description)
                                .foregroundStyle(Color.secondary)
                                .font(.caption)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer()
                        status
                        settingsIcon
                    }
                }
            }
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(label), \(description)"))
        .accessibilityValue(Text(statusText))
        .accessibilityHint(state == .notAsked
            ? "Asks for this permission."
            : "Opens iOS Settings to change permissions.")
    }
}

#Preview {
    NavigationStack {
        PermissionsView()
    }
}
