import SwiftUI

/// Preferences — language and device time zone.
/// Profile → App Settings → Preferences
struct PreferencesView: View {
    @Environment(\.timeZone) private var timeZone

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Text("English (en)")
                } label: {
                    Label {
                        Text("Language")
                            .foregroundStyle(Color.primary)
                    } icon: {
                        Image(systemName: AppIcons.visibilityPublic)
                            .foregroundStyle(Color.profileIcon)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)

                LabeledContent {
                    Text(timeZone.identifier)
                        .multilineTextAlignment(.trailing)
                        .fixedSize(horizontal: false, vertical: true)
                } label: {
                    Label {
                        Text("Timezone")
                            .foregroundStyle(Color.primary)
                    } icon: {
                        Image(systemName: AppIcons.clock)
                            .foregroundStyle(Color.profileIcon)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityElement(children: .combine)
            } header: {
                Text("App Preferences")
            } footer: {
                Text("The app uses English. Time zone follows this device; account preferences are not changed.")
            }
        }
        .navigationTitle("Preferences")
        .navigationBarTitleDisplayMode(.inline)
    }
}

#Preview {
    NavigationStack {
        PreferencesView()
    }
}
