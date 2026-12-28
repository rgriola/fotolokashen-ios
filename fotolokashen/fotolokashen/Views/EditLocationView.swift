import Kingfisher
import SwiftUI
import UIKit


/// New Location Creation is default is Private;
/// Default iOS location creation to private. 
/// Remove Location Visibility entirely. 
/// 
/// 


/// Edit view for an existing location with all editable fields.
///
/// Phase 2a-3: form state, photo loading, and save pipeline live in
/// `EditLocationViewModel`. This view is now a thin Form layout.
struct EditLocationView: View {
    var onLocationUpdated: ((Location) -> Void)?
    var onVisibilityUnconfirmed: ((Location?) -> Void)?
    var onSavePartiallyCompleted: ((Location?) -> Void)?
    var onPhotoAdditionsChanged: (() -> Void)?

    @State private var viewModel: EditLocationViewModel
    @Environment(\.dismiss) var dismiss

    // UI-only sheet/alert state
    @State private var showingSuccess = false
    @State private var showingVisibilityNotConfirmed = false
    @State private var showingPartialSave = false
    @State private var showingSaveError = false
    @State private var showingSaveConfirmation = false
    @State private var showingDiscardConfirmation = false
    @State private var saveIncludedPhotoDeletions = false
    @State private var showingProductionDatePicker = false
    @State private var draftProductionDate = ProductionDate.today()

    init(
        location: Location,
        canManagePermanent: @escaping @MainActor () -> Bool = { false },
        onLocationUpdated: ((Location) -> Void)? = nil,
        onVisibilityUnconfirmed: ((Location?) -> Void)? = nil,
        onSavePartiallyCompleted: ((Location?) -> Void)? = nil,
        onPhotoAdditionsChanged: (() -> Void)? = nil
    ) {
        self.onLocationUpdated = onLocationUpdated
        self.onVisibilityUnconfirmed = onVisibilityUnconfirmed
        self.onSavePartiallyCompleted = onSavePartiallyCompleted
        self.onPhotoAdditionsChanged = onPhotoAdditionsChanged
        _viewModel = State(initialValue: EditLocationViewModel(
            location: location, canManagePermanent: canManagePermanent
        ))
    }

    private var location: Location { viewModel.location }

    private var hasPendingPhotoAdditions: Bool {
        viewModel.photoAdditions.contains { item in
            if case .uploaded = item.state { return false }
            return true
        }
    }

    private var partialSaveAlertTitle: String {
        switch viewModel.partialSaveStatus {
        case .patchConfirmed: "Partially Saved"
        case .patchUnconfirmed, nil: "Save Status Uncertain"
        }
    }

    private var partialSaveAlertMessage: String {
        switch viewModel.partialSaveStatus {
        case .patchConfirmed:
            "Location changes were saved, but photo deletion or the current photo state could not be fully confirmed. Do not retry this draft. Close the editor, refresh the location, and check its photos before making further changes."
        case .patchUnconfirmed, nil:
            saveIncludedPhotoDeletions
                ? "The metadata save outcome is unconfirmed. Staged photo removals were not applied. Do not retry this draft. Close the editor, refresh the location, and check its changes and photos before reopening it to retry."
                : "The metadata save outcome is unconfirmed. Do not retry this draft. Close the editor, refresh the location, and check its changes before reopening it to retry."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                photosSection

                basicInfoSection

                productionDateSection
                productionNotesSection
                    .disabled(viewModel.siteAssessmentAvailability == .loading)
                tagsSection

                productionDetailsSection
                    .disabled(viewModel.siteAssessmentAvailability == .loading)

                if viewModel.hasAuthorizedSavedFields {
                    contactsAndPermitsSection
                } else if case .loading = viewModel.siteAssessmentAvailability {
                    Section("Contacts & Permits") {
                        ProgressView("Checking authorized location fields…")
                    }
                } else {
                    Section("Contacts & Permits") {
                        Text("Owner access only.")
                            .foregroundStyle(Color.secondary)
                    }
                }

                switch viewModel.siteAssessmentAvailability {
                case .available:
                    siteAssessmentSection

                case .loading:
                    Section("Site Assessment") {
                        ProgressView("Checking assessment access…")
                    }

                case .failed:
                    Section("Site Assessment") {
                        Text("Assessment fields are unavailable")
                            .foregroundStyle(Color.secondary)
                    }

                case .unavailable:
                    EmptyView()
                }

                visibilitySection
                locationInfoSection
            }
            .disabled(!viewModel.canEdit)
            .navigationTitle("Edit Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        guard !viewModel.isSaving, !viewModel.isAddingPhotos else { return }
                        if viewModel.hasChanges || hasPendingPhotoAdditions {
                            showingDiscardConfirmation = true
                        } else {
                            dismiss()
                        }
                    }
                    .accessibilityHint(
                        viewModel.hasChanges || hasPendingPhotoAdditions
                            ? "Review and confirm before discarding your unsaved changes."
                            : "Closes the editor."
                    )
                    .disabled(viewModel.isSaving || viewModel.isAddingPhotos)
                }

