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

// MARK: - App Root View (iOS 17+ with SwiftData)

@MainActor
struct AppRootView: View {
    @Environment(AuthService.self) private var authService
    @Environment(\.scenePhase) private var scenePhase

    private let deepLinkManager = DeepLinkManager.shared
    @State private var hasAppearedOnce = false
    @State private var publicShare: PendingPublicShare?

    var body: some View {
        #if DEBUG
        let _ = LaunchTimer.mark("AppRootView.body evaluated")
        #endif
        // Keep the presentation host stable while authentication/restoration changes.
        ZStack {
            if authService.isRestoringInitialSession {
                SessionRestorationView()
            } else if authService.isAuthenticated {
                AuthenticatedRootView()
            } else {
                NavigationStack {
                    LoginView()
                        .environment(deepLinkManager)
                }
            }
        }
        .onChange(of: deepLinkManager.pendingShareToken, initial: true) { _, _ in
            presentPendingPublicShare()
        }
        .sheet(
            isPresented: Binding(
                get: { publicShare != nil },
                set: { if !$0 { publicShare = nil } }
            )
        ) {
            NavigationStack {
                if let share = publicShare {
                    PublicShareLocationView(token: share.token)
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
                }
            }
        }
        .onChange(of: hasSignedInSession, initial: true) { _, signedIn in
            // A link may have arrived before restoration determined the session.
            if signedIn { clearPendingLoginLinks() }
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
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                // Skip the first activation — AuthService.init() already checked auth.
                // Only re-check when returning from background.
                guard hasAppearedOnce else {
                    hasAppearedOnce = true
                    #if DEBUG
                    LaunchTimer.mark("Scene became active (initial — skipping duplicate checkAuthStatus)")
                    #endif
                    return
                }
                #if DEBUG
                LaunchTimer.mark("Scene became active (from background) — re-checking auth")
                #endif
                authService.checkAuthStatus()
                Task {
                    await SyncService.shared.syncAll()
                }
            }
        }
    }

    private var hasSignedInSession: Bool {
        !authService.isRestoringInitialSession && authService.isAuthenticated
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
        guard let token = deepLinkManager.pendingShareToken else { return }
        deepLinkManager.clearPendingShare()
        publicShare = PendingPublicShare(token: token)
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

// MARK: - Authenticated Root View (heavy services init deferred here)

struct AuthenticatedRootView: View {
    @Environment(NetworkMonitor.self) private var networkMonitor

    private let deepLinkManager = DeepLinkManager.shared
    private let syncService = SyncService.shared
    private let dataManager = DataManager.shared

    var body: some View {
        let storeRecoveryMessage = dataManager.storeRecoveryMessage
        LoggedInView()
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
            .task(priority: .utility) {
                guard networkMonitor.isConnected else { return }
                await syncService.syncAll()
            }
    }
}
