# Waypoint Journal

A travel journal for iPhone, iPad and Mac that drafts each day away from home for you. It
notes where you went, works out what kind of day it was (fishing, skiing, hiking, rafting,
camping, a road trip, travel), and fills in the facts that are tedious to gather afterwards:
the weather, the river's flow and temperature, the snow, the trail you followed, where you
slept, and background about the place. You add the words.

It's a personal project, in testing through TestFlight. Expect rough edges.

## What it does

- **Journals only days away.** Home, work and errands get no entry. A day that's clearly
  a trip gets one on its own; a doubtful one is asked about ("Thu, Dec 4: a day out? You
  spent a while 45 km from home, near Maupin.").
- **Recognizes the activity** from stops, movement, Apple Watch workouts and photos, and
  asks you to confirm its guess.
- **Looks things up when you're back online**: weather (WeatherKit, Open-Meteo), river
  gauges (USGS, New Zealand regional councils), snow (SNOTEL, Open-Meteo), the mapped trail
  along your track (OpenStreetMap), and reference pages about the place.
- **Trips**: plan one ahead or tell it about one afterwards; days are filed into trips and
  sub-trips, with camp lists matched to the nights of a river trip.
- **Works offline.** Everything is saved on the device and synced through your own iCloud;
  lookups wait for a connection.
- **Your choice of model** for each AI step: Apple's on-device model, your own
  OpenAI-compatible server, or Claude with your own key. Nothing is sent to a paid service
  unless you set it up.

## Layout

| Path | What's there |
|---|---|
| `App/` | The SwiftUI app |
| `Packages/JournalKit/Sources/JournalCore` | Pure logic: the day rules, track analysis, providers, research steps. Builds on Linux too |
| `Packages/JournalKit/Sources/JournalStore` | SwiftData models, synced through CloudKit |
| `Packages/JournalKit/Sources/JournalPlatform` | Location, Health, Photos, the lookup queue |
| `Packages/JournalKit/Sources/JournalEval` | `journal-eval`, which compares models on the app's own AI steps |
| `docs/plan.md` | How it's meant to work, section by section |
| `docs/models.md` | The models, how to choose them, and what a comparison found |

## Building

Needs Xcode 27 and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen                      # makes WaypointJournal.xcodeproj from project.yml
open WaypointJournal.xcodeproj
```

To run it yourself, change the bundle identifier, development team and iCloud container in
`project.yml` and the entitlements files to your own, and enable iCloud (CloudKit),
WeatherKit, HealthKit and push notifications for your App ID.

The logic and its tests run without Xcode:

```sh
cd Packages/JournalKit
swift test
```

## Privacy

Location history stays on the device. The journal syncs through the user's own iCloud.
Research sends place names, coordinates, the activity and the date to the map and
encyclopedia services it searches and to the model the user chose; never photos or writing.

## License

MIT. See [LICENSE](LICENSE).
