# Waypoint Journal

A travel journal for iPhone, iPad and Mac that drafts each day away from home for you.

It notes where you went, works out what kind of day it was (fishing, skiing, hiking,
rafting, camping, a road trip, travel), and fills in the facts that are tedious to gather
afterwards: the weather, the river's flow and temperature, the snow, the trail you
followed, where you slept, and some background about the place. You add the words.

**Status:** a personal project in testing through TestFlight. It works, it has rough
edges, and it changes often.

## What it does

- **Journals only days away.** Home, work and errands get no entry. A day that's clearly a
  trip gets one on its own. A doubtful one is asked about first: "Thu, Dec 4: a day out?
  You spent a while 45 km from home, near Maupin."
- **Recognizes the activity** from stops, movement, Apple Watch workouts and photos. When
  it isn't sure, it asks before researching the day: "Did you go hiking yesterday? Was it
  on Deschutes River Trail?" Home days and plain ones aren't asked about.
- **Fills in the day when you're back online:**
  - weather, from WeatherKit or Open-Meteo;
  - river flow, temperature and gauge height, from USGS and New Zealand's regional councils;
  - snow depth and new snow, from SNOTEL or Open-Meteo;
  - on a backcountry day, the avalanche forecast for the zone you toured in, from whichever
    US avalanche center covers it (through avalanche.org) or, in Canada, from Avalanche
    Canada (which also carries the Parks Canada and Avalanche Québec forecasts);
  - the mapped trail your track followed, from OpenStreetMap;
  - background about the place, from reference pages, each fact with its source.
- **Handles trips either way:** set one up ahead and its days appear as they happen, or tell
  it about one afterwards and it drafts the days from what the phone recorded. Trips can
  hold sub-trips, and a river trip's camps are matched to its nights.
- **Catches up after time offline.** A week on a river with no signal still gets its days.
- **Keeps your writing yours.** The app's summary and facts sit beside your entry and never
  go into it. Research can't fill in what you did or saw, only facts about the place.
- **Lets you read it back** as a typeset journal or a PDF, by trip or by activity.

## Privacy

- Location history stays on the phone. The journal syncs through your own iCloud.
- Research sends place names, coordinates, the activity and the date to the map and
  encyclopedia services it searches and to the language model you choose. It never sends
  photos or your writing.
- You pick the model for each AI step: Apple's on-device model, your own OpenAI-compatible
  server, or Claude with your own API key. Nothing goes to a paid service unless you add a
  key and choose it.

## Which model?

`journal-eval` runs the app's three AI steps over the same eight days for each model. The
last comparison:

| | Apple on-device | Claude Haiku 5.5 | Claude Sonnet 5.5 | Claude Opus 5.5 |
|---|---|---|---|---|
| Activity right | 1 of 8 | 5 of 8 | 5 of 8 | 8 of 8 |
| Facts whose quote is really on the page | 7 of 114 | 104 of 111 | 153 of 159 | 200 of 200 |
| Cost per journaled day | free | $0.005 | $0.086 | $0.19 |

The method, the caveats and what the comparison changed in the app are in
[docs/models.md](docs/models.md). Locally hosted models haven't been measured yet.

## Building

You need Xcode 27 (the app targets iOS 27 and macOS 27) and
[XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
xcodegen                      # makes WaypointJournal.xcodeproj from project.yml
open WaypointJournal.xcodeproj
```

To run it on your own devices:

1. In `project.yml`, change the bundle identifier prefix and the development team to yours.
2. In `project.yml`, the two entitlements files and
   `Packages/JournalKit/Sources/JournalStore/JournalStore.swift`, change the iCloud
   container to your own, and in the first three the key-value store identifier to your
   bundle identifier.
3. Enable iCloud (CloudKit), WeatherKit, HealthKit and push notifications for your App ID.

The logic and its tests run without Xcode, on macOS or Linux:

```sh
cd Packages/JournalKit
swift test
```

To compare models yourself:

```sh
cd Packages/JournalKit
swift run journal-eval --model apple.device --model haiku --out report.md
```

## Where things are

| Path | What's there |
|---|---|
| `App/` | The SwiftUI app |
| `Packages/JournalKit/Sources/JournalCore` | Pure logic: the day rules, track analysis, data providers, research steps, model clients |
| `Packages/JournalKit/Sources/JournalStore` | SwiftData models, synced through CloudKit |
| `Packages/JournalKit/Sources/JournalPlatform` | Location, Health, Photos, WeatherKit, the lookup queue |
| `Packages/JournalKit/Sources/JournalEval` | `journal-eval`, the model comparison tool |
| `scripts/testflight.sh` | Archives and uploads both platforms to TestFlight |

## Documentation

- [ARCHITECTURE.md](ARCHITECTURE.md): how the app is put together and why.
- [docs/plan.md](docs/plan.md): what each feature is meant to do, in detail.
- [docs/models.md](docs/models.md): the language models, how to choose them, and the comparisons.
- [docs/sources-nz.md](docs/sources-nz.md): New Zealand river data sources.

## License

MIT. See [LICENSE](LICENSE).
