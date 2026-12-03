import CoreLocation
import Foundation
import Observation
import OSLog
import UIKit

/// Manages synchronization between local cache and backend API
@Observable
@MainActor
final class SyncService {
    
    // MARK: - Singleton
    
    static let shared = SyncService()
    
    // MARK: - Observable Properties
    
    var isSyncing = false
    var progress = 0.0
    var lastSyncDate: Date?
    private(set) var credentialAccessError: String?
    
    // MARK: - Properties
    
    private let dataManager = DataManager.shared
    private let networkMonitor = NetworkMonitor.shared
    private let locationService = LocationService()
    private let photoUploadService = PhotoUploadService()
    private let config = ConfigLoader.shared
    private var syncRequestedWhileSyncing = false
    private var deferredRetryTask: Task<Void, Never>?
    private var scheduledRetryAt: Date?
    
    // MARK: - Initialization
    
    private init() {
        // Start observing network changes
        setupNetworkObserver()
    }
    
    // MARK: - Network Observer
    
    private func setupNetworkObserver() {
        // Sync when network becomes available
        Task {
            for await _ in NotificationCenter.default.notifications(named: .networkConnected) {
                if networkMonitor.isConnected {
                    await syncAll()
                }
            }
        }
    }
    
    // MARK: - Public Sync Methods
    
    // REVIEW: No exponential backoff on photo upload retries — all 3 retries fire immediately.
    // Consider adding delay between retries (e.g., 1s, 3s, 9s) to handle transient network issues.
    
    /// Sync all data (locations download + photos upload)
    func syncAll() async {
        guard networkMonitor.isConnected else {
            if config.enableDebugLogging {
                dlog("Sync", "Skipping sync - offline")
            }
            return
        }
        
        // Don't attempt sync if not authenticated — API calls will just fail with 401
        let hasAccessToken: Bool
        do {
            hasAccessToken = try KeychainService.shared.getAccessToken() != nil
        } catch {
            credentialAccessError = "Unable to access saved credentials. Synchronization was stopped."
            return
        }
        guard hasAccessToken else {
            if config.enableDebugLogging {
                dlog("Sync", "Skipping sync - no auth token")
            }
            return
        }
        
        guard !isSyncing else {
            syncRequestedWhileSyncing = true
            if config.enableDebugLogging {
                dlog("Sync", "Already syncing")
            }
            return
        }
        
        isSyncing = true
        progress = 0.0
        
        if config.enableDebugLogging {
            dlog("Sync", "Starting full sync...")
        }
        
        // Step 1: Download locations from API
        await syncLocationsFromAPI()
        progress = 0.5
        
        // Step 2: Upload queued photos
        await syncPhotosToAPI()
        progress = 1.0
        
        lastSyncDate = Date()
        
        if config.enableDebugLogging {
            dlog("Sync", "Full sync complete")
        }
        
        isSyncing = false
        if syncRequestedWhileSyncing {
            syncRequestedWhileSyncing = false
            Task {
                await syncAll()
            }
        }
    }
    
    /// Sync locations from API to local cache
    func syncLocationsFromAPI() async {
        guard networkMonitor.isConnected else { return }

        do {
            try await LocationRepository.shared.syncLocations {
                try await locationService.fetchLocations()
            } cache: {
                try dataManager.saveLocations($0)
            }
        } catch {
            Log.locations.error("Location sync failed; failure=\(Log.failure(error).rawValue, privacy: .public)")
        }
    }
    
    /// Upload queued photos to API
    func syncPhotosToAPI() async {
        guard networkMonitor.isConnected else { return }
        
        do {
            let queuedPhotos = try dataManager.fetchQueuedPhotos()
            
            if queuedPhotos.isEmpty {
                if config.enableDebugLogging {
                    dlog("Sync", "No photos to upload")
                }
                return
            }
            
            if config.enableDebugLogging {
                dlog("Sync", "Uploading \(queuedPhotos.count) queued photos...")
            }
            
            var uploadedCount = 0
            var failedCount = 0
            
            for (index, offlinePhoto) in queuedPhotos.enumerated() {
                guard networkMonitor.isConnected, !Task.isCancelled else {
                    break
                }

                // Skip if exceeded retry limit
                guard offlinePhoto.shouldRetry else {
                    if config.enableDebugLogging {
                        dlog("Sync", "Skipping photo - exceeded retry limit")
                    }
                    failedCount += 1
                    continue
                }
                guard offlinePhoto.isEligible(for: Date()) else {
                    if let retryNotBefore = offlinePhoto.retryNotBefore {
                        scheduleDeferredPhotoRetry(at: retryNotBefore)
                    }
                    continue
                }
                
                do {
                    // Create UIImage from data
                    guard let image = UIImage(data: offlinePhoto.imageData) else {
                        throw PhotoUploadError.compressionFailed
                    }
                    
                    // Create CLLocation if GPS data available
                    var location: CLLocation?
                    if let lat = offlinePhoto.gpsLatitude,
                       let lon = offlinePhoto.gpsLongitude {
                        location = CLLocation(latitude: lat, longitude: lon)
                    }
                    
                    // Upload photo
                    let _ = try await photoUploadService.uploadPhoto(
                        image: image,
                        locationId: offlinePhoto.locationId,
                        location: location,
                        caption: offlinePhoto.caption
                    )
                    
                    // Remove from queue on success
                    try dataManager.removeFromQueue(offlinePhoto)
                    uploadedCount += 1
                    
                    if config.enableDebugLogging {
                        dlog("Sync", "Uploaded photo \(index + 1)/\(queuedPhotos.count)")
                    }
                    
                } catch {
                    if Task.isCancelled ||
                        error is CancellationError ||
                        (error as? URLError)?.code == .cancelled {
                        break
                    }

                    if let apiError = error as? APIError,
                       case .rateLimited(let retryNotBefore) = apiError {
                        offlinePhoto.deferRetry(
                            until: retryNotBefore,
                            message: error.localizedDescription
                        )
                        scheduleDeferredPhotoRetry(at: retryNotBefore)
                    } else {
                        offlinePhoto.markRetried()
                        offlinePhoto.setError(error.localizedDescription)
                    }

                    do {
                        try dataManager.saveQueueChanges()
                    } catch {
                        Log.persistence.error("Failed to persist queued photo retry state")
                    }
                    failedCount += 1
                    
                    if config.enableDebugLogging {
                        dlog("Sync", "Failed to upload photo")
                        dlog("Sync", "Retry count: \(offlinePhoto.retryCount)/3")
                    }
                }

            }
            
            if config.enableDebugLogging {
                dlog("Sync", "Photo upload complete: \(uploadedCount) succeeded, \(failedCount) failed")
            }
            
        } catch {
            if config.enableDebugLogging {
                dlog("Sync", "Photo sync failed")
            }
            // Error already logged, don't rethrow
        }
    }

    private func scheduleDeferredPhotoRetry(at date: Date) {
        if let scheduledRetryAt, scheduledRetryAt <= date {
            return
        }

        deferredRetryTask?.cancel()
        scheduledRetryAt = date
        deferredRetryTask = Task {
            let delay = min(7 * 24 * 60 * 60, max(0, date.timeIntervalSinceNow))
            let nanoseconds = UInt64(delay * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)

            guard !Task.isCancelled else { return }
            scheduledRetryAt = nil
            deferredRetryTask = nil
            await syncAll()
        }
    }
    
    /// Force refresh locations (pull-to-refresh)
    func refreshLocations() async {
        await syncLocationsFromAPI()
    }
}
