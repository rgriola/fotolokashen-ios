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

struct AppRootView: View {
    @Environment(AuthService.self) private var authService
    @Environment(\.scenePhase) private var scenePhase

    private let deepLinkManager = DeepLinkManager.shared
    @State private var hasAppearedOnce = false

    var body: some View {
        #if DEBUG
        let _ = LaunchTimer.mark("AppRootView.body evaluated")
        #endif
        Group {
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
            }
        }
    }

    private var hasSignedInSession: Bool {
        !authService.isRestoringInitialSession && authService.isAuthenticated
    }

    private func handleDeepLink(_ url: URL) -> Bool {
        guard deepLinkManager.handleURL(url) else { return false }
        // Consume login-only events at delivery, before a later logout can replay them.
        if hasSignedInSession { clearPendingLoginLinks() }
        return true
    }

    private func clearPendingLoginLinks() {
        deepLinkManager.emailVerified = false
        deepLinkManager.autoLoginToken = nil
        deepLinkManager.passwordResetComplete = false
    }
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
