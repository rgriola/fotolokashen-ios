import Foundation
import SwiftUI
import UIKit

/// Displays a fresh server projection, never an owner record inferred from a bearer token.
@MainActor
struct PublicShareLocationView: View {
    let token: String
    let onShowOnMap: () -> Void
    @Environment(AuthService.self) private var authService
    @Environment(\.scenePhase) private var scenePhase

    @AccessibilityFocusState private var isResultFocused: Bool
    @AccessibilityFocusState private var isLoadingFocused: Bool
    @State private var location: PublicSharedLocation?
    @State private var isLoading = true
    @State private var failure: ShareFailure?
    @State private var resolutionID: UUID?
    @State private var resolvedKey: ResolutionKey?
    @State private var retryID = UUID()
    @State private var retryNotBefore: Date?

    private struct ResolutionKey: Equatable {
        let token: String
        let session: UUID
        let consentRevision: UUID
        let authenticated: Bool
        let restoring: Bool
        let loggingOut: Bool
        let consent: LegalConsentState
        let accountAction: Bool
        let scene: ScenePhase
        let retry: UUID
    }

    private enum ShareFailure {
        case unavailable
        case rateLimited
        case verification
    }

    private var resolutionKey: ResolutionKey {
        let context = authService.requestContext()
        return ResolutionKey(
            token: token, session: context.session, consentRevision: context.consentRevision,
            authenticated: authService.isAuthenticated, restoring: authService.isRestoringInitialSession,
            loggingOut: authService.isLoggingOut, consent: authService.legalConsentState,
            accountAction: authService.accountActionInProgress, scene: scenePhase, retry: retryID
        )
    }

