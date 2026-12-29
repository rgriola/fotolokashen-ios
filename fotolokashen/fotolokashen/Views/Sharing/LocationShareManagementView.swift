import SwiftUI
import UIKit

/// Manage the current user's saved-location audience and share links.
@MainActor
struct LocationShareManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AuthService.self) private var authService
    @AccessibilityFocusState private var focusedControl: ShareControl?
    @State private var model: LocationShareManagementModel
    @State private var linkToRevoke: ManagedLocationShare?
    @State private var confirmingVisibilitySave = false

    private enum ShareControl: Hashable {
        case create
        case share
        case updateAudience
        case revoke(Int)
    }

    init(
        location: Location,
        service: LocationShareService = .shared,
        onVisibilityChanged: @escaping @MainActor (Location?) -> Void = { _ in }
    ) {
        _model = State(initialValue: LocationShareManagementModel(
            locationID: location.id,
            visibility: location.confirmedVisibility,
            service: service,
            saveID: location.userSaveId,
            visibilityVersion: location.visibilityVersion,
            location: location,
            onVisibilityChanged: onVisibilityChanged
        ))
        self.visibility = location.confirmedVisibility
        self.locationID = location.id
        self.saveID = location.userSaveId
        self.visibilityVersion = location.visibilityVersion
    }

    private let visibility: LocationVisibility?
    private let locationID: Int
    private let saveID: Int?
    private let visibilityVersion: Int?

    private var shareList: some View {
        NavigationStack {
            List {
                Section {
                    Picker("Visibility", selection: Binding(
                        get: { model.draftVisibility },
                        set: {
                            let previous = model.draftVisibility
                            model.selectVisibility($0)
                            if model.draftVisibility != previous {
                                UIAccessibility.post(
                                    notification: .announcement,
                                    argument: model.audiencePickerAccessibilityValue
                                )
                            }
                        }
                    )) {
                        if model.draftVisibility == nil {
                            Text("Unconfirmed").tag(nil as LocationVisibility?)
                        }
                        Text("Private").tag(Optional.some(LocationVisibility.private))
                        Text(model.visibilityPolicy?.followingAudienceTitle ?? "Following")
                            .tag(Optional.some(LocationVisibility.following))
                        Text("Public").tag(Optional.some(LocationVisibility.public))
                    }
                    .disabled(!model.canSelectVisibility)
                    .accessibilityValue(model.audiencePickerAccessibilityValue)
                    .accessibilityHint(model.audiencePickerAccessibilityHint)

                    if model.isLoading || model.isSavingVisibility {
                        ProgressView(model.audienceMessage)
                    } else {
                        Text(model.audienceMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }

                    Button {
                        confirmingVisibilitySave = true
                    } label: {
                        Text("Update")
                    }
                    .buttonStyle(ActionButtonStyle())
                    .disabled(!model.canSaveVisibility)
                    .accessibilityFocused($focusedControl, equals: .updateAudience)
                    Button {
                        model.createLink()
                    } label: {
                        Label("Create Sharelink", systemImage: AppIcons.share)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .buttonStyle(ActionButtonStyle())
                    .disabled(model.isCreating || model.shareURL != nil || !model.canCreateLink)
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($focusedControl, equals: .create)
                    .accessibilityHint(model.shareURL != nil
                        ? "A share link has already been created."
                        : "Creates a secure link to this location.")

                    if model.isCreating {
                        ProgressView("Creating link…")
                            .accessibilityElement(children: .combine)
                    }
                    if model.shareURL != nil {
                        Button("Share new link") { model.presentShareSheet() }
                            .disabled(!model.hasVerifiedListing || model.isLoading)
                            .frame(minWidth: 44, minHeight: 44)
                            .accessibilityFocused($focusedControl, equals: .share)
                            .accessibilityHint("Opens sharing choices for the new link.")
                    }

                    linkRows

                    Button("Reload links and visibility") {
                        model.loadLinks(force: true)
                    }
                    .disabled(model.isLoading || model.isCreating || model.isSavingVisibility || !model.revokingShareIDs.isEmpty)
                    .frame(minWidth: 44, minHeight: 44)

                    // For debugging
                    if model.usesLocalSharing {
                        Text("Debug Mode")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                .listRowSeparator(.hidden)
            }
            .navigationTitle("Sharing")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        model.deactivate()
                        dismiss()
                    } label: {
                        Text("Done")
                            .frame(minWidth: 44, minHeight: 44)
                    }
                    .keyboardShortcut(.cancelAction)
                }
            }
        }
    }

    @ViewBuilder
    private var linkRows: some View {
        if model.hasVerifiedListing && model.links.isEmpty {
            Text("No share links to display.")
                .foregroundStyle(Color.secondary)
                .accessibilityElement(children: .combine)
        } else if model.hasVerifiedListing {
            ForEach(model.links) { link in
                linkRow(link)
            }
        }
    }

    private func linkRow(_ link: ManagedLocationShare) -> some View {
        let isRevoking = model.revokingShareIDs.contains(link.shareId)
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 12))
        return layout {
            VStack(alignment: .leading, spacing: 4) {
                Text("Expires \(Self.displayDate(link.expiresAt))")
                    .font(.body)
                Text("Created \(Self.displayDate(link.createdAt))")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityElement(children: .combine)
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer()
            }
            Button(role: .destructive) {
                linkToRevoke = link
            } label: {
                Text(isRevoking ? "Revoking…" : "Revoke")
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.borderless)
            .disabled(!model.revokingShareIDs.isEmpty || !model.hasVerifiedListing || model.isCreating || model.isSavingVisibility)
            .accessibilityLabel("Revoke share link expiring \(Self.displayDate(link.expiresAt))")
            .accessibilityValue(isRevoking ? "Revoking" : "")
            .accessibilityHint("Asks for confirmation before revoking this link.")
            .accessibilityFocused($focusedControl, equals: .revoke(link.shareId))
        }
    }

    private var lifecycleContent: some View {
        shareList
        .onAppear {
            guard authService.isAuthenticated, let userID = authService.currentUser?.id else {
                dismiss()
                return
            }
            let identity = authService.authenticationIdentity
            let auth = authService
            model.activate(userID: userID) {
                auth.isAuthenticated && auth.currentUser?.id == userID && auth.authenticationIdentity == identity
            }
        }
        .onDisappear {
            model.deactivate()
            linkToRevoke = nil
        }
        .onChange(of: authService.authenticationIdentity) { _, _ in
            model.deactivate()
            dismiss()
        }
        .onChange(of: authService.currentUser?.id) { _, _ in
            model.deactivate()
            dismiss()
        }
        .onChange(of: authService.isAuthenticated) { _, authenticated in
            if !authenticated {
                model.deactivate()
                dismiss()
            }
        }
        .onChange(of: locationID) { _, _ in model.deactivate(); dismiss() }
        .onChange(of: saveID) { _, _ in model.deactivate(); dismiss() }
    }

    private var shareContent: some View {
        lifecycleContent
        .onChange(of: visibility) { _, newValue in
            model.locationChanged(visibility: newValue, version: visibilityVersion)
        }
        .onChange(of: visibilityVersion) { _, newValue in
            model.locationChanged(visibility: visibility, version: newValue)
        }
        .onChange(of: model.shareURL != nil) { _, hasShareURL in
            focusedControl = hasShareURL ? .share : .create
        }
        .onChange(of: model.errorMessage != nil) { wasPresented, isPresented in
            if wasPresented && !isPresented {
                focusedControl = model.shareURL != nil ? .share : .create
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { model.returnedToForeground() }
        }
        .onChange(of: confirmingVisibilitySave) { wasPresented, isPresented in
            if wasPresented && !isPresented {
                focusedControl = .updateAudience
            }
        }
        .onChange(of: linkToRevoke?.shareId) { previousID, currentID in
            if let previousID, currentID == nil {
                focusedControl = model.links.contains(where: { $0.shareId == previousID })
                    ? .revoke(previousID) : .create
            }
        }
        .onChange(of: model.links.map(\.shareId)) { _, shareIDs in
            if let focusedControl,
               case let .revoke(shareID) = focusedControl,
               !shareIDs.contains(shareID) {
                self.focusedControl = .create
            }
        }
    }

    var body: some View {
        shareContent
        .confirmationDialog("Update?", isPresented: $confirmingVisibilitySave, titleVisibility: .visible) {
            Button("Update", role: .destructive) { model.saveVisibility() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Changing the audience revokes affected active share links, including links created before the change is saved.")
        }
        .confirmationDialog(
            "Revoke this share link?",
            isPresented: Binding(
                get: { linkToRevoke != nil },
                set: { if !$0 { linkToRevoke = nil } }
            ),
            titleVisibility: .visible,
            presenting: linkToRevoke
        ) { link in
            Button("Revoke Link", role: .destructive) {
                linkToRevoke = nil
                model.revoke(shareID: link.shareId)
            }
            Button("Cancel", role: .cancel) {
                linkToRevoke = nil
            }
        } message: { _ in
            Text(
                "This link will no longer resolve the location. "
            )
        }
        .sheet(
            isPresented: Binding(
                get: { model.isShareSheetPresented },
                set: { if !$0 { model.finishSharing() } }
            ),
            onDismiss: { focusedControl = model.shareURL != nil ? .share : .create },
            content: {
                if let url = model.shareURL, let presentationID = model.presentationID {
                    ActivityShareSheet(url: url) {
                        model.finishSharing(ifMatching: url, presentationID: presentationID)
                    }
                    .presentationDetents([.medium, .large])
                    .ignoresSafeArea()
                }
            }
        )
        .alert(
            "Unable to manage share links",
            isPresented: Binding(
                get: { model.errorMessage != nil },
                set: { if !$0 { model.dismissError() } }
            )
        ) {
            Button("Reload links") {
                model.dismissError()
                model.loadLinks(force: true)
            }
            Button("OK", role: .cancel) { model.dismissError() }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    private static func displayDate(_ value: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let date = formatter.date(from: value)
            ?? ISO8601DateFormatter().date(from: value)
        guard let date else { return "Unknown date" }
        return date.formatted(date: .abbreviated, time: .shortened)
    }
}
