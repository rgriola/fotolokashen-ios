import Observation
import SwiftUI

/// Owner-only screen for creating, sharing, listing, and revoking location links.
@MainActor
struct LocationShareManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var focusedControl: ShareControl?
    @State private var model: LocationShareManagementModel
    @State private var pendingWarning: AppError?
    @State private var linkToRevoke: ManagedLocationShare?

    private enum ShareControl: Hashable {
        case create
        case revoke(Int)
    }

    init(location: Location, service: LocationShareService = .shared) {
        _model = State(initialValue: LocationShareManagementModel(
            locationID: location.id,
            service: service
        ))
        self.locationName = location.name
        self.address = location.address
        self.visibility = location.confirmedVisibility
    }

    private let locationName: String
    private let address: String?
    private let visibility: LocationVisibility?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(ShareVisibilityWarning.publicDisclosure)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .accessibilityElement(children: .combine)
                } header: {
                    Text("Link access")
                        .accessibilityAddTraits(.isHeader)
                }

                Section {
                    Button {
                        if let warning = ShareVisibilityWarning.warning(for: visibility) {
                            pendingWarning = warning
                        } else {
                            model.createLink()
                        }
                    } label: {
                        Label("Create share link", systemImage: AppIcons.share)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    }
                    .disabled(model.isCreating || model.shareURL != nil)
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($focusedControl, equals: .create)

                    if model.isCreating {
                        ProgressView("Creating link…")
                            .accessibilityElement(children: .combine)
                    }
                }

                Section("Active links") {
                    if model.isLoading && model.links.isEmpty {
                        ProgressView("Loading links…")
                            .accessibilityElement(children: .combine)
                    } else if model.links.isEmpty {
                        Text("No share links to display.")
                            .foregroundStyle(Color.secondary)
                            .accessibilityElement(children: .combine)
                    } else {
                        ForEach(model.links) { link in
                            let isRevoking = model.revokingShareIDs.contains(link.shareId)
                            let layout = dynamicTypeSize.isAccessibilitySize
                                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                : AnyLayout(HStackLayout(spacing: 12))
                            layout {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text("Expires \(Self.displayDate(link.expiresAt))")
                                        .font(.body)
                                    Text("Created \(Self.displayDate(link.createdAt))")
                                        .font(.caption)
                                        .foregroundStyle(Color.secondary)
                                }
                                .fixedSize(horizontal: false, vertical: true)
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
                                .disabled(isRevoking)
                                .accessibilityLabel("Revoke share link expiring \(Self.displayDate(link.expiresAt))")
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityValue(isRevoking ? "Revoking" : "")
                            .accessibilityFocused($focusedControl, equals: .revoke(link.shareId))
                        }
                    }
                }
            }
            .navigationTitle("Share links")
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
        .onAppear {
            model.activate()
        }
        .onDisappear {
            model.deactivate()
            pendingWarning = nil
            linkToRevoke = nil
        }
        .onChange(of: pendingWarning != nil) { wasPresented, isPresented in
            if wasPresented && !isPresented {
                focusedControl = .create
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
        .confirmationDialog(
            pendingWarning?.title ?? "",
            isPresented: Binding(
                get: { pendingWarning != nil },
                set: { if !$0 { pendingWarning = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Create Link Anyway") {
                pendingWarning = nil
                model.createLink()
            }
            Button("Cancel", role: .cancel) {
                pendingWarning = nil
            }
        } message: {
            Text(pendingWarning?.message ?? "")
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
                    + ShareVisibilityWarning.photoAccessDisclosure
            )
        }
        .sheet(
            isPresented: Binding(
                get: { model.shareURL != nil },
                set: { if !$0 { model.finishSharing() } }
            ),
            onDismiss: { focusedControl = .create },
            content: {
                if let url = model.shareURL {
                    ActivityShareSheet(url: url, subject: locationName, message: address) {
                        model.finishSharing(ifMatching: url)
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

@Observable
@MainActor
final class LocationShareManagementModel {
    private let locationID: Int
    private let service: LocationShareService
    @ObservationIgnored private var sessionID: UUID?
    @ObservationIgnored private var listGeneration = 0
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var createTask: Task<Void, Never>?
    @ObservationIgnored private var revokeTasks: [Int: Task<Void, Never>] = [:]
    // Keep successful revocations as tombstones for this model's lifetime. Even a
    // later refresh can return a snapshot taken before the revoke completed.
    @ObservationIgnored private var revokedShareIDs: Set<Int> = []

    private(set) var links: [ManagedLocationShare] = []
    private(set) var isLoading = false
    private(set) var isCreating = false
    private(set) var revokingShareIDs: Set<Int> = []
    private(set) var shareURL: URL?
    private(set) var errorMessage: String?

    init(locationID: Int, service: LocationShareService) {
        self.locationID = locationID
        self.service = service
    }

    func activate() {
        guard sessionID == nil else { return }
        sessionID = UUID()
        loadLinks()
    }

    func deactivate() {
        sessionID = nil
        listGeneration += 1
        listTask?.cancel()
        listTask = nil
        createTask?.cancel()
        createTask = nil
        for task in revokeTasks.values { task.cancel() }
        revokeTasks.removeAll()
        isLoading = false
        isCreating = false
        revokingShareIDs.removeAll()
        shareURL = nil
        errorMessage = nil
    }

    func loadLinks(force: Bool = false) {
        guard let sessionID, force || !isLoading else { return }
        listTask?.cancel()
        listGeneration += 1
        let generation = listGeneration
        isLoading = true
        listTask = Task {
            defer {
                if self.sessionID == sessionID, generation == listGeneration {
                    isLoading = false
                    listTask = nil
                }
            }
            guard self.sessionID == sessionID,
                  generation == listGeneration, !Task.isCancelled else { return }

            do {
                let result = try await service.list(locationID: locationID)
                guard self.sessionID == sessionID,
                      generation == listGeneration, !Task.isCancelled else { return }
                links = result.filter { !revokedShareIDs.contains($0.shareId) }
                errorMessage = nil
            } catch {
                guard self.sessionID == sessionID,
                      generation == listGeneration, !Task.isCancelled else { return }
                errorMessage = "Unable to load share links. Try again."
            }
        }
    }

    func createLink() {
        guard let sessionID, !isCreating, shareURL == nil else { return }
        isCreating = true
        errorMessage = nil
        createTask = Task {
            defer {
                if self.sessionID == sessionID {
                    isCreating = false
                    createTask = nil
                }
            }
            guard self.sessionID == sessionID, !Task.isCancelled else { return }

            do {
                let created = try await service.create(locationID: locationID)
                guard self.sessionID == sessionID, !Task.isCancelled else { return }
                shareURL = created.url
                loadLinks(force: true)
            } catch {
                guard self.sessionID == sessionID, !Task.isCancelled else { return }
                errorMessage = "Unable to create a share link. Try again."
            }
        }
    }

    func revoke(shareID: Int) {
        guard let sessionID,
              !revokedShareIDs.contains(shareID),
              revokingShareIDs.insert(shareID).inserted else { return }
        errorMessage = nil
        revokeTasks[shareID] = Task {
            defer {
                if self.sessionID == sessionID {
                    revokingShareIDs.remove(shareID)
                    revokeTasks[shareID] = nil
                }
            }
            guard self.sessionID == sessionID, !Task.isCancelled else { return }

            do {
                try await service.revoke(locationID: locationID, shareID: shareID)
                guard self.sessionID == sessionID, !Task.isCancelled else { return }
                revokedShareIDs.insert(shareID)
                links.removeAll { $0.shareId == shareID }
            } catch {
                guard self.sessionID == sessionID, !Task.isCancelled else { return }
                errorMessage = "Unable to revoke this share link. Try again."
            }
        }
    }

    func finishSharing(ifMatching url: URL? = nil) {
        if let url, shareURL != url { return }
        shareURL = nil
    }

    func dismissError() {
        errorMessage = nil
    }
}
