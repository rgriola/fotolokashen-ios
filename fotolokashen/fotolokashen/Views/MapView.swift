import CoreLocation
import GoogleMaps
import GoogleMapsUtils
import MapKit
import SwiftUI

/// Map view showing all user locations as markers with clustering
/// Supports toggling friends' locations (purple markers) on the map
///
// REVIEW: Two issues:
// 1. NYC hardcoded as default camera position (40.7128, -74.0060) — should use user's current
//    location if available, falling back to a sensible default.
// 2. LocationClusterItem and SocialLocationClusterItem classes exist in LocationClusterItem.swift
//    but MapView appears to use direct GMSMarker placement instead of GMUClusterManager.
//    Verify whether clustering is actually active; if not, consider wiring it up or removing
//    the unused cluster classes.
struct MapView: View {
    @Environment(AuthService.self) private var authService
    @Environment(ShareMapFlow.self) private var shareMap
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @ScaledMetric(relativeTo: .title3) private var friendsControlSize: CGFloat = 50
    @ScaledMetric(relativeTo: .title2) private var locationControlSize: CGFloat = 50
    private let locationStore = LocationStore.shared
    @State private var selectedLocation: Location?
    @State private var selectedReadOnlyContext: ReadOnlyLocationContext?
    @State private var selectedFriendLocation: MapSocialLocation?
    @State private var showLocationVerificationError = false
    @State private var isMapActive = false
    @State private var handoff: MapReadOnlyHandoff?
    @State private var handoffPresented = false
    @State private var handoffAccess = MapHandoffAccess()
    @State private var centerOnUserLocation = false
    @State private var focusRequest: MapFocusRequest?
    @State private var showFriendsLocations = false
    @State private var isFriendsFeedActive = false
    @State private var friendsAccess = VerifiedLocationAccess<MapSocialLocation, Void> { _ in
        try await FollowService.shared.getFriendsLocations()
    }
    @State private var placeSearchService = MapPlaceSearchService()
    @FocusState private var isPlaceSearchFocused: Bool
    @State private var searchedPlacePin: SearchedPlacePin?
    @State private var searchResolutionID: UUID?
    
    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                // Google Map with clustering
                ClusteredMapView(
                    locations: locationStore.locations,
                    socialLocations: isFriendsFeedActive && showFriendsLocations ? friendsAccess.locations : [],
                    selectedLocation: $selectedLocation,
                    centerOnUserLocation: $centerOnUserLocation,
                    focusRequest: $focusRequest,
                    searchedPlacePin: $searchedPlacePin,
                    sharedPin: shareMap.pin,
                    reduceMotion: reduceMotion,
                    onMarkerTap: { location in
                        selectedLocation = location
                    },
                    onSocialMarkerTap: { socialLocation in
                        guard isFriendsFeedActive, showFriendsLocations,
                              friendsAccess.contains(socialLocation) else {
                            showLocationVerificationError = true
                            return
                        }
                        hideHandoff()
                        selectedFriendLocation = socialLocation
                        selectedReadOnlyContext = ReadOnlyLocationContext(
                            socialLocation: socialLocation,
                            source: .friend,
                            saverID: socialLocation.user?.id
                        )
                    },
                    // Lift the Google logo above the bottom map controls.
                    bottomControlsInset: max(44, friendsControlSize, locationControlSize) + 24
                )
                .accessibilityLabel("Map of locations")
                .accessibilityHint("Explore map locations, or switch to Spots to browse and open them in a list.")
                .ignoresSafeArea()
                .overlay(alignment: .top) {
                    MapPlaceSearchOverlay(
                        searchService: placeSearchService,
                        isSearchFieldFocused: $isPlaceSearchFocused
                    ) { suggestion in
                        let id = UUID()
                        searchResolutionID = id
                        Task { await resolveSearchSelection(suggestion, id: id) }
                    }
                    .padding(.top, 8)
                }
                .overlay(alignment: .bottom) {
                    if let pin = shareMap.pin {
                        VStack {
                            Text("Shared location: \(pin.name)")
                                .font(.headline)
                                .padding(8)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                            Button("Remove shared pin", systemImage: "xmark.circle") {
                                shareMap.removePin()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .padding(.bottom, max(44, friendsControlSize, locationControlSize) + 32)
                    }
                }
                
                // Bottom buttons
                VStack {
                    Spacer()
                    HStack {
                        // Friends toggle button
                        Button {
                            showFriendsLocations.toggle()
                            if showFriendsLocations {
                                Task {
                                    if isFriendsFeedActive && showFriendsLocations {
                                        await friendsAccess.check(())
                                    }
                                }
                            } else {
                                friendsAccess.hide()
                            }
                        } label: {
                            HStack(spacing: 4) {
                                if showFriendsLocations && friendsAccess.isChecking {
                                    ProgressView()
                                        .progressViewStyle(.circular)
                                        .tint(.white)
                                        .scaleEffect(0.7)
                                } else {
                                    Image(systemName: showFriendsLocations ? AppIcons.followers : AppIcons.people)
                                }
                            }
                            .font(.title3)
                            .foregroundStyle(Color.white)
                            .frame(
                                width: max(44, friendsControlSize),
                                height: max(44, friendsControlSize)
                            )
                            .background(showFriendsLocations ? Color.brand : Color(.systemGray2))
                            .clipShape(Circle())
                            .shadow(radius: 4)
                        }
                        .accessibilityLabel(showFriendsLocations
                            ? "Hide friends' locations"
                            : "Show friends' locations")
                        .accessibilityValue(showFriendsLocations ? "On" : "Off")
                        .accessibilityHint(showFriendsLocations
                            ? "Hides friends' locations from the map."
                            : "Shows friends' locations on the map.")
                        .padding(.leading)

                        Spacer()

                        // Current location button
                        Button {
                            centerOnUserLocation = true
                        } label: {
                            Image(systemName: AppIcons.locationFill)
                                .font(.title2)
                                .foregroundStyle(Color.white)
                                .frame(
                                    width: max(44, locationControlSize),
                                    height: max(44, locationControlSize)
                                )
                                .background(Color.brand)
                                .clipShape(Circle())
                                .shadow(radius: 4)
                        }
                        .accessibilityLabel("Center on my location")
                        .accessibilityHint("Moves the map to your current location.")
                        .padding()
                    }
                }
                if showFriendsLocations, let error = friendsAccess.errorMessage {
                    Text(error)
                        .font(.footnote)
                        .padding(8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
                        .padding(.horizontal, 16)
                        .padding(.bottom, max(44, friendsControlSize, locationControlSize) + 32)
                }
            }
           // .navigationTitle("Map")
           // .navigationBarTitleDisplayMode(.inline)
            .sheet(item: $selectedLocation) { location in
                LocationDetailSheet(locationDetailView: LocationDetailView(location: location))
            }
            .sheet(item: $selectedReadOnlyContext) { context in
                LocationDetailSheet(
                    locationDetailView: LocationDetailView(readOnlyContext: context)
                )
            }
        }
        .task {
            await locationStore.fetchLocations()
        }
        .task(id: [scenePhase == .active, authService.legalConsentState == .allowed]) {
            guard scenePhase == .active else {
                hideFriendLocations()
                hideHandoff()
                return
            }
            guard authService.legalConsentState == .allowed else { return }
            friendsAccess.hide()
            isFriendsFeedActive = true
            processReadOnlyHandoff()
            while !Task.isCancelled {
                let request = Task {
                    if isFriendsFeedActive && showFriendsLocations {
                        await friendsAccess.check(())
                    }
                }
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    request.cancel()
                    break
                }
                request.cancel()
            }
        }
        .task(id: handoff?.id) {
            guard let handoff else { return }
            while !Task.isCancelled {
                let request = Task { await handoffAccess.check(handoff.context) }
                do {
                    try await Task.sleep(for: .seconds(30))
                } catch {
                    request.cancel()
                    break
                }
                request.cancel()
            }
        }
        .onAppear {
            isMapActive = true
            processReadOnlyHandoff()
        }
        .onDisappear {
            isMapActive = false
            hideFriendLocations()
            hideHandoff()
        }
        .alert("Location unavailable", isPresented: $showLocationVerificationError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("This location is no longer available, or access could not be verified.")
        }
        .onChange(of: friendsAccess.revision) {
            if let selectedFriendLocation, !friendsAccess.contains(selectedFriendLocation) {
                selectedReadOnlyContext = nil
                self.selectedFriendLocation = nil
            }
        }
        .onChange(of: handoffAccess.revision) {
            guard let handoff else { return }
            if let verified = handoffAccess.locations.first {
                guard !handoffPresented else { return }
                let context = ReadOnlyLocationContext(
                    socialLocation: verified,
                    ownerUsername: handoff.context.ownerUsername,
                    ownerDisplayName: handoff.context.ownerDisplayName,
                    source: handoff.context.source,
                    saverID: handoff.context.saverID
                )
                handoffPresented = true
                selectedReadOnlyContext = context
                focusRequest = MapFocusRequest(coordinate: CLLocationCoordinate2D(
                    latitude: context.location.latitude,
                    longitude: context.location.longitude
                ))
            } else if !handoffAccess.isChecking {
                hideHandoff()
                showLocationVerificationError = true
            }
        }
        .onChange(of: selectedReadOnlyContext) { _, context in
            if context == nil {
                selectedFriendLocation = nil
                if handoffPresented { hideHandoff() }
            }
        }
        .onChange(of: locationStore.mapFocusLocation) { _, location in
            if let loc = location {
                shareMap.removePin()
                selectedLocation = loc
                focusRequest = MapFocusRequest(coordinate: CLLocationCoordinate2D(
                    latitude: loc.latitude,
                    longitude: loc.longitude
                ))
                locationStore.mapFocusLocation = nil
            }
        }
        .onChange(of: locationStore.mapFocusReadOnlyContext) {
            processReadOnlyHandoff()
        }
        .onChange(of: shareMap.pin?.id, initial: true) { _, id in
            guard let pin = shareMap.pin, pin.id == id else {
                if focusRequest?.sharePinID != nil { focusRequest = nil }
                return
            }
            searchResolutionID = nil
            searchedPlacePin = nil
            focusRequest = MapFocusRequest(coordinate: CLLocationCoordinate2D(
                latitude: pin.latitude, longitude: pin.longitude
            ), sharePinID: pin.id)
        }
    }
}

