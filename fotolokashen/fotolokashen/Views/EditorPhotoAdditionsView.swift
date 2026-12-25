import SwiftUI
import UIKit

/// Adds photos independently of the editor's form save and exposes recovery per photo.
struct EditorPhotoAdditionsView: View {
    let viewModel: EditLocationViewModel

    @State private var showLibrary = false
    @State private var showCamera = false
    @State private var selectionLimit = 1
    @State private var notice: String?
    @State private var cameraCleanupNotice: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var libraryButtonFocused: Bool
    @AccessibilityFocusState private var cameraButtonFocused: Bool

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
        Text("Edit captions before uploading each photo. Uploads are separate from Save. Deletions do not free space until saved.")
            .font(.footnote)
            .foregroundStyle(Color.secondary)

        statusMessages
        additionRows
        refreshButton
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
        ForEach(Array(viewModel.photoAdditions.enumerated()), id: \.element.id) { index, item in
            additionRow(item, number: index + 1)
        }
    }

    private var refreshButton: some View {
        Button("Refresh Photos") {
            dlog("EditLocation", "Refresh photos tapped")
            Task { await viewModel.refreshPhotoAdditions() }
        }
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityHint("Reloads photo status and storage availability.")
    }

    private var photoSourceControls: some View {
        Group {
            libraryPickerControl
            cameraPickerControl
        }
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
    }

    private var libraryPickerControl: some View {
        Button("Choose from Library") {
            dlog("EditLocation", "Choose library photos tapped")
            Task { await prepareSelection(camera: false) }
        }
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityFocused($libraryButtonFocused)
        .accessibilityHint("Opens the photo library to add photos.")
        .sheet(isPresented: $showLibrary, onDismiss: {
            libraryButtonFocused = true
        }) {
            PhotoPickerView(selectionLimit: selectionLimit) { photos in
                stage(photos)
                showLibrary = false
            }
        }
    }

    private var cameraPickerControl: some View {
        Button("Take Photos") {
            dlog("EditLocation", "Take photos tapped")
            Task { await prepareSelection(camera: true) }
        }
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityFocused($cameraButtonFocused)
        .accessibilityHint("Opens the camera to take photos.")
        .fullScreenCover(isPresented: $showCamera, onDismiss: {
            cameraButtonFocused = true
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
            notice = "The 25-photo limit is reached. Save deletions before adding more."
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
            notice = "Added \(accepted) selected photo\(accepted == 1 ? "" : "s"). Edit each caption before uploading."
        } else {
            notice = "Added \(accepted) of \(photos.count) selections. Refresh photos and check the 25-photo limit or your session."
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
                .accessibilityHidden(true)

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
                    Text("Ready to upload")
                        .accessibilityValue("Ready to upload")
                    uploadButton(item.id, title: "Upload", number: number)
                    removeButton(item.id, number: number)
                case .uploading:
                    ProgressView("Uploading…")
                        .accessibilityLabel("Uploading photo")
                        .accessibilityValue("In progress")
                case .uploadFailed(let reason):
                    Text("Upload failed: \(reason)")
                    uploadButton(item.id, title: "Retry Upload", number: number)
                    removeButton(item.id, number: number)
                case .associating:
                    ProgressView("Adding to location…")
                        .accessibilityLabel("Adding photo to location")
                        .accessibilityValue("In progress")
                case .associationRejected(let reason, let retryNotBefore):
                    Text("Not added: \(reason)")
                    TimelineView(.periodic(from: .now, by: 1)) { context in
                        uploadButton(item.id, title: "Retry Adding", number: number)
                            .disabled(context.date < retryNotBefore)
                        if context.date < retryNotBefore {
                            Text("Retry available after \(retryNotBefore.formatted(date: .omitted, time: .shortened)).")
                                .font(.caption)
                        }
                    }
                    removeButton(item.id, number: number)
                    Text("Removing this selection may leave an unassociated uploaded file.")
                        .font(.caption)
                case .associationUncertain(let reason):
                    Text("Addition not confirmed: \(reason)")
                    Text("Refresh Photos to check. If still unconfirmed, close the editor and refresh the location before deciding whether to add this photo again.")
                        .font(.caption)
                case .uploaded:
                    Text("Added to location")
                }
            }
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func uploadButton(_ id: UUID, title: String, number: Int) -> some View {
        Button(title) {
            dlog("EditLocation", "Upload photo tapped")
            Task {
                await viewModel.uploadPhotoAddition(id: id)
                if let item = viewModel.photoAdditions.first(where: { $0.id == id }),
                   case .uploaded = item.state {
                    await viewModel.refreshPhotoAdditions()
                }
            }
        }
        .buttonStyle(.borderless)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityLabel("\(title), selected photo \(number)")
        .accessibilityHint(title == "Retry Upload"
            ? "Retries uploading this photo."
            : title == "Retry Adding"
            ? "Retries adding this photo to the location."
            : "Uploads this photo to the location.")
    }

    private func removeButton(_ id: UUID, number: Int) -> some View {
        Button("Remove Selection", role: .destructive) {
            dlog("EditLocation", "Remove photo selection tapped")
            viewModel.removePhotoAddition(id: id)
        }
        .buttonStyle(.borderless)
        .frame(minWidth: 44, minHeight: 44)
        .accessibilityLabel("Remove selected photo \(number)")
        .accessibilityHint("Removes this photo from the pending selections.")
    }
}
