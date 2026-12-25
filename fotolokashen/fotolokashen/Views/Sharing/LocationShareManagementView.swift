import Observation
import SwiftUI

/// Owner-only screen for creating, sharing, listing, and revoking location links.
@MainActor
struct LocationShareManagementView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AuthService.self) private var authService
    @AccessibilityFocusState private var focusedControl: ShareControl?
    @State private var model: LocationShareManagementModel
    @State private var pendingWarning: AppError?
    @State private var linkToRevoke: ManagedLocationShare?

    private enum ShareControl: Hashable {
        case create
        case share
        case revoke(Int)
    }

    init(location: Location, service: LocationShareService = .shared) {
        _model = State(initialValue: LocationShareManagementModel(
            locationID: location.id,
            visibility: location.confirmedVisibility,
            service: service,
            saveID: location.userSaveId,
            visibilityVersion: location.visibilityVersion
        ))
        self.locationName = location.name
        self.address = location.address
        self.visibility = location.confirmedVisibility
        self.locationID = location.id
        self.saveID = location.userSaveId
        self.visibilityVersion = location.visibilityVersion
    }

    private let locationName: String
    private let address: String?
    private let visibility: LocationVisibility?
    private let locationID: Int
    private let saveID: Int?
    private let visibilityVersion: Int?

    private var shareContent: some View {
        NavigationStack {
            List {
                Section {
                    Text(ShareVisibilityWarning.publicDisclosure)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .accessibilityElement(children: .combine)
                    Text(model.canCreateShare == true && model.hasVerifiedListing
                         ? ShareVisibilityWarning.linkGuidance(
                            for: model.verifiedVisibility, policy: model.visibilityPolicy
                         )
                         : model.shareAvailabilityDescription)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .accessibilityElement(children: .combine)
                } header: {
                    Text("Link and location access")
                        .accessibilityAddTraits(.isHeader)
                }

                Section {
                    Button {
                        if let warning = ShareVisibilityWarning.warning(
                            for: model.verifiedVisibility,
                            policy: model.visibilityPolicy
                        ) {
                            pendingWarning = warning
                        } else {
                            model.createLink()
                        }
                    } label: {
                        Label("Create share link", systemImage: AppIcons.share)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    }
                    .disabled(model.isCreating || model.shareURL != nil || !model.canCreateLink)
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($focusedControl, equals: .create)
                    .accessibilityHint(model.shareURL != nil
                        ? "A share link has already been created."
                        : "Creates a secure link to this location.")

                    if !model.canCreateLink {
                        Text(model.shareAvailabilityDescription)
                            .font(.footnote)
                            .foregroundStyle(Color.secondary)
                            .accessibilityElement(children: .combine)
                    }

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
                }

                Section {
                    if model.isLoading && model.links.isEmpty {
                        ProgressView("Loading links…")
                            .accessibilityElement(children: .combine)
                    } else if !model.hasVerifiedListing {
                        Text("Active links could not be verified. Reload to try again.")
                            .foregroundStyle(Color.secondary)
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
                                .disabled(!model.revokingShareIDs.isEmpty || !model.hasVerifiedListing || model.isCreating)
                                .accessibilityLabel("Revoke share link expiring \(Self.displayDate(link.expiresAt))")
                                .accessibilityValue(isRevoking ? "Revoking" : "")
                                .accessibilityHint("Asks for confirmation before revoking this link.")
                                .accessibilityFocused($focusedControl, equals: .revoke(link.shareId))
                            }
                        }
                    }
                    Button("Reload links and visibility") {
                        model.loadLinks(force: true)
                    }
                    .disabled(model.isLoading || model.isCreating || !model.revokingShareIDs.isEmpty)
                    .frame(minWidth: 44, minHeight: 44)
                } header: {
                    Text("Active links")
                        .accessibilityAddTraits(.isHeader)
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
            pendingWarning = nil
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
        .onChange(of: visibility) { _, newValue in
            pendingWarning = nil
            model.locationChanged(visibility: newValue, version: visibilityVersion)
        }
        .onChange(of: visibilityVersion) { _, newValue in
            pendingWarning = nil
            model.locationChanged(visibility: visibility, version: newValue)
        }
        .onChange(of: model.verifiedVisibility) { _, _ in pendingWarning = nil }
        .onChange(of: model.visibilityPolicy) { _, _ in pendingWarning = nil }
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
    }

    var body: some View {
        shareContent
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
            .disabled(!model.canCreateLink)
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
                    ActivityShareSheet(url: url, subject: locationName, message: address) {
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

@Observable
@MainActor
final class LocationShareManagementModel {
    private let locationID: Int
    private var visibility: LocationVisibility?
    private let service: LocationShareService
    private let loadSave: @MainActor (Int) async throws -> UserSaveDetailResponse
    private let saveID: Int?
    private var visibilityVersion: Int?
    private var highestVerifiedVersion: Int?
    @ObservationIgnored private var sessionID: UUID?
    @ObservationIgnored private var userID: Int?
    @ObservationIgnored private var sessionIsCurrent: @MainActor () -> Bool = { true }
    @ObservationIgnored private var listGeneration = 0
    @ObservationIgnored private var listTask: Task<Void, Never>?
    @ObservationIgnored private var createTask: Task<Void, Never>?
    @ObservationIgnored private var revokeTasks: [Int: Task<Void, Never>] = [:]
    @ObservationIgnored private var expiryTask: Task<Void, Never>?
    // Keep successful revocations as tombstones for this model's lifetime. Even a
    // later refresh can return a snapshot taken before the revoke completed.
    @ObservationIgnored private var revokedShareIDs: Set<Int> = []
    private(set) var links: [ManagedLocationShare] = []
    private(set) var isLoading = false
    private(set) var isCreating = false
    private(set) var revokingShareIDs: Set<Int> = []
    private var verifiedShareURL: URL?
    var shareURL: URL? {
        guard sessionID != nil, sessionIsCurrent(), hasVerifiedListing, !isLoading, !isCreating,
              revokingShareIDs.isEmpty, let currentShareID,
              !revokedShareIDs.contains(currentShareID),
              links.contains(where: {
                  $0.shareId == currentShareID && Self.date($0.expiresAt).map { $0 > Date() } == true
              }) else { return nil }
        return verifiedShareURL
    }
    private(set) var isShareSheetPresented = false
    private(set) var presentationID: UUID?
    private(set) var errorMessage: String?
    private(set) var visibilityPolicy: LocationVisibilityPolicy?
    private(set) var canCreateShare: Bool?
    private(set) var shareBlockReason: LocationShareBlockReason?
    private(set) var verifiedVisibility: LocationVisibility?
    private(set) var hasVerifiedListing = false
    private var currentShareID: Int?

    var canCreateLink: Bool {
        sessionID != nil && sessionIsCurrent() && !isLoading && !isCreating &&
            revokingShareIDs.isEmpty && hasVerifiedListing &&
            verifiedVisibility?.isConfirmed == true &&
            verifiedVisibility?.value != .private &&
            visibilityPolicy != nil &&
            canCreateShare == true &&
            links.isEmpty
    }

    var shareAvailabilityDescription: String {
        if isLoading { return "Checking whether this location can be shared." }
        guard verifiedVisibility?.isConfirmed == true else {
            return "The saved-location audience could not be confirmed. Refresh the location before creating a link."
        }
        guard visibilityPolicy != nil, let canCreateShare else {
            return "Sharing availability could not be confirmed. Reload before creating a link."
        }
        guard canCreateShare else {
            switch shareBlockReason {
            case .some(.privateAccount):
                return "A private account cannot create a share link. Change your account visibility to enable sharing."
            case .some(.privateLocation):
                return "A private location cannot create a share link. Change its access level in Edit Location."
            case .some(.notCreator):
                return "Only the location creator can create a share link."
            case .some(.unavailable), .none:
                return "Sharing is currently unavailable."
            }
        }
        if verifiedVisibility?.value == .private {
            return "The saved visibility and server availability do not match. Refresh the location before creating a link."
        }
        guard links.isEmpty else {
            return "Revoke existing links, or wait for them to expire."
        }
        return "Sharing availability is confirmed."
    }

    init(
        locationID: Int,
        visibility: LocationVisibility?,
        service: LocationShareService,
        saveID: Int? = nil,
        visibilityVersion: Int? = nil,
        loadSave: @escaping @MainActor (Int) async throws -> UserSaveDetailResponse = { saveID in
            try await APIClient.shared.get("/api/locations/\(saveID)")
        }
    ) {
        self.locationID = locationID
        self.visibility = visibility
        self.service = service
        self.saveID = saveID
        self.visibilityVersion = visibilityVersion
        self.highestVerifiedVersion = visibilityVersion
        self.loadSave = loadSave
    }

    func locationAudienceDescription(for visibility: LocationVisibility?) -> String {
        guard let visibility, visibility.isConfirmed else {
            return "Saved-location audience: unconfirmed."
        }
        switch visibility.value {
        case .public:
            return "Last confirmed saved-location visibility: anyone can view."
        case .private:
            return "Last confirmed saved-location visibility: only you can view."
        case .following:
            guard let visibilityPolicy else {
                return "Saved-location audience: unavailable until the current policy is confirmed."
            }
            return "Last confirmed saved-location visibility: \(visibilityPolicy.followingAudienceDescription)"
        }
    }

    func activate(userID: Int? = nil, sessionIsCurrent: @escaping @MainActor () -> Bool = { true }) {
        guard sessionID == nil else { return }
        sessionID = UUID()
        self.userID = userID
        self.sessionIsCurrent = sessionIsCurrent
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
        expiryTask?.cancel()
        expiryTask = nil
        isLoading = false
        isCreating = false
        visibilityPolicy = nil
        canCreateShare = nil
        shareBlockReason = nil
        revokingShareIDs.removeAll()
        verifiedShareURL = nil
        isShareSheetPresented = false
        presentationID = nil
        currentShareID = nil
        verifiedVisibility = nil
        hasVerifiedListing = false
        links = []
        revokedShareIDs.removeAll()
        userID = nil
        highestVerifiedVersion = visibilityVersion
        sessionIsCurrent = { false }
        errorMessage = nil
    }

    func locationChanged(visibility: LocationVisibility?, version: Int?) {
        guard self.visibility != visibility || visibilityVersion != version else { return }
        self.visibility = visibility
        visibilityVersion = version
        invalidateOutstandingWork()
        loadLinks(force: true)
    }

    func returnedToForeground() {
        guard sessionID != nil, sessionIsCurrent() else { return }
        expireLinks()
        // A foreground return may follow changes on another device.
        if !isCreating && revokingShareIDs.isEmpty { loadLinks(force: true) }
    }

    private func invalidateOutstandingWork() {
        if sessionID != nil { sessionID = UUID() }
        listGeneration += 1
        listTask?.cancel()
        createTask?.cancel()
        for task in revokeTasks.values { task.cancel() }
        listTask = nil
        createTask = nil
        revokeTasks.removeAll()
        isLoading = false
        isCreating = false
        revokingShareIDs.removeAll()
        verifiedVisibility = nil
        visibilityPolicy = nil
        canCreateShare = nil
        hasVerifiedListing = false
        verifiedShareURL = nil
        currentShareID = nil
        isShareSheetPresented = false
        presentationID = nil
    }

    func loadLinks(force: Bool = false) {
        guard let sessionID, sessionIsCurrent(), !isCreating, revokingShareIDs.isEmpty,
              force || !isLoading else { return }
        listTask?.cancel()
        listGeneration += 1
        let generation = listGeneration
        let previousVisibility = verifiedVisibility
        let previousVersion = visibilityVersion
        let previousPolicy = visibilityPolicy
        isShareSheetPresented = false
        presentationID = nil
        visibilityPolicy = nil
        canCreateShare = nil
        shareBlockReason = nil
        verifiedVisibility = nil
        hasVerifiedListing = false
        isLoading = true
        listTask = Task {
            defer {
                if self.sessionID == sessionID, generation == listGeneration {
                    isLoading = false
                    listTask = nil
                }
            }
            guard self.sessionID == sessionID, sessionIsCurrent(),
                  generation == listGeneration, !Task.isCancelled else { return }

            do {
                let (confirmed, version, result) = try await verifyState()
                guard self.sessionID == sessionID, sessionIsCurrent(),
                      generation == listGeneration, !Task.isCancelled else { return }
                let refreshed = result.shares.filter { !revokedShareIDs.contains($0.shareId) }
                let previousExpiry = currentShareID
                    .flatMap { id in links.first(where: { $0.shareId == id }) }
                    .flatMap { Self.date($0.expiresAt) }
                if let currentShareID,
                   (!refreshed.contains(where: { $0.shareId == currentShareID &&
                       Self.date($0.expiresAt) == previousExpiry }) ||
                    confirmed != previousVisibility || version != previousVersion ||
                    result.visibilityPolicy != previousPolicy || result.canCreateShare != true) {
                    clearShare()
                }
                // This verified, authenticated no-store listing replaces local state.
                // A tentative create remains unverified until a subsequent listing.
                links = refreshed
                verifiedVisibility = confirmed
                visibilityVersion = version
                highestVerifiedVersion = version
                visibilityPolicy = result.visibilityPolicy
                canCreateShare = result.canCreateShare
                shareBlockReason = result.shareBlockReason
                hasVerifiedListing = true
                errorMessage = nil
                expireLinks()
            } catch {
                guard self.sessionID == sessionID, sessionIsCurrent(),
                      generation == listGeneration, !Task.isCancelled else { return }
                clearShare()
                errorMessage = Self.message(for: error, action: "load share links")
            }
        }
    }

    func createLink() {
        guard let sessionID, !isCreating, shareURL == nil, canCreateLink else { return }
        let expectedVisibility = verifiedVisibility
        let expectedVersion = visibilityVersion
        let expectedPolicy = visibilityPolicy
        isCreating = true
        errorMessage = nil
        createTask = Task {
            defer {
                if self.sessionID == sessionID {
                    isCreating = false
                    createTask = nil
                }
            }
            guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }

            do {
                let created = try await service.create(locationID: locationID)
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                guard created.shareId > 0, let expiry = Self.date(created.expiresAt), expiry > Date() else {
                    throw VerificationError.invalidResponse
                }
                let link = ManagedLocationShare(
                    shareId: created.shareId,
                    createdAt: ISO8601DateFormatter().string(from: Date()),
                    expiresAt: created.expiresAt
                )
                links.removeAll { $0.shareId == link.shareId }
                links.append(link)
                expireLinks()
                // Creation may have raced a visibility or account change. Never present
                // the bearer URL until both the save and management state are rechecked.
                let (confirmed, version, listing) = try await verifyState()
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                guard confirmed == expectedVisibility, version == expectedVersion,
                      listing.visibilityPolicy == expectedPolicy, listing.canCreateShare == true,
                      !revokedShareIDs.contains(link.shareId),
                      let listed = listing.shares.first(where: { $0.shareId == link.shareId }),
                      Self.date(listed.expiresAt) == expiry,
                      expiry > Date() else {
                    throw VerificationError.changed
                }
                links = listing.shares.filter { !revokedShareIDs.contains($0.shareId) }
                expireLinks()
                guard expiry > Date(), links.contains(where: { $0.shareId == link.shareId }) else {
                    throw VerificationError.changed
                }
                verifiedVisibility = confirmed
                hasVerifiedListing = true
                currentShareID = link.shareId
                verifiedShareURL = created.url
                presentationID = UUID()
                isShareSheetPresented = true
            } catch {
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                verifiedVisibility = nil
                canCreateShare = nil
                hasVerifiedListing = false
                clearShare()
                errorMessage = Self.message(for: error, action: "create a share link")
            }
        }
    }

    func revoke(shareID: Int) {
        guard let sessionID, sessionIsCurrent(), hasVerifiedListing, !isCreating, !isLoading,
              revokingShareIDs.isEmpty, links.contains(where: { $0.shareId == shareID }),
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
            guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }

            do {
                try await service.revoke(locationID: locationID, shareID: shareID)
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                revokedShareIDs.insert(shareID)
                links.removeAll { $0.shareId == shareID }
                if currentShareID == shareID { clearShare() }
                expireLinks()
                revokingShareIDs.remove(shareID)
                revokeTasks[shareID] = nil
                loadLinks(force: true)
            } catch {
                guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
                verifiedVisibility = nil
                canCreateShare = nil
                hasVerifiedListing = false
                clearShare()
                errorMessage = Self.message(for: error, action: "revoke this share link")
            }
        }
    }

    func finishSharing(ifMatching url: URL? = nil, presentationID: UUID? = nil) {
        if let url, shareURL != url { return }
        if let presentationID, self.presentationID != presentationID { return }
        isShareSheetPresented = false
        self.presentationID = nil
    }

    func presentShareSheet() {
        guard sessionIsCurrent(), hasVerifiedListing, let currentShareID,
              links.contains(where: { $0.shareId == currentShareID }),
              shareURL != nil else { return }
        expireLinks()
        if shareURL != nil {
            presentationID = UUID()
            isShareSheetPresented = true
        }
    }

    private func clearShare() {
        verifiedShareURL = nil
        currentShareID = nil
        isShareSheetPresented = false
        presentationID = nil
    }

    private enum VerificationError: Error {
        case invalidResponse
        case changed
    }

    private func verifyState() async throws -> (LocationVisibility, Int, LocationShareListing) {
        guard let saveID, saveID > 0, let userID, let sessionID, sessionIsCurrent()
        else { throw VerificationError.invalidResponse }
        let before = try await loadSave(saveID)
        try Task.checkCancellation()
        guard self.sessionID == sessionID, sessionIsCurrent() else { throw CancellationError() }
        let listing = try await service.management(locationID: locationID)
        try Task.checkCancellation()
        guard self.sessionID == sessionID, sessionIsCurrent() else { throw CancellationError() }
        let after = try await loadSave(saveID)
        try Task.checkCancellation()
        guard self.sessionID == sessionID, sessionIsCurrent() else { throw CancellationError() }
        let first = before.userSave
        let last = after.userSave
        guard first.id == saveID, last.id == saveID,
              first.userId == userID, last.userId == userID,
              first.locationId == locationID, last.locationId == locationID,
              let value = last.visibility, value.isConfirmed,
              first.visibility == value,
              let version = last.visibilityVersion, version >= 0,
              first.visibilityVersion == version,
              visibilityVersion.map({ version >= $0 }) ?? true,
              highestVerifiedVersion.map({ version >= $0 }) ?? true,
              listing.visibilityPolicy != nil, let canCreate = listing.canCreateShare,
              !(value.value == .private && canCreate),
              Set(listing.shares.map(\.shareId)).count == listing.shares.count,
              listing.shares.allSatisfy({
                  $0.shareId > 0 && Self.date($0.createdAt) != nil && Self.date($0.expiresAt) != nil
              }) else { throw VerificationError.invalidResponse }
        return (value, version, listing)
    }

    private static func date(_ value: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: value) ?? ISO8601DateFormatter().date(from: value)
    }

    private func expireLinks() {
        expiryTask?.cancel()
        let now = Date()
        let expired = Set(links.filter { Self.date($0.expiresAt).map { $0 <= now } ?? false }.map(\.shareId))
        links.removeAll { expired.contains($0.shareId) }
        if let currentShareID, expired.contains(currentShareID) { clearShare() }
        guard let sessionID, let next = links.compactMap({ Self.date($0.expiresAt) }).min() else {
            expiryTask = nil
            return
        }
        let seconds = max(0, min(next.timeIntervalSinceNow, 86_400))
        expiryTask = Task {
            do { try await Task.sleep(for: .seconds(seconds)) } catch { return }
            guard self.sessionID == sessionID, sessionIsCurrent(), !Task.isCancelled else { return }
            expireLinks()
        }
    }

    private static func message(for error: Error, action: String) -> String {
        if let api = error as? APIError {
            switch api {
            case .unauthorized: return "Sign in again to manage share links."
            case .forbidden: return "Access denied. Sharing may have been disabled or your permissions may have changed."
            case .notFound: return "The location or share link is unavailable. Refresh and try again."
            case .rateLimited: return api.localizedDescription
            case .apiError(let message, let code) where code == "ACTIVE_SHARE_LINK_EXISTS":
                return message
            case .decodingFailed, .invalidResponse:
                return "The server returned an invalid response. Sharing could not be confirmed."
            case .unknownError(let status) where status >= 500:
                return "The sharing server could not complete the request. Reload and try again."
            default: break
            }
        }
        if error is VerificationError {
            return "Sharing or visibility could not be confirmed. Reload and review before trying again."
        }
        if error is URLError { return "Could not connect to the server. Check your connection and reload." }
        return "Unable to \(action). Reload and try again."
    }

    func dismissError() {
        errorMessage = nil
    }
}