private extension MapView {
    func hideFriendLocations() {
        isFriendsFeedActive = false
        friendsAccess.hide()
        if selectedFriendLocation != nil {
            selectedReadOnlyContext = nil
            selectedFriendLocation = nil
        }
    }

    func processReadOnlyHandoff() {
        guard isMapActive, scenePhase == .active,
              let context = locationStore.mapFocusReadOnlyContext else { return }
        locationStore.mapFocusReadOnlyContext = nil
        shareMap.removePin()
        hideHandoff()
        selectedFriendLocation = nil
        selectedReadOnlyContext = nil
        handoff = MapReadOnlyHandoff(context: context)
    }

    func hideHandoff() {
        let wasPresented = handoffPresented
        handoffPresented = false
        handoff = nil
        handoffAccess.hide()
        if wasPresented { selectedReadOnlyContext = nil }
    }

    /// Resolves a tapped Apple Maps suggestion to a coordinate and focuses the map there.
    func resolveSearchSelection(_ suggestion: MKLocalSearchCompletion, id: UUID) async {
        do {
            guard let mapItem = try await placeSearchService.resolve(suggestion) else { return }
            guard searchResolutionID == id, !Task.isCancelled else { return }
            let coordinate = mapItem.placemark.coordinate
            shareMap.removePin()
            focusRequest = MapFocusRequest(coordinate: coordinate)
            searchedPlacePin = SearchedPlacePin(coordinate: coordinate, name: mapItem.name ?? suggestion.title)
        } catch {
            #if DEBUG
            dlog("MapView", "Failed to resolve search selection")
            #endif
        }
        if searchResolutionID == id {
            searchResolutionID = nil
            placeSearchService.clear()
        }
    }

}