                ToolbarItem(placement: .confirmationAction) {
                    if viewModel.isSaving {
                        HStack(spacing: 6) {
                            ProgressView()
                                .accessibilityHidden(true)
                            Text("Saving…")
                                .accessibilityLabel("Saving location")
                        }
                    } else {
                        Button {
                            guard viewModel.canEdit, viewModel.canSave else { return }
                            showingSaveConfirmation = true
                        } label: {
                            Text("Save").fontWeight(.semibold)
                        }
                        .accessibilityHint("Review and confirm before saving your changes.")
                        .disabled(!viewModel.canSave || !viewModel.canEdit)
                    }
                }
            }
            .alert("Success", isPresented: $showingSuccess) {
                Button("OK") { dismiss() }
            } message: {
                Text("Location updated successfully!")
            }
            .alert(partialSaveAlertTitle, isPresented: $showingPartialSave) {
                Button("Close Editor") { dismiss() }
            } message: {
                if let error = viewModel.errorMessage {
                    Text(error)
                }
                Text(partialSaveAlertMessage)
            }
            .alert("Visibility Not Confirmed", isPresented: $showingVisibilityNotConfirmed) {
                Button("Close Editor", role: .cancel) { dismiss() }
            } message: {
                if saveIncludedPhotoDeletions {
                    Text("The requested audience was not confirmed. Staged photo removals were not applied. This editor cannot safely retry the stale selection. Close this editor, refresh your location list, then reopen the location and choose the audience again.")
                } else {
                    Text("The requested audience was not confirmed. This editor cannot safely retry the stale selection. Close this editor, refresh your location list, then reopen the location and choose the audience again.")
                }
            }
            .alert("Save Not Confirmed", isPresented: $showingSaveError) {
                if viewModel.requiresFreshVisibilitySelection {
                    Button("Close Editor", role: .cancel) { dismiss() }
                } else {
                    Button("OK", role: .cancel) {}
                }
            } message: {
                if let error = viewModel.errorMessage {
                    Text(error)
                }
                if viewModel.requiresFreshVisibilitySelection && saveIncludedPhotoDeletions {
                    Text("The metadata save outcome and visibility change were not confirmed. Staged photo removals were not applied. Do not retry this draft. Close this editor, refresh your location list, then reopen the location and choose the audience again.")
                } else if viewModel.requiresFreshVisibilitySelection {
                    Text("The visibility change was not confirmed. Do not retry this draft. Close this editor, refresh your location list, then reopen the location and choose the audience again.")
                } else if saveIncludedPhotoDeletions {
                    Text("The metadata save outcome is unconfirmed. Staged photo removals were not applied. If you requested a visibility change, the audience is not confirmed. Close this editor, refresh your location list, then reopen the location before retrying.")
                } else {
                    Text("Your changes may or may not have been saved. If you requested a visibility change, the audience is not confirmed. Close this editor, refresh your location list, then reopen the location before retrying.")
                }
            }
            .confirmationDialog("Save changes?", isPresented: $showingSaveConfirmation, titleVisibility: .visible) {
                Button("Save Changes") { performSave() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your edited location fields, tags, photo captions, primary selection, and any marked photo deletions will be saved.")
            }
            .confirmationDialog("Discard changes?", isPresented: $showingDiscardConfirmation, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Unsaved form changes and pending photo additions will be lost. Photos already uploaded remain saved. If an addition was not confirmed, refresh the location and check for it before adding it again.")
            }
        }
        .interactiveDismissDisabled(viewModel.hasChanges || hasPendingPhotoAdditions || viewModel.isSaving || viewModel.isAddingPhotos || viewModel.savePartiallyCompleted)
        .onDisappear {
            if viewModel.partialSaveStatus == .patchUnconfirmed {
                onSavePartiallyCompleted?(nil)
            }
            if !viewModel.savePartiallyCompleted, viewModel.photoAdditions.contains(where: { item in
                switch item.state {
                case .uploaded, .associationUncertain: true
                default: false
                }
            }) {
                onPhotoAdditionsChanged?()
            }
        }
        .task {
            async let photos: Void = viewModel.loadPhotos()
            async let policy: Void = viewModel.loadVisibilityPolicy()
            async let assessment: Void = viewModel.loadSiteAssessmentAccess()
            _ = await (photos, policy, assessment)
        }
    }

    // MARK: - Sections

    private var basicInfoSection: some View {
        Section {
            validatedTextField("Title", message: viewModel.validationMessage(for: .name)) {
                TextField("Title", text: viewModel.editableBinding($viewModel.locationName))
                    .textInputAutocapitalization(.words)
                    .fontWeight(.bold)
                    .accessibilityLabel("Title")
                    .accessibilityHint(viewModel.accessibilityHint(for: .name))
            }
            if viewModel.validationMessage(for: .name) == nil {
                fieldLimitFeedback(.name)
            }

            Picker("Type", selection: viewModel.editableBinding($viewModel.locationType)) {
                ForEach(LocationTypeColors.standardTypes, id: \.self) { type in
                    HStack {
                        Image(systemName: LocationTypeColors.icon(for: type))
                            .accessibilityHidden(true)
                        Text(type)
                    }
                    .tag(type)
                }
            }
        } header: {
            Label("Location", systemImage: AppIcons.info)
        }
    }

    private var visibilitySection: some View {
        Section {
            Picker("Visibility", selection: viewModel.editableBinding($viewModel.visibility)) {
                if viewModel.visibility == nil {
                    visibilityOption(nil)
                        .tag(nil as LocationVisibility?)
                        .disabled(true)
                }
                visibilityOption(.public).tag(Optional.some(LocationVisibility.public))
                visibilityOption(.private).tag(Optional.some(LocationVisibility.private))
                visibilityOption(.following).tag(Optional.some(LocationVisibility.following))
            }
            .pickerStyle(.inline)
            .disabled(viewModel.visibilityPolicy == nil)
            .accessibilityHint("Choose the visibility for this location.")
        } header: {
            Label("Visibility", systemImage: AppIcons.eye)
        } footer: {
            if viewModel.visibilityPolicy == nil {
                Text("Refresh the location before changing its visibility.")
            }
        }
    }

    private func visibilityOption(_ visibility: LocationVisibility?) -> some View {
        let presentation = LocationVisibilityPresentation(visibility: visibility, isOwner: true)
        let isFollowing = visibility?.isConfirmed == true && visibility?.value == .following
        let audienceTitle = isFollowing
            ? viewModel.visibilityPolicy?.followingAudienceTitle ?? "Audience unavailable"
            : presentation.title
        let rawAudienceDescription = isFollowing
            ? viewModel.visibilityPolicy?.followingAudienceDescription
                ?? "The saved-location audience could not be confirmed"
            : presentation.audienceDescription
        let audienceDescription = visibility?.isConfirmed == true
            ? "If confirmed, this would apply: \(rawAudienceDescription)"
            : rawAudienceDescription

        return Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(audienceTitle)
                    .fixedSize(horizontal: false, vertical: true)
                Text(audienceDescription)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: presentation.systemImage)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text("\(audienceTitle). \(audienceDescription)."))
        .accessibilityAddTraits(viewModel.visibility == visibility ? .isSelected : [])
    }

    private var productionDateSection: some View {
        let hasDate = viewModel.editableBinding($viewModel.hasProductionDate)
        let productionDate = viewModel.editableBinding($viewModel.productionDate)

        return Section {
            Button {
                draftProductionDate = viewModel.hasProductionDate
                    ? viewModel.productionDate : ProductionDate.today()
                showingProductionDatePicker = true
            } label: {
                HStack {
                    Text("Date")
                    Spacer()
                    Text(viewModel.hasProductionDate ? ProfileDate.display(viewModel.productionDate) : "Set date")
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Production Date")
            .accessibilityValue(
                viewModel.hasProductionDate ? ProfileDate.spokenDate(viewModel.productionDate) : "Not set"
            )
            .accessibilityHint("Opens the date picker.")
        } header: {
            Label("Production Date", systemImage: AppIcons.calendar)
        }
        .sheet(isPresented: $showingProductionDatePicker) {
            NavigationStack {
                ScrollView {
                    DatePicker("Production Date", selection: $draftProductionDate, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .environment(\.calendar, ProfileDate.calendar)
                        .environment(\.timeZone, ProfileDate.timeZone)

                    if viewModel.hasProductionDate {
                        Button("Clear Date", role: .destructive) {
                            hasDate.wrappedValue = false
                            showingProductionDatePicker = false
                        }
                        .disabled(!viewModel.canEdit)
                    }
                }
                .padding()
                .navigationTitle("Production Date")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Cancel") { showingProductionDatePicker = false }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            productionDate.wrappedValue = draftProductionDate
                            hasDate.wrappedValue = true
                            showingProductionDatePicker = false
                        }
                        .disabled(!viewModel.canEdit)
                    }
                }
            }
        }
    }

    private var productionNotesSection: some View {
        Section {
            ProductionNotesEditor(text: viewModel.editableBinding($viewModel.productionNotes))
                .accessibilityLabel("Production notes")
                .accessibilityHint(viewModel.accessibilityHint(for: .productionNotes))
            fieldLimitFeedback(.productionNotes)
        } header: {
            Label("Production Notes", systemImage: AppIcons.film)
        }
    }

    private var productionDetailsSection: some View {
        Section {
            validatedTextField("Parking", message: viewModel.validationMessage(for: .parking)) {
                TextField("Add details", text: viewModel.editableBinding($viewModel.parking))
                    .accessibilityLabel("Parking")
                    .accessibilityHint(viewModel.accessibilityHint(for: .parking))
            }

            validatedTextField("Entry Point", message: viewModel.validationMessage(for: .entryPoint)) {
                TextField("Add details", text: viewModel.editableBinding($viewModel.entryPoint))
                    .accessibilityLabel("Entry point")
                    .accessibilityHint(viewModel.accessibilityHint(for: .entryPoint))
            }

            validatedTextField("Access", message: viewModel.validationMessage(for: .access)) {
                TextField("Add details", text: viewModel.editableBinding($viewModel.access))
                    .accessibilityLabel("Access")
                    .accessibilityHint(viewModel.accessibilityHint(for: .access))
            }

            validatedTextField("Operating Hours", message: viewModel.validationMessage(for: .operatingHours)) {
                TextField("Add details", text: viewModel.editableBinding($viewModel.operatingHours), axis: .vertical)
                    .lineLimit(2...4)
                    .accessibilityLabel("Operating hours")
                    .accessibilityHint(viewModel.accessibilityHint(for: .operatingHours))
            }

            if viewModel.canManagePermanent {
                Toggle("Permanent Location", isOn: viewModel.editableBinding($viewModel.isPermanent))
                    .tint(.green)
            }
        } header: {
            Label("Location Details", systemImage: AppIcons.info)
        }
    }

    private var tagsSection: some View {
        Section {
            TextField("Tags (comma-separated)", text: viewModel.editableBinding($viewModel.tagsText))
                .textInputAutocapitalization(.none)
                .accessibilityLabel("Tags, comma-separated")
                .accessibilityHint(viewModel.tagAccessibilityHint)

            

            if !viewModel.parsedTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(viewModel.parsedTags.enumerated()), id: \.offset) { _, tag in
                            Text(tag)
                                .font(.caption)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.brand.opacity(0.15))
                                .foregroundStyle(Color.brand)
                                .clipShape(Capsule())
                        }
                    }

                }
            }
        } header: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label("Tags", systemImage: AppIcons.tag)
                    .layoutPriority(1)
                Text(viewModel.tagFeedbackText)
                    .font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(viewModel.tagValidationMessage == nil ? Color.secondary : Color.destructive)
                    .accessibilityHidden(viewModel.tagValidationMessage == nil)
            }
        }
    }
    private var photosSection: some View {
        EditLocationPhotosSection(viewModel: viewModel)
    }

    private var locationInfoSection: some View {
        Section {
            DetailRow(label: "Address", value: location.address ?? "no address")
            DetailRow(
                    label: "GPS",
                    value: String(format: "%.3f, %.3f", location.latitude, location.longitude)
                    )
    
            DetailRow(label: "Place ID", value: location.placeId ?? "no place id")
        } header: {
            Label("Location Info", systemImage: AppIcons.mappinAndEllipse)
        }
    }
}

