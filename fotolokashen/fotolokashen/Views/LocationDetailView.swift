//
//  LocationDetailView.swift
//  fotolokashen
//
//  Created by Rodolfo Cesarotti on 1/16/26.
//
//  UNIFIED LOCATION DETAIL VIEW
//  Two modes: Owner (editable) and Read-only (viewing someone else's location)
//  See copilot-instructions.md for usage patterns and initializer documentation.
//
//  Phase 2a-1: data/lifecycle moved to `LocationDetailViewModel`. The view
//  now binds to the VM via `@State` and is a thin presentation shell.
//

import CoreLocation
import MapKit
import SwiftUI

enum ReadOnlyProjectionMessages {
    static func contacts(_ status: ReadOnlyProjectionEndpointStatus) -> String? {
        status == .available ? nil : "Contacts are temporarily unavailable."
    }

    static func assessment(_ status: ReadOnlyProjectionEndpointStatus, hasAssessment: Bool) -> String? {
        switch status {
        case .failed: "Site assessment could not be loaded."
        case .unavailable: "Site assessment is unavailable for this location."
        case .available: hasAssessment ? nil : "Site assessment is not available or has not been shared."
        }
    }
}

// MARK: - LocationDetailView

struct LocationDetailView: View {

    // =========================================================================
    // MARK: - Properties
    // =========================================================================

    @State private var viewModel: LocationDetailViewModel
    private let readOnlyContext: ReadOnlyLocationContext?

    // Convenience read-throughs to keep existing inline code readable.
    private var currentLocation: Location { viewModel.currentLocation }
    private var isReadOnly: Bool { viewModel.mode.isReadOnly }
    private var ownerUsername: String? { viewModel.mode.ownerUsername }
    private var ownerDisplayName: String? { viewModel.mode.ownerDisplayName }
    private var socialLocationId: Int? { viewModel.mode.socialLocationId }
    private var inlinePhotos: [LocationPhoto] { viewModel.mode.inlinePhotos }
    private var photos: [DetailPhoto] { viewModel.photos }
    private var isLoadingPhotos: Bool { viewModel.isLoadingPhotos }
    private var userSaveDetails: UserSaveWithLocation? { viewModel.userSaveDetails }
    private var displayedVisibility: LocationVisibility? { viewModel.locationVisibility }
    private var projectionRefreshTaskID: String {
        let source = readOnlyContext?.source == .friend ? "friend" : "public"
        return [
            String(describing: scenePhase),
            authService.sessionGeneration.uuidString,
            String(authService.isAuthenticated),
            String(authService.isLoggingOut),
            String(describing: authService.legalConsentState),
            String(authService.accountActionInProgress),
            String(readOnlyContext?.id ?? 0),
            String(readOnlyContext?.location.id ?? 0),
            source,
            (readOnlyContext?.saverID).map { String($0) } ?? "none"
        ]
        .joined(separator: "|")
    }

    // =========================================================================
    // MARK: - Environment & Local UI State
    // =========================================================================

    @Environment(NetworkMonitor.self) private var networkMonitor
    @Environment(AuthService.self) private var authService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    /// Photo gallery selection (UI-only, not persisted).
    @State private var selectedPhotoIndex: Int = 0
    @State private var gallerySession: PhotoGalleryPresentationSession?

    /// Edit/profile sheet presentation flags (UI-only).
    @State private var showingEditView = false
    @State private var showCreatorProfile = false
    @State private var showingShareManagement = false
    @AccessibilityFocusState private var isShareTriggerFocused: Bool
    @AccessibilityFocusState private var isEditTriggerFocused: Bool

    // =========================================================================
    // MARK: - Initializers
    // =========================================================================

    /// OWNER MODE INITIALIZER
    /// Use this when displaying the user's own saved location
    /// - Parameter location: The Location from the user's saved locations
    init(location: Location) {
        readOnlyContext = nil
        _viewModel = State(
            initialValue: LocationDetailViewModel(
                location: location, mode: .owner, sceneInitiallyActive: false
            )
        )
    }

    /// READ-ONLY MODE INITIALIZER
    /// Use this when displaying someone else's location (from PublicProfileView)
    /// - Parameters:
    ///   - socialLocation: The SocialLocation from the public profile API
    ///   - ownerUsername: Username of the person who saved this location
    ///   - ownerDisplayName: Display name of the owner (firstName lastName or username)
    init(
        socialLocation: SocialLocation,
        ownerUsername: String,
        ownerDisplayName: String,
        source: ReadOnlyLocationSource,
        saverID: Int?
    ) {
        self.init(readOnlyContext: ReadOnlyLocationContext(
            socialLocation: socialLocation,
            ownerUsername: ownerUsername,
            ownerDisplayName: ownerDisplayName,
            source: source,
            saverID: saverID
        ))
    }

