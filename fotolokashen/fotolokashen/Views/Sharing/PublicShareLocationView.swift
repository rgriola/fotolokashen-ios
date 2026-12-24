import Foundation
import SwiftUI
import UIKit

/// Resolves and displays only the safe fields returned for a public share token.
@MainActor
struct PublicShareLocationView: View {
    let token: String
    let onShowOnMap: () -> Void
    @Environment(AuthService.self) private var authService

    @AccessibilityFocusState private var isResultFocused: Bool
    @State private var location: PublicSharedLocation?
    @State private var isLoading = true
    @State private var isUnavailable = false
    @State private var resolutionID: UUID?
    @State private var resolutionToken: String?

    var body: some View {
        ZStack {
            if resolutionToken == token, let location {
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
                                        Text(authService.isAuthenticated ? "Show on Map" : "Sign in to view on Map")
                                            .font(.headline)
                                    }
                                } icon: {
                                    Image(systemName: AppIcons.mappin)
                                        .accessibilityHidden(true)
                                }
                                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            }
                            .accessibilityHint(authService.isAuthenticated
                                ? "Opens this shared coordinate in the Fotolokashen map."
                                : "Closes this sheet and prompts you to sign in before viewing the map.")
                        } else if let address = nonEmpty(location.address) {
                            Label(address, systemImage: AppIcons.mappin)
                        }

                        if let details = nonEmpty(location.details) {
                            PublicShareContentSection(title: "Details") {
                                Text(details)
                                    .font(.body)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }

                        if let caption = nonEmpty(location.caption) {
                            PublicShareContentSection(title: "Sharer's Caption") {
                                Text(caption)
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

                        ForEach(location.photos.sorted { $0.isPrimary && !$1.isPrimary }) { photo in
                            TransientSharePhotoView(photo: photo)
                        }
                    }
                    .padding()
                }
            } else if resolutionToken != token || isLoading {
                ProgressView("Loading shared location…")
            } else if isUnavailable {
                ContentUnavailableView(
                    "Shared Location Unavailable",
                    systemImage: AppIcons.warning,
                    description: Text("This share link is invalid, expired, or has been revoked.")
                )
                .accessibilityElement(children: .combine)
                .accessibilityFocused($isResultFocused)
            }
        }
        .task(id: token) {
            await resolveLocation(token: token)
        }
        .onChange(of: isLoading) { _, isLoading in
            if !isLoading, resolutionToken == token {
                isResultFocused = true
            }
        }
        .onDisappear {
            resolutionID = nil
            resolutionToken = nil
            location = nil
            isLoading = true
            isUnavailable = false
        }
    }

    private func resolveLocation(token: String) async {
        guard !Task.isCancelled else { return }
        let requestID = UUID()
        resolutionID = requestID
        resolutionToken = token
        location = nil
        isUnavailable = false
        isLoading = true
        defer {
            if resolutionID == requestID, !Task.isCancelled {
                isLoading = false
            }
        }

        do {
            let resolved = try await LocationShareService.shared.resolve(token: token)
            guard resolutionID == requestID, !Task.isCancelled else { return }
            location = resolved
        } catch {
            guard resolutionID == requestID, !Task.isCancelled else { return }
            isUnavailable = true
        }
    }

    private func nonEmpty(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private func canRequestMap(for location: PublicSharedLocation) -> Bool {
        if location.view == .preview { return true }
        guard let latitude = location.lat, let longitude = location.lng else { return false }
        return ShareMapFlow.validCoordinate(latitude: latitude, longitude: longitude)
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

@MainActor
private struct TransientSharePhotoView: View {
    let photo: PublicSharedPhoto
    @State private var image: UIImage?
    @State private var loadedURL: String?
    @State private var imageLoadID: UUID?
    @State private var isLoading = true

    var body: some View {
        ZStack {
            if loadedURL == photo.url, let image {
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
        .task(id: photo.url) {
            await loadPhoto(urlString: photo.url)
        }
        .onDisappear {
            imageLoadID = nil
            loadedURL = nil
            image = nil
            isLoading = true
        }
    }

    private func loadPhoto(urlString: String) async {
        guard !Task.isCancelled else { return }
        let requestID = UUID()
        imageLoadID = requestID
        loadedURL = nil
        image = nil
        isLoading = true
        defer {
            if imageLoadID == requestID, !Task.isCancelled {
                isLoading = false
            }
        }
        guard let components = URLComponents(string: urlString),
              components.scheme?.lowercased() == "https",
              components.host != nil,
              components.user == nil,
              components.password == nil,
              let url = components.url else {
            return
        }

        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.urlCredentialStorage = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }

        do {
            let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
            let (data, response) = try await session.data(for: request)
            guard imageLoadID == requestID,
                  !Task.isCancelled,
                  (response as? HTTPURLResponse)?.statusCode == 200 else {
                return
            }
            image = UIImage(data: data)
            loadedURL = urlString
        } catch {
            if imageLoadID == requestID, !Task.isCancelled {
                image = nil
                loadedURL = nil
            }
        }
    }
}
