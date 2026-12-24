import CoreLocation
import MapKit
import SwiftUI
import UIKit

/// Form for creating a new location with one or more photos.
///
/// Phase 2a-4: form state, sanitization, geocoding, GPS spread analysis, and
/// the multi-photo save pipeline live in `CreateLocationViewModel`. The view
/// keeps `PhotoPickerViewModel` as a separate `@State` (it's the photo
/// pipeline VM) and passes it to the create VM at save time.
struct CreateLocationView: View {

    @State private var viewModel: CreateLocationViewModel
    @State private var photoViewModel = PhotoPickerViewModel()
    @State private var placeSearchService = MapPlaceSearchService()
    @State private var mapPosition: MapCameraPosition = .automatic
    @State private var searchSelectionID: UUID?
    @State private var placeSelectionError: String?
    @Environment(\.dismiss) var dismiss

    /// Initial photo from the camera (optional — user can also add from library)
    let initialPhoto: UIImage?
    let initialLibraryPhotos: [PipelinePhoto]?
    let initialSessionCaptures: [SessionCapture]?
    var onLocationCreated: ((Location) -> Void)?

    /// Legacy initializer: single camera photo (backward compatible)
    init(
        photo: UIImage,
        photoLocation: CLLocation?,
        onLocationCreated: ((Location) -> Void)? = nil
    ) {
        self.initialPhoto = photo
        self.initialLibraryPhotos = nil
        self.initialSessionCaptures = nil
        self.onLocationCreated = onLocationCreated
        _viewModel = State(initialValue: CreateLocationViewModel(photoLocation: photoLocation))
    }

    /// Initializer: start with Photo Library photos
    init(
        libraryPhotos: [PipelinePhoto],
        photoLocation: CLLocation?,
        onLocationCreated: ((Location) -> Void)? = nil
    ) {
        self.initialPhoto = nil
        self.initialLibraryPhotos = libraryPhotos
        self.initialSessionCaptures = nil
        self.onLocationCreated = onLocationCreated
        _viewModel = State(initialValue: CreateLocationViewModel(photoLocation: photoLocation))
    }

    /// Initializer: start with multi-photo camera session captures
    init(
        sessionCaptures: [SessionCapture],
        photoLocation: CLLocation?,
        onLocationCreated: ((Location) -> Void)? = nil
    ) {
        self.initialPhoto = nil
        self.initialLibraryPhotos = nil
        self.initialSessionCaptures = sessionCaptures
        self.onLocationCreated = onLocationCreated
        _viewModel = State(initialValue: CreateLocationViewModel(photoLocation: photoLocation))
    }

    /// Initializer: no initial photo (opens with empty grid + picker)
    init(
        photoLocation: CLLocation?,
        onLocationCreated: ((Location) -> Void)? = nil
    ) {
        self.initialPhoto = nil
        self.initialLibraryPhotos = nil
        self.initialSessionCaptures = nil
        self.onLocationCreated = onLocationCreated
        _viewModel = State(initialValue: CreateLocationViewModel(photoLocation: photoLocation))
    }

    private var photoLocation: CLLocation? { viewModel.photoLocation }