    /// READ-ONLY MODE INITIALIZER (from ReadOnlyLocationContext)
    /// Use this when navigating from Map after tapping a marker for a friend's location
    /// - Parameter context: The ReadOnlyLocationContext stored when navigating to map
    init(readOnlyContext context: ReadOnlyLocationContext) {
        readOnlyContext = context
        _viewModel = State(
            initialValue: LocationDetailViewModel(
                location: context.location,
                mode: .readOnly(
                    socialLocationId: context.id,
                    ownerUsername: context.ownerUsername,
                    ownerDisplayName: context.ownerDisplayName,
                    inlinePhotos: context.photos,
                    source: context.source,
                    saverID: context.saverID
                ),
                sceneInitiallyActive: false
            )
        )
    }

    // =========================================================================
    // MARK: - Body
    // =========================================================================

    var body: some View {
        Group {
            if isReadOnly || viewModel.hasVerifiedSavedLocationAccess || canReadOfflineCopy {
                detailContent
            } else if viewModel.isLoadingDetails || authService.legalConsentState == .checking {
                ProgressView("Verifying location access…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ContentUnavailableView {
                    Label("Location unavailable", systemImage: "lock")
                } description: {
                    Text("This location is no longer available, or access could not be verified.")
                } actions: {
                    Button("Try again") {
                        Task { await viewModel.loadUserSaveDetails() }
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(isReadOnly || viewModel.hasVerifiedSavedLocationAccess
            ? currentLocation.name
            : "Location unavailable")
        .onChange(of: viewModel.hasVerifiedSavedLocationAccess) { _, hasAccess in
            guard !hasAccess else { return }
            showingEditView = false
            showingShareManagement = false
            gallerySession = nil
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            // Revoking owner access closes the editor, so permission prompts
            // and Control Center (inactive) must not trigger it.
            if phase == .background {
                viewModel.invalidateSavedLocationAccess()
            }
            if phase != .active {
                viewModel.invalidateReadOnlyProjection()
            }
        }
        .onChange(of: authService.sessionGeneration) {
            viewModel.invalidateReadOnlyProjection()
        }
        .onChange(of: authService.isAuthenticated) { _, authenticated in
            if !authenticated { viewModel.invalidateReadOnlyProjection() }
        }
        .onChange(of: authService.isLoggingOut) { _, loggingOut in
            if loggingOut { viewModel.invalidateReadOnlyProjection() }
        }
        .onChange(of: authService.legalConsentState) { _, state in
            if state != .allowed { viewModel.invalidateReadOnlyProjection() }
        }
        .onChange(of: authService.accountActionInProgress) { _, inProgress in
            if inProgress { viewModel.invalidateReadOnlyProjection() }
        }
        .onDisappear {
            viewModel.invalidateReadOnlyProjection()
        }
        .onChange(of: readOnlyContext) { _, context in
            if let context {
                viewModel.updateReadOnlyContext(context)
            } else {
                viewModel.invalidateReadOnlyProjection()
            }
        }
        .task(id: projectionRefreshTaskID) {
            guard !isReadOnly, networkMonitor.isConnected else { return }
            guard scenePhase == .active, authService.legalConsentState == .allowed,
                  !Task.isCancelled else { return }
            viewModel.activateSavedLocationAccessRefresh()
            while !Task.isCancelled {
                await viewModel.loadUserSaveDetails()
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    break
                }
            }
        }
        .task(id: projectionRefreshTaskID) {
            guard isReadOnly else { return }
            guard scenePhase == .active, !Task.isCancelled else { return }
            guard let readOnlyContext else {
                viewModel.invalidateReadOnlyProjection()
                return
            }
            viewModel.updateReadOnlyContext(readOnlyContext)
            viewModel.activateReadOnlyProjectionRefresh(authService: authService)
            while !Task.isCancelled {
                await viewModel.refreshReadOnlyProjection()
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    break
                }
            }
        }
    }
}

extension LocationDetailView {
    private var canReadOfflineCopy: Bool {
        !isReadOnly && !networkMonitor.isConnected
            && LocationRepository.shared.ownerId == authService.currentUser?.id
            && authService.currentUser != nil
            && LocationRepository.shared.locations.contains { $0.id == currentLocation.id }
    }

    private var detailContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if canReadOfflineCopy {
                    Text("Offline copy. Connect to refresh, edit, or share. Only downloaded photos are available.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding()
                }

                // Photo Gallery with type badge overlay
                PhotoGallerySection(
                    photos: $viewModel.photos,
                    isLoading: $viewModel.isLoadingPhotos,
                    locationType: currentLocation.type,
                    latitude: currentLocation.latitude,
                    longitude: currentLocation.longitude,
                    isConnected: networkMonitor.isConnected,
                    selectedPhotoIndex: $selectedPhotoIndex,
                    showingFullScreenGallery: PhotoGalleryPresentationSession.presentedBinding($gallerySession),
                    currentPhotoRevision: { viewModel.photoRevision },
                    cacheOwnerId: isReadOnly ? nil : authService.currentUser?.id
                )

                // =============================================================
                // Main Content
                // =============================================================
                VStack(alignment: .leading, spacing: 16) {

                    // ---------------------------------------------------------
                    // Location Name & Address
                    // ---------------------------------------------------------
                    locationHeaderSection

                    // ---------------------------------------------------------
                    // Unknown social visibility is hidden; owners see when it is unavailable.
                    // ---------------------------------------------------------
                    if !isReadOnly || displayedVisibility?.isConfirmed == true {
                        visibilityBadgeRow(displayedVisibility)
                    }

                    Divider()

                    // ---------------------------------------------------------
                    // Owner details use the most recent authorized server
                    // projection; hide them while it is being refreshed.
                    // ---------------------------------------------------------
                    if !isReadOnly {
                        if viewModel.isLoadingDetails {
                            ProgressView("Refreshing location details…")
                        } else {
                            locationMetadataSections
                        }
                    } else if let projection = viewModel.readOnlyProjection {
                        readOnlyProjectionSections(projection)
                    } else if viewModel.readOnlyProjectionLoadState == .failed {
                        projectionNotice("Location details are temporarily unavailable.")
                    }

                    // ---------------------------------------------------------
                    // Photo Spread Map (OWNER MODE ONLY)
                    // Shows where each photo was taken on a mini-map
                    // ---------------------------------------------------------
                    if !isReadOnly && !isLoadingPhotos {
                        let spreadMap = PhotoSpreadMapView(
                            locationCoordinate: currentLocation.coordinate,
                            photos: photos
                        )
                        if spreadMap.hasSpread {
                            Divider()
                            spreadMap
                        }
                    }

                    // ---------------------------------------------------------
                    // "Saved by" Section (READ-ONLY MODE ONLY)
                    // Shows who saved this location
                    // ---------------------------------------------------------
                    if isReadOnly, let username = ownerUsername, let displayName = ownerDisplayName {
                        savedBySection(username: username, displayName: displayName)
                    }

                    // ---------------------------------------------------------
                    // Location ID (OWNER MODE ONLY - for support)
                    // ---------------------------------------------------------
                    if !isReadOnly {
                        Spacer(minLength: 32)
                        locationIdFooter
                    }
                }
                .padding()
            }
        }
        // ---------------------------------------------------------------------
        // Toolbar
        // ---------------------------------------------------------------------
        .toolbar {
            // OWNER MODE: Edit + Share buttons
            if !isReadOnly && viewModel.hasVerifiedSavedLocationAccess && networkMonitor.isConnected {
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 12) {
                        Button {
                            showingShareManagement = true
                        } label: {
                            Image(systemName: AppIcons.share)
                                .accessibilityHidden(true)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Manage audience and share links")
                        .accessibilityHint("Change your saved-location audience or manage share links.")
                        .accessibilityFocused($isShareTriggerFocused)

                        // Edit button
                        Button {
                            guard !viewModel.isLoadingDetails else { return }
                            showingEditView = true
                        } label: {
                            Image(systemName: AppIcons.edit)
                        }
                        .disabled(viewModel.isLoadingDetails)
                        .accessibilityLabel("Edit location")
                        .accessibilityHint(
                            viewModel.isLoadingDetails
                                ? Text("Wait for location details to finish loading.")
                                : Text("Change location details.")
                        )
                        .accessibilityFocused($isEditTriggerFocused)
                    }
                }
            }
        }
        // ---------------------------------------------------------------------
        // Sheets
        // ---------------------------------------------------------------------
        .sheet(isPresented: $showingEditView, onDismiss: {
            isEditTriggerFocused = true
        }) {
            // Edit location sheet (owner mode)
            EditLocationView(
                location: currentLocation,
                onLocationUpdated: { updated in
                    let generation = viewModel.recordEdited(updated)
                    Task { await viewModel.reloadEdited(generation) }
                },
                onSavePartiallyCompleted: { confirmed in
                    let generation: UInt64
                    if let confirmed {
                        generation = viewModel.recordEdited(confirmed)
                    } else {
                        generation = viewModel.recordUnconfirmedEdit()
                    }
                    // The PATCH predates deletion; show no cached photos while reloading.
                    viewModel.photos = []
                    viewModel.isLoadingPhotos = true
                    Task { await viewModel.reloadEdited(generation) }
                },
                onPhotoAdditionsChanged: {
                    Task { await viewModel.loadPhotos() }
                }
            )
        }
        .sheet(isPresented: $showCreatorProfile) {
            // Creator profile sheet (when viewing location created by another user)
            if let creator = userSaveDetails?.location.creator?.username {
                NavigationStack {
                    PublicProfileView(username: creator)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Done") { showCreatorProfile = false }
                            }
                        }
                }
            }
        }
        .sheet(
            isPresented: Binding(
                get: { !isReadOnly && showingShareManagement },
                set: { showingShareManagement = !isReadOnly && $0 }
            ),
            onDismiss: { isShareTriggerFocused = true }
        ) {
            if !isReadOnly {
                LocationShareManagementView(location: currentLocation) { updated in
                    if let updated {
                        let generation = viewModel.recordEdited(updated)
                        Task { await viewModel.reloadEdited(generation) }
                    } else {
                        viewModel.markVisibilityUnconfirmed(updated: nil)
                    }
                }
            }
        }
        // ---------------------------------------------------------------------
        // Full Screen Gallery
        // ---------------------------------------------------------------------
        .fullScreenCover(item: $gallerySession) { session in
            PhotoGalleryFullScreen(
                photos: $viewModel.photos,
                selectedIndex: $selectedPhotoIndex,
                isPresented: session.binding($gallerySession),
                currentPhotoRevision: { viewModel.photoRevision },
                cacheOwnerId: isReadOnly ? nil : authService.currentUser?.id
            )
            .id(session.id)
        }
        // ---------------------------------------------------------------------
        // Data Loading on Appear
        // ---------------------------------------------------------------------
        .task(id: readOnlyContext) {
            if let readOnlyContext {
                viewModel.updateReadOnlyContext(readOnlyContext)
            }
            await viewModel.loadPhotos()
            await viewModel.maintainPhotoURLsUntilCancelled()
        }
        .task(id: [scenePhase == .active, authService.legalConsentState == .allowed]) {
            guard scenePhase == .active, authService.legalConsentState == .allowed else { return }
            await viewModel.refreshExpiredPhotos()
        }
    }
}

