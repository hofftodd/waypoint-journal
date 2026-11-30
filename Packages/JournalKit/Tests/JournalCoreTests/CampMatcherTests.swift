import Foundation
import Testing
@testable import JournalCore

struct CampMatcherTests {
    private typealias Night = CampMatcher.Night

    private let url = URL(string: "https://example.org")!
    private let putIn = Coordinate(latitude: 45, longitude: 0)

    /// A camp list entry. 1° latitude ≈ 111,195 m, so `metresNorthOfPutIn` puts its
    /// coordinate that far above the put-in; `mile` is the guide's own number.
    private func camp(_ name: String, mile: Double? = nil, kilometres: Bool = false,
                      metresNorthOfPutIn: Double? = nil, side: RiverSide? = nil) -> CampListing {
        CampListing(name: name, riverMile: mile, milesAreKilometres: kilometres,
                    coordinate: metresNorthOfPutIn.map { Coordinate(latitude: 45 + $0 / 111_195, longitude: 0) },
                    side: side, description: "Sand bar, shade early.",
                    sourceURL: url, quote: "\(name) as printed in the guide")
    }

    /// Nights 0…n in trip order, each at its distance from the put-in, all fixes at the
    /// put-in itself so only the mile pass has anything to work with.
    private func nights(_ distances: [Double?]) -> [Night] {
        distances.enumerated().map {
            Night(index: $0.offset, coordinate: putIn, distanceFromPutInMetres: $0.element)
        }
    }

    /// The Main Salmon-style list the mile tests use: eight camps, no coordinates.
    private var guideList: [CampListing] {
        let miles: [Double] = [4.0, 9.5, 12.0, 17.5, 20.0, 27.0, 33.0, 50.0]
        return miles.map { camp("Mile \($0)", mile: $0, side: .right) }
    }

    /// Eleven fixes going north 1 km (1000/111,195° of latitude) every 1000 s: 1 m/s, a slow float.
    private func riverRun(count: Int = 11) -> [TrackPoint] {
        let start = Date(timeIntervalSinceReferenceDate: 0)
        return (0 ..< count).map {
            TrackPoint(time: start.addingTimeInterval(Double($0) * 1000),
                       coordinate: Coordinate(latitude: 45 + Double($0) * 1_000 / 111_195, longitude: 0))
        }
    }

    @Test func nightSittingOnAListedCoordinateMatches() {
        let night = Night(index: 0, coordinate: putIn)
        let bar = camp("Gravel Bar", metresNorthOfPutIn: 250)
        let beyond = camp("Beyond Bar", metresNorthOfPutIn: 400)

        // The nearer of the two, and the 400 m one is out on its own: 300 m is the limit,
        // and with no river mile on it there is nothing else to go on.
        #expect(CampMatcher.match(nights: [night], listings: [beyond, bar])[0]?.name == "Gravel Bar")
        #expect(CampMatcher.match(nights: [night], listings: [beyond]).isEmpty)
    }

    @Test func oneOffsetAlignsEveryNightOfTheTrip() {
        // The guide's mile 0 is 2 miles (3219 m) above the put-in, so the trip's nights sit
        // at 9.5, 17.5 and 27.0 — with five other camps on the river to confuse the issue.
        let matched = CampMatcher.match(nights: nights([12_100, 25_000, 40_200]), listings: guideList)

        #expect(matched.count == 3)
        #expect(matched[0]?.name == "Mile 9.5")
        #expect(matched[1]?.name == "Mile 17.5")
        #expect(matched[2]?.name == "Mile 27.0")
    }

    @Test func nightsStayInTheOrderTheCampsDo() {
        // Night 2 camps a kilometre below night 1, so mile 13.0 is the closest camp to it —
        // but that camp is night 1's, and taking it would put night 2 above night 1.
        let camps = [camp("One", mile: 6.2), camp("Two", mile: 13.0), camp("Three", mile: 13.3)]
        let matched = CampMatcher.match(nights: nights([10_000, 20_000, 21_000]), listings: camps)

        #expect(matched[1]?.name == "Two")
        #expect(matched[2]?.name == "Three")   // 404 m off, rather than the 78 m camp above it
        let miles = matched.keys.sorted().compactMap { matched[$0]?.riverMile }
        #expect(zip(miles, miles.dropFirst()).allSatisfy { $0 < $1 })
    }