private struct MapReadOnlyHandoff: Identifiable {
    let id = UUID()
    let context: ReadOnlyLocationContext
}

struct MapFocusRequest {
    let id = UUID()
    let coordinate: CLLocationCoordinate2D
    var sharePinID: UUID?

    init(coordinate: CLLocationCoordinate2D, sharePinID: UUID? = nil) {
        self.coordinate = coordinate
        self.sharePinID = sharePinID
    }
}

/// A dropped pin for an Apple Maps search result, shown until the next search selection.
struct SearchedPlacePin: Equatable {
    let coordinate: CLLocationCoordinate2D
    let name: String

    static func == (lhs: SearchedPlacePin, rhs: SearchedPlacePin) -> Bool {
        lhs.coordinate.latitude == rhs.coordinate.latitude &&
        lhs.coordinate.longitude == rhs.coordinate.longitude &&
        lhs.name == rhs.name
    }
}

// MARK: - Clustered Map View

struct ClusteredMapView: UIViewRepresentable {
    let locations: [Location]
    let socialLocations: [MapSocialLocation]
    @Binding var selectedLocation: Location?
    @Binding var centerOnUserLocation: Bool
    @Binding var focusRequest: MapFocusRequest?
    @Binding var searchedPlacePin: SearchedPlacePin?
    let sharedPin: ShareMapFlow.Pin?
    let reduceMotion: Bool
    let onMarkerTap: (Location) -> Void
    let onSocialMarkerTap: (MapSocialLocation) -> Void
    var bottomControlsInset: CGFloat = 0
    
