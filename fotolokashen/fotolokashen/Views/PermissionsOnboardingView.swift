import SwiftUI

/// Shown once per install, after sign-in and legal consent. There is no skip
/// button: App Review expects an explainer to lead to the system prompts, where
/// the user can decline.
struct PermissionsOnboardingView: View {
    let permissions: any PermissionAuthorizing
    let onFinished: () -> Void

    @State private var isRequesting = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Set up Fotolokashen")
                        .font(.title)
                        .fontWeight(.bold)
                        .accessibilityAddTraits(.isHeader)
                    Text("iOS will ask about each of these. You can change your answers anytime in Settings.")
                        .foregroundStyle(.secondary)
                }

                row(
                    icon: AppIcons.cameraFill,
                    title: "Camera",
                    detail: "Take photos of your locations."
                )
                row(
                    icon: AppIcons.photoFill,
                    title: "Save to Photos",
                    detail: "Keep a copy of the photos you take in your library."
                )
                row(
                    icon: AppIcons.locationFill,
                    title: "Location",
                    detail: "Tag photos and find spots near you on the map."
                )
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(24)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                isRequesting = true
            } label: {
                Text("Continue")
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.borderedProminent)
            .tint(.brand)
            .disabled(isRequesting)
            .padding(.horizontal, 24)
            .padding(.vertical, 12)
            .background(.background)
        }
        .task(id: isRequesting) {
            guard isRequesting else { return }
            await permissions.requestUnasked()
            onFinished()
        }
    }

    private func row(icon: String, title: String, detail: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 16) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(Color.brand)
                .frame(minWidth: 32)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

#Preview {
    PermissionsOnboardingView(permissions: SystemPermissions()) {}
}
