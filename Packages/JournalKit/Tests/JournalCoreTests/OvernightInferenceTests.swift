import Foundation
import Testing
@testable import JournalCore

struct OvernightInferenceTests {
    /// 1° latitude ≈ 111,195 m, so offsets built with this are close to exact metres.
    private let metresPerDegree = 111_195.0
    private let camp = Coordinate(latitude: -45.0, longitude: 168.7)
    private let utc = TimeZone(identifier: "UTC")!

    /// A moment on 2026-07-10, given in UTC.
    private func utc(_ hour: Int, _ minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = utc
        return calendar.date(from: DateComponents(year: 2026, month: 7, day: 10, hour: hour, minute: minute))!
    }

    /// Fixes at `coordinate` starting at `from`, one every `everyMinutes`, spanning `hours`.
    private func fixes(at coordinate: Coordinate, from: Date, hours: Double, everyMinutes: Double = 30) -> [TrackPoint] {
        (0...Int(hours * 60 / everyMinutes)).map {
            TrackPoint(time: from.addingTimeInterval(Double($0) * everyMinutes * 60), coordinate: coordinate)
        }
    }

    /// A point `north`/`east` metres from `c` (longitude shrunk by cos latitude).
    private func offset(_ c: Coordinate, north: Double = 0, east: Double = 0) -> Coordinate {
        Coordinate(latitude: c.latitude + north / metresPerDegree,
                   longitude: c.longitude + east / (metresPerDegree * cos(c.latitude * .pi / 180)))
    }

    private func feature(_ kind: String, _ name: String, _ c: Coordinate) -> NearbyFeature {
        NearbyFeature(name: name, kind: kind, coordinate: c)
    }

    // MARK: - Locate

    @Test func locateTakesTheClusterWithTheMostTime() {
        // 21:00–22:00 in a bar 10 km away, then the camp from 22:00 to 06:00: 8 h.
        let bar = Coordinate(latitude: camp.latitude + 10_000 / metresPerDegree, longitude: camp.longitude)
        let points = fixes(at: camp, from: utc(22), hours: 8)
            // Fixes at 21:00, 21:20 and 21:40: the stop stands for 1 h until the camp at 22:00.
            + fixes(at: bar, from: utc(21), hours: 50 / 60, everyMinutes: 20)   // out of time order on purpose
        let night = OvernightInference.locate(points: points, evening: utc(12), timeZone: utc)!
        #expect(night.coordinate.distance(to: camp) < 10)
        #expect(night.hours > 7.9 && night.hours < 8.1)
    }

    @Test func locateIsNilWhenMovingAllNight() {
        // 1 km every 20 min from 21:00 to 06:00: no fix ever stands for more than 20 min.
        let step = 1000 / metresPerDegree
        let points = (0..<27).map {
            TrackPoint(time: utc(21).addingTimeInterval(Double($0) * 1200),
                       coordinate: Coordinate(latitude: camp.latitude + Double($0) * step, longitude: camp.longitude))
        }
        #expect(OvernightInference.locate(points: points, evening: utc(12), timeZone: utc) == nil)
    }

    @Test func locateIsNilForAnAfternoonStopAndForBadFixes() {
        // The same 8 h camp, but in the afternoon (before 21:00) or with poor accuracy.
        let points = fixes(at: camp, from: utc(13), hours: 8)
        #expect(OvernightInference.locate(points: points, evening: utc(12), timeZone: utc) == nil)
        let blurry = fixes(at: camp, from: utc(22), hours: 8).map {
            TrackPoint(time: $0.time, coordinate: $0.coordinate, horizontalAccuracy: 250)
        }
        #expect(OvernightInference.locate(points: blurry, evening: utc(12), timeZone: utc) == nil)
    }

