import AVFoundation
import CoreLocation
import SwiftUI
import UIKit

/// Camera view with native-style zoom dial, tap-to-focus, exposure control, GPS badge,
/// and multi-photo session support with disk-backed storage.
///
/// Phase 2a-2: session capture pipeline lives in `CameraSessionViewModel`. HUD
/// components (focus square, exposure slider, zoom dial, GPS badge, permission
/// view, thumbnail strip) live in `Views/Camera/CameraHUDComponents.swift`.
struct CameraView: View {

    /// Maximum photos per session (forwards to VM for backward compat).
    static let maxSessionPhotos = CameraSessionViewModel.maxSessionPhotos

    @State private var cameraService = CameraService()
    @State private var locationManager = LocationManager()
    @State private var session = CameraSessionViewModel()
    @Environment(\.dismiss) var dismiss

    @State private var showingError = false
    @State private var errorMessage = ""
    @State private var pinchBaseZoom: CGFloat = 1.0

    // Focus indicator
    @State private var focusPoint: CGPoint?
    @State private var showFocusSquare = false
    @State private var isFocusActive = false
    @State private var focusHUDTask: Task<Void, Never>?

    // Exposure
    @State private var showExposureSlider = false
    @State private var exposureDragOffset: CGFloat = 0

    // Zoom dial
    @State private var showZoomDial = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    // GPS
    @State private var showCoordinates = false

    // Photo Library picker
    @State private var showLibraryPicker = false
    @State private var isCaptureInFlight = false

    // Library-from-Camera transition overlay (B2)
    @State private var isTransitioningToForm = false

    // Callbacks
    var photoSelectionLimit: Int = ConfigLoader.maxPhotosPerLocation
    var onSessionComplete: (([SessionCapture]) -> Void)?
    var onLibraryPhotosPicked: (([PipelinePhoto]) -> Void)?