    func makeUIView(context: Context) -> GMSMapView {
        // Start with a timezone-based fallback position
        let fallback = Self.timezoneDefaultCoordinate()
        let camera = GMSCameraPosition.camera(
            withLatitude: fallback.latitude,
            longitude: fallback.longitude,
            zoom: 12.0
        )
        let mapView = GMSMapView()
        mapView.camera = camera
        mapView.delegate = context.coordinator
        mapView.isMyLocationEnabled = true
        mapView.settings.myLocationButton = false
        mapView.settings.compassButton = true
        mapView.settings.zoomGestures = true
        mapView.settings.scrollGestures = true
        
        context.coordinator.gmsMapView = mapView

        // Observe myLocation so we can center on the user's GPS once available
        context.coordinator.observeMyLocation(on: mapView)
        
        return mapView
    }
    
    func updateUIView(_ mapView: GMSMapView, context: Context) {
        if mapView.padding.bottom != bottomControlsInset {
            mapView.padding = UIEdgeInsets(top: 0, left: 0, bottom: bottomControlsInset, right: 0)
        }

        #if DEBUG
        dlog("MapView", "updateUIView: \(locations.count) locations, \(socialLocations.count) social locations")
        #endif
        
        updateCameraRequests(on: mapView, coordinator: context.coordinator)
        updateSearchedPlaceMarker(on: mapView, coordinator: context.coordinator)
        updateSharedPinMarker(on: mapView, coordinator: context.coordinator)
        updateLocationMarkers(on: mapView, coordinator: context.coordinator)
    }

