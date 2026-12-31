import Foundation
import Testing
@testable import JournalCore

struct UnitsSentenceTests {
    // The Hump Ridge's first day: 1,190.76 m of climbing read "3,906.7 feet" in its summary.
    @Test func elevationIsWholeFeetOrMetres() {
        #expect(Units.sentence(1190.76, .elevation, system: .us) == "3,907 ft")
        #expect(Units.sentence(923.38, .elevation, system: .metric) == "923 m")
    }

    @Test func temperatureAndSnowDepthAreWhole() {
        #expect(Units.sentence(20.15, .temperature, system: .us) == "68 °F")
        #expect(Units.sentence(31.2, .snowDepth, system: .metric) == "31 cm")
    }

    @Test func distanceTimeAndFishKeepOneDecimal() {
        #expect(Units.sentence(21_462.6, .distance, system: .us) == "13.3 mi")
        #expect(Units.sentence(24_568.7, .duration, system: .us) == "6.8 h")
        #expect(Units.sentence(52.07, .length, system: .us) == "20.5 in")
        #expect(Units.sentence(20_000, .distance, system: .metric) == "20 km")
    }
}