private struct EditLocationPhotosSection: View {
    @Bindable var viewModel: EditLocationViewModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @AccessibilityFocusState private var deletePhotoFocusID: Int?
    @AccessibilityFocusState private var undoAllDeletionsFocused: Bool
    @State private var showingDeletePhotoConfirmation = false
    @State private var showingDiscardPhotoMetadataConfirmation = false
    @State private var photoToDeleteId: Int?

    var body: some View {
        photosSection
            .alert("Delete Photo?", isPresented: $showingDeletePhotoConfirmation) {
                Button("Cancel", role: .cancel) {
                    guard viewModel.canEdit else { return }
                    let cancelledID = photoToDeleteId
                    photoToDeleteId = nil
                    if let cancelledID {
                        deletePhotoFocusID = cancelledID
                    }
                }
                Button("Mark for Deletion", role: .destructive) {
                    guard viewModel.canEdit else { return }
                    if let id = photoToDeleteId {
                        viewModel.markPhotoForDeletion(id)
                        UIAccessibility.post(
                            notification: .announcement,
                            argument: "Photo marked for deletion. It will be permanently deleted when you save."
                        )
                        undoAllDeletionsFocused = true
                    }
                    photoToDeleteId = nil
                }
            } message: {
                Text("This photo will be permanently deleted when you save.")
            }
            .confirmationDialog(
                "Discard caption and primary photo changes?",
                isPresented: $showingDiscardPhotoMetadataConfirmation,
                titleVisibility: .visible
            ) {
                Button("Discard Photo Metadata Changes", role: .destructive) {
                    viewModel.discardPhotoMetadataEdits()
                }
            } message: {
                Text("Photo and Other Info Edits Not Deleted.")
            }
    }

