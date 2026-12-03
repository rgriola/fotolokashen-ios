import SwiftUI
import UIKit

/// Resolves and displays only the safe fields returned for a public share token.
@MainActor
struct PublicShareLocationView: View {
    let token: String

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
                        }

                        if let address = location.address, !address.isEmpty {
                            Label(address, systemImage: AppIcons.mappin)
                                .font(.body)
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