    @Test func locateFollowsTheTimeZone() {
        // Pacific/Auckland is UTC+12 in July with no DST, so the night is 09:00–18:00 UTC.
        let auckland = TimeZone(identifier: "Pacific/Auckland")!
        let day = utc(9)   // 21:00 on the 10th in Auckland
        // Noon–20:00 local (00:00–08:00 UTC): a long stop, but before the night.
        let afternoon = Coordinate(latitude: camp.latitude + 20_000 / metresPerDegree, longitude: camp.longitude)
        let points = fixes(at: afternoon, from: utc(0), hours: 8)
            + fixes(at: camp, from: utc(10), hours: 7)   // 22:00–05:00 local, then held to 06:00
        let night = OvernightInference.locate(points: points, evening: day, timeZone: auckland)!
        #expect(night.coordinate.distance(to: camp) < 10)
        #expect(night.hours > 7.9 && night.hours < 8.1)
        // The same fixes read as UTC fall outside the window entirely.
        #expect(OvernightInference.locate(points: points, evening: day, timeZone: utc) == nil)
    }

    // MARK: - Name

    @Test func namesACampsiteWithin150m() {
        let site = feature("tourism=camp_site", "Twelve Mile Delta Campsite", offset(camp, north: 40))
        let stay = OvernightInference.name(location: camp, hours: 8.5, features: [site])
        #expect(stay.confidence == .named)
        #expect(stay.waypoint.kind == .campsite)
        #expect(stay.waypoint.name == "Twelve Mile Delta Campsite")
        #expect(stay.waypoint.coordinate == camp)
        #expect(stay.waypoint.isSuggested)
        #expect(stay.hoursAtLocation == 8.5)
        #expect(stay.reason == "8.5 h here overnight; Twelve Mile Delta Campsite is 40 m away")
    }

    @Test func namesAHutWithin150m() {
        for kind in ["tourism=alpine_hut", "tourism=wilderness_hut"] {
            let hut = feature(kind, "Blue Clip Hut", offset(camp, east: 120))
            let stay = OvernightInference.name(location: camp, hours: 9, features: [hut])
            #expect(stay.confidence == .named)
            #expect(stay.waypoint.kind == .hut)
            #expect(stay.waypoint.name == "Blue Clip Hut")
        }
    }

    @Test func lodgingIsNamedWithin100mOnly() {
        let near = feature("tourism=hotel", "Lakehouse Hotel", offset(camp, north: 80))
        let stay = OvernightInference.name(location: camp, hours: 7, features: [near])
        #expect(stay.confidence == .named)
        #expect(stay.waypoint.kind == .lodging)
        #expect(stay.waypoint.name == "Lakehouse Hotel")

        let at150 = feature("tourism=motel", "Motels on the Green", offset(camp, north: 150))
        let missed = OvernightInference.name(location: camp, hours: 7, features: [at150])
        #expect(missed.confidence == .locationOnly)
        #expect(missed.waypoint.name.isEmpty)
    }

    @Test func describesTheCampFromRiverAndPlace() {
        let river = feature("waterway=river", "Shotover River", offset(camp, north: 60))
        // Arrowtown 2 km south of the camp, so the camp is 2.0 km N of it.
        let town = feature("place=locality", "Arrowtown", offset(camp, north: -2000))
        let stay = OvernightInference.name(location: camp, hours: 8.5, features: [river, town])
        #expect(stay.confidence == .described)
        #expect(stay.waypoint.kind == .campsite)
        #expect(stay.waypoint.name == "Camp on Shotover River, 2.0 km N of Arrowtown")
        #expect(stay.reason == "8.5 h here overnight; Camp on Shotover River, 2.0 km N of Arrowtown")
    }

