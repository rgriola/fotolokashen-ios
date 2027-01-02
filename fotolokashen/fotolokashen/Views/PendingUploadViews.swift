//
//  PendingUploadViews.swift
//  fotolokashen
//
//  Retry photos that didn't reach an already-saved location.
//

import SwiftUI

/// Status and retry button, shared by Create Location and the drafts list.
struct UploadRetryContent: View {
    let upload: PendingPhotoUploader
    let isBusy: Bool
    let retry: () -> Void

    var body: some View {
        let count = upload.remainingCount
        if count == 0 {
            Label("All photos uploaded", systemImage: AppIcons.checkmark)
        } else {
            Text("Your location is saved. \(count) \(count == 1 ? "photo hasn't" : "photos haven't") uploaded yet. \(count == 1 ? "It is" : "They are") kept on this device so you can try again.")
                .foregroundStyle(Color.orange)
            if let error = upload.errorMessage {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }
            Button(action: retry) {
                if isBusy || upload.isUploading {
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Uploading…")
                    }
                } else {
                    Label("Retry Upload", systemImage: "arrow.clockwise")
                }
            }
            .disabled(isBusy || upload.isUploading)
        }
    }
}

/// Resumes the uploads of a saved location from the drafts list.
struct PendingUploadView: View {
    let draft: LocationDraft
    @Environment(\.dismiss) private var dismiss
    @State private var upload: PendingPhotoUploader?
    @State private var showingDiscard = false

    var body: some View {
        NavigationStack {
            Form {
                Section(draft.content.form.displayTitle) {
                    if let upload {
                        UploadRetryContent(upload: upload, isBusy: false) {
                            Task {
                                if await upload.upload() {
                                    await LocationStore.shared.refreshLocations()
                                }
                            }
                        }
                    }
                }
                if upload?.isComplete == false {
                    Section {
                        Button("Discard Photos", role: .destructive) {
                            showingDiscard = true
                        }
                        .disabled(upload?.isUploading == true)
                    }
                }
            }
            .navigationTitle("Upload Photos")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(upload?.isUploading == true)
                }
            }
            .confirmationDialog(
                "Discard the photos that haven't uploaded?",
                isPresented: $showingDiscard,
                titleVisibility: .visible
            ) {
                Button("Discard Photos", role: .destructive) {
                    LocationDraftStore.shared.delete(draftId: draft.id, ownerId: draft.ownerId)
                    dismiss()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("The saved location is not deleted.")
            }
        }
        .interactiveDismissDisabled(upload?.isUploading == true)
        .task {
            guard upload == nil else { return }
            upload = PendingPhotoUploader(
                draftId: draft.id,
                ownerId: draft.ownerId,
                content: draft.content,
                photos: LocationDraftStore.shared.photos(for: draft)
            )
        }
    }
}

/// Opens the right screen for an unsaved form or a pending upload.
struct DraftDestinationView: View {
    let draft: LocationDraft

    var body: some View {
        if draft.content.uploadLocationId != nil {
            PendingUploadView(draft: draft)
        } else {
            CreateLocationView(draft: draft) { location in
                LocationStore.shared.addLocation(location)
            }
        }
    }
}