    private func updateCameraRequests(
        on mapView: GMSMapView,
        coordinator: Coordinator
    ) {
        // Handle center on user location request
        if centerOnUserLocation {
            if let userLocation = mapView.myLocation {
                let camera = GMSCameraPosition.camera(
                    withLatitude: userLocation.coordinate.latitude,
                    longitude: userLocation.coordinate.longitude,
                    zoom: 15.0
                )
                mapView.animate(to: camera)
                dlog("MapView", "Centered on user location")
            } else {
                dlog("MapView", "User location not available yet")
            }
            // Reset the flag
            DispatchQueue.main.async {
                self.centerOnUserLocation = false
            }
        }

        // Handle focus on a specific location (e.g. from address tap)
        if let request = focusRequest {
            let coordinate = request.coordinate
            coordinator.hasPerformedInitialFit = true
            coordinator.hasCenteredOnUserGPS = true
            coordinator.isWaitingForInitialFitToSettle = false
            let camera = GMSCameraPosition.camera(
                withLatitude: coordinate.latitude,
                longitude: coordinate.longitude,
                zoom: 15.0
            )
            if request.sharePinID != nil && reduceMotion {
                mapView.camera = camera
            } else {
                mapView.animate(to: camera)
            }
            DispatchQueue.main.async {
                if self.focusRequest?.id == request.id {
                    self.focusRequest = nil
                }
            }
        }
    }

    private func updateSearchedPlaceMarker(
        on mapView: GMSMapView,
        coordinator: Coordinator
    ) {
        // Show/update the dropped pin for the currently searched Apple Maps place
        if let pin = searchedPlacePin {
            coordinator.searchMarker?.map = nil
            let marker = GMSMarker(position: pin.coordinate)
            marker.title = pin.name
            marker.icon = GMSMarker.markerImage(with: .systemRed)
            marker.map = mapView
            coordinator.searchMarker = marker
        } else {
            coordinator.searchMarker?.map = nil
            coordinator.searchMarker = nil
        }
    }

    private func updateSharedPinMarker(
        on mapView: GMSMapView,
        coordinator: Coordinator
    ) {
        if coordinator.sharedPinID != sharedPin?.id {
            coordinator.sharedMarker?.map = nil
            coordinator.sharedMarker = nil
            coordinator.sharedPinID = sharedPin?.id
            if let pin = sharedPin {
                let marker = GMSMarker(position: CLLocationCoordinate2D(
                    latitude: pin.latitude, longitude: pin.longitude
                ))
                marker.title = "Shared location: \(pin.name)"
                marker.icon = GMSMarker.markerImage(with: .systemRed)
                marker.map = mapView
                coordinator.sharedMarker = marker
            }
        }
    }

    private func updateLocationMarkers(
        on mapView: GMSMapView,
        coordinator: Coordinator
    ) {
        clearLocationOverlays(coordinator: coordinator)
        var bounds = GMSCoordinateBounds()
        addLocationMarkers(on: mapView, coordinator: coordinator, bounds: &bounds)
        addSocialLocationMarkers(on: mapView, coordinator: coordinator, bounds: &bounds)
        fitInitialCameraIfNeeded(on: mapView, coordinator: coordinator, bounds: bounds)

        // Draw polylines for grouped locations
        drawGroupPolylines(locations: locations, on: mapView, coordinator: coordinator)
    }

    private func clearLocationOverlays(coordinator: Coordinator) {
        // Clear existing markers and polylines
        coordinator.markers.forEach { $0.map = nil }
        coordinator.markers.removeAll()
        coordinator.polylines.forEach { $0.map = nil }
        coordinator.polylines.removeAll()
    }

    private func addLocationMarkers(
        on mapView: GMSMapView,
        coordinator: Coordinator,
        bounds: inout GMSCoordinateBounds
    ) {
        // Add markers directly to map at exact GPS locations (no clustering)
        // Add location markers
        for location in locations {
            let position = CLLocationCoordinate2D(
                latitude: location.latitude,
                longitude: location.longitude
            )
            
            let marker = GMSMarker(position: position)
            marker.icon = MarkerIconGenerator.cameraMarker(for: location.type ?? "")
            marker.groundAnchor = CGPoint(x: 0.5, y: 1.0)
            marker.title = location.name
            marker.userData = location
            marker.map = mapView
            
            coordinator.markers.append(marker)
            bounds = bounds.includingCoordinate(position)
        }
    }