    @Test func descriptionUsesTheBearingFromThePlace() {
        let creek = feature("waterway=stream", "Bobs Creek", offset(camp, north: 20))
        let bridge = feature("bridge=yes", "Skippers Bridge", offset(camp, east: -2000))
        let stay = OvernightInference.name(location: camp, hours: 6, features: [creek, bridge])
        #expect(stay.waypoint.name == "Camp on Bobs Creek, 2.0 km E of Skippers Bridge")

        let peak = feature("natural=peak", "Mount Alfred", offset(camp, north: 1500, east: 1500))
        #expect(OvernightInference.name(location: camp, hours: 6, features: [creek, peak]).waypoint.name
                == "Camp on Bobs Creek, 2.1 km SW of Mount Alfred")
    }

    @Test func riverAloneOrPlaceAloneStillDescribeTheCamp() {
        let river = feature("waterway=river", "Molyneux River", offset(camp, east: 100))
        let onlyRiver = OvernightInference.name(location: camp, hours: 5, features: [river])
        #expect(onlyRiver.confidence == .described)
        #expect(onlyRiver.waypoint.name == "Camp on Molyneux River")

        let town = feature("place=hamlet", "Arthurs Point", offset(camp, north: -3000))
        let onlyPlace = OvernightInference.name(location: camp, hours: 5, features: [town])
        #expect(onlyPlace.confidence == .described)
        #expect(onlyPlace.waypoint.name == "Camp near Arthurs Point")
        #expect(onlyPlace.reason == "5.0 h here overnight; Camp near Arthurs Point")
    }

    @Test func locationOnlyWhenNothingNamedIsNear() {
        let farRiver = feature("waterway=river", "Molyneux River", offset(camp, north: 400))      // > 300 m
        let farPeak = feature("natural=peak", "Old Man Peak", offset(camp, north: 6000))          // > 5 km
        let noCoordinate = NearbyFeature(name: "Some Camp", kind: "tourism=camp_site")            // skipped
        let stay = OvernightInference.name(location: camp, hours: 6.5, features: [farRiver, farPeak, noCoordinate])
        #expect(stay.confidence == .locationOnly)
        #expect(stay.waypoint.kind == .campsite)
        #expect(stay.waypoint.name.isEmpty)
        #expect(stay.waypoint.coordinate == camp)
        #expect(stay.waypoint.isSuggested)
        #expect(stay.hoursAtLocation == 6.5)
        #expect(stay.reason == "6.5 h here overnight; no named place nearby")
        #expect(stay.needsUser)
    }

    // MARK: - Locate from stops

    private func stop(_ c: Coordinate, _ from: Date, _ to: Date?, name: String? = nil,
                      poi: String? = nil, locality: String? = nil) -> NightStop {
        NightStop(coordinate: c, arrival: from, departure: to, name: name, poiCategory: poi, locality: locality)
    }

    @Test func locateFindsALodgeNightFromItsStopAlone() {
        // Okaka Lodge on the Hump Ridge: one stop 20:04 to 08:09, recorded twice (once still
        // open), and no fixes at all overnight.
        let lodge = stop(camp, utc(20, 4), utc(8 + 24, 9))
        let echo = stop(offset(camp, north: 20), utc(20, 4), nil)
        let afternoon = stop(offset(camp, north: 3000), utc(15, 30), utc(15, 45))
        let night = OvernightInference.locate(stops: [afternoon, lodge, echo], evening: utc(12), timeZone: utc)!
        #expect(night.coordinate.distance(to: camp) < 30)
        #expect(night.hours > 8.99 && night.hours < 9.01)   // 21:00–06:00, the echo not counted twice
        #expect(OvernightInference.locate(points: [], stops: [lodge], evening: utc(12), timeZone: utc) != nil)
    }

    @Test func locateFromStopsNeedsFourHoursAndAnEnd() {
        // An open last stop could still be going; an evening stop ending at 23:00 is too short.
        #expect(OvernightInference.locate(stops: [stop(camp, utc(20), nil)], evening: utc(12), timeZone: utc) == nil)
        #expect(OvernightInference.locate(stops: [stop(camp, utc(19), utc(23))], evening: utc(12), timeZone: utc) == nil)
        // An open stop lasts until the next one starts.
        let open = [stop(camp, utc(20), nil), stop(offset(camp, north: 5000), utc(7 + 24), utc(8 + 24))]
        #expect(OvernightInference.locate(stops: open, evening: utc(12), timeZone: utc)?.hours == 9)
    }

    @Test func locateTakesFixesOrStopsWhicheverHoldsMore() {
        // Two fixes at the lodge before the phone went quiet, then the stop that covers the night.
        let points = fixes(at: camp, from: utc(21), hours: 0.5)
        let lodge = stop(camp, utc(20), utc(7 + 24))
        let night = OvernightInference.locate(points: points, stops: [lodge], evening: utc(12), timeZone: utc)!
        #expect(night.hours == 9)
    }

    // MARK: - A night at a house

    @Test func aStreetAddressIsAHouseInTownNotACamp() {
        // The night after the Hump Ridge: a house 2 km below a named hill. Before, "Camp near Home Hill".
        let hill = feature("natural=peak", "Home Hill", offset(camp, north: 2000))
        let address = stop(camp, utc(18, 46), nil, name: "9371", locality: "Queenstown")
        let stay = OvernightInference.name(location: camp, hours: 4.3, features: [hill], stop: address)
        #expect(stay.waypoint.kind == .lodging)
        #expect(stay.waypoint.name == "House in Queenstown")
        #expect(stay.confidence == .described)
        #expect(stay.reason == "4.3 h here overnight; a street address in Queenstown")
        // A mapped place beats the address's city.
        let village = feature("place=village", "Arthurs Point", offset(camp, east: 1500))
        #expect(OvernightInference.name(location: camp, hours: 8, features: [hill, village], stop: address)
            .waypoint.name == "House in Arthurs Point")
    }

    @Test func aHouseOnTheMapCountsWithoutAnAddress() {
        let house = feature("building=house", "", offset(camp, north: 15))
        let river = feature("waterway=river", "Shotover River", offset(camp, north: 200))
        let town = feature("place=town", "Arrowtown", offset(camp, east: 3000))
        let stay = OvernightInference.name(location: camp, hours: 9, features: [house, river, town])
        #expect(stay.waypoint.name == "House in Arrowtown")
        #expect(stay.reason == "9.0 h here overnight; a house on the map in Arrowtown")
        // A house 100 m off is a neighbour, not the night.
        let neighbour = feature("building=house", "", offset(camp, north: 100))
        #expect(OvernightInference.name(location: camp, hours: 9, features: [neighbour, river, town])
            .waypoint.name.hasPrefix("Camp on Shotover River"))
    }

    @Test func aHouseWithNoTownAsks() {
        let hill = feature("natural=peak", "Home Hill", offset(camp, north: 2000))
        let stay = OvernightInference.name(location: camp, hours: 6, features: [hill],
                                           stop: stop(camp, utc(18), nil, name: "9371"))
        #expect(stay.confidence == .locationOnly)
        #expect(stay.waypoint.name.isEmpty)
        #expect(stay.needsUser)
    }

    @Test func aHutStillWinsOverAnAddress() {
        let hut = feature("tourism=wilderness_hut", "Port Craig Village Lodge", offset(camp, north: 35))
        let stay = OvernightInference.name(location: camp, hours: 9, features: [hut],
                                           stop: stop(camp, utc(15), nil, name: "1 Lodge Rd", locality: "Tuatapere"))
        #expect(stay.waypoint.name == "Port Craig Village Lodge")
        #expect(stay.confidence == .named)
    }

    @Test func onlyAnAddressWithoutACategoryIsAHouse() {
        #expect(stop(camp, utc(0), nil, name: "31 Orawia Rd").isStreetAddress)
        #expect(stop(camp, utc(0), nil, name: "1304A Papatotara Coast Rd").isStreetAddress)
        #expect(!stop(camp, utc(0), nil, name: "Hump Ridge Track").isStreetAddress)
        #expect(!stop(camp, utc(0), nil, name: "24 Hour Fitness", poi: "MKPOICategoryFitnessCenter").isStreetAddress)
        #expect(!stop(camp, utc(0), nil).isStreetAddress)
    }
}