    private var photosSection: some View {
        Section {
            if viewModel.isLoadingPhotos {
                HStack {
                    Spacer()
                    ProgressView("Loading photos...")
                    Spacer()
                }
            } else if viewModel.photos.isEmpty {
                Text("No Photos")
                    .foregroundStyle(Color.secondary)
            } else {
                ForEach(Array(viewModel.photos.enumerated()), id: \.element.id) { index, photo in
                    photoRow(photo, number: index + 1)
                }
            }


            /* I don't think we need this section. If the user makes changes to the photos then 
            // the info is saved or not. this section shows all these statements that make no sense. 
            // 
            */
            if !viewModel.isLoadingPhotos {
                if !viewModel.canEditPhotoMetadata {
                    Text("Photo captions and primary selection are unavailable until a complete photo list is loaded. Refresh Photos to try again.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                } else if !viewModel.photos.isEmpty {
                    Text("Caption and primary photo changes are saved with the location.")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)
                }
                Button("Discard Photo Metadata Changes") {
                    showingDiscardPhotoMetadataConfirmation = true
                }
                .frame(minWidth: 44, minHeight: 44)
                .disabled(!viewModel.canEdit || !viewModel.canEditPhotoMetadata)
                .accessibilityHint("Discards staged caption and primary photo changes, but keeps other edits.")            
            }

            if !viewModel.photosToDelete.isEmpty {
                HStack {
                    Image(systemName: AppIcons.warning)
                        .foregroundStyle(Color.warning)
                        .accessibilityHidden(true)
                    Text("\(viewModel.photosToDelete.count) photo(s) marked for deletion on save")
                        .font(.caption)
                        .foregroundStyle(Color.warning)
                }

                Button("Revert Deleted Photos" ) {
                    guard viewModel.canEdit else { return }
                    viewModel.undoAllPhotoDeletions()
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: "All staged photo deletions have been undone."
                    )
                }
                .font(.caption)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(!viewModel.canEdit)
                .accessibilityFocused($undoAllDeletionsFocused)
                .accessibilityHint("Cancels all staged photo deletions.")
            }
            if !viewModel.isLoadingPhotos {
                Text("Selected photos are uploaded to this location separately from Save. Embedded photo details, including GPS when present, may be included.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
                EditorPhotoAdditionsView(viewModel: viewModel)
            }
        } header: {
            Label(
                "Photos (\(viewModel.photos.filter { !viewModel.photosToDelete.contains($0.id) }.count))",
                systemImage: AppIcons.photoStack
            )
        }
    }





