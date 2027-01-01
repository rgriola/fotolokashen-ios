//
//  LocationDraftViews.swift
//  fotolokashen
//
//  Entry points for resuming or deleting unsaved location drafts.
//

import Kingfisher
import SwiftUI

/// Row shown on Spots while the signed-in account has drafts.
struct LocationDraftsBanner: View {
    @Environment(AuthService.self) private var authService
    @State private var showingDrafts = false

    var body: some View {
        let count = authService.currentUser.map {
            LocationDraftStore.shared.drafts(ownerId: $0.id).count
        } ?? 0
        Group {
            if count > 0 {
                Button {
                    showingDrafts = true
                } label: {
                    HStack {
                        Label(
                            count == 1 ? "1 unsaved draft" : "\(count) unsaved drafts",
                            systemImage: "square.and.pencil"
                        )
                        Spacer()
                        Image(systemName: "chevron.right")
                            .accessibilityHidden(true)
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.brand)
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                    .frame(minHeight: 44)
                    .background(Color.brand.opacity(0.12))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .sheet(isPresented: $showingDrafts) {
            LocationDraftsView()
        }
    }
}

struct LocationDraftsView: View {
    @Environment(AuthService.self) private var authService
    @Environment(\.dismiss) private var dismiss
    @State private var resumed: LocationDraft?

    var body: some View {
        NavigationStack {
            let drafts = authService.currentUser.map {
                LocationDraftStore.shared.drafts(ownerId: $0.id)
            } ?? []
            List {
                Section {
                    ForEach(drafts) { draft in
                        Button {
                            resumed = draft
                        } label: {
                            row(for: draft)
                        }
                    }
                    .onDelete { offsets in
                        for draft in offsets.map({ drafts[$0] }) {
                            LocationDraftStore.shared.delete(draftId: draft.id, ownerId: draft.ownerId)
                        }
                    }
                } footer: {
                    Text("Drafts are stored on your device only. Swipe to delete.")
                }
            }
            .overlay {
                if drafts.isEmpty {
                    ContentUnavailableView("No drafts", systemImage: "square.and.pencil")
                }
            }
            .navigationTitle("Drafts")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .sheet(item: $resumed) { draft in
            CreateLocationView(draft: draft) { location in
                LocationStore.shared.addLocation(location)
            }
        }
    }

    private func row(for draft: LocationDraft) -> some View {
        let photoCount = draft.content.photos.count
        return VStack(alignment: .leading, spacing: 4) {
            Text(draft.content.form.displayTitle)
                .foregroundStyle(Color.primary)
            Text("\(photoCount) \(photoCount == 1 ? "photo" : "photos") · \(draft.updatedAt.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption)
                .foregroundStyle(Color.secondary)
            if draft.submissionStartedAt != nil {
                Text("Saving was interrupted")
                    .font(.caption)
                    .foregroundStyle(Color.orange)
            }
            if photoCount > 0 {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 64))], alignment: .leading, spacing: 8) {
                    ForEach(draft.content.photos) { photo in
                        thumbnail(for: photo, in: draft)
                    }
                }
                .padding(.top, 4)
            }
        }
    }

    private func thumbnail(for photo: LocationDraftPhoto, in draft: LocationDraft) -> some View {
        let url = LocationDraftStore.shared.photoURL(photo.id, draftId: draft.id, ownerId: draft.ownerId)
        return KFImage(source: .provider(LocalFileImageDataProvider(fileURL: url)))
            .setProcessor(DownsamplingImageProcessor(size: CGSize(width: 80, height: 80)))
            .cacheMemoryOnly()
            .resizable()
            .placeholder { ProgressView().accessibilityLabel("Loading draft photo") }
            .onFailure { _ in
                dlog("LocationDraftsView", "Draft thumbnail could not be loaded")
            }
            .onFailureView {
                Image(systemName: AppIcons.photo)
                    .foregroundStyle(Color.secondary)
                    .accessibilityLabel("Draft photo unavailable")
            }
            .scaledToFill()
            .frame(height: 64)
            .frame(maxWidth: .infinity)
            .clipped()
            .background(Color(.secondarySystemBackground))
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityLabel(photo.caption?.isEmpty == false ? photo.caption ?? "Draft photo" : "Draft photo")
    }
}

/// Offers the most recent draft once per signed-in launch.
private struct ResumeDraftPrompt: ViewModifier {
    @Environment(AuthService.self) private var authService
    @State private var hasOffered = false
    @State private var offered: LocationDraft?
    @State private var resumed: LocationDraft?

    func body(content: Content) -> some View {
        content
            .task(id: authService.currentUser?.id) {
                guard !hasOffered, let ownerId = authService.currentUser?.id else { return }
                hasOffered = true
                offered = LocationDraftStore.shared.drafts(ownerId: ownerId).first
            }
            .alert(
                "Unsaved location",
                isPresented: Binding(get: { offered != nil }, set: { if !$0 { offered = nil } }),
                presenting: offered
            ) { draft in
                Button("Resume") { resumed = draft }
                Button("Delete Draft", role: .destructive) {
                    LocationDraftStore.shared.delete(draftId: draft.id, ownerId: draft.ownerId)
                }
                Button("Not Now", role: .cancel) {}
            } message: { _ in
                Text("A location was not saved. Manage them in My Spots.")
            }
            .sheet(item: $resumed) { draft in
                CreateLocationView(draft: draft) { location in
                    LocationStore.shared.addLocation(location)
                }
            }
    }
}

extension View {
    func offersDraftResume() -> some View {
        modifier(ResumeDraftPrompt())
    }
}
