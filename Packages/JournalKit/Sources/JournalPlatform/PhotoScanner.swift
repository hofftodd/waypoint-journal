import Foundation
import Photos
import Vision
import CoreGraphics
#if os(macOS)
import AppKit
#else
import UIKit
#endif
import JournalCore

/// Reads a day's photos from the library and scores them with Vision, on device
/// (docs/plan.md, Intelligence → Photo suggestions). Ranking happens in JournalCore.
public actor PhotoScanner {
    public init() {}

    public static func requestAccess() async -> Bool {
        let status = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        return status == .authorized || status == .limited
    }

    /// Where each photo in `interval` was taken (nil for none), without loading any images.
    public static func locations(in interval: DateInterval) -> [Coordinate?] {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized
                || PHPhotoLibrary.authorizationStatus(for: .readWrite) == .limited else { return [] }
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@ AND mediaType == %d",
                                        interval.start as NSDate, interval.end as NSDate, PHAssetMediaType.image.rawValue)
        options.fetchLimit = 400
        var out: [Coordinate?] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            out.append(asset.location.map { Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) })
        }
        return out
    }

    /// Candidates taken during `interval`, oldest first, with Vision scores and labels.
    public func candidates(in interval: DateInterval, limit: Int = 400) async -> [PhotoCandidate] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "creationDate >= %@ AND creationDate < %@ AND mediaType == %d",
                                        interval.start as NSDate, interval.end as NSDate, PHAssetMediaType.image.rawValue)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.fetchLimit = limit
        let result = PHAsset.fetchAssets(with: options)
        var assets: [PHAsset] = []
        result.enumerateObjects { asset, _, _ in assets.append(asset) }

        var out: [PhotoCandidate] = []
        var previousPrint: FeaturePrintObservation?
        for asset in assets {
            let isScreenshot = asset.mediaSubtypes.contains(.photoScreenshot)
            var candidate = PhotoCandidate(
                id: asset.localIdentifier,
                takenAt: asset.creationDate ?? interval.start,
                coordinate: asset.location.map { Coordinate(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude) },
                aesthetics: 0,
                isScreenshot: isScreenshot,
                isFavorite: asset.isFavorite
            )
            if !isScreenshot, let image = await Self.cgImage(for: asset, edge: 512) {
                if let a = try? await CalculateImageAestheticsScoresRequest().perform(on: image) {
                    candidate.aesthetics = Double(a.overallScore)
                    candidate.isUtility = a.isUtility
                }
                candidate.faceCount = (try? await DetectFaceRectanglesRequest().perform(on: image))?.count ?? 0
                if let labels = try? await ClassifyImageRequest().perform(on: image) {
                    candidate.labels = Dictionary(labels.filter { $0.confidence > 0.3 }.prefix(8)
                        .map { ($0.identifier, Double($0.confidence)) }, uniquingKeysWith: max)
                }
                if let print = try? await GenerateImageFeaturePrintRequest().perform(on: image) {
                    if let previousPrint { candidate.distanceToPrevious = try? print.distance(to: previousPrint) }
                    previousPrint = print
                }
            }
            out.append(candidate)
        }
        return out
    }

    /// Full-quality image data for an asset the user accepts (for `PhotoImport`).
    public static func imageData(for localIdentifier: String) async -> Data? {
        guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject else { return nil }
        let options = PHImageRequestOptions()
        options.isNetworkAccessAllowed = true
        options.deliveryMode = .highQualityFormat
        return await withCheckedContinuation { continuation in
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: options) { data, _, _, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func cgImage(for asset: PHAsset, edge: CGFloat) async -> CGImage? {
        let options = PHImageRequestOptions()
        options.deliveryMode = .fastFormat
        options.isNetworkAccessAllowed = false     // score only what's on the device; offline-friendly
        options.resizeMode = .fast
        options.isSynchronous = false
        return await withCheckedContinuation { continuation in
            var resumed = false
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: edge, height: edge),
                                                  contentMode: .aspectFit, options: options) { image, info in
                // Exactly once, whatever comes back. A photo that's only in iCloud arrives as
                // "degraded, no image" with nothing after it; waiting for more hung the draft.
                guard !resumed else { return }
                resumed = true
                #if os(macOS)
                continuation.resume(returning: image?.cgImage(forProposedRect: nil, context: nil, hints: nil))
                #else
                continuation.resume(returning: image?.cgImage)
                #endif
            }
        }
    }
}
