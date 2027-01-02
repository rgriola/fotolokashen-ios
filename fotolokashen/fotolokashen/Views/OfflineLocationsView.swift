import SwiftUI

/// A cold offline launch never opens the authenticated app shell.
struct OfflineLocationsView: View {
    @Environment(NetworkMonitor.self) private var network
    @State private var locations: [Location] = []
    @State private var ownerId: Int?
    @State private var message = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Your device is offine. The these spots are cached and read-only.")
                        .font(.footnote)
                    if !message.isEmpty { Text(message).foregroundStyle(.secondary) }
                }
                ForEach(locations) { location in
                    if let ownerId {
                        NavigationLink {
                            OfflineLocationDetail(location: location, ownerId: ownerId)
                        } label: {
                            VStack(alignment: .leading) {
                                Text(location.name)
                                Text(location.address ?? "No address").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("My Spots")
        }
        .task(id: network.isConnected) {
            locations = []
            ownerId = nil
            guard !network.isConnected else { return }
            do {
                guard let id = try SavedLocationCache.shared.offlineOwner(),
                      let snapshot = try SavedLocationCache.shared.load(ownerId: id) else {
                    message = "No saved locations are available for this session. Connect to sign in."
                    return
                }
                ownerId = id
                locations = snapshot.locations
                message = "Stored \(snapshot.updatedAt.formatted(date: .abbreviated, time: .shortened)). Only downloaded photos are available."
            } catch {
                message = "Saved locations could not be opened. Connect and try again."
            }
        }
    }
}

private struct OfflineLocationDetail: View {
    let location: Location
    let ownerId: Int
    @State private var photos: [DetailPhoto] = []
    @State private var loading = false
    @State private var selectedIndex = 0
    @State private var showingGallery = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Offline copy. Connect to refresh or make changes.").font(.footnote).foregroundStyle(.secondary)
                PhotoGallerySection(
                    photos: $photos, isLoading: $loading, locationType: location.type,
                    latitude: location.lat, longitude: location.lng, isConnected: false,
                    selectedPhotoIndex: $selectedIndex, showingFullScreenGallery: $showingGallery,
                    currentPhotoRevision: { 0 }, cacheOwnerId: ownerId
                )
                Text(location.address ?? "No address")
                if let type = location.type { Text(type).foregroundStyle(.secondary) }
                if let caption = location.caption { Text(caption) }
                if let notes = location.notes { Text(notes) }
                if let notes = location.productionNotes { Text(notes) }
                if let details = location.details { Text(details) }
                if let tags = location.tags, !tags.isEmpty { Text(tags.joined(separator: ", ")) }
            }
            .padding()
        }
        .navigationTitle(location.name)
        .task { photos = DetailPhoto.fromLocationPhotos(location.photos ?? []) }
        .fullScreenCover(isPresented: $showingGallery) {
            PhotoGalleryFullScreen(
                photos: $photos, selectedIndex: $selectedIndex, isPresented: $showingGallery,
                currentPhotoRevision: { 0 }, cacheOwnerId: ownerId
            )
        }
    }
}
