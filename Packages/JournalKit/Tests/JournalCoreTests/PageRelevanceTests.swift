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
}
