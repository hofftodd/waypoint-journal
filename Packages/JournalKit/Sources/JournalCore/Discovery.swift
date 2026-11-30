import Foundation

/// Whether a discovered fact describes the day itself or the place in general.
public enum FactScope: String, Codable, Sendable {
    /// Conditions on the day: tide times, water temperature that morning, a hatch report.
    case day
    /// True of the place on any day: species present, regulations, history, best season.
    case place
}

public enum FactStatus: String, Codable, Sendable { case suggested, accepted, dismissed }

/// A fact the research pipeline found and verified against its page.
public struct DiscoveredFact: Codable, Hashable, Sendable, Identifiable {
    public var id: UUID
    public var label: String            // "Low tide"
    public var value: String            // "06:42, 0.3 m"
    /// Numeric value in SI units when the fact maps to a numeric field.
    public var number: Double?
    public var unit: UnitKind?
    public var scope: FactScope
    /// The catalog or extra field this fact fills, if any.
    public var fieldID: String?
    public var sourceURL: URL
    public var sourceTitle: String
    /// Text from the page that supports the fact. Verified to appear on the page.
    public var quote: String
    public var status: FactStatus
    public var foundAt: Date

    public init(id: UUID = UUID(), label: String, value: String, number: Double? = nil, unit: UnitKind? = nil,
                scope: FactScope, fieldID: String? = nil, sourceURL: URL, sourceTitle: String, quote: String,
                status: FactStatus = .suggested, foundAt: Date = .now) {
        self.id = id; self.label = label; self.value = value; self.number = number; self.unit = unit
        self.scope = scope; self.fieldID = fieldID; self.sourceURL = sourceURL; self.sourceTitle = sourceTitle
        self.quote = quote; self.status = status; self.foundAt = foundAt
    }
}

/// A page of fetched text, the unit the extract and verify steps work on.
public struct SourceDocument: Codable, Hashable, Sendable {
    public var url: URL
    public var title: String
    public var text: String
    public init(url: URL, title: String, text: String) { self.url = url; self.title = title; self.text = text }
}

/// What the model proposes from one chunk, before verification.
public struct CandidateFact: Codable, Hashable, Sendable {
    public var label: String
    public var value: String
    public var number: Double?
    public var unit: UnitKind?
    public var scope: FactScope
    public var fieldID: String?
    public var quote: String
    /// For day-scoped facts: the date the page says the value applies to, if it says.
    public var appliesTo: Date?

    public init(label: String, value: String, number: Double? = nil, unit: UnitKind? = nil, scope: FactScope,
                fieldID: String? = nil, quote: String, appliesTo: Date? = nil) {
        self.label = label; self.value = value; self.number = number; self.unit = unit; self.scope = scope
        self.fieldID = fieldID; self.quote = quote; self.appliesTo = appliesTo
    }
}

/// A search hit (Wikipedia, Wikivoyage, SearXNG, Brave, OSM feature page).
public struct SearchResult: Codable, Hashable, Sendable {
    public var title: String
    public var url: URL
    public var snippet: String
    public var providerID: String
    public init(title: String, url: URL, snippet: String, providerID: String) {
        self.title = title; self.url = url; self.snippet = snippet; self.providerID = providerID
    }
}

/// A named feature near the user, from OpenStreetMap (a river, reef, peak, piste, hut...).
public struct NearbyFeature: Codable, Hashable, Sendable {
    public var name: String
    /// OSM main tag as "key=value", e.g. "waterway=river", "natural=reef", "piste:type=downhill".
    public var kind: String
    public var coordinate: Coordinate?
    public var distanceMetres: Double?
    public var wikipedia: String?
    public init(name: String, kind: String, coordinate: Coordinate? = nil, distanceMetres: Double? = nil, wikipedia: String? = nil) {
        self.name = name; self.kind = kind; self.coordinate = coordinate; self.distanceMetres = distanceMetres; self.wikipedia = wikipedia
    }
}

public protocol SearchProvider: Sendable {
    var id: String { get }
    func search(_ query: String, near: Coordinate?, limit: Int) async throws -> [SearchResult]
}

public protocol FeatureProvider: Sendable {
    func features(near c: Coordinate, within metres: Double) async throws -> [NearbyFeature]
}