    var body: some View {
        ZStack {
            if resolvedKey == resolutionKey, scenePhase == .active, let location,
               ShareMapFlow.validExpiry(location.expiresAt, now: Date()) != nil {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text(location.name)
                            .font(.largeTitle.weight(.semibold))
                            .accessibilityAddTraits(.isHeader)
                            .accessibilityFocused($isResultFocused)

                        if let type = location.type, !type.isEmpty {
                            Text(type)
                                .font(.subheadline)
                                .foregroundStyle(Color.secondary)
                                .accessibilityLabel("Type: \(type)")
                        }

                        if canRequestMap(for: location) {
                            Button(action: onShowOnMap) {
                                Label {
                                    VStack(alignment: .leading) {
                                        if let address = nonEmpty(location.address) {
                                            Text(address)
                                        }
                                        Text("Show on Map")
                                            .font(.headline)
                                    }
                                } icon: {
                                    Image(systemName: AppIcons.mappin)
                                        .accessibilityHidden(true)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .accessibilityLabel(
                                nonEmpty(location.address).map { "Show on Map: \($0)" } ?? "Show on Map"
                            )
                            .accessibilityHint("Checks access again and opens the location on the map.")
                        } else if let address = nonEmpty(location.address) {
                            Label(address, systemImage: AppIcons.mappin)
                                .accessibilityLabel(address)
                        }

                        if let details = nonEmpty(location.details) {
                            PublicShareContentSection(title: "Details") {
                                Text(details)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if let notes = nonEmpty(location.productionNotes) {
                            PublicShareContentSection(title: "Production Notes") {
                                Text(notes)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if let assessment = location.siteAssessment, hasAssessment(assessment) {
                            PublicShareContentSection(title: "Site Assessment") {
                                assessmentRows(assessment)
                            }
                        }

                        if hasLogistics(location) {
                            PublicShareContentSection(title: "Logistics") {
                                if let value = nonEmpty(location.access) {
                                    DetailRow(label: "Access", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = nonEmpty(location.entryPoint) {
                                    DetailRow(label: "Entry Point", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = nonEmpty(location.parking) {
                                    DetailRow(label: "Parking", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = nonEmpty(location.bestTimeOfDay) {
                                    DetailRow(label: "Best Time of Day", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = nonEmpty(location.indoorOutdoor) {
                                    DetailRow(label: "Indoor/Outdoor", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = nonEmpty(location.operatingHours) {
                                    DetailRow(label: "Operating Hours", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                            }
                        }

                        if hasPermitInformation(location) {
                            PublicShareContentSection(title: "Permits") {
                                if let isRequired = location.permitRequired {
                                    DetailRow(label: "Permit Required", value: isRequired ? "Yes" : "No")
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = location.permitCost.flatMap(formatPermitCost) {
                                    DetailRow(label: "Permit Cost", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = nonEmpty(location.restrictions) {
                                    DetailRow(label: "Restrictions", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                            }
                        }

                        if let productionDate = formattedProductionDate(location.productionDate) {
                            PublicShareContentSection(title: "Production Date") {
                                Text(productionDate)
                                    .font(.body)
                            }
                        }

                        if hasContacts(location) {
                            PublicShareContentSection(title: "Contacts") {
                                if let value = nonEmpty(location.contactPerson) {
                                    DetailRow(label: "Contact", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                if let value = nonEmpty(location.contactPhone) {
                                    DetailRow(label: "Phone", value: value)
                                        .accessibilityElement(children: .combine)
                                }
                                ForEach(Array(location.contacts.enumerated()), id: \.offset) { _, contact in
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(contact.name).font(.subheadline.weight(.semibold))
                                        if let value = nonEmpty(contact.role) { Text(value) }
                                        if let value = nonEmpty(contact.email) { Text(value) }
                                        if let value = nonEmpty(contact.phone) { Text(value) }
                                        if let value = nonEmpty(contact.notes) { Text(value) }
                                    }
                                    .accessibilityElement(children: .combine)
                                }
                            }
                        }

                        if location.view == .preview {
                            PublicShareContentSection(title: "Shared location preview") {
                                Text(authService.isAuthenticated
                                    ? "The server may not authorize your account to view more details for this location."
                                    : "Sign in to let the server check whether your account can view more details.")
                                    .foregroundStyle(.secondary)
                            }
                        }

                        ForEach(location.photos.sorted { $0.isPrimary && !$1.isPrimary }) { photo in
                            TransientSharePhotoView(photo: photo)
                        }
                    }
                    .padding()
                }
            } else if resolvedKey != resolutionKey || isLoading {
                ProgressView("Loading shared location…")
                    .accessibilityElement(children: .combine)
                    .accessibilityFocused($isLoadingFocused)
            } else if let failure {
                VStack(spacing: 16) {
                    ContentUnavailableView(
                        failure == .unavailable ? "Shared Location Unavailable" : "Unable to Verify Access",
                        systemImage: AppIcons.warning,
                        description: Text(failureMessage(failure))
                    )
                    if failure != .unavailable {
                        TimelineView(.periodic(from: .now, by: 1)) { timeline in
                            Button("Try Again") { retryID = UUID() }
                                .disabled((retryNotBefore ?? .distantPast) > timeline.date)
                                .frame(minWidth: 44, minHeight: 44)
                                .accessibilityHint("Retries verification of this shared location.")
                        }
                    }
                }
                .accessibilityFocused($isResultFocused)
            }
        }
        .task(id: resolutionKey) {
            await resolveLocation(key: resolutionKey)
        }
        .onChange(of: isLoading) { _, isLoading in
            if isLoading {
                isLoadingFocused = true
            } else if resolvedKey == resolutionKey {
                isResultFocused = true
            }
        }
        .onDisappear {
            resolutionID = nil
            resolvedKey = nil
            location = nil
            isLoading = true
            failure = nil
        }
    }

    private func resolveLocation(key: ResolutionKey) async {
        guard !Task.isCancelled else { return }
        let requestID = UUID()
        resolutionID = requestID
        resolvedKey = key
        location = nil
        failure = nil
        isLoading = true
        guard key.scene == .active, !key.restoring, !key.loggingOut, !key.accountAction else { return }
        if let retryNotBefore, retryNotBefore > Date() {
            failure = .rateLimited
            isLoading = false
            return
        }
        if key.authenticated && key.consent != .allowed {
            failure = .verification
            isLoading = false
            return
        }

        do {
            let context = authService.requestContext()
            let resolved = try await APIClient.$originatingRequestContext.withValue(context) {
                if key.authenticated {
                    return try await LocationShareService.shared.resolveForAuthenticatedViewer(token: key.token)
                }
                return try await LocationShareService.shared.resolve(token: key.token)
            }
            guard resolutionID == requestID, !Task.isCancelled, resolutionKey == key,
                  !key.authenticated || authService.isProtectedWorkAllowed(context) else { return }
            guard let linkExpiry = ShareMapFlow.validExpiry(resolved.expiresAt, now: Date()) else {
                failure = .unavailable
                isLoading = false
                return
            }
            if resolved.view == .full {
                guard key.authenticated, let latitude = resolved.lat, let longitude = resolved.lng,
                      ShareMapFlow.validCoordinate(latitude: latitude, longitude: longitude) else {
                    failure = .verification
                    isLoading = false
                    return
                }
            }
            location = resolved
            isLoading = false
            retryNotBefore = nil
            // Revalidate at the earliest signed-photo or link expiry. Periodic checks
            // also handle wall-clock changes without retaining a stale projection.
            let photoExpiries = resolved.photos.compactMap { sharePhotoExpiry($0, now: Date()) }
            let deadline = min(linkExpiry, photoExpiries.min() ?? linkExpiry)
            while !Task.isCancelled, resolutionID == requestID, resolutionKey == key {
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 {
                    location = nil
                    retryID = UUID()
                    return
                }
                try await Task.sleep(for: .seconds(min(remaining, 60)))
            }
        } catch {
            guard resolutionID == requestID, !Task.isCancelled, resolutionKey == key else { return }
            location = nil
            if let apiError = error as? APIError {
                switch apiError {
                case .notFound, .unknownError(410): failure = .unavailable
                case .rateLimited(let date):
                    retryNotBefore = date
                    failure = .rateLimited
                default: failure = .verification
                }
            } else if let shareError = error as? LocationShareServiceError, case .invalidToken = shareError {
                failure = .unavailable
            } else {
                failure = .verification
            }
            isLoading = false
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func canRequestMap(for location: PublicSharedLocation) -> Bool {
        guard location.view == .full else { return false }
        guard let latitude = location.lat, let longitude = location.lng else { return false }
        return ShareMapFlow.validCoordinate(latitude: latitude, longitude: longitude)
    }

    private func failureMessage(_ failure: ShareFailure) -> String {
        switch failure {
        case .unavailable: "This share link is invalid, expired, or has been revoked."
        case .rateLimited: "Too many requests. Please wait before trying again."
        case .verification: "Access could not be verified. Check your connection and account, then try again."
        }
    }

    private func hasContacts(_ location: PublicSharedLocation) -> Bool {
        nonEmpty(location.contactPerson) != nil || nonEmpty(location.contactPhone) != nil || !location.contacts.isEmpty
    }

    private func assessmentFields(_ assessment: SiteAssessment) -> [(String, String?)] {
        [("Lighting", assessment.lighting), ("Power", assessment.power), ("Facilities", assessment.facilities),
         ("Camera Department", assessment.camera), ("Parking", assessment.parking), ("Lodging", assessment.lodging),
         ("Access", assessment.access), ("Entry Point", assessment.entryPoint), ("Hours", assessment.operatingHours)]
    }

    private func hasAssessment(_ assessment: SiteAssessment) -> Bool {
        assessmentFields(assessment).contains { nonEmpty($0.1) != nil }
    }

    @ViewBuilder private func assessmentRows(_ assessment: SiteAssessment) -> some View {
        ForEach(Array(assessmentFields(assessment).enumerated()), id: \.offset) { _, field in
            if let value = nonEmpty(field.1) {
                DetailRow(label: field.0, value: value)
            }
        }
    }

    private func hasLogistics(_ location: PublicSharedLocation) -> Bool {
        [
            location.access,
            location.entryPoint,
            location.parking,
            location.bestTimeOfDay,
            location.indoorOutdoor,
            location.operatingHours
        ].contains { nonEmpty($0) != nil }
    }

    private func hasPermitInformation(_ location: PublicSharedLocation) -> Bool {
        location.permitRequired != nil ||
            location.permitCost.flatMap(formatPermitCost) != nil ||
            nonEmpty(location.restrictions) != nil
    }

    private func formatPermitCost(_ cost: Double) -> String? {
        guard cost.isFinite else { return nil }
        let formatter = NumberFormatter()
        formatter.numberStyle = .currency
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        return formatter.string(from: NSNumber(value: cost))
    }

    private func formattedProductionDate(_ value: String?) -> String? {
        guard let value = nonEmpty(value),
              let day = ProductionDate.parse(value) else {
            return nil
        }
        return ProfileDate.spokenDate(day)
    }
}

private struct PublicShareContentSection<Content: View>: View {
    let title: String
    let content: Content

    init(title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

nonisolated func sharePhotoExpiry(_ photo: PublicSharedPhoto, now: Date) -> Date? {
    guard let components = URLComponents(string: photo.url),
          components.scheme?.lowercased() == "https",
          components.host?.isEmpty == false,
          components.user == nil, components.password == nil,
          components.port == nil || components.port == 443,
          components.fragment == nil,
          SignedLocationPhotoURL.validatedURL(from: photo.url, now: now) != nil,
          let timestamp = components.queryItems?.first(where: { $0.name == "ik-t" })?.value,
          let seconds = Int64(timestamp), seconds > 0,
          let reportedExpiry = ShareMapFlow.validExpiry(photo.expiresAt, now: now) else { return nil }
    // ImageKit's ik-t is itself an absolute expiry (not an issue timestamp).
    let signedExpiry = Date(timeIntervalSince1970: TimeInterval(seconds))
    guard signedExpiry > now else { return nil }
    return min(signedExpiry, reportedExpiry)
}

private nonisolated final class SharePhotoSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }

    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        completionHandler(
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
                ? .performDefaultHandling : .cancelAuthenticationChallenge,
            nil
        )
    }
}

@MainActor
private struct TransientSharePhotoView: View {
    let photo: PublicSharedPhoto
    @State private var image: UIImage?
    @State private var loadedURL: String?
    @State private var imageLoadID: UUID?
    @State private var isLoading = true

    var body: some View {
        ZStack {
            if loadedURL == photo.url, sharePhotoExpiry(photo, now: Date()) != nil, let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .frame(height: 240)
            } else {
                VStack(spacing: 8) {
                    if isLoading {
                        ProgressView("Loading photo…")
                    } else {
                        Image(systemName: AppIcons.photo)
                            .accessibilityHidden(true)
                        Text("Photo unavailable")
                            .multilineTextAlignment(.center)
                    }
                }
                .font(.body)
                .foregroundStyle(Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .padding()
                .frame(maxWidth: .infinity, minHeight: 240)
                .background(Color(.secondarySystemBackground))
            }
        }
        .frame(maxWidth: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.isPrimary ? "Primary shared location photo" : "Shared location photo")
        .accessibilityValue(
            isLoading ? "Loading" : (loadedURL == photo.url && image != nil ? "Loaded" : "Unavailable")
        )
        .accessibilityAddTraits(.isImage)
        .task(id: photo.url + "|" + photo.expiresAt) {
            await loadPhoto()
        }
        .onDisappear {
            imageLoadID = nil
            loadedURL = nil
            image = nil
            isLoading = true
        }
    }

    private func loadPhoto() async {
        guard !Task.isCancelled else { return }
        let requestID = UUID()
        imageLoadID = requestID
        loadedURL = nil
        image = nil
        isLoading = true
        guard let deadline = sharePhotoExpiry(photo, now: Date()),
              let url = SignedLocationPhotoURL.validatedURL(from: photo.url) else {
            isLoading = false
            return
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration, delegate: SharePhotoSessionDelegate(), delegateQueue: nil)
        defer { session.invalidateAndCancel() }

        do {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            let (data, response) = try await session.data(for: request)
            guard imageLoadID == requestID,
                  !Task.isCancelled,
                  sharePhotoExpiry(photo, now: Date()) != nil,
                  (response as? HTTPURLResponse)?.statusCode == 200 else {
                if imageLoadID == requestID, !Task.isCancelled { isLoading = false }
                return
            }
            image = UIImage(data: data)
            loadedURL = photo.url
            isLoading = false
            while !Task.isCancelled, imageLoadID == requestID {
                let remaining = deadline.timeIntervalSinceNow
                if remaining <= 0 {
                    image = nil
                    loadedURL = nil
                    return
                }
                try await Task.sleep(for: .seconds(min(remaining, 60)))
            }
        } catch {
            if imageLoadID == requestID, !Task.isCancelled {
                image = nil
                loadedURL = nil
                isLoading = false
            }
        }
    }
}