    var body: some View {
        NavigationStack {
            Form {
                photosSection.disabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
                locationSelectionSection.disabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
                locationInfoSection.disabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
                productionDateSection.disabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
                productionNotesSection.disabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
                additionalFieldsSection.disabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
                if case .failed(let error) = viewModel.siteAssessmentAvailability {
                    Section("Site Assessment") {
                        Text("Assessment details are unavailable: \(error)")
                            .foregroundStyle(Color.secondary)
                    }
                }
                if viewModel.isSiteAssessmentAvailable {
                    siteAssessmentSection
                        .disabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
                }
                if viewModel.photoUploadIncomplete {
                    Section {
                        Text("Location created, but some photos could not be confirmed. Check the saved location before adding missing photos to avoid duplicates.")
                            .foregroundStyle(Color.orange)
                    }
                }
                saveSection
            }
            .navigationTitle("Create Location")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: placeSearchService.queryFragment) { _, _ in
                searchSelectionID = UUID()
                placeSelectionError = nil
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(viewModel.photoUploadIncomplete ? "Done" : "Cancel") {
                        if viewModel.photoUploadIncomplete, let location = viewModel.createdLocation {
                            onLocationCreated?(location)
                        }
                        dismiss()
                    }
                    .disabled(viewModel.isSaving)
                }
            }
        }
        .interactiveDismissDisabled(viewModel.isSaving || viewModel.photoUploadIncomplete)
        .task {
            photoViewModel.start()

            // Seed initial photos into the pipeline
            if photoViewModel.photos.isEmpty {
                if let initial = initialPhoto {
                    photoViewModel.addCameraPhoto(image: initial, location: photoLocation)
                } else if let captures = initialSessionCaptures, !captures.isEmpty {
                    let pipelinePhotos = captures.compactMap { $0.toPipelinePhoto() }
                    photoViewModel.addPhotos(pipelinePhotos)
                } else if let libraryPhotos = initialLibraryPhotos, !libraryPhotos.isEmpty {
                    photoViewModel.addPhotos(libraryPhotos)
                }
            }

            // Run GPS spread detection AFTER photos are seeded (A4 — fixes L5)
            if !photoViewModel.photos.isEmpty {
                viewModel.analyzeSpread(photos: photoViewModel.photos)
            }

            await viewModel.loadAddress()
        }
        .task {
            await viewModel.loadSiteAssessmentAvailability()
        }
        .sheet(isPresented: $photoViewModel.showPicker) {
            let remaining = photoViewModel.maxPhotos - photoViewModel.photos.count
            PhotoPickerView(selectionLimit: max(remaining, 1)) { newPhotos in
                photoViewModel.addPhotos(newPhotos)
            }
        }
        .alert("Success!", isPresented: $viewModel.showingSuccess) {
            Button("OK") {
                if let location = viewModel.createdLocation {
                    onLocationCreated?(location)
                }
                dismiss()
            }
        } message: {
            Text("Location created successfully!")
        }
    }

    // MARK: - Sections

    private var photosSection: some View {
        Section {
            if photoViewModel.isCompressing {
                HStack(spacing: 6) {
                    ProgressView().scaleEffect(0.7)
                    Text("Compressing…")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 2, trailing: 16))
            }

            PhotoGridView(
                photos: photoViewModel.photos,
                maxPhotos: photoViewModel.maxPhotos,
                onAddTapped: { photoViewModel.showPicker = true },
                onRemovePhoto: { id in photoViewModel.removePhoto(id: id) },
                onRetryPhoto: { id in photoViewModel.retryPhoto(id: id) }
            )
            .listRowInsets(EdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16))

            // GPS Spread Info Banner
            if let spread = viewModel.spreadResult, spread.exceedsThreshold {
                HStack(spacing: 8) {
                    Image(systemName: AppIcons.mappinAndEllipse)
                        .foregroundStyle(Color.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Photos span \(spread.spreadDescription)")
                            .font(.caption)
                            .fontWeight(.medium)
                        Text("Choose the location for this spot on the map below.")
                            .font(.caption2)
                            .foregroundStyle(Color.secondary)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private var locationInfoSection: some View {
        Section("Location Info") {
            // Name (required, 50 chars)
            VStack(alignment: .leading, spacing: 4) {
                TextField("Location Name (required)", text: $viewModel.locationName)
                    .textInputAutocapitalization(.words)
                    .submitLabel(.next)
                    .onChange(of: viewModel.locationName) { _, _ in viewModel.enforceLimits() }
                HStack {
                    if viewModel.locationName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        && !viewModel.locationName.isEmpty {
                        Text("Name cannot be blank")
                            .font(.caption)
                            .foregroundStyle(Color.red)
                    }
                    Spacer()
                    if viewModel.locationName.utf16.count > 35 {
                        Text("\(viewModel.locationName.utf16.count)/\(CreateLocationViewModel.nameLimit)")
                            .font(.caption)
                            .foregroundStyle(viewModel.locationName.utf16.count >= CreateLocationViewModel.nameLimit ? Color.red : Color.secondary)
                    }
                }
            }

            // Details (optional, 500 chars)
            VStack(alignment: .leading, spacing: 4) {
                TextField("Location Details (optional)", text: $viewModel.locationDetails, axis: .vertical)
                    .lineLimit(3...6)
                    .textInputAutocapitalization(.sentences)
                    .submitLabel(.done)
                    .onChange(of: viewModel.locationDetails) { _, _ in viewModel.enforceLimits() }
                HStack {
                    Spacer()
                    if viewModel.locationDetails.utf16.count > 400 {
                        Text("\(viewModel.locationDetails.utf16.count)/\(CreateLocationViewModel.detailsLimit)")
                            .font(.caption)
                            .foregroundStyle(viewModel.locationDetails.utf16.count >= CreateLocationViewModel.detailsLimit ? Color.red : Color.secondary)
                    }
                }
            }

            Picker("Type", selection: $viewModel.locationType) {
                ForEach(CreateLocationViewModel.locationTypes, id: \.self) { type in
                    Text(type).tag(type)
                }
            }
        }
    }

    private var productionNotesSection: some View {
        Section("Production Notes") {
            TextField("Production Notes (optional)", text: $viewModel.productionNotes, axis: .vertical)
                .lineLimit(3...6)
                .textInputAutocapitalization(.sentences)
            Text("\(viewModel.productionNotes.utf16.count)/\(CreateLocationViewModel.productionNotesLimit) characters")
                .font(.caption)
                .foregroundStyle(
                    viewModel.productionNotes.utf16.count > CreateLocationViewModel.productionNotesLimit
                        ? Color.red : Color.secondary
                )
            if viewModel.productionNotes.utf16.count > CreateLocationViewModel.productionNotesLimit {
                Text("Shorten production notes before saving.")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            }
        }
    }

    private var additionalFieldsSection: some View {
        Section("Location Details") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Tags")
                    Spacer()
                    Text("\(viewModel.tags.count)/\(CreateLocationViewModel.tagCountLimit) · \(CreateLocationViewModel.tagLengthLimit) characters each")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
                HStack {
                    TextField("Add tags", text: $viewModel.tagInput)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .submitLabel(.done)
                        .onSubmit { viewModel.addTag() }
                        .onChange(of: viewModel.tagInput) { _, _ in viewModel.tagInputDidChange() }
                    Button("Add") { viewModel.addTag() }
                        .disabled(viewModel.tagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                Text("\(viewModel.tagInput.utf16.count)/\(CreateLocationViewModel.tagLengthLimit) characters")
                    .font(.caption)
                    .foregroundStyle(
                        viewModel.tagInput.utf16.count > CreateLocationViewModel.tagLengthLimit
                            ? Color.red : Color.secondary
                    )
                if !viewModel.tags.isEmpty {
                    ForEach(viewModel.tags, id: \.self) { tag in
                        HStack {
                            Text(tag)
                            Spacer()
                            Button {
                                viewModel.removeTag(tag)
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(Color.secondary)
                            }
                            .accessibilityLabel("Remove tag \(tag)")
                        }
                    }
                }
                if let tagError = viewModel.tagError {
                    Text(tagError)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            }

            Picker("Environment", selection: $viewModel.indoorOutdoor) {
                Text("Indoor").tag("indoor")
                Text("Outdoor").tag("outdoor")
                Text("Both").tag("both")
            }

            limitedTextField("Parking", prompt: "Parking info", text: $viewModel.parking)
            limitedTextField("Entry Point", prompt: "Main entrance", text: $viewModel.entryPoint)
            limitedTextField("Access", prompt: "How to access", text: $viewModel.access)
            limitedTextField(
                "Operating Hours",
                prompt: "Hours of operation",
                text: $viewModel.operatingHours,
                limit: CreateLocationViewModel.operatingHoursLimit
            )
            limitedTextField(
                "Contact Person",
                prompt: nil,
                text: $viewModel.contactPerson,
                limit: CreateLocationViewModel.contactPersonLimit,
                axis: .horizontal
            )
            limitedTextField(
                "Contact Phone",
                prompt: nil,
                text: $viewModel.contactPhone,
                limit: CreateLocationViewModel.contactPhoneLimit,
                keyboard: .phonePad,
                axis: .horizontal
            )

            Toggle("Permit Required", isOn: $viewModel.permitRequired)

            VStack(alignment: .leading, spacing: 4) {
                TextField("Permit Cost", text: $viewModel.permitCostText)
                    .keyboardType(.decimalPad)
                if !viewModel.permitCostIsValid {
                    Text("Enter a non-negative permit cost.")
                        .font(.caption)
                        .foregroundStyle(Color.red)
                }
            }

            limitedTextField(
                "Restrictions",
                prompt: nil,
                text: $viewModel.restrictions,
                limit: CreateLocationViewModel.restrictionsLimit
            )
        }
    }

    private var siteAssessmentSection: some View {
        Section("Site Assessment") {
            limitedTextField(
                "Lighting",
                prompt: "Lighting conditions",
                text: $viewModel.assessmentLighting,
                limit: CreateLocationViewModel.siteAssessmentFieldLimit
            )
            limitedTextField(
                "Power",
                prompt: "Available power",
                text: $viewModel.assessmentPower,
                limit: CreateLocationViewModel.siteAssessmentFieldLimit
            )
            limitedTextField(
                "Facilities",
                prompt: "On-site facilities",
                text: $viewModel.assessmentFacilities,
                limit: CreateLocationViewModel.siteAssessmentFieldLimit
            )
            limitedTextField(
                "Camera Department",
                prompt: "Camera department information",
                text: $viewModel.assessmentCamera,
                limit: CreateLocationViewModel.siteAssessmentFieldLimit
            )
            limitedTextField(
                "Lodging",
                prompt: "Nearby lodging",
                text: $viewModel.assessmentLodging,
                limit: CreateLocationViewModel.siteAssessmentFieldLimit
            )
        }
    }

    private func limitedTextField(
        _ title: String,
        prompt: String?,
        text: Binding<String>,
        limit: Int = CreateLocationViewModel.shortFieldLimit,
        keyboard: UIKeyboardType = .default,
        axis: Axis = .vertical
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            TextField(title, text: text, prompt: prompt.map { Text($0) }, axis: axis)
                .lineLimit(axis == .horizontal ? 1...1 : 2...4)
                .keyboardType(keyboard)
            if text.wrappedValue.utf16.count > limit {
                Text("\(title) must be \(limit) characters or fewer.")
                    .font(.caption)
                    .foregroundStyle(Color.red)
            } else if text.wrappedValue.utf16.count > limit - 10 {
                HStack {
                    Spacer()
                    Text("\(text.wrappedValue.utf16.count)/\(limit)")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }
            }
        }
    }

    private var productionDateSection: some View {
        Section("Production Date") {
            Toggle("Production Date", isOn: $viewModel.hasProductionDate)
                .tint(.brand)
                .onChange(of: viewModel.hasProductionDate) { _, newValue in
                    viewModel.didChangeHasProductionDate(newValue)
                }

            if viewModel.hasProductionDate {
                DatePicker(
                    "Date",
                    selection: Binding(
                        get: { viewModel.productionDate ?? ProductionDate.today() },
                        set: { viewModel.productionDate = $0 }
                    ),
                    displayedComponents: [.date]
                )
                .datePickerStyle(.compact)
                .accessibilityLabel("Production Date")
                .environment(\.calendar, ProfileDate.calendar)
                .environment(\.timeZone, ProfileDate.timeZone)
            }
        }
    }

    private var saveSection: some View {
        Section {
            Button(action: { Task { await viewModel.save(using: photoViewModel) } }) {
                HStack {
                    Spacer()
                    if viewModel.isSaving || photoViewModel.isUploading {
                        ProgressView()
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .padding(.trailing, 6)
                        if photoViewModel.isUploading {
                            let uploaded = Int(photoViewModel.uploadProgress * Double(photoViewModel.photos.count - 1))
                            let total = photoViewModel.photos.count - 1
                            Text("Uploading \(uploaded + 1)/\(total)…")
                        } else {
                            Text("Creating…")
                        }
                    } else {
                        Image(systemName: AppIcons.checkmark)
                            .padding(.trailing, 4)
                        Text("Create Location")
                    }
                    Spacer()
                }
                .fontWeight(.semibold)
                .foregroundStyle(Color.white)
                .padding(.vertical, 4)
            }
            .listRowBackground(canSave ? Color.brand : Color(.systemGray3))
            .disabled(!canSave || viewModel.isSaving || photoViewModel.isUploading)
        }
    }

    // MARK: - Computed Helpers

    private var canSave: Bool {
        viewModel.canSave(photoCount: photoViewModel.photos.count)
    }
}

private extension CreateLocationView {
    var locationSelectionSection: some View {
        Section("Location") {
            VStack(alignment: .leading, spacing: 10) {
                MapReader { proxy in
                    Map(position: $mapPosition) {
                        if let location = viewModel.selectedLocation {
                            Marker("Selected location", coordinate: location.coordinate)
                                .tint(Color.brand)
                        }
                    }
                    .frame(height: 240)
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                    .overlay(alignment: .top) {
                        MapPlaceSearchOverlay(searchService: placeSearchService) { suggestion in
                            resolvePlace(suggestion)
                        }
                        .padding(.top, 8)
                    }
                    .onTapGesture(coordinateSpace: .local) { point in
                        guard let coordinate = proxy.convert(point, from: .local) else { return }
                        selectMapCoordinate(coordinate)
                    }
                    .accessibilityLabel("Map to choose the location for this spot")
                }

                if viewModel.isLoadingAddress {
                    Label("Finding address…", systemImage: AppIcons.mappinAndEllipse)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                    ProgressView()
                        .controlSize(.small)
                } else if let address = viewModel.geocodedAddressData {
                    Label(address.formattedAddress, systemImage: AppIcons.mappinAndEllipse)
                        .font(.subheadline)
                        .foregroundStyle(Color.primary)
                        .fixedSize(horizontal: false, vertical: true)
                } else if viewModel.selectedLocation == nil {
                    Label("No photo GPS. Search or tap the map to choose a location.", systemImage: AppIcons.locationSlash)
                        .font(.subheadline)
                        .foregroundStyle(Color.orange)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("Address unavailable; the selected coordinates will be used.", systemImage: AppIcons.mappinAndEllipse)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if let error = viewModel.addressError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let error = placeSelectionError ?? placeSearchService.errorMessage {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(Color.red)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("This changes the location for the spot only; the photo's original GPS and EXIF metadata are preserved.")
                    .font(.caption)
                    .foregroundStyle(Color.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if let photoLocation {
                    Button("Use photo's original GPS location") {
                        selectMapCoordinate(photoLocation.coordinate)
                    }
                    .font(.subheadline)
                }
            }
            .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 8, trailing: 16))
        }
    }

    func selectMapCoordinate(_ coordinate: CLLocationCoordinate2D) {
        searchSelectionID = UUID()
        placeSelectionError = nil
        mapPosition = .region(
            MKCoordinateRegion(
                center: coordinate,
                span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
            )
        )
        viewModel.selectLocation(coordinate: coordinate)
    }

    func resolvePlace(_ suggestion: MKLocalSearchCompletion) {
        let selectionID = UUID()
        searchSelectionID = selectionID
        placeSelectionError = nil
        Task {
            do {
                guard let item = try await placeSearchService.resolve(suggestion) else {
                    guard searchSelectionID == selectionID else { return }
                    placeSelectionError = "No map location was found for that result."
                    return
                }
                guard searchSelectionID == selectionID else { return }
                let coordinate = item.placemark.coordinate
                mapPosition = .region(
                    MKCoordinateRegion(
                        center: coordinate,
                        span: MKCoordinateSpan(latitudeDelta: 0.02, longitudeDelta: 0.02)
                    )
                )
                placeSearchService.clear()
                viewModel.selectLocation(
                    coordinate: coordinate,
                    address: address(for: item, suggestion: suggestion)
                )
            } catch {
                guard searchSelectionID == selectionID else { return }
                placeSelectionError = error.localizedDescription
            }
        }
    }

    func address(
        for item: MKMapItem,
        suggestion: MKLocalSearchCompletion
    ) -> GeocodedAddress {
        let placemark = item.placemark
        let formattedAddress = placemark.title
            ?? [suggestion.title, suggestion.subtitle]
                .filter { !$0.isEmpty }
                .joined(separator: ", ")
        return GeocodedAddress(
            placeId: "map-\(UUID().uuidString)",
            formattedAddress: formattedAddress,
            streetNumber: placemark.subThoroughfare,
            street: placemark.thoroughfare,
            city: placemark.locality,
            state: placemark.administrativeArea,
            zipcode: placemark.postalCode
        )
    }
}

// MARK: - Preview

#Preview {
    if let photo = AppIcons.uiImage(for: AppIcons.photoFill) {
        CreateLocationView(
            photo: photo,
            photoLocation: CLLocation(latitude: 37.7749, longitude: -122.4194)
        )
    } else {
        Text("SF Symbol unavailable: \(AppIcons.photoFill)")
    }
}
