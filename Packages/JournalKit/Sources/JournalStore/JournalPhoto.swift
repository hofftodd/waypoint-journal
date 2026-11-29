import Foundation
import SwiftData

/// A photo chosen (or suggested) for a day. The image stays in the Photos library; we keep
/// identifiers to find it on each device and a small thumbnail so the journal reads well
/// on a device whose library doesn't have it.
@Model
public final class JournalPhoto {
    public var id: UUID = UUID()
    /// `PHAsset.localIdentifier`, valid only on the device that made it.
    public var localIdentifier: String?
    /// `PHCloudIdentifier.stringValue`, which maps to the asset on the user's other devices.
    public var cloudIdentifier: String?
    @Attribute(.externalStorage) public var thumbnail: Data?
    public var caption: String = ""
    public var takenAt: Date?
    public var score: Double = 0
    public var suggestionReason: String?
    /// False while it's only a suggestion.
    public var accepted: Bool = false
    public var isCover: Bool = false
    public var order: Int = 0
    public var day: JournalDay?

    public init(localIdentifier: String?, cloudIdentifier: String?, takenAt: Date?) {
        self.localIdentifier = localIdentifier; self.cloudIdentifier = cloudIdentifier; self.takenAt = takenAt
    }
}
