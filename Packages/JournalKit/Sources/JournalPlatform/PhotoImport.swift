import Foundation
import Photos
import JournalStore

/// Turns photo data the user picked into a `JournalPhoto` with both renditions and the
/// cross-device cloud identifier (docs/plan.md, Storage → JournalPhoto).
public enum PhotoImport {
    public static func makePhoto(data: Data, localIdentifier: String?) -> JournalPhoto? {
        guard let thumbnail = ImageResizer.jpeg(from: data, maxEdge: ImageResizer.thumbnailEdge) else { return nil }
        var takenAt: Date?
        var cloudID: String?
        if let localIdentifier {
            takenAt = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil).firstObject?.creationDate
            if case .success(let id)? = PHPhotoLibrary.shared().cloudIdentifierMappings(forLocalIdentifiers: [localIdentifier])[localIdentifier] {
                cloudID = id.archivalStringValue
            }
        }
        let photo = JournalPhoto(localIdentifier: localIdentifier, cloudIdentifier: cloudID, takenAt: takenAt)
        photo.thumbnail = thumbnail
        photo.displayImage = ImageResizer.jpeg(from: data, maxEdge: ImageResizer.displayEdge)
        photo.accepted = true
        return photo
    }
}