extension LocationDetailView {
    // =========================================================================
    // MARK: - Location Header Section
    // =========================================================================

    /// Location name, address, and creator info
    private var locationHeaderSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Location name
            Text(currentLocation.name)
                .font(.title2)
                .fontWeight(.bold)
                .accessibilityAddTraits(.isHeader)

            // Postal-style address — tap to show on map
            if hasAddressContent {
                Button {
                    showOnMap()
                } label: {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: AppIcons.mapPin)
                            .foregroundStyle(Color.destructive)
                            .padding(.top, 2)
                            .accessibilityHidden(true)

                        VStack(alignment: .leading, spacing: 4) {
                            postalAddressBlock
                            Text("Show on map")
                                .font(.caption)
                                .foregroundStyle(Color.brand)
                        }
                    }
                    .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .accessibilityHint("Shows this location on the map.")
                .buttonStyle(PlainButtonStyle())
            }

            // Creator link (owner mode only). Per-location creation time is
            // shown in the authorized metadata rows below.
            if !isReadOnly, let creator = userSaveDetails?.location.creator?.username {
                HStack(spacing: 4) {
                    Text("Created by")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)

                    Button {
                        showCreatorProfile = true
                    } label: {
                        Text("@\(creator)")
                            .font(.footnote)
                            .foregroundStyle(Color.brand)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// Whether any address content is available to display
    private var hasAddressContent: Bool {
        let hasComponents = currentLocation.street != nil || currentLocation.city != nil
        let hasRawAddress = !(currentLocation.address ?? "").isEmpty
        return hasComponents || hasRawAddress
    }

    /// Structured postal address block
    /// Renders as:  30 Hudson Yards
    ///              New York, NY 10001
    @ViewBuilder
    private var postalAddressBlock: some View {
        let hasComponents = currentLocation.street != nil || currentLocation.city != nil

        if hasComponents {
            VStack(alignment: .leading, spacing: 2) {
                // Line 1: Street (number + street name)
                if let streetLine = formatStreetLine() {
                    Text(streetLine)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }

                // Line 2: City, State ZIP
                if let cityLine = formatCityStateZip() {
                    Text(cityLine)
                        .font(.subheadline)
                        .foregroundStyle(Color.secondary)
                }
            }
        } else if let address = currentLocation.address, !address.isEmpty {
            // Fallback: raw address string when components aren't available
            Text(address)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)
                .multilineTextAlignment(.leading)
        }
    }

    // =========================================================================
    // MARK: - Visibility Badge
    // =========================================================================

    /// Changing visibility happens in the owner-only Edit Location sheet.
    private func visibilityBadgeRow(_ visibility: LocationVisibility?) -> some View {
        HStack {
            LocationVisibilityBadge(visibility: visibility, isOwner: !isReadOnly)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    // =========================================================================
    // MARK: - Authorized Owner Metadata
    // =========================================================================

    @ViewBuilder
    private var locationMetadataSections: some View {
        let sections = LocationDetailMetadata(
            location: currentLocation,
            includesOwnerFields: true
        ).sections
        ForEach(sections) { section in
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: section.title, icon: section.icon)
                ForEach(section.fields) { field in
                    if field.label == "Contact Phone" {
                        DialablePhoneRow(label: field.label, value: field.value)
                    } else {
                        DetailRow(label: field.label, value: field.value)
                    }
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func readOnlyProjectionSections(_ projection: ReadOnlyLocationProjection) -> some View {
        let topLevelContactFields = readOnlyTopLevelContactFields(projection)
        if let message = ReadOnlyProjectionMessages.contacts(projection.publicLocationStatus) {
            projectionNotice(message)
        }
        if !topLevelContactFields.isEmpty || !projection.contacts.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Contacts", icon: "person.crop.rectangle")

                if !topLevelContactFields.isEmpty {
                    contactCard {
                        ForEach(Array(topLevelContactFields.enumerated()), id: \.offset) { _, field in
                            contactDetailRow(field)
                        }
                    }
                }

                ForEach(Array(projection.contacts.enumerated()), id: \.offset) { index, contact in
                    let fields = readOnlyContactFields(contact)
                    if !fields.isEmpty {
                        contactCard {
                            SectionHeader(
                                title: "Contact \(index + 1)",
                                icon: "person"
                            )
                            ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                                contactDetailRow(field)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
        }

        readOnlyAssessmentSection(projection)
    }

    @ViewBuilder
    private func readOnlyAssessmentSection(_ projection: ReadOnlyLocationProjection) -> some View {
        if let message = ReadOnlyProjectionMessages.assessment(
            projection.siteAssessmentStatus, hasAssessment: projection.siteAssessment != nil
        ) {
            projectionNotice(message)
        }

        if let assessment = projection.siteAssessment {
            let fields: [(String, String)] = [
                ("Lighting", assessment.lighting),
                ("Power", assessment.power),
                ("Facilities", assessment.facilities),
                ("Camera Department", assessment.camera),
                ("Lodging", assessment.lodging)
            ].compactMap { item in
                guard let value = item.1,
                      !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
                return (item.0, value)
            }
            if !fields.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    SectionHeader(title: "Site Assessment", icon: "camera")
                    ForEach(Array(fields.enumerated()), id: \.offset) { _, field in
                        DetailRow(label: field.0, value: field.1)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func projectionNotice(_ message: String) -> some View {
        Label(message, systemImage: "info.circle")
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
    }

    private func readOnlyTopLevelContactFields(_ projection: ReadOnlyLocationProjection) -> [(String, String)] {
        var fields: [(String, String)] = []
        func append(_ label: String, _ value: String?) {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
            fields.append((label, value))
        }
        append("Contact Person", projection.contactPerson)
        append("Contact Phone", projection.contactPhone)
        return fields
    }

    private func readOnlyContactFields(_ contact: PublicLocationContact) -> [(String, String)] {
        [
            ("Name", contact.name),
            ("Role", contact.role),
            ("Email", contact.email),
            ("Phone", contact.phone),
            ("Notes", contact.notes)
        ].compactMap { label, value in
            guard let value,
                  !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            return (label, value)
        }
    }

    @ViewBuilder
    private func contactDetailRow(_ field: (String, String)) -> some View {
        if field.0 == "Phone" || field.0 == "Contact Phone" {
            DialablePhoneRow(label: field.0, value: field.1)
        } else {
            DetailRow(label: field.0, value: field.1)
        }
    }

    private func contactCard<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10, content: content)
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}

extension LocationDetailView {
    // =========================================================================
    // MARK: - "Saved by" Section (READ-ONLY MODE ONLY)
    // =========================================================================

    /// Shows who saved this location
    /// Only shown in read-only mode when viewing someone else's location
    private func savedBySection(username: String, displayName: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                // Avatar placeholder
                Circle()
                    .fill(Color.brand.opacity(0.2))
                    .frame(width: 36, height: 36)
                    .overlay(
                        Text(String(username.prefix(1)).uppercased())
                            .font(.caption)
                            .fontWeight(.bold)
                            .foregroundStyle(Color.brand)
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("Saved by")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                    Text(displayName)
                        .font(.subheadline)
                        .fontWeight(.medium)
                    Text("@\(username)")
                        .font(.caption)
                        .foregroundStyle(Color.secondary)
                }

                Spacer()
            }
        }
    }

    // =========================================================================
    // MARK: - Location ID Footer (OWNER MODE ONLY)
    // =========================================================================

    /// Shows location ID for support purposes
    private var locationIdFooter: some View {
        HStack {
            Text("Location ID: \(currentLocation.id)")
                .font(.caption2)
                .foregroundStyle(Color.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color(.systemGray5))
                .clipShape(Capsule())
            Spacer()
        }
    }

    // =========================================================================
    // MARK: - Formatting Helpers
    // =========================================================================

    /// Formats street line: "30 Hudson Yards"
    private func formatStreetLine() -> String? {
        let parts = [currentLocation.number, currentLocation.street]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    /// Formats city/state/zip line: "New York, NY 10001"
    private func formatCityStateZip() -> String? {
        var line = ""

        // City
        if let city = currentLocation.city, !city.isEmpty {
            line = city
        }

        // State (abbreviation)
        if let state = currentLocation.state, !state.isEmpty {
            let abbr = state.count == 2 ? state.uppercased() : state
            if line.isEmpty {
                line = abbr
            } else {
                line += ", \(abbr)"
            }
        }

        // ZIP (first 5 digits only)
        if let zip = currentLocation.zipcode, !zip.isEmpty {
            let digits = zip.split(separator: "-").first.map(String.init) ?? zip
            let short = String(digits.filter(\.isNumber).prefix(5))
            if !short.isEmpty {
                line += line.isEmpty ? short : " \(short)"
            }
        }

        return line.isEmpty ? nil : line
    }

    /// Navigate to Map tab and center on this location's pin
    /// In read-only mode, creates a ReadOnlyLocationContext so MapView shows full LocationDetailView
    private func showOnMap() {
        if isReadOnly {
            // Read-only mode: Create context so MapView can show full LocationDetailView
            let context = ReadOnlyLocationContext(
                id: socialLocationId ?? currentLocation.id,
                location: currentLocation,
                ownerUsername: ownerUsername ?? "",
                ownerDisplayName: ownerDisplayName ?? "",
                photos: inlinePhotos,
                source: viewModel.mode.readOnlySource ?? .publicLocation,
                saverID: viewModel.mode.saverID
            )
            LocationStore.shared.mapFocusReadOnlyContext = context
        } else {
            // Owner mode: Use regular location focus
            LocationStore.shared.mapFocusLocation = currentLocation
        }

        // Dismiss this view
        dismiss()
        // Navigate to Map tab
        NotificationCenter.default.post(name: .navigateToMapTab, object: nil)
    }
}

/// Display-only owner metadata. Inputs are the currently authorized detail
/// projection, not the pre-detail owner list or sparse social models.
struct LocationDetailMetadata {
    struct Field: Identifiable, Equatable {
        let label: String
        let value: String

        var id: String { label }
    }

    struct Section: Identifiable, Equatable {
        let title: String
        let icon: String
        let fields: [Field]

        var id: String { title }
    }

    let sections: [Section]

    init(location: Location, includesOwnerFields: Bool) {
        guard includesOwnerFields else {
            sections = []
            return
        }

        var result: [Section] = []
        func append(_ title: String, icon: String, fields: [Field]) {
            guard !fields.isEmpty else { return }
            result.append(Section(title: title, icon: icon, fields: fields))
        }
        func field(_ label: String, _ value: String?) -> Field? {
            guard let value, !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            return Field(label: label, value: value)
        }

        var production: [Field] = []
        if let date = location.productionDate {
            production.append(Field(
                label: "Production Date",
                value: ProfileDate.spokenDate(date)
            ))
        }
        if let notes = field("Production Notes", location.productionNotes) {
            production.append(notes)
        }
        if let tags = location.tags, !tags.isEmpty {
            production.append(Field(label: "Tags", value: tags.joined(separator: ", ")))
        }
        append("Production", icon: "calendar", fields: production)

        let identity = [
            field("Created", LocationDetailTimestamp.display(location.createdAt)),
            field("Last Modified", LocationDetailTimestamp.display(location.lastModifiedAt)),
            field("Saved", LocationDetailTimestamp.display(location.savedAt)),
            field("Place ID", location.placeId)
        ].compactMap { $0 }
        append("Location", icon: "mappin.and.ellipse", fields: identity)

        var environment: [Field] = []
        if let value = field("Best Time of Day", location.bestTimeOfDay) {
            environment.append(value)
        }
        append("Environment", icon: "sun.max", fields: environment)

        if case .available(let assessment) = location.siteAssessment {
            let fields = [
                field("Lighting", assessment.lighting),
                field("Power", assessment.power),
                field("Facilities", assessment.facilities),
                field("Camera Department", assessment.camera),
                field("Lodging", assessment.lodging)
            ].compactMap { $0 }
            append("Site Assessment", icon: "camera", fields: fields)
        }

        let logistics = [
            field("Entry Point", location.entryPoint),
            field("Parking", location.parking),
            field("Access", location.access),
            field("Operating Hours", location.operatingHours)
        ].compactMap { $0 }
        append("Access & Facilities", icon: "door.left.hand.open", fields: logistics)

        var permitsAndContacts: [Field] = []
        if let value = field("Contact Person", location.contactPerson) {
            permitsAndContacts.append(value)
        }
        if let value = field("Contact Phone", location.contactPhone) {
            permitsAndContacts.append(value)
        }
        if let required = location.permitRequired {
            permitsAndContacts.append(Field(label: "Permit Required", value: required ? "Yes" : "No"))
        }
        if let cost = location.permitCost, cost > 0 {
            let currencyCode = Locale.current.currency?.identifier ?? "USD"
            permitsAndContacts.append(Field(
                label: "Permit Cost",
                value: cost.formatted(.currency(code: currencyCode))
            ))
        }
        if let value = field("Restrictions", location.restrictions) {
            permitsAndContacts.append(value)
        }
        append("Contacts & Permits", icon: "person.crop.rectangle", fields: permitsAndContacts)

        sections = result
    }
}

/// Localized presentation for owner-detail timestamps. Invalid or absent wire
/// values are omitted rather than shown as unformatted API strings.
nonisolated enum LocationDetailTimestamp {
    static func display(_ value: String?) -> String? {
        guard let date = timestamp(value) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = .current
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    private static func timestamp(_ value: String?) -> Date? {
        let pattern = #"\A[0-9]{4}-[0-9]{2}-[0-9]{2}T(?:[01][0-9]|2[0-3]):[0-5][0-9]:[0-5][0-9](?:\.[0-9]+)?(?:Z|[+-](?:[01][0-9]|2[0-3]):[0-5][0-9])\z"#
        guard let value,
              value.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return ProfileDate.joined(from: value)
    }
}

/// Presentation only; the follow relationship is always relative to the save's owner.
struct LocationVisibilityPresentation {
    let visibility: LocationVisibility?
    let isOwner: Bool

    private var confirmedVisibility: LocationVisibility? {
        guard let visibility, visibility.isConfirmed else { return nil }
        return visibility
    }

    var title: String {
        guard let visibility = confirmedVisibility else { return "Visibility unavailable" }
        switch visibility.value {
        case .public:
            return "Public"
        case .private:
            return "Private"
        case .following:
            return "Restricted"
        }
    }

    var audienceDescription: String {
        guard let visibility = confirmedVisibility else {
            return "Who can view this saved location is unknown"
        }
        switch visibility.value {
        case .public:
            return "Anyone can view"
        case .private:
            return isOwner ? "Only you can view" : "Only the owner can view"
        case .following:
            return "Access is limited by the location's visibility policy"
        }
    }

    var systemImage: String {
        guard let visibility = confirmedVisibility else { return AppIcons.warning }
        switch visibility.value {
        case .public:
            return AppIcons.visibilityPublic
        case .private:
            return AppIcons.visibilityPrivate
        case .following:
            return AppIcons.visibilityFollowing
        }
    }
}

/// Shared by location cards and details so the icon and audience remain consistent.
struct LocationVisibilityBadge: View {
    let visibility: LocationVisibility?
    let isOwner: Bool

    private var presentation: LocationVisibilityPresentation {
        LocationVisibilityPresentation(visibility: visibility, isOwner: isOwner)
    }

    var body: some View {
        Label(presentation.title, systemImage: presentation.systemImage)
            .font(.subheadline)
            .fontWeight(.semibold)
            .foregroundStyle(.primary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(Color(.secondarySystemBackground), in: Capsule())
            .accessibilityElement(children: .combine)
            .accessibilityLabel(
                Text("Location visibility: \(presentation.title). \(presentation.audienceDescription).")
            )
    }
}

nonisolated struct ValidatedPhoneNumber: Equatable, Sendable {
    let originalValue: String
    let canonicalValue: String

    init?(_ value: String) {
        let characters = Array(value)
        guard !characters.isEmpty else { return nil }
        var digits = 0
        var digitGroupLengths: [Int] = []
        var currentDigitGroupLength = 0
        var hasGroupingSeparators = false
        var isInsideParentheses = false
        var hasUsedParentheses = false
        var parenthesesDigitCount = 0
        var canonical = ""

        for (index, character) in characters.enumerated() {
            let previous = index > 0 ? characters[index - 1] : nil
            let next = index + 1 < characters.count ? characters[index + 1] : nil

            if Self.isASCIIDigit(character) {
                digits += 1
                currentDigitGroupLength += 1
                if isInsideParentheses {
                    parenthesesDigitCount += 1
                }
                canonical.append(character)
            } else if character == "+" {
                guard index == 0, Self.isASCIIDigit(next) else { return nil }
                canonical.append(character)
            } else if character == " " {
                guard (Self.isASCIIDigit(previous) || previous == ")"),
                      Self.isASCIIDigit(next) || next == "(" else { return nil }
                digitGroupLengths.append(currentDigitGroupLength)
                currentDigitGroupLength = 0
                hasGroupingSeparators = true
            } else if character == "-" || character == "." {
                guard !isInsideParentheses,
                      Self.isASCIIDigit(previous),
                      Self.isASCIIDigit(next) else { return nil }
                digitGroupLengths.append(currentDigitGroupLength)
                currentDigitGroupLength = 0
                hasGroupingSeparators = true
            } else if character == "(" {
                guard !isInsideParentheses, !hasUsedParentheses,
                      (previous == nil || previous == " "),
                      Self.isASCIIDigit(next) else { return nil }
                isInsideParentheses = true
                hasUsedParentheses = true
            } else if character == ")" {
                guard isInsideParentheses, parenthesesDigitCount > 0,
                      Self.isASCIIDigit(previous),
                      next == nil || Self.isASCIIDigit(next) || next == " " else { return nil }
                isInsideParentheses = false
            } else {
                return nil
            }
        }

        guard !isInsideParentheses, (7...15).contains(digits) else { return nil }
        digitGroupLengths.append(currentDigitGroupLength)
        if hasGroupingSeparators {
            let supportedGroupShapes = [
                [3, 4],
                [3, 3, 4],
                [1, 3, 3, 4],
                [2, 2, 4, 4]
            ]
            guard supportedGroupShapes.contains(digitGroupLengths) else { return nil }
        }
        originalValue = value
        canonicalValue = canonical
    }

    private static func isASCIIDigit(_ character: Character?) -> Bool {
        guard let character,
              character.unicodeScalars.count == 1,
              let scalar = character.unicodeScalars.first else { return false }
        return (48...57).contains(scalar.value)
    }

    var telephoneURL: URL? {
        URL(string: "tel:\(canonicalValue)")
    }
}

private struct DialablePhoneRow: View {
    let label: String
    let value: String

    var body: some View {
        if let number = ValidatedPhoneNumber(value), let url = number.telephoneURL {
            Link(destination: url) {
                rowContents
            }
            .buttonStyle(.plain)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
            .accessibilityLabel("\(label), \(value)")
            .accessibilityHint("Double-tap to call this number.")
        } else {
            DetailRow(label: label, value: value)
        }
    }

    private var rowContents: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.subheadline)
                .foregroundStyle(Color.secondary)

            HStack(alignment: .center, spacing: 8) {
                Text(value)
                    .font(.subheadline)
                    .foregroundStyle(Color.brand)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                Label("Call", systemImage: "phone.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color.brand)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color.brand.opacity(0.12), in: Capsule())
                    .fixedSize()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .contentShape(Rectangle())
    }
}

// MARK: - Preview

#Preview("Owner Mode") {
    NavigationStack {
        LocationDetailView(location: Location(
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
            userSaveId: 1
        ))

    }
    .environment(NetworkMonitor.shared)
    .environment(AuthService())
}