    @ViewBuilder
    private func photoRow(_ photo: DetailPhoto, number: Int) -> some View {
        Group {
            if dynamicTypeSize >= .accessibility1 {
                VStack(alignment: .leading, spacing: 12) {
                    photoRowContent(photo, number: number)
                }
            } else {
                HStack(alignment: .top, spacing: 12) {
                    photoRowContent(photo, number: number)
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder
    private func photoRowContent(_ photo: DetailPhoto, number: Int) -> some View {
        let caption = viewModel.photoCaption(id: photo.id)
        let photoDescription = caption.map { "captioned \($0)" } ?? "with no caption"
        let isDeleted = viewModel.photosToDelete.contains(photo.id)
        let isPrimary = viewModel.isPhotoPrimary(id: photo.id)

        KFImage(source: photo.thumbnailURL.map { .network($0) })
            .cacheMemoryOnly()
            .resizable()
            .placeholder {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(.systemGray5))
                    .frame(width: 60, height: 60)
                    .overlay {
                        Image(systemName: AppIcons.photo)
                            .foregroundStyle(Color.secondary)
                    }
            }
            .onFailureView {
                Image(systemName: AppIcons.photo)
                    .foregroundStyle(Color.secondary)
            }
            .fade(duration: reduceMotion ? 0 : 0.2)
            .scaledToFill()
            .frame(width: 60, height: 60)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .accessibilityHidden(true)

        VStack(alignment: .leading, spacing: 8) {
            if isDeleted {
                Text(caption ?? "No caption")
                    .accessibilityLabel("Photo \(number), caption \(caption ?? "none")")
                Text("Marked for deletion")
                    .font(.caption)
                    .foregroundStyle(Color.destructive)
                    .accessibilityValue("Marked for deletion")
            } else {
                TextField("Caption", text: viewModel.editableBinding(Binding(
                    get: { viewModel.photoCaption(id: photo.id) ?? "" },
                    set: { viewModel.setPhotoCaption($0.isEmpty ? nil : $0, id: photo.id) }
                )), axis: .vertical)
                .lineLimit(1...4)
                .disabled(!viewModel.canEditPhotoMetadata)
                .frame(minHeight: 44)
                .accessibilityLabel("Caption for photo \(number)")
                .accessibilityHint("Saved with the location. Clear the text to remove the caption.")

                Button {
                    dlog("EditLocation", "Primary photo selected")
                    viewModel.selectPrimaryPhoto(id: photo.id)
                    UIAccessibility.post(
                        notification: .announcement,
                        argument: "Photo \(number) selected as primary."
                    )
                } label: {
                    Label(isPrimary ? "Primary photo" : "Set as primary photo",
                          systemImage: isPrimary ? "checkmark.circle.fill" : "circle")
                }
                .buttonStyle(.borderless)
                .frame(minWidth: 44, minHeight: 44)
                .disabled(!viewModel.canEditPhotoMetadata)
                .accessibilityLabel(isPrimary ? "Photo \(number), primary photo" : "Set photo \(number) as primary")
                .accessibilityHint(isPrimary
                    ? "This photo is selected as primary and will remain primary when saved."
                    : "Replaces any other primary photo when saved.")
                .accessibilityAddTraits(isPrimary ? .isSelected : [])
                .accessibilityValue(isPrimary ? "Selected" : "Not selected")
            }
        }

        Spacer()

        if !isDeleted {
            MarkPhotoForDeletionButton(
                accessibilityLabel: "Mark photo \(number), \(photoDescription), for deletion",
                isDisabled: !viewModel.canEditPhotoMetadata
            ) {
                guard viewModel.canEdit else { return }
                photoToDeleteId = photo.id
                showingDeletePhotoConfirmation = true
            }
            .accessibilityFocused($deletePhotoFocusID, equals: photo.id)
        }
    }
}

private extension EditLocationView {
    @ViewBuilder
    func fieldLimitFeedback(_ field: EditLocationViewModel.LimitedTextField) -> some View {
        let isInvalid = viewModel.validationMessage(for: field) != nil
        Text(viewModel.fieldFeedbackText(for: field))
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isInvalid ? Color.destructive : Color.secondary)
            .accessibilityHidden(!isInvalid)
    }

    func performSave() {
        guard viewModel.canEdit, viewModel.canSave,
              let preparedSave = viewModel.beginSave() else { return }
        saveIncludedPhotoDeletions = !preparedSave.photoIDs.isEmpty
        UIAccessibility.post(
            notification: .announcement,
            argument: String(localized: "Saving location")
        )
        Task {
            let updated = await viewModel.saveChanges(preparedSave)
            if viewModel.savePartiallyCompleted {
                if viewModel.partialSaveStatus == .patchConfirmed,
                   let confirmed = viewModel.pendingConfirmedPartialLocation {
                    onSavePartiallyCompleted?(confirmed)
                }
                showingPartialSave = true
            } else if let updated {
                if viewModel.visibilityNeedsConfirmation {
                    onVisibilityUnconfirmed?(updated)
                    showingVisibilityNotConfirmed = true
                } else {
                    onLocationUpdated?(updated)
                    showingSuccess = true
                }
            } else {
                if preparedSave.request.visibility != nil {
                    onVisibilityUnconfirmed?(nil)
                }
                showingSaveError = true
            }
        }
    }

    var contactsAndPermitsSection: some View {
        Section {
            validatedTextField("Contact Person", message: viewModel.validationMessage(for: .contactPerson)) {
                TextField("Add details", text: viewModel.editableBinding($viewModel.contactPerson))
                    .textInputAutocapitalization(.words)
                    .accessibilityLabel("Contact person")
                    .accessibilityHint(viewModel.accessibilityHint(for: .contactPerson))
            }

            validatedTextField("Contact Phone", message: viewModel.validationMessage(for: .contactPhone)) {
                TextField("Add details", text: viewModel.editableBinding($viewModel.contactPhone))
                    .keyboardType(.phonePad)
                    .accessibilityLabel("Contact phone")
                    .accessibilityHint(viewModel.accessibilityHint(for: .contactPhone))
            }

            validatedTextField(
                "Permit Cost",
                message: viewModel.permitCostIsValid
                    ? nil : "Enter a permit cost from 0.00 to 99999.99 with up to 2 decimal places."
            ) {
                TextField("0.00", text: viewModel.editableBinding($viewModel.permitCostText))
                    .keyboardType(.decimalPad)
                    .multilineTextAlignment(.trailing)
                    .accessibilityLabel("Permit cost")
                    .accessibilityHint(permitCostAccessibilityHint)
            }

            validatedTextField("Restrictions", message: viewModel.validationMessage(for: .restrictions)) {
                TextField("Add details", text: viewModel.editableBinding($viewModel.restrictions), axis: .vertical)
                    .lineLimit(3...6)
                    .accessibilityLabel("Restrictions")
                    .accessibilityHint(viewModel.accessibilityHint(for: .restrictions))
            }
        } header: {
            Label("Contacts & Permits", systemImage: AppIcons.info)
        }
    }

    var siteAssessmentSection: some View {
        Section("Site Assessment\nmax 2k chars per field") {
            assessmentTextField("Lighting", field: .lighting, text: $viewModel.assessmentLighting)
            assessmentTextField("Power", field: .power, text: $viewModel.assessmentPower)
            assessmentTextField("Facilities", field: .facilities, text: $viewModel.assessmentFacilities)
            assessmentTextField("Camera Department", field: .camera, text: $viewModel.assessmentCamera)
            assessmentTextField("Lodging", field: .lodging, text: $viewModel.assessmentLodging)
        }
    }

    func assessmentTextField(
        _ title: String, field: EditLocationViewModel.AssessmentField, text: Binding<String>
    ) -> some View {
        let message = viewModel.assessmentValidationMessage(for: field)
        return validatedTextField(title, message: message) {
            TextField("Add details", text: viewModel.editableBinding(text), axis: .vertical)
                .lineLimit(2...5)
                .accessibilityLabel(title)
                .accessibilityHint(assessmentAccessibilityHint(for: text.wrappedValue, message: message))
        }
    }

    func validatedTextField<Content: View>(
        _ title: String, message: String?, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.headline)
            content()
                .padding(8)
                .overlay {
                    if message != nil {
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.destructive, lineWidth: 1)
                    }
                }
            if let message {
                Text(message)
                    .font(.footnote)
                    .foregroundStyle(Color.destructive)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    func assessmentAccessibilityHint(for value: String, message: String?) -> String {
        if let message { return message }
        let count = value.utf16.count
        let limit = EditLocationViewModel.textLimit2000
        if count > limit {
            return "\(count) characters. This existing value is preserved while unchanged; shorten it to change it."
        }
        return "\(count) of \(limit) characters."
    }

    var permitCostAccessibilityHint: String {
        return "Value must be between 0.00 to 99999.99."
    }
}

private struct MarkPhotoForDeletionButton: View {
    let accessibilityLabel: String
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: AppIcons.delete)
                .foregroundStyle(Color.destructive)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .disabled(isDisabled)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("Opens a confirmation to mark this photo for deletion when you save.")
    }
}

// MARK: - Preview

#Preview {
    EditLocationView(
        location: Location(
            id: 1,
            name: "Test Location",
            address: "123 Main St, New York, NY 10001",
            latitude: 40.7128,
            longitude: -74.0060,
            type: "BROLL",
            placeId: "place-123",
            createdAt: "2026-01-20T10:00:00Z",
            photosCount: 3,
            thumbnailUrl: nil,
            userSaveId: 1,
            productionNotes: "Good lighting in the morning",
            tags: ["sunset", "golden-hour"]
        )
    )
}
