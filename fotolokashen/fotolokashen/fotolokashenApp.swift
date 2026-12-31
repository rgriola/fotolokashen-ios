//
//  fotolokashenApp.swift
//  fotolokashen
//
//  Created by rgriola on 1/15/26.
//

import GoogleMaps
import Kingfisher
import SwiftData
import SwiftUI

// MARK: - Launch Timer (DEBUG only)
#if DEBUG
/// Tracks elapsed time from app process start for launch diagnostics
enum LaunchTimer {
    static func mark(_ label: String) {
        _ = label
        dlog("LaunchTimer", "Launch checkpoint")
    }
}
#endif

#if DEBUG && PHASE5_ISOLATED_TESTS
@main
struct IsolatedTestHostApp: App {
    var body: some Scene {
        WindowGroup { Color.clear }
    }
}
#else
@main
struct FotolokashenApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @State private var authService = AuthService()
    private let networkMonitor = NetworkMonitor.shared
    
    init() {
        #if DEBUG
        LaunchTimer.mark("FotolokashenApp.init() START")
        #endif

        // GMSServices is not thread-safe; Google requires provideAPIKey on the
        // main thread, exactly once, before any Maps SDK object is created.
        GMSServices.provideAPIKey(ConfigLoader.shared.googleMapsAPIKey)
        #if DEBUG
        LaunchTimer.mark("GMSServices.provideAPIKey() completed")
        #endif

        // Configure Kingfisher image cache (Phase 1a)
        // - 100MB memory cap, 500MB disk cap, 14-day disk expiration
        // - Memory-warning observer flushes the in-memory cache (disk cache is preserved)
        let cache = ImageCache.default
        cache.memoryStorage.config.totalCostLimit = 100 * 1024 * 1024
        cache.diskStorage.config.sizeLimit = 500 * 1024 * 1024
        cache.diskStorage.config.expiration = .days(14)
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main
        ) { _ in
            KingfisherManager.shared.cache.clearMemoryCache()
        }

        #if DEBUG
        LaunchTimer.mark("FotolokashenApp.init() END")
        #endif
    }
    
    var body: some Scene {
        WindowGroup {
            AppRootView()
                .environment(authService)
                .environment(networkMonitor)
                .onAppear {
                    #if DEBUG
                    LaunchTimer.mark("AppRootView.onAppear — UI VISIBLE")
                    #endif
                }
        }
    }
}
#endif

// MARK: - App Root View (iOS 17+ with SwiftData)

@MainActor
struct AppRootView: View {
    @Environment(AuthService.self) private var authService
    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private let deepLinkManager = DeepLinkManager.shared
    @State private var recheckGate = ForegroundRecheckGate()
    @State private var admission = ProtectedContentAdmission()
    @State private var foregroundRevision = 0
    @State private var publicShare: PendingPublicShare?
    @State private var publicShareSheetVisible = false
    @State private var shareMap = ShareMapFlow()
    @State private var deletionFailure: ConsentDeletionFailure?
    @AccessibilityFocusState private var signInInstructionFocused: Bool

