import Foundation

/// Which of a day's stop names are places worth telling a model, searching for or printing.
/// A stop with nothing better is named by its address ("61065 Minaret Cir") or just a
/// postcode ("97760"): a summary once listed both among "the day's places", and research
/// searched the encyclopedia for them.
public enum PlaceNames {
    static let streetWords: Set<String> = [
        "st", "street", "ave", "avenue", "rd", "road", "dr", "drive", "ln", "lane", "cir", "circle", "ct", "court",
        "pl", "place", "blvd", "boulevard", "way", "ter", "terrace", "trl", "trail", "pkwy", "parkway", "hwy", "highway",
        "loop", "crescent", "cres", "close", "sq", "square",
    ]

    /// True for a postcode on its own or a house number and a street.
    public static func isAddress(_ name: String) -> Bool {
        let words = name.lowercased().split(whereSeparator: { $0 == " " || $0 == "," }).map { $0.trimmingCharacters(in: CharacterSet(charactersIn: ".")) }
        guard let first = words.first else { return false }
        func isNumber(_ w: String) -> Bool { !w.isEmpty && w.allSatisfy { $0.isNumber || $0 == "-" } && w.contains(where: \.isNumber) }
        // "97760", "97760-1234", "9810" (New Zealand).
        if words.count == 1 { return isNumber(first) && first.count >= 4 }
        // "61065 Minaret Cir", "12B Frankton Road, Queenstown". Not "7 Mile Creek" or "49 North".
        let houseNumber = first.first?.isNumber == true && first.dropLast().allSatisfy(\.isNumber) && first.count <= 6
        return houseNumber && words.dropFirst().contains { streetWords.contains($0) }
            && !words.dropFirst().contains { ["creek", "river", "lake", "falls", "camp", "campground", "trailhead", "hut"].contains($0) }
    }

    /// The names to use, in order, without addresses or repeats.
    public static func places(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { !isAddress($0) && seen.insert($0.lowercased()).inserted }
    }
}
