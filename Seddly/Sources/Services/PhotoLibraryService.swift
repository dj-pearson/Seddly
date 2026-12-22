import os
import Photos
import UIKit

/// Reads the Screenshots album. Only identifiers, dates and images leave this
/// type, because `PHAsset` must not cross actors.
enum PhotoLibraryService {
    enum Access: Sendable {
        case notAsked, denied, limited, full

        var canRead: Bool { self == .limited || self == .full }
    }

    static func access() -> Access { access(PHPhotoLibrary.authorizationStatus(for: .readWrite)) }

    static func requestAccess() async -> Access {
        access(await PHPhotoLibrary.requestAuthorization(for: .readWrite))
    }

    private static func access(_ status: PHAuthorizationStatus) -> Access {
        switch status {
        case .authorized: .full
        case .limited: .limited
        case .notDetermined: .notAsked
        case .denied, .restricted: .denied
        @unknown default: .denied
        }
    }

    /// Screenshots taken at or after `date`, oldest first.
    ///
    /// "At", because two screenshots can share a timestamp and the first may
    /// be the one the cursor stopped on. Known ones are filtered by identifier.
    static func screenshots(since date: Date?) async -> [ScanCursor.Item] {
        guard access().canRead else { return [] }
        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        if let date { options.predicate = NSPredicate(format: "creationDate >= %@", date as NSDate) }

        guard let album = PHAssetCollection.fetchAssetCollections(
            with: .smartAlbum, subtype: .smartAlbumScreenshots, options: nil
        ).firstObject else { return [] }

        let assets = PHAsset.fetchAssets(in: album, options: options)
        return (0..<assets.count).map { index in
            let asset = assets.object(at: index)
            return ScanCursor.Item(id: asset.localIdentifier, createdAt: asset.creationDate ?? .distantPast)
        }
    }

    /// Identifiers from `ids` that are still in the library.
    static func existing(among ids: [String]) async -> Set<String> {
        let assets = PHAsset.fetchAssets(withLocalIdentifiers: ids, options: nil)
        return Set((0..<assets.count).map { assets.object(at: $0).localIdentifier })
    }

    /// The image at full size: small text is unreadable once scaled down.
    ///
    /// - Parameter allowsDownload: fetches originals that are only in iCloud.
    static func image(for id: String, allowsDownload: Bool) async throws -> UIImage {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else {
            throw ServiceFailure.photoUnavailable
        }
        let options = PHImageRequestOptions()
        options.deliveryMode = .highQualityFormat
        options.resizeMode = .none
        options.version = .current
        options.isNetworkAccessAllowed = allowsDownload

        return try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<UIImage, any Error>) in
            // Photos may call back more than once; only the first answer counts.
            let pending = OSAllocatedUnfairLock<CheckedContinuation<UIImage, any Error>?>(initialState: continuation)
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: PHImageManagerMaximumSize,
                contentMode: .default,
                options: options
            ) { @Sendable image, info in
                if info?[PHImageResultIsDegradedKey] as? Bool == true { return }
                let isInCloud = info?[PHImageResultIsInCloudKey] as? Bool == true
                let waiting = pending.withLock { value in
                    defer { value = nil }
                    return value
                }
                if let image {
                    waiting?.resume(returning: image)
                } else {
                    waiting?.resume(throwing: isInCloud ? ServiceFailure.offline : ServiceFailure.photoUnavailable)
                }
            }
        }
    }
}