    var body: some View {
        #if DEBUG
        let _ = LaunchTimer.mark("AppRootView.body evaluated")
        #endif
        // Keep the presentation host stable while authentication/restoration changes.
        ZStack {
            if authService.isRestoringInitialSession {
                SessionRestorationView()
            } else if authService.isAuthenticated {
                if showsProtectedContent && activeDeletionFailure == nil {
                    AuthenticatedRootView()
                        .id(authService.sessionGeneration)
                        .safeAreaInset(edge: .top, spacing: 0) {
                            if authService.legalConsentState == .unavailable {
                                unverifiedAccountBanner
                            }
                        }
                } else {
                    LegalConsentView(
                        hasDeletionFailure: activeDeletionFailure != nil,
                        reportDeletionFailure: reportDeletionFailure
                    )
                }
            } else {
                NavigationStack {
                    LoginView(hasDeletionFailure: activeDeletionFailure != nil)
                        .environment(deepLinkManager)
                }
            }
        }
        .environment(shareMap)
        .safeAreaInset(edge: .top) {
            if showShareSignInInstruction {
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading))
                    : AnyLayout(HStackLayout())
                layout {
                    Text("Sign in to view the shared location on the map.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityFocused($signInInstructionFocused)
                    if !dynamicTypeSize.isAccessibilitySize {
                        Spacer()
                    }
                    Button {
                        shareMap.cancel()
                    } label: {
                        Text("Cancel").frame(minWidth: 44, minHeight: 44)
                    }
                }
                .padding()
                .background(.regularMaterial)
            }
        }
        .onChange(of: deepLinkManager.pendingShareToken, initial: true) { _, _ in
            presentPendingPublicShare()
        }
        .onChange(of: canAccessProtectedContent) { _, allowed in
            if allowed { presentPendingPublicShare() }
        }
        .onChange(of: admissionKey, initial: true) { _, key in
            admission.update(allowed: key.allowed, state: key.state, session: key.session)
        }
        .onChange(of: activeDeletionFailure != nil) { _, presented in
            if !presented { presentPendingPublicShare() }
        }
        .onChange(of: authService.isRestoringInitialSession) { _, restoring in
            if !restoring { presentPendingPublicShare() }
        }
        .sheet(
            isPresented: Binding(
                get: { publicShare != nil && canPresentPublicShare },
                set: { if !$0 && canPresentPublicShare { publicShare = nil } }
            ),
            onDismiss: {
                publicShareSheetVisible = false
                if publicShare == nil { shareMap.sheetDidDismiss() }
                presentPendingPublicShare()
            }
        ) {
            NavigationStack {
                if let share = publicShare {
                    PublicShareLocationView(token: share.token) {
                        guard publicShare?.id == share.id else { return }
                        shareMap.begin(token: share.token)
                        publicShare = nil
                    }
                        // A new delivery replaces in-memory content and cancels the
                        // previous view's tasks without replacing the open sheet.
                        .id(share.id)
                        .navigationTitle("Shared location")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button {
                                    guard publicShare?.id == share.id else { return }
                                    publicShare = nil
                                } label: {
                                    Text("Close")
                                        .frame(minWidth: 44, minHeight: 44)
                                }
                                .keyboardShortcut(.cancelAction)
                            }
                        }
                        .onAppear { publicShareSheetVisible = true }
                }
            }
        }
        .onChange(of: hasSignedInSession, initial: true) { _, signedIn in
            // A link may have arrived before restoration determined the session.
            if signedIn { clearPendingLoginLinks() }
        }
        .onChange(of: sessionStatus) { old, new in
            if old.signedIn && (!new.signedIn || old.generation != new.generation) {
                shareMap.cancel()
                publicShare = nil
                deepLinkManager.clearPendingNavigation()
                deepLinkManager.clearPendingShare()
            }
        }
        .onChange(of: authService.authenticationIdentity) { _, identity in
            if deletionFailure?.authenticationIdentity != identity {
                deletionFailure = nil
            }
        }
        .task(id: consentRefreshKey) {
            guard hasSignedInSession, !authService.isLoggingOut else { return }
            await authService.refreshLegalConsent()
        }
        .task(id: protectedWorkKey) {
            guard canAccessProtectedContent, scenePhase == .active,
                  networkMonitor.isConnected else { return }
            await SyncService.shared.syncAll()
        }
        .onChange(of: networkMonitor.isConnected) { _, connected in
            if connected && authService.legalConsentState == .unavailable {
                retryConsentCheck()
            }
        }
        .task(id: showShareSignInInstruction) {
            guard showShareSignInInstruction else { return }
            await Task.yield()
            guard !Task.isCancelled, showShareSignInInstruction else { return }
            signInInstructionFocused = true
        }
        .task(id: resolutionKey) {
            guard let id = shareMap.intent?.id, shareMap.intent?.sheetDismissed == true,
                  canAccessProtectedContent, scenePhase == .active else { return }
            let generation = authService.sessionGeneration
            await shareMap.resolve(id: id) {
                canAccessProtectedContent && scenePhase == .active &&
                    authService.sessionGeneration == generation
            }
        }
        .task(id: shareMap.pin?.id) {
            guard let pin = shareMap.pin else { return }
            while !Task.isCancelled {
                let remaining = pin.expiresAt.timeIntervalSinceNow
                if remaining <= 0 {
                    shareMap.removeExpiredPin(id: pin.id)
                    return
                }
                // Periodically recheck wall time, including clock changes.
                do {
                    try await Task.sleep(for: .seconds(min(remaining, 60)))
                } catch {
                    return
                }
            }
        }
        .alert(
            rootAlert?.title ?? "",
            isPresented: Binding(
                get: { rootAlert != nil },
                // Only the explicit OK acknowledges a notice. A scene or
                // presentation transition must not silently consume it.
                set: { _ in }
            ),
            presenting: rootAlert
        ) { alert in
            Button("OK") {
                switch alert {
                case .deletion(let failure):
                    if deletionFailure?.id == failure.id { deletionFailure = nil }
                case .share(let failure):
                    if shareMap.failure == failure { shareMap.failure = nil }
                }
            }
        } message: { alert in
            Text(alert.message)
        }
        .onOpenURL { url in
            if !handleDeepLink(url) {
                if url.scheme == "fotolokashen" {
                    Task {
                        await authService.handleExternalCallback(url: url)
                    }
                }
            }
        }
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            guard let url = activity.webpageURL else { return }
            _ = handleDeepLink(url)
        }
        .onChange(of: scenePhase, initial: true) { _, newPhase in
            let returnedFromBackground = recheckGate.shouldRecheck(on: newPhase)
            if newPhase == .active {
                if let pin = shareMap.pin {
                    shareMap.removeExpiredPin(id: pin.id)
                }
                // AuthService.init() already checked auth at launch.
                guard returnedFromBackground else { return }
                #if DEBUG
                LaunchTimer.mark("Scene became active (from background) — re-checking auth")
                #endif
                if hasSignedInSession, !authService.isLoggingOut {
                    // Close the gate synchronously, before either async refresh or
                    // any protected foreground task can start.
                    authService.prepareForForegroundConsentCheck()
                    foregroundRevision += 1
                }
                authService.checkAuthStatus()
            }
        }
    }

    private var unverifiedAccountBanner: some View {
        HStack(spacing: 12) {
            Text("Can't verify your account. Online features are paused.")
                .font(.footnote)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button("Retry") { retryConsentCheck() }
                .font(.footnote.weight(.semibold))
                .tint(.brand)
        }
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }

    private func retryConsentCheck() {
        guard hasSignedInSession, !authService.isLoggingOut else { return }
        Task { await authService.refreshLegalConsent() }
    }

    private var hasSignedInSession: Bool {
        !authService.isRestoringInitialSession && authService.isAuthenticated
    }

    private var canAccessProtectedContent: Bool {
        hasSignedInSession && !authService.isLoggingOut &&
            !authService.accountActionInProgress &&
            authService.legalConsentState == .allowed
    }

    private var showsProtectedContent: Bool {
        !authService.isLoggingOut && !authService.accountActionInProgress &&
            admission.showsContent(
                allowed: canAccessProtectedContent,
                state: authService.legalConsentState,
                session: authService.sessionGeneration
            )
    }

    private var admissionKey: AdmissionKey {
        AdmissionKey(
            allowed: canAccessProtectedContent,
            state: authService.legalConsentState,
            session: authService.sessionGeneration
        )
    }

    private var canPresentPublicShare: Bool {
        activeDeletionFailure == nil && !authService.isRestoringInitialSession &&
            (!authService.isAuthenticated || canAccessProtectedContent)
    }

    private var activeDeletionFailure: ConsentDeletionFailure? {
        guard let failure = deletionFailure,
              failure.applies(to: authService.authenticationIdentity) else { return nil }
        return failure
    }

    private func reportDeletionFailure(_ kind: ConsentDeletionFailure.Kind, generation: UUID) {
        guard authService.isAuthenticated, generation == authService.sessionGeneration else { return }
        deletionFailure = ConsentDeletionFailure(
            kind: kind, authenticationIdentity: authService.authenticationIdentity
        )
    }

    private var rootAlert: RootAlert? {
        guard scenePhase == .active, !publicShareSheetVisible else { return nil }
        if let failure = activeDeletionFailure { return .deletion(failure) }
        if canPresentPublicShare, let failure = shareMap.failure { return .share(failure) }
        return nil
    }

    private var consentRefreshKey: ConsentRefreshKey {
        ConsentRefreshKey(
            signedIn: hasSignedInSession && !authService.isLoggingOut,
            session: authService.sessionGeneration,
            foregroundRevision: foregroundRevision
        )
    }

    private var protectedWorkKey: ProtectedWorkKey {
        ProtectedWorkKey(
            allowed: canAccessProtectedContent,
            active: scenePhase == .active,
            session: authService.sessionGeneration,
            foregroundRevision: foregroundRevision
        )
    }

    private var showShareSignInInstruction: Bool {
        !authService.isRestoringInitialSession && !authService.isAuthenticated &&
            publicShare == nil && shareMap.intent?.sheetDismissed == true
    }

    private var sessionStatus: ShareSessionStatus {
        ShareSessionStatus(
            signedIn: authService.isAuthenticated,
            generation: authService.sessionGeneration
        )
    }

    private var resolutionKey: ShareResolutionKey {
        ShareResolutionKey(
            id: shareMap.intent?.id,
            dismissed: shareMap.intent?.sheetDismissed == true,
            signedIn: canAccessProtectedContent && scenePhase == .active,
            session: authService.sessionGeneration
        )
    }

    private func handleDeepLink(_ url: URL) -> Bool {
        guard deepLinkManager.handleURL(url) else { return false }
        // Consume synchronously as well as observing cold-start delivery. SwiftUI
        // may otherwise coalesce rapid deliveries (including the same token).
        presentPendingPublicShare()
        // Consume login-only events at delivery, before a later logout can replay them.
        if hasSignedInSession { clearPendingLoginLinks() }
        return true
    }

    private func presentPendingPublicShare() {
        guard canPresentPublicShare else { return }
        guard let token = deepLinkManager.pendingShareToken else { return }
        deepLinkManager.clearPendingShare()
        shareMap.cancel()
        publicShare = PendingPublicShare(token: token)
    }

    private struct AdmissionKey: Equatable {
        let allowed: Bool
        let state: LegalConsentState
        let session: UUID
    }

    private struct ShareResolutionKey: Equatable {
        let id: UUID?
        let dismissed: Bool
        let signedIn: Bool
        let session: UUID
    }

    private struct ConsentRefreshKey: Equatable {
        let signedIn: Bool
        let session: UUID
        let foregroundRevision: Int
    }

    private struct ProtectedWorkKey: Equatable {
        let allowed: Bool
        let active: Bool
        let session: UUID
        let foregroundRevision: Int
    }

    private struct ShareSessionStatus: Equatable {
        let signedIn: Bool
        let generation: UUID
    }

    private func clearPendingLoginLinks() {
        deepLinkManager.emailVerified = false
        deepLinkManager.autoLoginToken = nil
        deepLinkManager.passwordResetComplete = false
    }
}

