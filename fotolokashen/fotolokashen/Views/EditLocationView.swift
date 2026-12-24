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

    @State private var viewModel: EditLocationViewModel
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // UI-only sheet/alert state
    @State private var showingSuccess = false
    @State private var showingVisibilityNotConfirmed = false
    @State private var showingPartialSave = false
    @State private var showingSaveError = false
    @State private var showingSaveConfirmation = false
    @State private var showingDiscardConfirmation = false
    @State private var saveIncludedPhotoDeletions = false
    @State private var showingDeletePhotoConfirmation = false
    @State private var photoToDeleteId: Int?

    init(
        location: Location,
        onLocationUpdated: ((Location) -> Void)? = nil,
        onVisibilityUnconfirmed: ((Location?) -> Void)? = nil,
        onSavePartiallyCompleted: ((Location?) -> Void)? = nil
    ) {
        self.onLocationUpdated = onLocationUpdated
        self.onVisibilityUnconfirmed = onVisibilityUnconfirmed
        self.onSavePartiallyCompleted = onSavePartiallyCompleted
        _viewModel = State(initialValue: EditLocationViewModel(location: location))
    }

    private var location: Location { viewModel.location }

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
                ? "The location update could not be confirmed after photo deletion was attempted. Do not retry this draft. Close the editor, refresh the location, and check its changes and photos before making further changes."
                : "The location update could not be confirmed. Do not retry this draft. Close the editor, refresh the location, and check its changes before making further edits."
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                basicInfoSection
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
                        Text("Contact and permit details are unavailable without a confirmed owner-access response.")
                            .foregroundStyle(Color.secondary)
                    }
                }
                if viewModel.isSiteAssessmentAvailable {
                    siteAssessmentSection
                } else if case .loading = viewModel.siteAssessmentAvailability {
                    Section("Site Assessment") {
                        ProgressView("Checking assessment access…")
                    }
                } else if case .failed = viewModel.siteAssessmentAvailability {
                    Section("Site Assessment") {
                        Text("Assessment fields are unavailable. Other location edits can still be saved.")
                            .foregroundStyle(Color.secondary)
                    }
                }
                visibilitySection
                productionDateSection
               // notesSection. This is being retired and replaced by the Site Assessment section
                tagsSection
                photosSection
                locationInfoSection
            }
            .disabled(!viewModel.canEdit)
            .navigationTitle("Edit Location")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        guard !viewModel.isSaving else { return }
                        if viewModel.hasChanges {
                            showingDiscardConfirmation = true
                        } else {
                            dismiss()
                        }
                    }
                    .accessibilityHint(
                        viewModel.hasChanges
                            ? "Review and confirm before discarding your unsaved changes."
                            : "Closes the editor."
                    )
                    .disabled(viewModel.isSaving)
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
                    Text("The requested audience was not confirmed. This editor cannot safely retry the stale selection. Some marked photos may already have been deleted. Close this editor, refresh your location list, then reopen the location and choose the audience again.")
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
                    Text("The visibility change was not confirmed. Do not retry this draft. Some marked photos may already have been deleted. Close this editor, refresh your location list, then reopen the location and choose the audience again.")
                } else if viewModel.requiresFreshVisibilitySelection {
                    Text("The visibility change was not confirmed. Do not retry this draft. Close this editor, refresh your location list, then reopen the location and choose the audience again.")
                } else if saveIncludedPhotoDeletions {
                    Text("Your changes may or may not have been saved. If you requested a visibility change, the audience is not confirmed. Some marked photos may already have been deleted. Close this editor, refresh your location list, then reopen the location before retrying.")
                } else {
                    Text("Your changes may or may not have been saved. If you requested a visibility change, the audience is not confirmed. Close this editor, refresh your location list, then reopen the location before retrying.")
                }
            }
            .alert("Delete Photo?", isPresented: $showingDeletePhotoConfirmation) {
                Button("Cancel", role: .cancel) {
                    guard viewModel.canEdit else { return }
                    photoToDeleteId = nil
                }
                Button("Mark for Deletion", role: .destructive) {
                    guard viewModel.canEdit else { return }
                    if let id = photoToDeleteId {
                        viewModel.markPhotoForDeletion(id)
                    }
                    photoToDeleteId = nil
                }
            } message: {
                Text("This photo will be permanently deleted when you save.")
            }
            .confirmationDialog("Save changes?", isPresented: $showingSaveConfirmation, titleVisibility: .visible) {
                Button("Save Changes") { performSave() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your edited location fields, tags, and any marked photo deletions will be saved.")
            }
            .confirmationDialog("Discard changes?", isPresented: $showingDiscardConfirmation, titleVisibility: .visible) {
                Button("Discard Changes", role: .destructive) { dismiss() }
                Button("Keep Editing", role: .cancel) {}
            } message: {
                Text("Your unsaved form, tag, and photo changes will be lost.")
            }
        }
        .interactiveDismissDisabled(viewModel.hasChanges || viewModel.isSaving || viewModel.savePartiallyCompleted)
        .onDisappear {
            if viewModel.partialSaveStatus == .patchUnconfirmed {
                onSavePartiallyCompleted?(nil)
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
            TextField("Location Name", text: viewModel.editableBinding($viewModel.locationName))
                .textInputAutocapitalization(.words)
                .fontWeight(.bold)
                .accessibilityLabel("Location name")
                .accessibilityHint(viewModel.accessibilityHint(for: .name))
            fieldLimitFeedback(.name)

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

            Toggle("Favorite", isOn: viewModel.editableBinding($viewModel.isFavorite))
                .tint(.yellow)
        } header: {
            Label("Basic Info", systemImage: AppIcons.info)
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
        Section {
            Toggle("Set Production Date", isOn: viewModel.editableBinding($viewModel.hasProductionDate))
                .tint(.blue)

            if viewModel.hasProductionDate {
                DatePicker(
                    "Date",
                    selection: viewModel.editableBinding($viewModel.productionDate),
                    displayedComponents: [.date]
                )
                .datePickerStyle(.compact)
                .accessibilityLabel("Production Date")
                .environment(\.calendar, ProfileDate.calendar)
                .environment(\.timeZone, ProfileDate.timeZone)
            }
        } header: {
            Label("Production Date", systemImage: AppIcons.calendar)
        }
    }

    // Parking, Entry Point, Access are moved to new Site Assesment 
    private var productionDetailsSection: some View {
        Section {
            TextField("Production Notes", text: viewModel.editableBinding($viewModel.productionNotes), axis: .vertical)
                .lineLimit(3...6)
                .accessibilityLabel("Production notes")
                .accessibilityHint(viewModel.accessibilityHint(for: .productionNotes))
            fieldLimitFeedback(.productionNotes)

            TextField("Entry Point", text: viewModel.editableBinding($viewModel.entryPoint))
                .accessibilityLabel("Entry point")
                .accessibilityHint(viewModel.accessibilityHint(for: .entryPoint))
            fieldLimitFeedback(.entryPoint)

            TextField("Parking", text: viewModel.editableBinding($viewModel.parking))
                .accessibilityLabel("Parking")
                .accessibilityHint(viewModel.accessibilityHint(for: .parking))
            fieldLimitFeedback(.parking)

            TextField("Access", text: viewModel.editableBinding($viewModel.access))
                .accessibilityLabel("Access")
                .accessibilityHint(viewModel.accessibilityHint(for: .access))
            fieldLimitFeedback(.access)

            TextField("Operating Hours", text: viewModel.editableBinding($viewModel.operatingHours), axis: .vertical)
                .lineLimit(2...4)
                .accessibilityLabel("Operating hours")
                .accessibilityHint(viewModel.accessibilityHint(for: .operatingHours))
            fieldLimitFeedback(.operatingHours)

            Picker("Indoor/Outdoor", selection: viewModel.editableBinding($viewModel.indoorOutdoor)) {
                Text("Not Set").tag("")
                if let legacyValue = viewModel.legacyIndoorOutdoor {
                    Text("Current: \(legacyValue)").tag(legacyValue)
                }
                Text("Indoor").tag("indoor")
                Text("Outdoor").tag("outdoor")
                Text("Both").tag("both")
            }

            Toggle("Permanent Location", isOn: viewModel.editableBinding($viewModel.isPermanent))
                .tint(.green)
        } header: {
            Label("Production Notes", systemImage: AppIcons.film)
        }
    }

    // this is being replaced by Site Assesment
    // location.notes does not exsist on the db, 
    // location.details is being retired and replaced by the sits assesment table
    // Retiring notes section. Leave code for now. Dec 24, 2026

    /*
    private var notesSection: some View {
        Section {
            TextField("Details", text: viewModel.editableBinding($viewModel.details), axis: .vertical)
                .lineLimit(2...5)
                .accessibilityLabel("Details")
                .accessibilityHint(viewModel.accessibilityHint(for: .details))
            fieldLimitFeedback(.details)
        

            TextField("Retired Notes (not saved)", text: .constant(location.notes ?? ""), axis: .vertical)
                .lineLimit(2...5)
                .disabled(true)
                .accessibilityLabel("Retired Notes (not saved)")
                .accessibilityHint("This legacy notes field is not written by the current PATCH contract.")

        } header: {
            Label("", systemImage: AppIcons.noteText)
        }
    }
    */

    private var tagsSection: some View {
        Section {
            TextField("Tags (comma-separated)", text: viewModel.editableBinding($viewModel.tagsText))
                .textInputAutocapitalization(.none)
                .accessibilityLabel("Tags, comma-separated")
                .accessibilityHint(viewModel.tagAccessibilityHint)

            Text(viewModel.tagFeedbackText)
                .font(.footnote)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(viewModel.tagValidationMessage == nil ? Color.secondary : Color.destructive)
                .accessibilityHidden(viewModel.tagValidationMessage == nil)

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
            Label("Tags", systemImage: AppIcons.tag)
        }
    }
    @ViewBuilder
    private func fieldLimitFeedback(_ field: EditLocationViewModel.LimitedTextField) -> some View {
        let isInvalid = viewModel.validationMessage(for: field) != nil
        Text(viewModel.fieldFeedbackText(for: field))
            .font(.footnote)
            .fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(isInvalid ? Color.destructive : Color.secondary)
            .accessibilityHidden(!isInvalid)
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
                Text("No photos")
                    .foregroundStyle(Color.secondary)
            } else {
                ForEach(viewModel.photos) { photo in
                    photoRow(photo)
                }

                if !viewModel.photosToDelete.isEmpty {
                    HStack {
                        Image(systemName: AppIcons.warning)
                            .foregroundStyle(Color.warning)
                            .accessibilityHidden(true)
                        Text("\(viewModel.photosToDelete.count) photo(s) will be deleted on save")
                            .font(.caption)
                            .foregroundStyle(Color.warning)
                    }

                    Button("Undo All Photo Deletions") {
                        guard viewModel.canEdit else { return }
                        viewModel.undoAllPhotoDeletions()
                    }
                    .font(.caption)
                }
            }
        } header: {
            Label("Photos (\(viewModel.photos.count - viewModel.photosToDelete.count))", systemImage: AppIcons.photoStack)
        }
    }

    @ViewBuilder
    private func photoRow(_ photo: DetailPhoto) -> some View {
        let photoDescription = photo.caption.map { "captioned \($0)" } ?? "with no caption"
        HStack(spacing: 12) {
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

            VStack(alignment: .leading, spacing: 4) {
                Text(photo.caption ?? "No caption")
                    .font(.subheadline)
                    .fixedSize(horizontal: false, vertical: true)

                if photo.isPrimary == true {
                    Text("Primary")
                        .font(.caption2)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.brand.opacity(0.2))
                        .foregroundStyle(Color.brand)
                        .clipShape(Capsule())
                }
            }
            .accessibilityElement(children: .combine)

            Spacer()

            if viewModel.photosToDelete.contains(photo.id) {
                Text("Marked for deletion")
                    .font(.caption2)
                    .foregroundStyle(Color.destructive)
            } else {
                MarkPhotoForDeletionButton(
                    accessibilityLabel: "Mark photo \(photoDescription) for deletion"
                ) {
                    guard viewModel.canEdit else { return }
                    photoToDeleteId = photo.id
                    showingDeletePhotoConfirmation = true
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var locationInfoSection: some View {
        Section {
            DetailRow(label: "Address", value: location.address ?? "N/A")
            DetailRow(label: "Latitude", value: String(format: "%.6f", location.latitude))
            DetailRow(label: "Longitude", value: String(format: "%.6f", location.longitude))
            DetailRow(label: "Place ID", value: location.placeId ?? "N/A")
        } header: {
            Label("Location Info (Read-Only)", systemImage: AppIcons.mappinAndEllipse)
        }
    }
}

private extension EditLocationView {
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
            TextField("Contact Person", text: viewModel.editableBinding($viewModel.contactPerson))
                .textInputAutocapitalization(.words)
                .accessibilityLabel("Contact person")
                .accessibilityHint(viewModel.accessibilityHint(for: .contactPerson))
            fieldLimitFeedback(.contactPerson)

            TextField("Contact Phone", text: viewModel.editableBinding($viewModel.contactPhone))
                .keyboardType(.phonePad)
                .accessibilityLabel("Contact phone")
                .accessibilityHint(viewModel.accessibilityHint(for: .contactPhone))
            fieldLimitFeedback(.contactPhone)

            Picker("Permit Required", selection: viewModel.editableBinding($viewModel.permitRequired)) {
                if viewModel.location.permitRequired == nil {
                    Text("Not Set").tag(nil as Bool?)
                }
                Text("Yes").tag(Optional(true))
                Text("No").tag(Optional(false))
            }

            TextField("Permit Cost", text: viewModel.editableBinding($viewModel.permitCostText))
                .keyboardType(.decimalPad)
                .accessibilityLabel("Permit cost")
                .accessibilityHint(permitCostAccessibilityHint)
            if !viewModel.permitCostIsValid {
                Text("Enter a non-negative permit cost.")
                    .font(.footnote)
                    .foregroundStyle(Color.destructive)
            } else if viewModel.location.permitCost != nil {
                Text("Leave blank to clear the permit cost.")
                    .font(.footnote)
                    .foregroundStyle(Color.secondary)
            }

            TextField("Restrictions", text: viewModel.editableBinding($viewModel.restrictions), axis: .vertical)
                .lineLimit(3...6)
                .accessibilityLabel("Restrictions")
                .accessibilityHint(viewModel.accessibilityHint(for: .restrictions))
            fieldLimitFeedback(.restrictions)
        } header: {
            Label("Contacts & Permits", systemImage: AppIcons.info)
        }
    }

    var siteAssessmentSection: some View {
        Section("Site Assessment") {
            assessmentTextField("Lighting", text: $viewModel.assessmentLighting)
            assessmentTextField("Power", text: $viewModel.assessmentPower)
            assessmentTextField("Facilities", text: $viewModel.assessmentFacilities)
            assessmentTextField("Camera Department", text: $viewModel.assessmentCamera)
            assessmentTextField("Lodging", text: $viewModel.assessmentLodging)
        }
    }

    func assessmentTextField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField(title, text: viewModel.editableBinding(text), axis: .vertical)
                .lineLimit(2...5)
                .accessibilityLabel(title)
                .accessibilityHint(assessmentAccessibilityHint(for: text.wrappedValue))
            Text("\(text.wrappedValue.utf16.count)/\(EditLocationViewModel.textLimit2000) characters")
                .font(.caption)
                .foregroundStyle(
                    text.wrappedValue.utf16.count > EditLocationViewModel.textLimit2000
                        ? Color.destructive : Color.secondary
                )
        }
    }

    func assessmentAccessibilityHint(for value: String) -> String {
        let count = value.utf16.count
        let limit = EditLocationViewModel.textLimit2000
        if count > limit {
            return "\(count) characters. Exceeds the \(limit)-character limit; shorten it if you want to change this field."
        }
        return "\(count) of \(limit) characters."
    }

    var permitCostAccessibilityHint: String {
        if !viewModel.permitCostIsValid {
            return "Enter a non-negative number. Leave blank to clear the permit cost."
        }
        return "Enter a non-negative permit cost, or leave blank to clear it."
    }
}

private struct MarkPhotoForDeletionButton: View {
    let accessibilityLabel: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: AppIcons.delete)
                .foregroundStyle(Color.destructive)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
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
            isFavorite: true,
            tags: ["sunset", "golden-hour"]
        )
    )
}
