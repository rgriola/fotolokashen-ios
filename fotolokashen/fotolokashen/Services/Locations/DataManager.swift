import Foundation
import Observation
import OSLog
import SwiftData

/// Manages SwiftData persistence and caching
@Observable
@MainActor
final class DataManager {
    
    // MARK: - Singleton
    
    static let shared = DataManager()
    
    // MARK: - Observable Properties
    
    var pendingUploads = 0
    private(set) var storeRecoveryMessage: String?
    
    // MARK: - Properties
    
    let modelContainer: ModelContainer
    let modelContext: ModelContext
    
    // MARK: - Initialization
    
    private init() {
        let schema = Schema([
            CachedLocation.self,
            CachedPhoto.self,
            OfflinePhoto.self
        ])

        let storeURL: URL
        do {
            let applicationSupportURL = try FileManager.default.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )
            storeURL = applicationSupportURL.appendingPathComponent("default.store")
        } catch {
            Log.persistence.fault("Could not locate local store")
            fatalError("Could not locate the SwiftData store")
        }

        let openedStore: StoreOpenResult<ModelContainer>
        do {
            openedStore = try PersistentStoreRecovery.open(
                createStore: {
                    let configuration = ModelConfiguration(
                        "default",
                        schema: schema,
                        url: storeURL
                    )
                    return try ModelContainer(
                        for: schema,
                        configurations: [configuration]
                    )
                },
                quarantineStore: {
                    try PersistentStoreRecovery.quarantineSQLiteStore(at: storeURL)
                }
            )
        } catch {
            // Only ModelContainer creation failures reach recovery. A failed
            // quarantine or a failed second creation is not hidden or retried.
            Log.persistence.fault("Could not create local store after recovery")
            fatalError("Could not create ModelContainer after store recovery")
        }

        modelContainer = openedStore.store
        modelContext = ModelContext(modelContainer)

        if openedStore.quarantinedStoreURL != nil {
            storeRecoveryMessage = """
            The previous local store could not be opened and was preserved on this device in a recovery folder. A fresh local store is now active. Server-backed data can sync again when online, but local-only changes and queued photo uploads may need to be restored or re-added.
            """
            Log.persistence.notice("Local store recovered; previous store quarantined")
        }

        // Update pending uploads count
        Task {
            await updatePendingCount()
        }

