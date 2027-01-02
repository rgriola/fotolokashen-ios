import CryptoKit
import Foundation
import OSLog
import SwiftData

@Model
final class SavedLocationSnapshot {
    @Attribute(.unique) var ownerId: Int
    var data: Data
    var updatedAt: Date
    var credentialDigest: String?

    init(ownerId: Int, data: Data) {
        self.ownerId = ownerId
        self.data = data
        updatedAt = Date()
    }
}

/// Full server projections, separate from the legacy lossy sync models.
@MainActor
final class SavedLocationCache {
    static let shared = SavedLocationCache(
        directory: URL.applicationSupportDirectory.appending(path: "SavedLocations")
    )
    private let container: ModelContainer?
    private var openingError: Error?
    private let refreshToken: () throws -> String?

    init(directory: URL, refreshToken: @escaping () throws -> String? = { try KeychainService.shared.getRefreshToken() }) {
        self.refreshToken = refreshToken
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var directory = directory
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try directory.setResourceValues(values)
            let schema = Schema([SavedLocationSnapshot.self])
            let configuration = ModelConfiguration(schema: schema, url: directory.appending(path: "saved.store"))
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            container = nil
            openingError = error
            Log.persistence.error("Unable to open saved-location cache")
        }
    }

    private func context() throws -> ModelContext {
        if let openingError { throw openingError }
        guard let container else { throw CocoaError(.fileReadUnknown) }
        return container.mainContext
    }

    private func record(ownerId: Int, context: ModelContext) throws -> SavedLocationSnapshot? {
        let descriptor = FetchDescriptor<SavedLocationSnapshot>(
            predicate: #Predicate { $0.ownerId == ownerId }
        )
        return try context.fetch(descriptor).first
    }

    func load(ownerId: Int) throws -> (locations: [Location], updatedAt: Date)? {
        let context = try context()
        guard let record = try record(ownerId: ownerId, context: context) else { return nil }
        return (try JSONDecoder().decode([Location].self, from: record.data), record.updatedAt)
    }

    func save(_ locations: [Location], ownerId: Int) throws {
        let context = try context()
        let data = try JSONEncoder().encode(locations)
        let digest = try refreshToken().map(Self.digest)
        if let record = try record(ownerId: ownerId, context: context) {
            record.data = data
            record.updatedAt = Date()
            record.credentialDigest = digest
        } else {
            let record = SavedLocationSnapshot(ownerId: ownerId, data: data)
            record.credentialDigest = digest
            context.insert(record)
        }
        try context.save()
    }

    /// Only local reading is admitted; this never authenticates API work.
    func offlineOwner() throws -> Int? {
        guard let token = try refreshToken() else { return nil }
        let digest = Self.digest(token)
        let context = try context()
        let matches = try context.fetch(FetchDescriptor<SavedLocationSnapshot>(
            predicate: #Predicate { $0.credentialDigest == digest }
        ))
        return matches.count == 1 ? matches.first?.ownerId : nil
    }

    private static func digest(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    func delete(ownerId: Int) throws {
        let context = try context()
        if let record = try record(ownerId: ownerId, context: context) {
            context.delete(record)
            try context.save()
        }
    }
}
