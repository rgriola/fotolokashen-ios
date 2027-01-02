import Foundation
import Kingfisher

@MainActor
enum OwnerPhotoCache {
    private static var caches: [Int: ImageCache] = [:]

    static func cache(ownerId: Int) -> ImageCache {
        if let existing = caches[ownerId] { return existing }
        let cache = ImageCache(name: "saved-location-photos-\(ownerId)")
        cache.memoryStorage.config.totalCostLimit = 30 * 1024 * 1024
        cache.diskStorage.config.sizeLimit = 200 * 1024 * 1024
        cache.diskStorage.config.expiration = .days(30)
        caches[ownerId] = cache
        return cache
    }

    /// Signatures rotate; transformation parameters remain part of the key.
    nonisolated static func key(_ url: URL) -> String {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return url.absoluteString
        }
        components.queryItems = components.queryItems?.filter { !["ik-s", "ik-t"].contains($0.name) }
        if components.queryItems?.isEmpty == true { components.queryItems = nil }
        return components.string ?? url.absoluteString
    }

    static func source(_ source: Source?, ownerId: Int?) -> Source? {
        guard ownerId != nil, case .network(let resource) = source else { return source }
        return .network(KF.ImageResource(downloadURL: resource.downloadURL, cacheKey: key(resource.downloadURL)))
    }

    static func offlineURL(_ values: [String?], ownerId: Int) -> URL? {
        let cache = cache(ownerId: ownerId)
        return values.compactMap { $0.flatMap(URL.init(string:)) }
            .first { cache.isCached(forKey: key($0)) }
    }

    static func detailSource(_ photo: DetailPhoto, original: Source?, ownerId: Int?) -> Source? {
        if !NetworkMonitor.shared.isConnected, let ownerId {
            return offlineURL(
                [photo.sizes?.full, photo.sizes?.gallery, photo.sizes?.card, photo.thumbnailUrl, photo.url],
                ownerId: ownerId
            ).map { source(.network($0), ownerId: ownerId) } ?? nil
        }
        return source(original, ownerId: ownerId)
    }

    static func delete(ownerId: Int) async {
        KingfisherManager.shared.downloader.cancelAll()
        let cache = cache(ownerId: ownerId)
        cache.clearMemoryCache()
        await cache.clearDiskCache()
        caches.removeValue(forKey: ownerId)
    }
}

extension KFImage {
    @MainActor
    func ownerCache(_ ownerId: Int?) -> KFImage {
        guard let ownerId else { return cacheMemoryOnly() }
        return targetCache(OwnerPhotoCache.cache(ownerId: ownerId))
            .onlyFromCache(!NetworkMonitor.shared.isConnected)
    }
}