        if ConfigLoader.shared.enableDebugLogging {
            dlog("DataManager", "SwiftData initialized successfully")
        }
    }

    init(modelContainer: ModelContainer, initialStoreRecoveryMessage: String? = nil) {
        self.modelContainer = modelContainer
        self.modelContext = ModelContext(modelContainer)
        self.storeRecoveryMessage = initialStoreRecoveryMessage
    }

    func dismissStoreRecoveryNotice() {
        storeRecoveryMessage = nil
    }
    
    // MARK: - Location Operations
    
    /// Fetch all cached locations
    func fetchLocations() throws -> [CachedLocation] {
        let descriptor = FetchDescriptor<CachedLocation>(
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        return try modelContext.fetch(descriptor)
    }
    
    /// Save or update location in cache (does NOT flush to disk — caller decides when to save)
    private func upsertLocation(_ location: Location) throws {
        // Check if already exists
        let locationId = location.id
        let predicate = #Predicate<CachedLocation> { $0.id == locationId }
        let descriptor = FetchDescriptor<CachedLocation>(predicate: predicate)
        let existing = try modelContext.fetch(descriptor).first
        
        if let existing = existing {
            // Update existing
            existing.name = location.name
            existing.placeId = location.placeId ?? existing.placeId
            existing.lat = location.lat
            existing.lng = location.lng
            existing.address = location.address
            existing.type = location.type
            existing.notes = location.notes
            existing.rating = location.rating
            existing.lastSyncedAt = Date()
            existing.isSynced = true
        } else {
            // Insert new
            let cached = CachedLocation.from(location)
            modelContext.insert(cached)
        }
    }

    /// Save or update a single location in cache (flushes immediately)
    func saveLocation(_ location: Location) throws {
        try upsertLocation(location)
        try modelContext.save()
    }
    
    /// Save multiple locations (batch) — single flush at the end
    func saveLocations(_ locations: [Location]) throws {
        for location in locations {
            try upsertLocation(location)
        }
        // One disk write instead of N
        try modelContext.save()
    }
    
    /// Delete location from cache
    func deleteLocation(_ locationId: Int) throws {
        let predicate = #Predicate<CachedLocation> { $0.id == locationId }
        let descriptor = FetchDescriptor<CachedLocation>(predicate: predicate)
        
        if let location = try modelContext.fetch(descriptor).first {
            modelContext.delete(location)
            try modelContext.save()
        }
    }
    
    // MARK: - Photo Operations
    
    /// Fetch photos for a location
    func fetchPhotos(for locationId: Int) throws -> [CachedPhoto] {
        let predicate = #Predicate<CachedPhoto> { $0.locationId == locationId }
        let descriptor = FetchDescriptor<CachedPhoto>(predicate: predicate)
        return try modelContext.fetch(descriptor).filter { !$0.isExpired }
    }
    
    /// Save or update photo in cache
    func savePhoto(_ photo: Photo, locationId: Int) throws {
        let photoId = photo.id
        let predicate = #Predicate<CachedPhoto> { $0.id == photoId }
        let descriptor = FetchDescriptor<CachedPhoto>(predicate: predicate)
        let existing = try modelContext.fetch(descriptor).first
        
        if let existing = existing {
            // Update existing
            existing.imagekitFilePath = photo.imagekitFilePath
            existing.url = photo.url
            existing.thumbnailUrl = photo.thumbnailUrl
            existing.caption = photo.caption
            existing.isPrimary = photo.isPrimary
            existing.lastSyncedAt = Date()
        } else {
            // Insert new
            let cached = CachedPhoto.from(photo, locationId: locationId)
            modelContext.insert(cached)
        }
        
        try modelContext.save()
    }
    
    // MARK: - Offline Photo Queue
    
    /// Queue photo for upload
    func queuePhoto(_ offlinePhoto: OfflinePhoto) throws {
        modelContext.insert(offlinePhoto)
        try modelContext.save()
        Task { await updatePendingCount() }
        
        if ConfigLoader.shared.enableDebugLogging {
            dlog("DataManager", "Photo queued for upload. Queue size: \(pendingUploads)")
        }
    }
    
    /// Fetch all queued photos
    func fetchQueuedPhotos() throws -> [OfflinePhoto] {
        let descriptor = FetchDescriptor<OfflinePhoto>(
            sortBy: [SortDescriptor(\.queuedAt, order: .forward)]
        )
        return try modelContext.fetch(descriptor)
    }

    func saveQueueChanges() throws {
        try modelContext.save()
    }
    
    /// Remove photo from queue after successful upload
    func removeFromQueue(_ photo: OfflinePhoto) throws {
        modelContext.delete(photo)
        try modelContext.save()
        Task { await updatePendingCount() }
        
        if ConfigLoader.shared.enableDebugLogging {
            dlog("DataManager", "Photo removed from queue. Remaining: \(pendingUploads)")
        }
    }
    
    /// Update pending uploads count
    private func updatePendingCount() async {
        do {
            let descriptor = FetchDescriptor<OfflinePhoto>()
            let count = try modelContext.fetchCount(descriptor)
            pendingUploads = count
        } catch {
            if ConfigLoader.shared.enableDebugLogging {
                dlog("DataManager", "Error fetching pending count")
            }
        }
    }
    
    // MARK: - Cache Management
    
    /// Clear all cached data (on logout)
    func clearCache() throws {
        // Delete all locations
        try modelContext.delete(model: CachedLocation.self)
        // Delete all photos
        try modelContext.delete(model: CachedPhoto.self)
        // Keep offline queue for now
        
        try modelContext.save()
        
        if ConfigLoader.shared.enableDebugLogging {
            dlog("DataManager", "Cache cleared")
        }
    }
    
    /// Clear offline photo queue
    func clearQueue() throws {
        try modelContext.delete(model: OfflinePhoto.self)
        try modelContext.save()
        Task { await updatePendingCount() }
        
        if ConfigLoader.shared.enableDebugLogging {
            dlog("DataManager", "Upload queue cleared")
        }
    }
}
