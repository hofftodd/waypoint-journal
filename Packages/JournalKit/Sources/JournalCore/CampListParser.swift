import Foundation

/// Parsers for the camp lists river guides publish (docs/plan.md, Nights → Research
/// wilderness camps). They run before any AI extraction: the formats guides actually use
/// need no model. Two of them are recognised — a mile table (the Forest Service Main
/// Salmon list) and an atlas block per site (the BLM Rogue campsite atlas).
public enum CampListParser {
    /// Every camp listed in `text`, in the order it appears. Lines that fit neither
    /// format are ignored. `utmZone` (with `northernHemisphere`) is what makes the atlas
    /// UTM positions readable; without it those listings have no coordinate.
    public static func parse(_ text: String, sourceURL: URL, utmZone: Int? = nil,
                             northernHemisphere: Bool = true) -> [CampListing] {
        let lines = text.components(separatedBy: "\n")
        var found = tableRows(lines: lines, sourceURL: sourceURL)
        found += atlasBlocks(lines: lines, sourceURL: sourceURL, utmZone: utmZone,
                             northernHemisphere: northernHemisphere)
        // Text order. The two formats never claim the same line, so the position in the
        // combined list only breaks ties, and keeps the sort stable.
        return found.enumerated()
            .sorted { ($0.element.line, $0.offset) < ($1.element.line, $1.offset) }
            .map(\.element.listing)
    }

    // MARK: - Table rows

    /// One camp per line: `<mile> <name> <L|R> <low capacity> <high capacity> <remarks>`.
    /// The mile may be an integer ("10 Otter Beach L 10 0 …"), the name may hold
    /// apostrophes and digits, and the remarks run to the end of the line.
    private static func tableRows(lines: [String], sourceURL: URL) -> [(line: Int, listing: CampListing)] {
        var found: [(line: Int, listing: CampListing)] = []
        for index in lines.indices {
            let tokens = words(lines[index])
            guard tokens.count >= 5, let mile = number(tokens[0]) else { continue }
            // The side is the first bare L or R after the name, which is at least one word.
            guard let sideIndex = (2 ..< tokens.count).first(where: { riverSide(tokens[$0]) != nil }),
                  sideIndex + 3 <= tokens.count,
                  let low = Int(tokens[sideIndex + 1]), let high = Int(tokens[sideIndex + 2])
            else { continue }
            let name = tokens[1 ..< sideIndex].joined(separator: " ")
            let remarks = tokens[(sideIndex + 3)...].joined(separator: " ")
            let capacity = "Capacity \(low) at low water, \(high) at high water."
            found.append((index, CampListing(
                name: name, riverMile: mile, side: riverSide(tokens[sideIndex]),
                description: remarks.isEmpty ? capacity : remarks + " " + capacity,
                sourceURL: sourceURL, quote: lines[index]
            )))
        }
        return found
    }

    // MARK: - Atlas blocks

    /// A block is the site NAME, `LOCATION: UTM N<northing> E<easting>`, the mile line
    /// under its header, the capacity line under its header, and a site description that
    /// continues onto the lines below it.
    private static func atlasBlocks(lines: [String], sourceURL: URL, utmZone: Int?,
                                    northernHemisphere: Bool) -> [(line: Int, listing: CampListing)] {
        var found: [(line: Int, listing: CampListing)] = []
        for start in lines.indices where start > 0 {
            guard let location = utmLocation(lines[start]) else { continue }
            let nameIndex = start - 1
            let name = titleCase(trimmed(lines[nameIndex]))
            guard !name.isEmpty else { continue }

            // The block runs to the next NAME line. Any LOCATION line starts one, so a
            // site printed without the UTM label still ends its neighbour's description.
            var end = lines.count
            for next in (start + 1) ..< lines.count where isNameLine(lines, next) { end = next; break }

            var mile: Double?, side: RiverSide?, access: String?, flow: String?
            var people: String?, tents: String?
            var descriptionLines: [String] = []
            var expectingNumbers = false, describing = false
            var lastLine = start
            for index in (start + 1) ..< end {
                let line = trimmed(lines[index])
                if line.isEmpty || isPageNumber(line) { continue }   // the atlas prints a bare page number per page
                lastLine = index
                if line.hasPrefix("MILE ZONE") { continue }
                if line.hasPrefix("# BOATS") { expectingNumbers = true; continue }
                if expectingNumbers {
                    expectingNumbers = false
                    let numbers = words(line)
                    if numbers.count >= 3 { people = numbers[1]; tents = numbers[2] }
                    continue
                }
                if line.hasPrefix("SITE DESCRIPTION:") {
                    describing = true
                    descriptionLines.append(trimmed(String(line.dropFirst("SITE DESCRIPTION:".count))))
                    continue
                }
                if describing { descriptionLines.append(line); continue }
                if let row = mileLine(line) {
                    mile = row.mile; side = row.side; access = row.access; flow = row.flow
                }
            }

            var facts: [String] = []
            if let people, let tents { facts.append("Up to \(people) people, \(tents) tents") }
            if let flow { facts.append("flows \(flow) cfs") }
            if let access { facts.append("trail access \(access)") }
            var description = descriptionLines.joined(separator: " ")
            if !facts.isEmpty {
                let sentence = facts.joined(separator: "; ") + "."
                description = description.isEmpty ? sentence : description + " " + sentence
            }

            let coordinate = utmZone.map {
                UTM.coordinate(zone: $0, northernHemisphere: northernHemisphere,
                               easting: location.easting, northing: location.northing)
            }
            found.append((nameIndex, CampListing(
                name: name, riverMile: mile, coordinate: coordinate, side: side,
                description: description, sourceURL: sourceURL,
                quote: lines[nameIndex ... lastLine].joined(separator: "\n")
            )))
        }
        return found
    }