private struct PendingPublicShare: Identifiable {
    let id = UUID()
    let token: String
}

struct ConsentDeletionFailure {
    enum Kind {
        case unauthorized, failed, signOutFailed

        var message: String {
            switch self {
            case .unauthorized:
                "Your session needs to be renewed. Sign out if needed, then sign in again before deleting your account."
            case .failed:
                "Your account could not be deleted. Please try again."
            case .signOutFailed:
                "Your account was deleted, but local sign out could not be completed. If you are still signed in, please try Sign Out again."
            }
        }
    }

    let id = UUID()
    let kind: Kind
    let authenticationIdentity: UUID

    func applies(to identity: UUID) -> Bool {
        authenticationIdentity == identity
    }
}

private enum RootAlert {
    case deletion(ConsentDeletionFailure)
    case share(ShareMapFlow.Failure)

    var title: String {
        switch self {
        case .deletion: "Account Deletion"
        case .share(let failure): failure.title
        }
    }

    var message: String {
        switch self {
        case .deletion(let failure): failure.kind.message
        case .share(let failure): failure.message
        }
    }
}

// MARK: - Authenticated Root View (heavy services init deferred here)

struct AuthenticatedRootView: View {
    private let deepLinkManager = DeepLinkManager.shared
    private let dataManager = DataManager.shared
    @AppStorage("hasCompletedPermissionsOnboarding") private var hasCompletedPermissions = false
    @State private var permissions = SystemPermissions()

    var body: some View {
        let storeRecoveryMessage = dataManager.storeRecoveryMessage
        // Replaces the tabs rather than covering them, so no camera, map or
        // deep-link presentation can compete with the system prompts.
        Group {
            if !hasCompletedPermissions && permissions.hasUnaskedPermission {
                PermissionsOnboardingView(permissions: permissions) {
                    hasCompletedPermissions = true
                }
            } else {
                LoggedInView()
            }
        }
            .environment(deepLinkManager)
            .modelContainer(dataManager.modelContainer)
            .alert(
                "Local data recovery",
                isPresented: Binding(
                    get: { storeRecoveryMessage != nil },
                    set: { isPresented in
                        if !isPresented {
                            dataManager.dismissStoreRecoveryNotice()
                        }
                    }
                )
            ) {
                Button("OK", role: .cancel) {
                    dataManager.dismissStoreRecoveryNotice()
                }
            } message: {
                Text(storeRecoveryMessage ?? "")
            }
    }
}
