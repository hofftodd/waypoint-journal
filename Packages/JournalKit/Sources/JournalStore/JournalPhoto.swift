import Foundation
import SwiftData

/// A photo chosen (or suggested) for a day, or picked as a trip's featured photo. The image stays in the Photos library; we keep
/// identifiers to find it on each device and a small thumbnail so the journal reads well
/// on a device whose library doesn't have it.
@Model
public final class JournalPhoto {
    public var id: UUID = UUID()
    /// `PHAsset.localIdentifier`, valid only on the device that made it.
    public var localIdentifier: String?
    /// `PHCloudIdentifier.stringValue`, which maps to the asset on the user's other devices.
    public var cloudIdentifier: String?
    /// 600 px long edge, for lists and grids.
    @Attribute(.externalStorage) public var thumbnail: Data?
    /// 2000 px long edge, for featured photos and print. Made when the photo is featured
    /// or accepted.
    @Attribute(.externalStorage) public var displayImage: Data?
    public var caption: String = ""
    public var takenAt: Date?
    public var score: Double = 0
    public var suggestionReason: String?
    /// False while it's only a suggestion. Photos the user adds are accepted.
    public var accepted: Bool = false
    /// Starred by the user: shown larger in reading mode and offered first as featured.
    public var isImportant: Bool = false
    public var order: Int = 0
    public var day: JournalDay?
    /// Days and trips that feature this photo. Usually one; a photo can head a day and its trip.
    @Relationship(deleteRule: .nullify, inverse: \JournalDay.featuredPhoto) public var featuredForDays: [JournalDay]? = []
    @Relationship(deleteRule: .nullify, inverse: \Trip.featuredPhoto) public var featuredForTrips: [Trip]? = []

    public init(localIdentifier: String?, cloudIdentifier: String?, takenAt: Date?) {
        self.localIdentifier = localIdentifier; self.cloudIdentifier = cloudIdentifier; self.takenAt = takenAt
    }
}
