//
//  CameraSessionViewModel.swift
//  fotolokashen
//
//  Phase 2a-2: owns the multi-photo capture session for `CameraView`.
//
//  Responsibilities:
//  - Hold the in-flight `[SessionCapture]` (disk-backed, memory stays flat).
//  - Persist captured `UIImage` to a temp directory off the main thread.
//  - Generate a 150×150 thumbnail for the strip UI.
//  - Track `isWritingToDisk` (disables capture button) and `captureFlash` (white overlay).
//  - Provide remove + finish entry points.
//
//  Behavior parity: this class is a 1:1 extraction of the disk-write pipeline that
//  previously lived inline in `CameraView.handleCapturedPhoto(_:)`.
//

import CoreLocation
import Foundation
import Observation
import SwiftUI

@Observable
@MainActor
final class CameraSessionViewModel {

    // MARK: - Observable State

    var sessionCaptures: [SessionCapture] = []
    var isWritingToDisk = false
    var captureFlash = false
    @ObservationIgnored private var captureFlashTask: Task<Void, Never>?

    // MARK: - Constants

    /// Maximum photos per session (disk-backed, memory stays flat).
    static let maxSessionPhotos = ConfigLoader.maxPhotosPerLocation

    // MARK: - Capture Pipeline

    /// Handle a captured photo — write to disk, generate thumbnail, append to session.
    /// - Parameters:
    ///   - image: The captured UIImage (used for thumbnail generation).
    ///   - rawData: Raw photo data from AVCapturePhoto (preserves full EXIF). When provided,
    ///     this is written directly to disk instead of re-encoding the UIImage (B1).
    ///   - location: Device GPS at the moment of capture.
    func handleCapturedPhoto(_ image: UIImage, rawData: Data? = nil, location: CLLocation?) {
        guard !isCaptureDisabled else { return }
        isWritingToDisk = true

        // Flash animation
        captureFlashTask?.cancel()
        withAnimation(.easeIn(duration: 0.05)) { captureFlash = true }
        captureFlashTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .milliseconds(100))
            } catch {
                return
            }
            guard let self else { return }
            withAnimation(.easeOut(duration: 0.15)) { self.captureFlash = false }
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            // Use raw data when available (preserves full EXIF), fall back to JPEG encode
            let jpegData: Data?
            if let rawData {
                jpegData = rawData
            } else {
                jpegData = image.jpegData(compressionQuality: 0.85)
            }

            guard let jpegData else {
                await MainActor.run { [weak self] in self?.isWritingToDisk = false }
                return
            }

            // Write to temp directory
            let filename = "capture_\(UUID().uuidString).jpg"
            let tempDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("fotolokashen_session", isDirectory: true)

            try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
            let fileURL = tempDir.appendingPathComponent(filename)

            do {
                try jpegData.write(to: fileURL)
            } catch {
                #if DEBUG
                dlog("Camera", "Failed to write captured photo to disk")
                #endif
                await MainActor.run { [weak self] in self?.isWritingToDisk = false }
                return
            }

            // Generate small thumbnail (150×150)
            let thumbnailSize = CGSize(width: 150, height: 150)
            let renderer = UIGraphicsImageRenderer(size: thumbnailSize)
            let thumbnail = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: thumbnailSize))
            }

            let capture = SessionCapture(
                fileURL: fileURL,
                thumbnail: thumbnail,
                location: location,
                capturedAt: Date()
            )

            await MainActor.run { [weak self] in
                guard let self else { return }
                self.sessionCaptures.append(capture)
                self.isWritingToDisk = false
                #if DEBUG
                dlog("Camera", "Captured photo saved")
                #endif
            }

        }
    }

    /// Remove a capture and delete its temp file.
    func removeCapture(_ capture: SessionCapture) {
        sessionCaptures.removeAll { $0.id == capture.id }
        try? FileManager.default.removeItem(at: capture.fileURL)
    }

    /// Whether the capture button should be disabled (writing in flight or session full).
    var isCaptureDisabled: Bool {
        isWritingToDisk || sessionCaptures.count >= Self.maxSessionPhotos
    }

    // MARK: - Cleanup

    /// Clean up temp files for any captures not handed off.
    static func cleanupTempFiles() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fotolokashen_session", isDirectory: true)
        try? FileManager.default.removeItem(at: tempDir)
    }
}
