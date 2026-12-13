import SwiftUI

/// A root replacement, not a dismissible presentation. No protected views or
/// profile-loading prerequisites are constructed while consent is unresolved.
@MainActor
struct LegalConsentView: View {
    @Environment(AuthService.self) private var authService

    let hasDeletionFailure: Bool
    let reportDeletionFailure: (ConsentDeletionFailure.Kind, UUID) -> Void

    @State private var agreesToTerms = false
    @State private var agreesToPrivacy = false
    @State private var operation: Operation?
    @State private var feedback: String?
    @State private var showingSignOutConfirmation = false
    @State private var showingDeleteConfirmation = false
    @State private var focusAfterDeletionFailure: FocusElement?
    @AccessibilityFocusState private var focusedElement: FocusElement?

    private enum Operation: Equatable {
        case accept, retry, signOut, deleteAccount
    }

    private enum FocusElement: Hashable {
        case introduction, checking, status, progress, feedback, signOut, deleteAccount
    }

    private struct FocusKey: Equatable {
        let checking: Bool
        let operation: Operation?
        let hasDeletionFailure: Bool
        let isLoggingOut: Bool
        let feedback: String?
    }

    private var checking: Bool {
        authService.legalConsentState == .checking
    }

    private var busy: Bool {
        operation != nil || authService.isLoggingOut || hasDeletionFailure
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("To continue using Fotolokashen, agree to the Terms of Service and Privacy Policy.")
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityFocused($focusedElement, equals: .introduction)
                    Text("You can open each document using the links below. Opening a link does not select either agreement.")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Section("Legal documents") {
                    legalLink("Terms of Service", path: "terms")
                    legalLink("Privacy Policy", path: "privacy-policy")
                }

                if checking && operation == nil {
                    Section {
                        ProgressView("Checking consent…")
                            .frame(minHeight: 44)
                            .accessibilityFocused($focusedElement, equals: .checking)
                            .accessibilityIdentifier("consent.checking")
                    }
                } else if !checking && authService.legalConsentState == .required {
                    Section {
                        Toggle(isOn: $agreesToTerms) {
                            Text("I agree to the Terms of Service")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("consent.termsToggle")
                        Toggle(isOn: $agreesToPrivacy) {
                            Text("I agree to the Privacy Policy")
                                .fixedSize(horizontal: false, vertical: true)
                        }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("consent.privacyToggle")
                    } header: {
                        Text("Your agreement")
                    } footer: {
                        Text("Both agreements are required to continue. Your choices are submitted together when you tap Agree and Continue.")
                    }
                    .disabled(busy)

                    Section {
                        Button {
                            guard agreesToTerms, agreesToPrivacy, !busy else { return }
                            feedback = nil
                            operation = .accept
                        } label: {
                            Text("Agree and Continue")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(!agreesToTerms || !agreesToPrivacy || busy)
                        .accessibilityHint("Submits both agreements.")
                        .accessibilityIdentifier("consent.acceptButton")
                    }
                } else if !checking && authService.legalConsentState == .unavailable {
                    Section {
                        Text("Consent could not be confirmed. Check your connection and try again. You have not been signed out.")
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityFocused($focusedElement, equals: .status)
                            .accessibilityIdentifier("consent.unavailable")
                        Button {
                            feedback = nil
                            operation = .retry
                        } label: {
                            Text("Retry")
                                .frame(minWidth: 44, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .disabled(busy)
                        .accessibilityIdentifier("consent.retryButton")
                    }
                }

                if let operation {
                    Section {
                        ProgressView(progressLabel(for: operation))
                            .frame(minHeight: 44)
                            .accessibilityFocused($focusedElement, equals: .progress)
                            .accessibilityIdentifier("consent.progress")
                    }
                }

                if let feedback {
                    Section {
                        Text(feedback)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityFocused($focusedElement, equals: .feedback)
                            .accessibilityIdentifier("consent.feedback")
                    }
                }

                Section("Account") {
                    Button(role: .destructive) {
                        showingSignOutConfirmation = true
                    } label: {
                        Text("Sign Out")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityFocused($focusedElement, equals: .signOut)
                    .accessibilityIdentifier("consent.signOutButton")
                    Button(role: .destructive) {
                        showingDeleteConfirmation = true
                    } label: {
                        Text("Delete Account")
                            .frame(minWidth: 44, minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .accessibilityFocused($focusedElement, equals: .deleteAccount)
                    .accessibilityIdentifier("consent.deleteAccountButton")
                }
                .disabled(busy)
            }
            .navigationTitle("Terms & Privacy")
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled()
            .confirmationDialog("Sign out of Fotolokashen?", isPresented: $showingSignOutConfirmation, titleVisibility: .visible) {
                Button("Sign Out", role: .destructive) { beginAccountOperation(.signOut) }
                Button("Cancel", role: .cancel) {}
            }
            .alert("Delete Account", isPresented: $showingDeleteConfirmation) {
                Button("Cancel", role: .cancel) {}
                Button("Delete Permanently", role: .destructive) { beginAccountOperation(.deleteAccount) }
            } message: {
                Text("Your account, all locations, photos, and data will be permanently removed. Media removal is queued and may take additional time. This cannot be undone.")
            }
            .onChange(of: hasDeletionFailure, initial: true) { _, hasFailure in
                if hasFailure, focusAfterDeletionFailure == nil {
                    // A failure may already be pending when this view is created.
                    focusAfterDeletionFailure = .deleteAccount
                }
            }
            .task(id: FocusKey(
                checking: checking,
                operation: operation,
                hasDeletionFailure: hasDeletionFailure,
                isLoggingOut: authService.isLoggingOut,
                feedback: feedback
            )) {
                await Task.yield()
                guard !Task.isCancelled, !hasDeletionFailure else { return }
                if operation != nil {
                    focusedElement = .progress
                } else if let target = focusAfterDeletionFailure {
                    guard !authService.isLoggingOut else { return }
                    // Let the root alert's dismissal transition finish first.
                    do {
                        try await Task.sleep(for: .milliseconds(300))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled, !hasDeletionFailure, operation == nil,
                          !authService.isLoggingOut, focusAfterDeletionFailure == target,
                          !showingSignOutConfirmation, !showingDeleteConfirmation else { return }
                    focusedElement = target
                    focusAfterDeletionFailure = nil
                } else if feedback != nil {
                    focusedElement = .feedback
                } else if checking {
                    focusedElement = .checking
                } else {
                    focusedElement = authService.legalConsentState == .unavailable
                        ? .status : .introduction
                }
            }
            .task(id: operation) {
                guard let operation else { return }
                // Account operations have their own task, started synchronously
                // with the service gate, not tied to this view's lifetime.
                guard operation != .signOut, operation != .deleteAccount else { return }
                await perform(operation, generation: authService.sessionGeneration)
            }
            .onChange(of: showingSignOutConfirmation) { _, showing in
                if !showing { restoreFocusAfterConfirmation(to: .signOut) }
            }
            .onChange(of: showingDeleteConfirmation) { _, showing in
                if !showing { restoreFocusAfterConfirmation(to: .deleteAccount) }
            }
            .onChange(of: authService.sessionGeneration) { _, _ in
                // Agreement is always explicit and local to the current session.
                agreesToTerms = false
                agreesToPrivacy = false
                feedback = nil
            }
        }
    }

    private func legalLink(_ title: String, path: String) -> some View {
        Link(destination: ConfigLoader.shared.backendURL.appendingPathComponent(path)) {
            Label {
                Text(title)
            } icon: {
                Image(systemName: "arrow.up.right.square")
                    .accessibilityHidden(true)
            }
            .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityHint("Opens the \(title) in your browser.")
        .accessibilityIdentifier("consent.\(path)Link")
    }

    private func progressLabel(for operation: Operation) -> String {
        switch operation {
        case .accept: "Submitting your agreement…"
        case .retry: "Retrying consent check…"
        case .signOut: "Signing out…"
        case .deleteAccount: "Deleting account…"
        }
    }

    private func perform(_ requestedOperation: Operation, generation: UUID, accountActionID: UUID? = nil) async {
        defer {
            operation = nil
            if let accountActionID { authService.endConsentAccountAction(accountActionID) }
        }
        guard !Task.isCancelled, authService.isAuthenticated,
              !authService.isLoggingOut, generation == authService.sessionGeneration else { return }
        switch requestedOperation {
        case .accept:
            await acceptConsent(generation: generation)
        case .retry:
            await retryConsent(generation: generation)
        case .signOut:
            await signOut(generation: generation)
        case .deleteAccount:
            await deleteAccount(generation: generation)
        }
    }

    private func acceptConsent(generation: UUID) async {
        guard agreesToTerms, agreesToPrivacy,
              authService.legalConsentState == .required else { return }
        do {
            try await authService.acceptLegalConsent()
        } catch {
            guard !Task.isCancelled, generation == authService.sessionGeneration,
                  authService.legalConsentState != .allowed else { return }
            feedback = "Your agreement could not be confirmed. Please try again. You have not been signed out."
            return
        }
        guard !Task.isCancelled, generation == authService.sessionGeneration else { return }
        if authService.legalConsentState != .allowed {
            feedback = "Your agreement could not be confirmed. Please try again. You have not been signed out."
        }
    }

    private func retryConsent(generation: UUID) async {
        await authService.refreshLegalConsent()
        guard !Task.isCancelled, generation == authService.sessionGeneration else { return }
        if authService.legalConsentState == .unavailable {
            feedback = "Consent is still unavailable. Please try again later. You have not been signed out."
        }
    }

    private func signOut(generation: UUID) async {
        let logoutGeneration = await authService.logout(expectedGeneration: generation)
        if !Task.isCancelled, let logoutGeneration,
           logoutGeneration == authService.sessionGeneration, authService.isAuthenticated {
            feedback = authService.errorMessage ?? "Sign out could not be completed. Please try again."
        }
    }

    private func deleteAccount(generation: UUID) async {
        do {
            // The existing native deletion endpoint needs authentication only;
            // do not enter AccountSecurityView or load a protected profile.
            let context = authService.requestContext()
            guard context.session == generation else { return }
            try await UserService.shared.deleteAccount(context: context)
            guard generation == authService.sessionGeneration else { return }
            let logoutGeneration = await authService.logout(expectedGeneration: generation)
            if !Task.isCancelled, let logoutGeneration,
               logoutGeneration == authService.sessionGeneration, authService.isAuthenticated {
                focusAfterDeletionFailure = .signOut
                reportDeletionFailure(.signOutFailed, logoutGeneration)
            }
        } catch APIError.unauthorized {
            guard !Task.isCancelled, generation == authService.sessionGeneration else { return }
            focusAfterDeletionFailure = .signOut
            reportDeletionFailure(.unauthorized, generation)
        } catch {
            guard !Task.isCancelled, generation == authService.sessionGeneration else { return }
            focusAfterDeletionFailure = .deleteAccount
            reportDeletionFailure(.failed, generation)
        }
    }

    private func beginAccountOperation(_ requestedOperation: Operation) {
        guard !busy, let id = authService.beginConsentAccountAction() else { return }
        let generation = authService.sessionGeneration
        feedback = nil
        operation = requestedOperation
        focusedElement = .progress
        Task { await perform(requestedOperation, generation: generation, accountActionID: id) }
    }

    private func restoreFocusAfterConfirmation(to element: FocusElement) {
        Task { @MainActor in
            await Task.yield()
            guard !showingSignOutConfirmation, !showingDeleteConfirmation,
                  !busy, focusedElement != .progress else { return }
            focusedElement = element
        }
    }
}