    var body: some View {
        GeometryReader { geo in
            let canvasSize = fullCanvasSize(in: geo)

            ZStack {
                // Camera preview (full screen)
                if cameraService.isAuthorized && cameraService.isSessionReady {
                    CameraPreview(session: cameraService.getCaptureSession())
                        .ignoresSafeArea()
                        .gesture(
                            MagnificationGesture()
                                .onChanged { scale in
                                    cameraService.handlePinchZoom(
                                        scale: scale,
                                        initialZoom: pinchBaseZoom
                                    )
                                }
                                .onEnded { _ in
                                    pinchBaseZoom = cameraService.currentZoom
                                }
                        )
                        .onTapGesture(coordinateSpace: .named("cameraHUD")) { location in
                            handleTapToFocus(at: location, in: canvasSize)
                        }
                } else if cameraService.isAuthorized && !cameraService.isSessionReady {
                    VStack(spacing: 20) {
                        ProgressView()
                            .scaleEffect(1.5)
                        Text("Starting Camera...")
                            .font(.body)
                            .foregroundStyle(Color.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.black)
                } else {
                    CameraPermissionDeniedView()
                }

                // --- Focus square ---
                if showFocusSquare, let point = focusPoint {
                    FocusSquareView(isActive: isFocusActive)
                        .position(point)
                        .accessibilityHidden(true)
                }

                // --- Exposure slider (right side, appears after tap-to-focus) ---
                if showExposureSlider, let point = focusPoint {
                    ExposureSlider(
                        bias: Binding(
                            get: { cameraService.currentExposureBias },
                            set: { cameraService.setExposureBias($0) }
                        ),
                        minBias: cameraService.minExposureBias,
                        maxBias: cameraService.maxExposureBias,
                        frameWidth: exposureSliderFrameWidth(in: geo),
                        frameHeight: exposureSliderFrameHeight(in: geo),
                        onDragStateChanged: handleExposureDragStateChanged,
                        onAccessibilityAdjustment: restartFocusHUDTimeout
                    )
                    .position(exposureSliderPosition(for: point, in: geo))
                    .transition(.opacity)
                }

                // --- HUD overlays ---

                // Top bar: Close | Flash | (spacer) | GPS badge
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(alignment: .top, spacing: 12) {
                        CameraHUDIconButton(systemImage: AppIcons.close, label: "Close camera") {
                            dismiss()
                        }
                        .accessibilityHint("Closes the camera without adding captured photos.")

                        // Flash mode button — Apple-style top bar (B4)
                        if !cameraService.isUsingFrontCamera {
                            CameraHUDIconButton(
                                systemImage: cameraService.flashIconName,
                                label: "Change flash mode",
                                tint: cameraService.flashIconName.contains("slash") ? Color.white : Color.yellow
                            ) {
                                cameraService.cycleFlashMode()
                            }
                            .accessibilityValue(flashModeAccessibilityValue)
                            .accessibilityHint("Cycles the flash between auto, on, and off.")
                        }

                        Spacer()

                        // GPS badge
                        CameraGPSBadge(
                            location: locationManager.location,
                            showCoordinates: $showCoordinates
                        )
                    }

                    // Done button — below the GPS badge (visible when photos captured)
                    if !session.sessionCaptures.isEmpty {
                        Button {
                            finishSession()
                        } label: {
                            HStack(spacing: 4) {
                                Text("Done")
                                    .font(.headline)
                                Text("(\(session.sessionCaptures.count))")
                                    .font(.subheadline)
                                    .fontWeight(.bold)
                            }
                            .lineLimit(1)
                            .dynamicTypeSize(...CameraHUD.maxDynamicTypeSize)
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 8)
                            .frame(minHeight: 44)
                            .background(Color.brand)
                            .clipShape(Capsule())
                        }
                        .accessibilityLabel("Done")
                        .accessibilityValue("\(session.sessionCaptures.count) photos captured")
                        .accessibilityHint("Adds the captured photos to the location and closes the camera.")
                        .accessibilityShowsLargeContentViewer {
                            Text("Done (\(session.sessionCaptures.count))")
                        }
                        .disabled(isCaptureInFlight || session.isWritingToDisk)
                    }
                    Spacer()
                }
                // Landscape moves the Dynamic Island/rounded corners to the sides and drops the top inset.
                .padding(.top, max(geo.safeAreaInsets.top + 8, 16))
                .padding(.leading, geo.safeAreaInsets.leading + 16)
                .padding(.trailing, geo.safeAreaInsets.trailing + 16)

                // Capture flash overlay
                if session.captureFlash {
                    Color.white
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                // Library-from-Camera transition overlay (B2)
                if isTransitioningToForm {
                    ZStack {
                        Color.black.opacity(0.6)
                            .ignoresSafeArea()
                        VStack(spacing: 16) {
                            ProgressView()
                                .scaleEffect(1.3)
                                .tint(.white)
                            Text("Preparing photos…")
                                .font(.headline)
                                .foregroundStyle(Color.white)
                        }
                    }
                    .transition(.opacity)
                    .allowsHitTesting(true)
                }

                // Bottom controls stack
                VStack(spacing: 0) {
                    Spacer()

                    // Thumbnail strip — shows captured photos
                    if !session.sessionCaptures.isEmpty {
                        CameraThumbnailStrip(
                            captures: session.sessionCaptures,
                            onRemove: { capture in
                                session.removeCapture(capture)
                                UIAccessibility.post(
                                    notification: .announcement,
                                    argument: String(localized: "Photo removed")
                                )
                            }
                        )
                        .padding(.leading, geo.safeAreaInsets.leading)
                        .padding(.trailing, geo.safeAreaInsets.trailing)
                    }

                    // Zoom dial or zoom pill
                    if showZoomDial {
                        ZoomDialView(
                            currentZoom: $cameraService.currentZoom,
                            minZoom: cameraService.minZoom,
                            maxZoom: min(cameraService.maxZoom, 10.0),
                            onZoomChanged: { newZoom in
                                cameraService.setZoom(newZoom)
                                pinchBaseZoom = newZoom
                            },
                            onDismiss: {
                                withAnimation(.easeOut(duration: 0.2)) {
                                    showZoomDial = false
                                }
                            }
                        )
                        .padding(.bottom, 12)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    } else {
                        CameraZoomPill(zoomLabel: zoomLabel, isZoomed: cameraService.currentZoom > 1.01) {
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                showZoomDial = true
                            }
                        }
                        .padding(.bottom, 12)
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }

                    // Bottom controls: Library | Capture (with count badge) | Camera flip (B3)
                    HStack(spacing: 32) {
                        CameraHUDIconButton(
                            systemImage: AppIcons.photoOnRectangle,
                            label: "Choose photos from library",
                            textStyle: .title2,
                            baseDiameter: 50
                        ) {
                            showLibraryPicker = true
                        }
                        .accessibilityHint("Opens the photo library.")

                        // Capture button with count badge
                        ZStack(alignment: .topTrailing) {
                            Button(action: capturePhoto) {
                                ZStack {
                                    Circle()
                                        .fill(Color.white)
                                        .frame(width: 70, height: 70)
                                    Circle()
                                        .stroke(Color.white, lineWidth: 3)
                                        .frame(width: 82, height: 82)
                                }
                            }
                            .accessibilityLabel("Take photo")
                            .accessibilityValue(captureCountAccessibilityValue)
                            .accessibilityHint("Takes one photo and adds it to the capture session.")
                            .accessibilityShowsLargeContentViewer {
                                Label("Take photo", systemImage: AppIcons.cameraFill)
                            }
                            .disabled(session.isCaptureDisabled || session.sessionCaptures.count >= photoSelectionLimit || isCaptureInFlight)
                            .opacity(session.isWritingToDisk || isCaptureInFlight ? 0.6 : 1.0)

                            // Photo count badge
                            if !session.sessionCaptures.isEmpty {
                                let isAtLimit = session.sessionCaptures.count >= photoSelectionLimit
                                Text(isAtLimit
                                     ? "\(session.sessionCaptures.count)/\(photoSelectionLimit)"
                                     : "\(session.sessionCaptures.count)")
                                    .font(.caption.bold())
                                    .dynamicTypeSize(...CameraHUD.maxDynamicTypeSize)
                                    .foregroundStyle(Color.white)
                                    .frame(
                                        minWidth: isAtLimit ? countBadgeSize * 2 : countBadgeSize,
                                        minHeight: countBadgeSize
                                    )
                                    .background {
                                        if isAtLimit {
                                            Capsule().fill(Color.brand)
                                        } else {
                                            Circle().fill(Color.brand)
                                        }
                                    }
                                    .offset(x: 6, y: -4)
                                    .accessibilityHidden(true)
                            }
                        }

                        // Front/back camera toggle — next to shutter (B3)
                        CameraHUDIconButton(
                            systemImage: AppIcons.arrowTriangle2CirclepathCamera,
                            label: "Switch camera",
                            textStyle: .title2,
                            baseDiameter: 50
                        ) {
                            cameraService.switchCamera()
                        }
                        .accessibilityHint("Switches between the front and rear cameras.")
                    }
                    .padding(.bottom, geo.safeAreaInsets.bottom + 20)
                }
            }
            .ignoresSafeArea()
            .coordinateSpace(name: "cameraHUD")
        }
        .alert("Error", isPresented: $showingError) {
            Button("OK", role: .cancel) { }
        } message: {
            Text(errorMessage)
        }
        .sheet(isPresented: $showLibraryPicker) {
            PhotoPickerView(selectionLimit: max(1, photoSelectionLimit)) { [self] photos in
                guard !photos.isEmpty else { return }
                withAnimation(.easeIn(duration: 0.4), completionCriteria: .logicallyComplete) {
                    isTransitioningToForm = true
                } completion: {
                    onLibraryPhotosPicked?(photos)
                }
            }
        }
        .task {
            await setupCamera()
        }
        .onDisappear {
            focusHUDTask?.cancel()
            focusHUDTask = nil
            cameraService.stopSession()
            locationManager.stopTracking()
        }
        .onChange(of: cameraService.capturedImage) { _, newValue in
            if let image = newValue {
                // B1: Pass raw photo data so it writes to disk with full EXIF intact
                session.handleCapturedPhoto(
                    image,
                    rawData: cameraService.capturedPhotoData,
                    location: locationManager.location
                )
                isCaptureInFlight = false
                // Clear so cameraService is ready for the next shot.
                cameraService.capturedImage = nil
                cameraService.capturedPhotoData = nil
                UIAccessibility.post(
                    notification: .announcement,
                    argument: "Photo captured. \(session.sessionCaptures.count) of \(photoSelectionLimit) photos."
                )
            }
        }
        .onChange(of: cameraService.errorMessage) { _, newValue in
            if let error = newValue {
                isCaptureInFlight = false
                errorMessage = error
                showingError = true
            }
        }
    }

    private var flashModeAccessibilityValue: String {
        switch cameraService.flashMode {
        case .auto: "Auto"
        case .on: "On"
        case .off: "Off"
        @unknown default: "Off"
        }
    }

    // MARK: - Zoom Label

    private var captureCountAccessibilityValue: String {
        let count = session.sessionCaptures.count
        return "\(count) of \(photoSelectionLimit) photos"
    }

    private var countBadgeSize: CGFloat {
        CameraHUD.scaled(22, relativeTo: .caption, at: dynamicTypeSize)
    }

    private var zoomLabel: String {
        let z = cameraService.currentZoom
        if z < 10 {
            return String(format: "%.1f", z)
        }
        return String(format: "%.0f", z)
    }

    // MARK: - Tap to Focus

    private func handleTapToFocus(at point: CGPoint, in size: CGSize) {
        // Dismiss zoom dial if open
        if showZoomDial {
            withAnimation(.easeOut(duration: 0.2)) {
                showZoomDial = false
            }
        }

        // Set focus point on camera
        cameraService.focusAt(point: point, in: size)

        // Show focus square
        focusPoint = point
        showFocusSquare = true
        isFocusActive = true
        showExposureSlider = true

        restartFocusHUDTimeout()
    }

    private func handleExposureDragStateChanged(_ isDragging: Bool) {
        if isDragging {
            focusHUDTask?.cancel()
            focusHUDTask = nil
        } else {
            restartFocusHUDTimeout()
        }
    }

    private func restartFocusHUDTimeout() {
        focusHUDTask?.cancel()
        focusHUDTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .seconds(2))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) {
                isFocusActive = false
                showExposureSlider = false
            }
        }
    }

    private func exposureSliderPosition(for point: CGPoint, in geometry: GeometryProxy) -> CGPoint {
        let canvasSize = fullCanvasSize(in: geometry)
        let sliderWidth = exposureSliderFrameWidth(in: geometry)
        let sliderHeight = exposureSliderFrameHeight(in: geometry)
        let halfWidth = sliderWidth / 2
        let halfHeight = sliderHeight / 2

        let availableWidth = canvasSize.width
            - geometry.safeAreaInsets.trailing
            - geometry.safeAreaInsets.leading
        let minX: CGFloat
        let maxX: CGFloat
        if availableWidth >= sliderWidth {
            minX = geometry.safeAreaInsets.leading + halfWidth
            maxX = canvasSize.width - geometry.safeAreaInsets.trailing - halfWidth
        } else {
            minX = canvasSize.width / 2
            maxX = minX
        }
        let focusSquareHalfWidth: CGFloat = 35
        let sliderSeparation: CGFloat = 3
        let centerOffset = focusSquareHalfWidth + halfWidth + sliderSeparation
        let rightX = point.x + centerOffset
        let leftX = point.x - centerOffset
        let rightFits = rightX >= minX && rightX <= maxX
        let leftFits = leftX >= minX && leftX <= maxX
        let sliderCenterX = rightFits
            ? rightX
            : leftFits
                ? leftX
                : min(max(rightX, minX), maxX)

        let fullMinY = geometry.safeAreaInsets.top + halfHeight
        let fullMaxY = canvasSize.height - geometry.safeAreaInsets.bottom - halfHeight
        let topHUDHeight: CGFloat = 72 + (session.sessionCaptures.isEmpty ? 0 : 52)
        let bottomHUDHeight: CGFloat = 170 + (session.sessionCaptures.isEmpty ? 0 : 72)
        let hudMinY = geometry.safeAreaInsets.top + topHUDHeight + halfHeight
        let hudMaxY = canvasSize.height - geometry.safeAreaInsets.bottom - bottomHUDHeight - halfHeight
        let canAvoidHUDs = hudMinY <= hudMaxY
        let canFitVisibleArea = fullMinY <= fullMaxY
        let minY = canAvoidHUDs ? hudMinY : canFitVisibleArea ? fullMinY : canvasSize.height / 2
        let maxY = canAvoidHUDs ? hudMaxY : canFitVisibleArea ? fullMaxY : minY
        let sliderCenterY = min(max(point.y, minY), maxY)

        return CGPoint(x: sliderCenterX, y: sliderCenterY)
    }

    private func exposureSliderFrameWidth(in geometry: GeometryProxy) -> CGFloat {
        let canvasSize = fullCanvasSize(in: geometry)
        let availableWidth = canvasSize.width
            - geometry.safeAreaInsets.leading
            - geometry.safeAreaInsets.trailing
        return min(44, max(1, availableWidth))
    }

    private func exposureSliderFrameHeight(in geometry: GeometryProxy) -> CGFloat {
        let canvasSize = fullCanvasSize(in: geometry)
        let availableHeight = canvasSize.height
            - geometry.safeAreaInsets.top
            - geometry.safeAreaInsets.bottom
        return min(180, max(0, availableHeight))
    }

    private func fullCanvasSize(in geometry: GeometryProxy) -> CGSize {
        CGSize(
            width: geometry.size.width
                + geometry.safeAreaInsets.leading
                + geometry.safeAreaInsets.trailing,
            height: geometry.size.height
                + geometry.safeAreaInsets.top
                + geometry.safeAreaInsets.bottom
        )
    }

    // MARK: - Camera Setup & Capture

    private func setupCamera() async {
        await cameraService.requestPermission()

        guard !Task.isCancelled else { return }
        guard cameraService.isAuthorized else { return }

        do {
            try await cameraService.setupSession()
            guard !Task.isCancelled else { return }
            cameraService.startSession()
        } catch {
            guard !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
            showingError = true
        }

        guard !Task.isCancelled else { return }
        locationManager.startTracking()
        if locationManager.authorizationStatus == .notDetermined {
            locationManager.requestPermission()
        }
    }

    private func capturePhoto() {
        guard !session.isCaptureDisabled, session.sessionCaptures.count < photoSelectionLimit,
              !isCaptureInFlight else { return }
        isCaptureInFlight = true
        cameraService.errorMessage = nil
        cameraService.capturePhoto()
    }

    /// Finish the session — hand captures to callback and dismiss.
    private func finishSession() {
        guard !isCaptureInFlight, !session.isWritingToDisk else { return }
        guard !session.sessionCaptures.isEmpty else {
            dismiss()
            return
        }
        onSessionComplete?(session.sessionCaptures)
        dismiss()
    }

    /// Clean up temp files for any captures not handed off.
    /// Forwards to `CameraSessionViewModel` so existing call-sites (ContentView) keep working.
    static func cleanupTempFiles() {
        CameraSessionViewModel.cleanupTempFiles()
    }
}

// MARK: - Preview

#Preview {
    CameraView()
}
