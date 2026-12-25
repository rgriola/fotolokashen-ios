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

// MARK: - LocationDetailView

struct LocationDetailView: View {

    // =========================================================================
    // MARK: - Properties
    // =========================================================================

    @State private var viewModel: LocationDetailViewModel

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

    // =========================================================================
    // MARK: - Environment & Local UI State
    // =========================================================================

    @Environment(NetworkMonitor.self) private var networkMonitor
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
        _viewModel = State(
            initialValue: LocationDetailViewModel(location: location, mode: .owner)
        )
    }

    /// READ-ONLY MODE INITIALIZER
    /// Use this when displaying someone else's location (from PublicProfileView)
    /// - Parameters:
    ///   - socialLocation: The SocialLocation from the public profile API
    ///   - ownerUsername: Username of the person who saved this location
    ///   - ownerDisplayName: Display name of the owner (firstName lastName or username)
    init(socialLocation: SocialLocation, ownerUsername: String, ownerDisplayName: String) {
        self.init(readOnlyContext: ReadOnlyLocationContext(
            socialLocation: socialLocation,
            ownerUsername: ownerUsername,
            ownerDisplayName: ownerDisplayName
        ))
    }

    /// READ-ONLY MODE INITIALIZER (from ReadOnlyLocationContext)
    /// Use this when navigating from Map after tapping a marker for a friend's location
    /// - Parameter context: The ReadOnlyLocationContext stored when navigating to map
    init(readOnlyContext context: ReadOnlyLocationContext) {
        _viewModel = State(
            initialValue: LocationDetailViewModel(
                location: context.location,
                mode: .readOnly(
                    socialLocationId: context.id,
                    ownerUsername: context.ownerUsername,
                    ownerDisplayName: context.ownerDisplayName,
                    inlinePhotos: context.photos
                )
            )
        )
    }

    // =========================================================================
    // MARK: - Body
    // =========================================================================

    var body: some View {
        Group {
            if isReadOnly || viewModel.hasVerifiedSavedLocationAccess {
                detailContent
            } else if viewModel.isLoadingDetails {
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
        .task(id: scenePhase) {
            guard !isReadOnly else { return }
            guard scenePhase == .active else {
                viewModel.invalidateSavedLocationAccess()
                return
            }
            while !Task.isCancelled {
                await viewModel.loadUserSaveDetails()
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    break
                }
            }
        }
    }

    private var detailContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {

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
                    currentPhotoRevision: { viewModel.photoRevision }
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

                    // ---------------------------------------------------------
                    // Caption (if present)
                    // ---------------------------------------------------------
                    if let caption = currentLocation.caption, !caption.isEmpty {
                        captionSection(caption: caption)
                    }

                    Divider()

                    // ---------------------------------------------------------
                    // Production Details (OWNER MODE ONLY)
                    // Shows production date, notes, entry point, parking, etc.
                    // ---------------------------------------------------------
                    if !isReadOnly {
                        productionDetailsSection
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
            if !isReadOnly && viewModel.hasVerifiedSavedLocationAccess {
                ToolbarItem(placement: .primaryAction) {
                    HStack(spacing: 12) {
                        Button {
                            showingShareManagement = true
                        } label: {
                            Image(systemName: AppIcons.share)
                                .accessibilityHidden(true)
                                .frame(minWidth: 44, minHeight: 44)
                        }
                        .accessibilityLabel("Manage share links")
                        .accessibilityHint("Create, share, or revoke links for this location.")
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
                                : Text("Change location details and visibility.")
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
                onVisibilityUnconfirmed: { updated in
                    viewModel.markVisibilityUnconfirmed(updated: updated)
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
                LocationShareManagementView(location: currentLocation)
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
                currentPhotoRevision: { viewModel.photoRevision }
            )
            .id(session.id)
        }
        // ---------------------------------------------------------------------
        // Data Loading on Appear
        // ---------------------------------------------------------------------
        .task {
            await viewModel.loadPhotos()
            await viewModel.maintainPhotoURLsUntilCancelled()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await viewModel.refreshExpiredPhotos()
        }
    }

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

                        postalAddressBlock
                    }
                }
                .accessibilityHint("Shows this location on the map.")
                .buttonStyle(PlainButtonStyle())
            }

            // Created date + creator link (owner mode only)
            if !isReadOnly {
                HStack(spacing: 4) {
                    Text("Added \(formatDate(currentLocation.createdAt))")
                        .font(.footnote)
                        .foregroundStyle(Color.secondary)

                    // Show creator if different from current user
                    if let creator = userSaveDetails?.location.creator?.username {
                        Text("by")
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
    // MARK: - Caption Section
    // =========================================================================

    private func captionSection(caption: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Caption")
                .font(.caption)
                .foregroundStyle(Color.secondary)
            Text(caption)
                .font(.body)
        }
        .padding(.top, 4)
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
    // MARK: - Production Details Section (OWNER MODE ONLY)
    // =========================================================================

    /// Shows production date, notes, entry point, parking, access, etc.
    /// Only shown in owner mode
    @ViewBuilder
    private var productionDetailsSection: some View {
        Group {
            if let date = currentLocation.productionDate {
                DetailRow(label: "Production Date", value: formatProductionDate(date))
                    .accessibilityElement(children: .combine)
            }
            if let details = currentLocation.details, !details.isEmpty {
                DetailRow(label: "Location Details", value: details)
            }
            if let notes = currentLocation.productionNotes, !notes.isEmpty {
                DetailRow(label: "Production Notes", value: notes)
            }
            if let entry = currentLocation.entryPoint, !entry.isEmpty {
                DetailRow(label: "Entry Point", value: entry)
            }
            if let parking = currentLocation.parking, !parking.isEmpty {
                DetailRow(label: "Parking", value: parking)
            }
            if let access = currentLocation.access, !access.isEmpty {
                DetailRow(label: "Access", value: access)
            }
        }

        // Additional metadata
        Group {
            if let bestTime = currentLocation.bestTimeOfDay, !bestTime.isEmpty {
                DetailRow(label: "Best Time of Day", value: bestTime)
            }
            if let contact = currentLocation.contactPerson, !contact.isEmpty {
                DetailRow(label: "Contact Person", value: contact)
            }
            if let phone = currentLocation.contactPhone, !phone.isEmpty {
                DetailRow(label: "Contact Phone", value: phone)
            }
            if let hours = currentLocation.operatingHours, !hours.isEmpty {
                DetailRow(label: "Operating Hours", value: hours)
            }
            if let permitCost = currentLocation.permitCost {
                DetailRow(label: "Permit Cost", value: String(format: "$%.2f", permitCost))
            }
            if let permitRequired = currentLocation.permitRequired, permitRequired {
                DetailRow(label: "Permit Required", value: "Yes")
            }
            if let restrictions = currentLocation.restrictions, !restrictions.isEmpty {
                DetailRow(label: "Restrictions", value: restrictions)
            }
        }
    }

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

    private func formatDate(_ isoString: String) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]

        if let date = formatter.date(from: isoString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .short
            return displayFormatter.string(from: date)
        }

        // Try without fractional seconds
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: isoString) {
            let displayFormatter = DateFormatter()
            displayFormatter.dateStyle = .medium
            displayFormatter.timeStyle = .short
            return displayFormatter.string(from: date)
        }

        return isoString
    }

    private func formatProductionDate(_ date: Date) -> String {
        ProfileDate.spokenDate(date)
    }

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
                photos: inlinePhotos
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
}