    private func addSocialLocationMarkers(
        on mapView: GMSMapView,
        coordinator: Coordinator,
        bounds: inout GMSCoordinateBounds
    ) {
        // Add social location markers (friends' locations - camera icon with type color)
        for socialLocation in socialLocations {
            let position = CLLocationCoordinate2D(
                latitude: socialLocation.latitude,
                longitude: socialLocation.longitude
            )
            
            let marker = GMSMarker(position: position)
            marker.icon = MarkerIconGenerator.cameraMarker(for: socialLocation.type ?? "")
            marker.groundAnchor = CGPoint(x: 0.5, y: 1.0)
            marker.title = socialLocation.name
            marker.userData = socialLocation
            marker.map = mapView
            
            coordinator.markers.append(marker)
            bounds = bounds.includingCoordinate(position)
        }
    }

    private func fitInitialCameraIfNeeded(
        on mapView: GMSMapView,
        coordinator: Coordinator,
        bounds: GMSCoordinateBounds
    ) {
        // Only auto-fit on first load
        if !locations.isEmpty && !coordinator.hasPerformedInitialFit {
            let update = GMSCameraUpdate.fit(bounds, withPadding: 50.0)
            coordinator.isWaitingForInitialFitToSettle = true
            mapView.animate(with: update)
            coordinator.hasPerformedInitialFit = true
        }
    }
    
    func makeCoordinator() -> Coordinator {
        Coordinator(self)
    }

    // MARK: - Timezone-based default coordinate