    /// `LOCATION: UTM N4722071 E0449765`, or the same without the "UTM" label (the atlas
    /// prints a few that way). The easting sometimes loses its leading zero ("E449314").
    private static func utmLocation(_ line: String) -> (northing: Double, easting: Double)? {
        var tokens = words(line)
        guard tokens.first == "LOCATION:" else { return nil }
        tokens.removeFirst()
        if tokens.first == "UTM" { tokens.removeFirst() }
        guard tokens.count >= 2, tokens[0].first == "N", tokens[1].first == "E",
              let northing = number(String(tokens[0].dropFirst())),
              let easting = number(String(tokens[1].dropFirst()))
        else { return nil }
        return (northing, easting)
    }

    /// `1.7R 1 YES 1200-4000`, `2.09 R 1 YES 1200-4000` or `.71R 1 YES …`: the mile, with
    /// the bank against it or standing after it, then zone, trail access and flow range.
    private static func mileLine(_ line: String) -> (mile: Double, side: RiverSide, access: String?, flow: String?)? {
        let tokens = words(line)
        guard tokens.count >= 2 else { return nil }
        var mileToken = tokens[0], sideToken: String?, pastSide = 1
        if let last = mileToken.last, riverSide(String(last)) != nil {
            sideToken = String(last)
            mileToken = String(mileToken.dropLast())
        } else if tokens.count >= 3, riverSide(tokens[1]) != nil {
            sideToken = tokens[1]
            pastSide = 2
        }
        guard let side = riverSide(sideToken), let mile = number(mileToken) else { return nil }
        // Past the mile and the bank: zone, trail access, flow range.
        let rest = Array(tokens[pastSide...])
        return (mile, side, rest.count > 1 ? trailAccess(rest[1]) : nil,
                rest.count > 2 ? rest[2...].joined(separator: " ") : nil)
    }

    // MARK: - Bits and pieces

    private static func trimmed(_ line: String) -> String {
        line.trimmingCharacters(in: .whitespaces)
    }

    private static func words(_ line: String) -> [String] {
        line.split(whereSeparator: { $0.isWhitespace }).map(String.init)
    }

    /// A line that is only a page number, from the middle of the atlas PDF.
    private static func isPageNumber(_ line: String) -> Bool {
        !line.isEmpty && line.allSatisfy(\.isNumber)
    }

    private static func isNameLine(_ lines: [String], _ index: Int) -> Bool {
        index + 1 < lines.count && trimmed(lines[index + 1]).hasPrefix("LOCATION:")
    }

    private static func riverSide(_ token: String?) -> RiverSide? {
        switch token?.uppercased() {
        case "L": return .left
        case "R": return .right
        default: return nil
        }
    }

    private static func trailAccess(_ token: String) -> String? {
        switch token.lowercased() {
        case "yes": return "yes"
        case "no": return "no"
        default: return nil
        }
    }

    /// A plain number. `Double` on its own would also read "inf", so a digit has to be in there.
    private static func number(_ token: String) -> Double? {
        token.contains(where: \.isNumber) ? Double(token) : nil
    }

    /// "RAINIE FALLS RIGHT" → "Rainie Falls Right". Guides print camp names in caps;
    /// hyphens start a word, apostrophes do not.
    private static func titleCase(_ name: String) -> String {
        var result = ""
        var atWordStart = true
        for character in name {
            if character == "'" {
                result.append(character)
                continue
            }
            if character.isLetter || character.isNumber {
                result.append(atWordStart ? character.uppercased() : character.lowercased())
                atWordStart = false
            } else {
                result.append(character)
                atWordStart = true
            }
        }
        return result
    }
}
