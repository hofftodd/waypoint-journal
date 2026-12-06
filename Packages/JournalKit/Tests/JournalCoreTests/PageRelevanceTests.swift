import Testing
@testable import JournalCore

struct PageRelevanceTests {
    let aspenCamp = Coordinate(latitude: 43.97, longitude: -121.40)
    let names = ["Deschutes River", "River Trail: Aspen Camp to almost Benham Falls", "Lava Butte"]

    func about(_ title: String, _ lat: Double?, _ lon: Double?) -> Bool {
        let c = lat.flatMap { la in lon.map { Coordinate(latitude: la, longitude: $0) } }
        return PageRelevance.isAboutHere(title: title, pageCoordinate: c, day: aspenCamp, nearbyNames: names)
    }

    @Test func pagesFromTheTrainingHikeSearch() {
        #expect(about("Benham Falls", 43.9375, -121.4122))                        // 4 km away
        #expect(about("Deschutes River", 45.635, -120.914))                       // its mouth, but named nearby
        #expect(about("Deschutes River (Oregon)", nil, nil))
        #expect(!about("Zion National Park", 37.3, -113.0))
        #expect(!about("Black Canyon of the Gunnison National Park", 38.57, -107.72))
        #expect(!about("Mount Rushmore", 43.88, -103.46))
        #expect(!about("Rollins Pass", 39.93, -105.68))
        #expect(!about("WhatsApp", nil, nil))
        #expect(!about("River", nil, nil))                                        // too short to count as a name
    }

    // Pages the first model comparison read for no good reason, and ones it should read.
    @Test func pagesOfTheWrongKindArentRead() {
        #expect(PageRelevance.isOffTopic(title: "South Wasco County High School", description: "public high school in Maupin, Oregon", for: .fishing))
        #expect(PageRelevance.isOffTopic(title: "KSJJ", description: "radio station in Redmond, Oregon", for: .hiking))
        #expect(PageRelevance.isOffTopic(title: "2026 Silver Rail Elementary School shooting", description: nil, for: .hiking))
        #expect(PageRelevance.isOffTopic(title: "Oregon", description: "U.S. state", for: .hiking))
        #expect(PageRelevance.isOffTopic(title: "Resort Radio", description: "radio station in Queenstown, New Zealand", for: .travel))

        // What Haiku read for a day fishing the Mataura, in place of the river's own page.
        #expect(PageRelevance.isOffTopic(title: "Eastern Southland Gallery", description: "art gallery in Gore, New Zealand", for: .fishing))
        #expect(PageRelevance.isOffTopic(title: "Gore District Council", description: "territorial authority in New Zealand", for: .fishing))
        #expect(PageRelevance.isOffTopic(title: "Queenstown Airport", description: "airport in New Zealand", for: .travel))

        #expect(!PageRelevance.isOffTopic(title: "Deschutes River", description: "river in Oregon, United States", for: .fishing))
        #expect(!PageRelevance.isOffTopic(title: "Tumalo Falls", description: "waterfall in Oregon", for: .hiking))
        #expect(!PageRelevance.isOffTopic(title: "Benham Falls", description: nil, for: .hiking))
    }

    @Test func townsAreForTravelDaysNotRiverDays() {
        #expect(PageRelevance.isOffTopic(title: "Antelope, Oregon", description: "city in Wasco County, Oregon", for: .fishing))
        #expect(!PageRelevance.isOffTopic(title: "Queenstown, New Zealand", description: "resort town in Otago, New Zealand", for: .travel))
        #expect(!PageRelevance.isOffTopic(title: "Maupin, Oregon", description: "city in Wasco County, Oregon", for: .roadTrip))
    }

    // What all six local models read for a day rafting the Rogue.
    @Test func mountainsAreForDaysOnLandNotOnTheWater() {
        #expect(PageRelevance.isOffTopic(title: "Horse Range (Oregon)", description: "Mountain range in Oregon, United States", for: .rafting))
        #expect(PageRelevance.isOffTopic(title: "Horse Range (Oregon)", description: "Mountain range in Oregon, United States", for: .fishing))
        #expect(!PageRelevance.isOffTopic(title: "Horse Range (Oregon)", description: "Mountain range in Oregon, United States", for: .hiking))
        #expect(!PageRelevance.isOffTopic(title: "Mount Bachelor", description: "mountain in Oregon, United States", for: .skiing))
        #expect(!PageRelevance.isOffTopic(title: "Rogue River (Oregon)", description: "river in Oregon, United States", for: .rafting))
        #expect(!PageRelevance.isOffTopic(title: "Rainie Falls", description: "waterfall on the Rogue River", for: .rafting))
    }

    @Test func theSubjectOfTheDayComesFirst() {
        let features = [
            NearbyFeature(name: "Grave Creek Bridge", kind: "bridge=yes", distanceMetres: 60),
            NearbyFeature(name: "Grave Creek", kind: "waterway=stream", distanceMetres: 80),
            NearbyFeature(name: "Rogue River", kind: "waterway=river", distanceMetres: 120),
            NearbyFeature(name: "Galice", kind: "place=hamlet", distanceMetres: 4_000),
            NearbyFeature(name: "Mount Reuben", kind: "natural=peak", distanceMetres: 4_500),
        ]
        #expect(PageRelevance.subjects(of: .rafting, among: features).map(\.name) == ["Grave Creek", "Rogue River"])
        #expect(PageRelevance.subjects(of: .hiking, among: features).map(\.name) == ["Mount Reuben", "Grave Creek", "Rogue River"])
        #expect(PageRelevance.subjects(of: .travel, among: features).map(\.name) == ["Galice"])
    }

    @Test func aFeaturesPageHasItsName() {
        #expect(PageRelevance.isPage("Rogue River (Oregon)", for: "Rogue River"))
        #expect(PageRelevance.isPage("Mataura River", for: "Mataura River"))
        #expect(!PageRelevance.isPage("Rogue River Wars", for: "Rogue River"))
        #expect(!PageRelevance.isPage("Bend", for: "Ben"))
        #expect(PageRelevance.isPage("Mount Bachelor", for: "Mt. Bachelor"))
    }
}
