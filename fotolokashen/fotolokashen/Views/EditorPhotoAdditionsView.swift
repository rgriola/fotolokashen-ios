import SwiftUI
import UIKit

/// Stages new photos; they upload when the editor's Save button is tapped.
struct EditorPhotoAdditionsView: View {
    let viewModel: EditLocationViewModel

    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var selectionLimit = 1
    @State private var notice: String?
    @State private var cameraCleanupNotice: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var addPhotosFocused: Bool

    private var pendingCount: Int {
        viewModel.photoAdditions.filter {
            if case .uploaded = $0.state { return false }
            return true
        }.count
    }

    // Marked deletions still occupy server capacity until the form save succeeds.
    private var remaining: Int {
        max(0, ConfigLoader.maxPhotosPerLocation - viewModel.photos.count - pendingCount)
    }

    var body: some View {
        statusMessages
        additionRows
        if remaining == 0 {
            Text(viewModel.photosToDelete.isEmpty
                ? "\(ConfigLoader.maxPhotosPerLocation)-photo limit reached."
                : "\(ConfigLoader.maxPhotosPerLocation)-photo limit reached. Save to free up deleted photos.")
                .font(.footnote)
                .foregroundStyle(Color.secondary)
        }
        photoSourceControls
    }

    private var statusMessages: some View {
        Group {
            if viewModel.isAddingPhotos {
                ProgressView("Updating photos…")
            }
            if let error = viewModel.photoAdditionError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color.destructive)
                    .accessibilityElement(children: .combine)
            }
            if let notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                    .accessibilityElement(children: .combine)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let cameraCleanupNotice {
                Text(cameraCleanupNotice)
                    .font(.footnote)
                    .foregroundStyle(Color.destructive)
                    .accessibilityElement(children: .combine)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var additionRows: some View {
        ForEach(Array(stagedItems.enumerated()), id: \.element.id) { index, item in
            additionRow(item, number: index + 1)
        }
    }

    // Uploaded photos move to the location's photo list once it reloads.
    private var stagedItems: [EditorPhotoAddModel.Item] {
        let listed = Set(viewModel.photos.map(\.id))
        return viewModel.photoAdditions.filter { item in
            if case .uploaded(let photoID) = item.state { return !listed.contains(photoID) }
            return true
        }
    }

    private var photoSourceControls: some View {
        Menu {
            Button("Choose from Library") {
                dlog("EditLocation", "Choose library photos tapped")
                Task { await prepareSelection(camera: false) }
            }
            Button("Take Photos") {
                dlog("EditLocation", "Take photos tapped")
                Task { await prepareSelection(camera: true) }
            }
        } label: {
            Label("Add Photos", systemImage: "plus")
        }
        .menuStyle(.button)
        .buttonStyle(ActionButtonStyle())
        .disabled(remaining == 0 || !viewModel.canEdit)
        .accessibilityFocused($addPhotosFocused)
        .accessibilityHint("Choose photos from your library or take photos.")
        .task {
            await viewModel.refreshPhotoAdditions()
        }
        .onChange(of: notice) { _, newValue in
            if let newValue {
                UIAccessibility.post(notification: .announcement, argument: newValue)
            }
        }
        .onChange(of: cameraCleanupNotice) { _, newValue in
            if let newValue {
                UIAccessibility.post(notification: .announcement, argument: newValue)
            }
        }
        .onChange(of: viewModel.photoAdditionError) { _, newValue in
            if let newValue {
                UIAccessibility.post(notification: .announcement, argument: newValue)
            }
        }
        .sheet(isPresented: $showLibrary, onDismiss: {
            addPhotosFocused = true
        }) {
            PhotoPickerView(selectionLimit: selectionLimit) { photos in
                stage(photos)
                showLibrary = false
            }
        }
        .fullScreenCover(isPresented: $showCamera, onDismiss: {
            addPhotosFocused = true
        }) {
            CameraView(photoSelectionLimit: selectionLimit) { captures in
                let photos = captures.compactMap { $0.toPipelinePhoto() }
                var cleanupFailed = false
                for capture in captures {
                    do {
                        try FileManager.default.removeItem(at: capture.fileURL)
                    } catch {
                        cleanupFailed = true
                    }
                }
                stage(photos)
                if photos.count < captures.count {
                    notice = "Some camera photos could not be loaded. Please capture them again."
                }
                if cleanupFailed {
                    dlog("EditLocation", "Camera temporary photo cleanup failed")
                    cameraCleanupNotice = "Camera cleanup failed. Temporary camera files could not be removed from this device. This is separate from photo conversion or upload errors."
                }
            } onLibraryPhotosPicked: { photos in
                stage(photos)
                showCamera = false
            }
        }
    }

    private func prepareSelection(camera: Bool) async {
        notice = nil
        cameraCleanupNotice = nil
        await viewModel.refreshPhotoAdditions()
        guard viewModel.photoAdditionError == nil, viewModel.canEdit else { return }
        guard remaining > 0 else {
            return
        }
        selectionLimit = remaining
        if camera {
            showCamera = true
        } else {
            showLibrary = true
        }
    }

    private func stage(_ photos: [PipelinePhoto]) {
        guard !photos.isEmpty else { return }
        let accepted = viewModel.stagePhotoAdditions(photos)
        if accepted == photos.count {
            notice = nil
            UIAccessibility.post(
                notification: .announcement,
                argument: "Added \(accepted) selected photo\(accepted == 1 ? "" : "s")."
            )
        } else {
            notice = "Added \(accepted) of \(photos.count) photos. The limit is \(ConfigLoader.maxPhotosPerLocation)."
        }
    }

    private func additionRow(_ item: EditorPhotoAddModel.Item, number: Int) -> some View {
        Group {
            if dynamicTypeSize >= .accessibility1 {
                VStack(alignment: .leading, spacing: 12) {
                    additionRowContent(item, number: number)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    additionRowContent(item, number: number)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func additionRowContent(_ item: EditorPhotoAddModel.Item, number: Int) -> some View {
            Image(uiImage: item.photo.originalImage)
                .resizable()
                .scaledToFill()
                .frame(width: 60, height: 60)
                .clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .bottomTrailing) {
                    if case .ready = item.state {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.title3)
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.success)
                            .padding(2)
                    }
                }
                .accessibilityElement()
                .accessibilityLabel("Selected photo \(number)")
                .accessibilityValue(isReady(item) ? "Ready to upload" : "")

            VStack(alignment: .leading, spacing: 6) {
                switch item.state {
                case .ready, .uploadFailed, .associationRejected:
                    TextField("Caption", text: viewModel.editableBinding(Binding(
                        get: {
                            viewModel.photoAdditions.first(where: { $0.id == item.id })?.photo.caption ?? ""
                        },
                        set: { viewModel.setPhotoAdditionCaption($0.isEmpty ? nil : $0, id: item.id) }
                    )), axis: .vertical)
                    .lineLimit(1...4)
                    .frame(minHeight: 44)
                    .accessibilityLabel("Caption for selected photo \(number)")
                    .accessibilityHint("Included when this photo is added to the location.")
                default:
                    EmptyView()
                }

                switch item.state {
                case .ready:
                    EmptyView()
                case .uploading:
                    ProgressView("Uploading…")
                        .accessibilityLabel("Uploading photo")
                        .accessibilityValue("In progress")
                case .uploadFailed(let reason):
                    Text("Upload failed: \(reason)")
                        .foregroundStyle(Color.destructive)
                case .associating:
                    ProgressView("Adding to location…")
                        .accessibilityLabel("Adding photo to location")
                        .accessibilityValue("In progress")
                case .associationRejected(let reason, let retryNotBefore):
                    Text("Not added: \(reason)")
                        .foregroundStyle(Color.destructive)
                    if retryNotBefore > Date() {
                        Text("Save again after \(retryNotBefore.formatted(date: .omitted, time: .shortened)).")
                            .font(.caption)
                    }
                case .associationUncertain(let reason):
                    Text("Addition not confirmed: \(reason)")
                    Text("Reopen Edit Location to check before adding it again.")
                        .font(.caption)
                case .uploaded:
                    Text("Added to location")
                }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)

            Spacer()

            switch item.state {
            case .ready, .uploadFailed, .associationRejected:
                removeButton(item.id, number: number)
            default:
                EmptyView()
            }
    }

    private func isReady(_ item: EditorPhotoAddModel.Item) -> Bool {
        if case .ready = item.state { return true }
        return false
    }

    private func removeButton(_ id: UUID, number: Int) -> some View {
        PhotoTrashButton {
            dlog("EditLocation", "Remove photo selection tapped")
            viewModel.removePhotoAddition(id: id)
        }
        .accessibilityLabel("Remove selected photo \(number)")
        .accessibilityHint("Removes this photo from the pending selections.")
    }
}
