import Testing
@testable import JournalCore

struct WeatherKindTests {
    @Test(arguments: [
        ("Mostly Clear", [WeatherKind.partlyCloudy]),
        ("Clear", [.sunny]),
        ("Mostly Cloudy", [.cloudy]),
        ("Scattered Thunderstorms", [.thunderstorm]),
        ("Heavy Rain", [.heavyRain]),
        ("Rain", [.rain]),
        ("Blowing Snow", [.snow, .windy]),
        ("Freezing Rain", [.sleet]),
        ("Drizzle", [.drizzle]),
        ("Foggy", [.fog]),
        ("Smoky", [.haze]),
        ("sunny and windy", [.sunny, .windy]),
        ("showers then hail", [.rain, .hail]),
        ("bluebird", [.sunny]),
        ("", []),
    ])
    func kindsFromText(_ text: String, _ expected: [WeatherKind]) {
        #expect(WeatherKind.kinds(in: text) == expected)
    }

    @Test func storedTextReadsBack() {
        let kinds: [WeatherKind] = [.partlyCloudy, .rain, .windy, .heavyRain, .thunderstorm, .sleet]
        for kind in kinds { #expect(WeatherKind.kinds(in: kind.title) == [kind]) }
        #expect(WeatherKind.kinds(in: WeatherKind.text(for: [.rain, .windy])) == [.rain, .windy])
    }

    @Test func strongWindAddsTheWindIcon() {
        #expect(WeatherKind.kinds(condition: "Cloudy", windKph: 42) == [.cloudy, .windy])
        #expect(WeatherKind.kinds(condition: "Cloudy", windKph: 12) == [.cloudy])
    }
}