    @Test func nightNoCampFitsStaysUnmatched() {
        // The same trip plus a night 30 km down that no camp of the guide's is within
        // 0.75 mi of once the other three line up.
        let matched = CampMatcher.match(nights: nights([12_100, 25_000, 40_200, 30_000]), listings: guideList)

        #expect(matched.count == 3)
        #expect(matched[3] == nil)
    }

    @Test func listingsPrintedInKilometresAlignToo() {
        let kilometres: [Double] = [10.0, 25.0, 40.0, 60.0]
        let camps = kilometres.map { camp("Site \($0)", mile: $0, kilometres: true) }
        let matched = CampMatcher.match(nights: nights([10_000, 25_000, 40_000]), listings: camps)

        #expect(matched[0]?.name == "Site 10.0")
        #expect(matched[1]?.name == "Site 25.0")
        #expect(matched[2]?.name == "Site 40.0")
    }

    @Test func distanceAlongTrackFromThePutIn() {
        let run = riverRun()
        // No put-in pin: the trip starts at the first fix, so all ten segments count.
        let whole = CampMatcher.distanceAlongTrack(to: run[10].coordinate, track: run, from: nil) ?? -1
        #expect(abs(whole - 10_000) < 5)
        // A pin partway down: only the five segments below it.
        let partway = CampMatcher.distanceAlongTrack(to: run[9].coordinate, track: run,
                                                     from: run[4].coordinate) ?? -1
        #expect(abs(partway - 5_000) < 5)
        // A night at or above the put-in has travelled nothing; no track says nothing.
        #expect(CampMatcher.distanceAlongTrack(to: run[2].coordinate, track: run, from: run[6].coordinate) == 0)
        #expect(CampMatcher.distanceAlongTrack(to: run[2].coordinate, track: [], from: nil) == nil)
    }

    @Test func distanceAlongTrackSkipsGPSJumps() {
        var run = riverRun()
        let bad = run[5]
        run[5] = TrackPoint(time: bad.time,
                            coordinate: Coordinate(latitude: bad.coordinate.latitude + 500_000 / 111_195,
                                                   longitude: 0))
        // The two 500 km segments are jumps at 500 m/s and don't count; the float does.
        let metres = CampMatcher.distanceAlongTrack(to: run[10].coordinate, track: run, from: nil) ?? -1
        #expect(abs(metres - 8_000) < 5)
    }

    @Test func stayFromAListingIsASuggestedCampsite() {
        let listing = camp("Lower Cache Bar", mile: 31.5, side: .right)
        let spot = Coordinate(latitude: 45.25, longitude: 0)
        let stay = CampMatcher.stay(for: listing, at: spot, hours: 9.5)

        #expect(stay.confidence == .researched)
        #expect(stay.needsConfirmation)
        #expect(stay.hoursAtLocation == 9.5)
        #expect(stay.waypoint.kind == .campsite)
        #expect(stay.waypoint.name == "Lower Cache Bar")
        #expect(stay.waypoint.coordinate == spot)
        #expect(stay.waypoint.notes == "Sand bar, shade early.")
        #expect(stay.waypoint.isSuggested)
        #expect(stay.reason == "Mile 31.5 right on the guide's camp list")
    }

    @Test func stayReasonSaysWhatTheListingKnows() {
        #expect(CampMatcher.stay(for: camp("Bar", mile: 10), at: putIn, hours: 8).reason
                == "Mile 10.0 on the guide's camp list")
        #expect(CampMatcher.stay(for: camp("Site 12.0", mile: 12, kilometres: true), at: putIn, hours: 8).reason
                == "Km 12.0 on the guide's camp list")
        #expect(CampMatcher.stay(for: camp("Bar", side: .left), at: putIn, hours: 8).reason
                == "On the guide's camp list")
    }
}