    /// Returns a coordinate based on the device's current timezone.
    /// Used as the initial camera position before GPS kicks in.
    static func timezoneDefaultCoordinate() -> CLLocationCoordinate2D {
        let tz = TimeZone.current.identifier
        switch tz {
        // US timezones
        case let id where id.contains("New_York"):
            return CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)   // NYC
        case let id where id.contains("Chicago"):
            return CLLocationCoordinate2D(latitude: 41.8781, longitude: -87.6298)   // Chicago
        case let id where id.contains("Denver"):
            return CLLocationCoordinate2D(latitude: 39.7392, longitude: -104.9903)  // Denver
        case let id where id.contains("Los_Angeles"):
            return CLLocationCoordinate2D(latitude: 34.0522, longitude: -118.2437)  // LA
        case let id where id.contains("Phoenix"):
            return CLLocationCoordinate2D(latitude: 33.4484, longitude: -112.0740)  // Phoenix
        case let id where id.contains("Anchorage"):
            return CLLocationCoordinate2D(latitude: 61.2181, longitude: -149.9003)  // Anchorage
        case let id where id.contains("Honolulu"):
            return CLLocationCoordinate2D(latitude: 21.3069, longitude: -157.8583)  // Honolulu
        // International
        case let id where id.contains("London"):
            return CLLocationCoordinate2D(latitude: 51.5074, longitude: -0.1278)
        case let id where id.contains("Paris"):
            return CLLocationCoordinate2D(latitude: 48.8566, longitude: 2.3522)
        case let id where id.contains("Tokyo"):
            return CLLocationCoordinate2D(latitude: 35.6762, longitude: 139.6503)
        case let id where id.contains("Sydney"):
            return CLLocationCoordinate2D(latitude: -33.8688, longitude: 151.2093)
        default:
            // Fallback: NYC
            return CLLocationCoordinate2D(latitude: 40.7128, longitude: -74.0060)
        }
    }

    // MARK: - Group Polylines

    /// Colors assigned per group (cycling through palette)
    private static let groupColors: [UIColor] = [
        UIColor(red: 0.56, green: 0.27, blue: 0.68, alpha: 1),   // purple
        UIColor(red: 0.20, green: 0.60, blue: 0.86, alpha: 1),   // blue
        UIColor(red: 0.90, green: 0.49, blue: 0.13, alpha: 1),   // orange
        UIColor(red: 0.15, green: 0.68, blue: 0.38, alpha: 1),   // green
        UIColor(red: 0.91, green: 0.30, blue: 0.24, alpha: 1),   // red
        UIColor(red: 0.95, green: 0.77, blue: 0.06, alpha: 1)   // yellow
    ]

    /// Draws polylines connecting locations within the same group.
    private func drawGroupPolylines(
        locations: [Location],
        on mapView: GMSMapView,
        coordinator: Coordinator
    ) {
        // Group locations by groupId (skip ungrouped)
        var groups: [Int: [Location]] = [:]
        for loc in locations {
            guard let gid = loc.groupId else { continue }
            groups[gid, default: []].append(loc)
        }

        var colorIndex = 0
        for (_, groupLocations) in groups {
            guard groupLocations.count >= 2 else { continue }

            // Sort by createdAt for chronological path
            let sorted = groupLocations.sorted {
                ($0.createdDate ?? .distantPast) < ($1.createdDate ?? .distantPast)
            }

            let path = GMSMutablePath()
            for loc in sorted {
                path.add(CLLocationCoordinate2D(latitude: loc.latitude, longitude: loc.longitude))
            }

            let polyline = GMSPolyline(path: path)
            polyline.strokeWidth = 3.0
            polyline.strokeColor = Self.groupColors[colorIndex % Self.groupColors.count]
            polyline.geodesic = true
            polyline.map = mapView

            coordinator.polylines.append(polyline)
            colorIndex += 1
        }
    }
    
    // MARK: - Coordinator
    
    class Coordinator: NSObject, @MainActor GMSMapViewDelegate {
        var parent: ClusteredMapView
        var hasPerformedInitialFit = false
        var isWaitingForInitialFitToSettle = false
        var hasCenteredOnUserGPS = false
        var gmsMapView: GMSMapView?
        var markers: [GMSMarker] = []
        var polylines: [GMSPolyline] = []
        var searchMarker: GMSMarker?
        var sharedMarker: GMSMarker?
        var sharedPinID: UUID?
        private var locationObservation: NSKeyValueObservation?
        
        init(_ parent: ClusteredMapView) {
            self.parent = parent
        }

        func mapView(_ mapView: GMSMapView, idleAt position: GMSCameraPosition) {
            guard isWaitingForInitialFitToSettle else { return }
            isWaitingForInitialFitToSettle = false
            guard position.zoom > 18.0 else { return }
            mapView.animate(with: GMSCameraUpdate.zoom(to: 18.0))
        }

        func mapView(_ mapView: GMSMapView, willMove gesture: Bool) {
            if gesture {
                isWaitingForInitialFitToSettle = false
            }
        }

        /// KVO observer on GMSMapView.myLocation — fires once the GPS fix arrives.
        /// If the user has locations (initial fit handles it), skip.
        /// Otherwise animate to their GPS position.
        func observeMyLocation(on mapView: GMSMapView) {
            locationObservation = mapView.observe(\.myLocation, options: [.new]) { [weak self] _, _ in
                Task { @MainActor [weak self] in
                    guard let self,
                          let mapView = self.gmsMapView,
                          !self.hasCenteredOnUserGPS,
                          !self.hasPerformedInitialFit,
                          let location = mapView.myLocation else { return }

                    self.hasCenteredOnUserGPS = true
                    let camera = GMSCameraPosition.camera(
                        withLatitude: location.coordinate.latitude,
                        longitude: location.coordinate.longitude,
                        zoom: 14.0
                    )
                    mapView.animate(to: camera)
                    #if DEBUG
                    dlog("MapView", "GPS fix - centered on user")
                    #endif
                }
            }
        }
        
        // Handle marker tap
        func mapView(_ mapView: GMSMapView, didTap marker: GMSMarker) -> Bool {
            // Check if it's a location marker
            if let location = marker.userData as? Location {
                parent.selectedLocation = location
                parent.onMarkerTap(location)
                return true
            }
            
            // Check if it's a social location marker
            if let socialLocation = marker.userData as? MapSocialLocation {
                parent.onSocialMarkerTap(socialLocation)
                return true
            }
            
            return false
        }
    }
}

// MARK: - Preview

#Preview {
    MapView()
        .environment(AuthService())
        .environment(NetworkMonitor.shared)
        .environment(ShareMapFlow())
}
