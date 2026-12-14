# Architecture

How Waypoint Journal is put together, and why. For what each feature is meant to do in
detail, see [docs/plan.md](docs/plan.md); for the language models, [docs/models.md](docs/models.md).

## The shape of it

A SwiftUI app for iPhone, iPad and Mac on top of one Swift package, `JournalKit`, split into
three libraries with a strict direction of dependency:

```mermaid
flowchart TD
    App["App (SwiftUI)<br/>views, AppModel, SyncMonitor"]
    Platform["JournalPlatform<br/>location, Health, Photos, WeatherKit,<br/>Apple's models, the lookup queue"]
    Store["JournalStore<br/>SwiftData models, CloudKit sync"]
    Core["JournalCore<br/>pure logic, Foundation only"]
    Eval["journal-eval<br/>command-line model comparison"]

    App --> Platform
    App --> Store
    App --> Core
    Platform --> Store
    Platform --> Core
    Store --> Core
    Eval --> Platform
```

| Library | Depends on | Holds |
|---|---|---|
| `JournalCore` | Foundation | Every rule and calculation: which days get an entry, the activity guess, track analysis, trail and camp matching, the data providers, the research steps, the model clients. No Apple frameworks, so it also builds and tests on Linux |
| `JournalStore` | SwiftData | The models and what's true of them: trips and their days, safe relationship reads, duplicate merging, what each automatic run was based on |
| `JournalPlatform` | Apple frameworks | Everything that touches the device: location capture, Apple Health, Photos and Vision, WeatherKit, Apple's on-device model, the Keychain, and the runners that drive Core's logic against the store |
| `App` | all three | Views and two long-lived objects: `AppModel` (services) and `SyncMonitor` |

The rule that keeps this workable: **a decision lives in `JournalCore` as a pure function,
and the code around it only gathers inputs and applies the answer.** `DayGate` (Platform)
collects a day's evidence; `DayWorthiness.verdict` (Core) decides. `EnrichmentRunner`
(Platform) fetches trails; `TrailMatcher.match` (Core) scores them. That's why most of the
174 tests need no device, no network and no database.

## Data

Two SwiftData stores in one container (`JournalStore.makeContainer`):

| Store | Models | Synced |
|---|---|---|
| `Journal` | `Trip`, `JournalDay`, `PlaceVisit`, `JournalPhoto` | Yes, through the user's private CloudKit database |
| `Device` | `LocationSample`, `EnrichmentTask`, `TripCampList` | No |

- **The journal is what syncs.** A `JournalDay` carries its own summary of the track
  (distance, climb, a simplified path), so the Mac can draw the map without the raw fixes.
- **Raw location never leaves the phone.** `LocationSample`s are pruned after 60 days
  (recorded tracks after a year).
- **Structured values are JSON in `Data` attributes** (`fieldsData`, `conditionsData`,
  `trackSummaryData`, …) with typed accessors. Adding a field to one of those structs needs
  no CloudKit schema change, which matters because a production CloudKit schema can only be
  changed by deploying it from the dashboard.
- **The AI settings sync through iCloud's key-value store** (`SettingsSync`): which model
  does each job, the model server, research on or off. Location capture and Apple Health
  stay per device, API keys go through iCloud Keychain, and a copy in `UserDefaults` is the
  fallback without iCloud. A device that still has the defaults never overwrites choices made
  on another.
- **Small device-only state is in `UserDefaults`**: the 30-day stop log, the estimated home,
  dismissed dates, dates this device made entries for, open questions, and the paid model's
  monthly spend.
- **Debug builds use separate stores** (`Journal-Debug`) and CloudKit's Development
  environment, so development never touches the real journal.

```mermaid
erDiagram
    Trip ||--o{ Trip : "sub-trips"
    Trip ||--o{ JournalDay : days
    JournalDay ||--o{ PlaceVisit : stops
    JournalDay ||--o{ JournalPhoto : photos
    JournalDay {
        date date
        string activity
        data fields
        data conditions
        data trackSummary
        data overnight
        data discoveredFacts
    }
```

## How a day comes to exist

```mermaid
flowchart LR
    A[Visits, significant-change fixes,<br/>recordings, watch workouts] --> B[Stop log and<br/>LocationSamples<br/>on the device]
    B --> C{DayGate<br/>gathers evidence}
    C --> D{DayWorthiness<br/>verdict}
    D -- entry --> E[JournalDay made,<br/>stops attached]
    D -- ask --> F[DayCandidate<br/>under Needs you]
    D -- nothing --> G[No entry]
    F -- "Add it" --> E
    E --> H[DraftBuilder]
```

1. **Capture** (`PlaceCapture`, `ActivityRecorder`): visit monitoring and significant-change
   updates run all the time at low power; a recording runs continuous GPS while the user has
   one going. Every stop is logged on the device whether or not the day ends up with an entry.
2. **The gate** (`DayGate` → `DayWorthiness`): a day gets an entry on its own only when it's
   clearly away from the day-to-day: inside a trip, a watch workout, a night away, or far
   from home. A doubtful day becomes a question. Home is estimated from where the phone
   sleeps; work and regular haunts are learned from repeated stops.
3. **Missed days** (`DayGate.backfill`): at launch, every undecided date of the last 30 days
   and every past date inside a trip goes through the same gate, so a week offline or a trip
   set up afterwards still gets its days.
4. **The draft** (`DraftBuilder`, on device, works offline): imports the day's Apple Health
   workouts and their routes, summarises the track, locates the night, chooses the activity,
   suggests photos, and fills the fields that come from measurements.

## Lookups

Anything that needs the network is an `EnrichmentTask` in a queue (`EnrichmentRunner`) that
runs when a connection is usable: at launch, when the network returns, and from a
background refresh task. Each task asks for the day's own date, so running it days later
still gives that day's data.

| Task | What it does |
|---|---|
| `weather` | WeatherKit, falling back to Open-Meteo |
| `water`, `snow` | River gauges (USGS, New Zealand regional councils) and snow stations (SNOTEL, Open-Meteo), through a provider registry |
| `avalanche` | A backcountry day's forecast from the avalanche center whose zone holds the day's point, past days included: avalanche.org's API, which every US center publishes to, then Avalanche Canada's point lookup |
| `placeName` | Reverse geocoding for a stop |
| `trail` | Named paths along the track from OpenStreetMap, scored by `TrailMatcher` |
| `summary` | Title, summary and writing prompts from the day's facts |
| `discovery` | Research: reference pages about the place, read by a model |

Tasks are queued in the order they depend on each other (the summary waits for the weather
and the trail). **A run happens once per set of inputs**: each finished run records what it
was based on (`JournalDay.runBasis`, stored in the day's synced data), and is queued again
only when that changes: the day moves, the activity changes, a track arrives, the day ends.
The record syncs, so the Mac doesn't redo what the phone did. *Update with AI* redoes
everything.

## Research

`DiscoveryRunner` is the one long pipeline:

1. **Gather** named map features near the day (Overpass).
2. **Plan** searches with a model; if none can, search for the day's own place names.
3. **Choose pages**, most to the point first: the page of the day's subject (its river,
   peak, hut or town, and its named stops), then nearby pages, then search results that can
   show they're about here. Pages of the wrong kind are dropped by their one-line
   description (`PageRelevance`).
4. **Read** each page with a model, in chunks sized for that model's context window
   (`DiscoverySteps.read`).
5. **Verify** every proposed fact: its quote must be on the page (`FactVerifier`).
6. **Apply**: facts are listed for the user to keep or dismiss. Research may fill only
   fields about the place, never fields for what the traveller did or saw (`FactFit`).

The guiding idea is that **a model proposes and plain code disposes**. Models aren't trusted
to be right, so each of their outputs passes a check that doesn't involve a model.

## Models

One protocol, `ResearchModel` (an id, a context size, and "answer this prompt as JSON in
this schema"), with four implementations:

| Model | Where it runs | Cost |
|---|---|---|
| `AppleResearchModel(.onDevice)` | The device | Free |
| `AppleResearchModel(.privateCloudCompute)` | Apple's servers; needs an entitlement this app doesn't have | Free |
| `OpenAICompatibleModel` | The user's own server | Free |
| `AnthropicModel` | Anthropic's API, with the user's key | Paid |

`ResearchModelChain` tries models in order and moves on when one is unavailable or returns
something unusable. Settings picks the model for each of the three jobs (choose the
activity, write the summary, research) through `IntelligenceSettings.modelChain(for:)`.
Each job also works with no model at all: rules choose the activity, a template writes the
summary, and research waits.

`journal-eval` runs those three jobs, through the app's own code, over a set of days once
per model and writes a comparison. What it found, and the faults in the app it exposed, are
in [docs/models.md](docs/models.md).

## Sync, and what it taught

CloudKit sync through SwiftData is the part of the app that has caused the most trouble.
Each of these is a rule the code now follows because of a real failure:

- **Never read a relationship array directly.** When another device deletes a stop, photo
  or day, its row disappears here but an array already in memory still lists it, and reading
  any field of it stops the app. Nothing reports the model as deleted. So all readers go
  through `liveVisits`, `livePhotos`, `liveDays` and `liveChildren`, which ask the store what
  still exists (`LiveModels.swift`; `RemoteDeletionTests` reproduces the crash).
- **Don't redo finished work on every launch.** See *a run happens once per set of inputs*
  above. Without it, both devices rewrote each recent day's summary every time they opened.
- **A deletion elsewhere must stick.** The phone remembers the dates it made entries for; an
  entry that's gone without the phone deleting it was deleted on another device and isn't
  made again.
- **Two devices can each make an entry for a date.** `DayDuplicates.merge` folds untouched
  duplicates together, choosing the keeper from synced data alone so every device agrees.
  Entries with the user's own work are never removed.
- **Sync failures must be visible.** `SyncMonitor` listens to the CloudKit mirroring events
  and shows a failed send or receive in the sidebar and in Settings.

## Concurrency

Swift 6 with strict concurrency checking. The models, the runners and `AppModel` are
main-actor code; `JournalCore` is plain `Sendable` values and async functions.

The trap is **callbacks from system frameworks that arrive on their own queues**. A closure
written inside main-actor code is assumed to run on the main actor, and Swift 6 stops the
app when it doesn't. The background refresh handler crashed that way. Such callbacks are
registered on the main queue where the API allows it, and otherwise written as `@Sendable`
closures that hop to the main actor themselves.

## Testing

- **`JournalCoreTests`**: pure logic, with recorded replies from each data provider as
  fixtures. Runs on macOS and Linux.
- **`JournalStoreTests`**: SwiftData behaviour against in-memory and on-disk stores,
  including a second context standing in for another device.
- **`JournalPlatformTests`**: research and writing (`DiscoveryRunner`, `DayWriter`) on
  recorded pages with a scripted model, for the faults the model comparisons found: the
  Rogue day's pages, a busy map service, address-only stops. Apple platforms only.
- **`journal-eval`**: not a test suite; a measurement of the models on real pipeline code.
  Its regression checks (`EvalChecks`, `--check`) are the same ones the tests run.

There are no UI tests, and the rest of `JournalPlatform`, which is where the device
frameworks are, has none. That's the main gap: every crash so far came from that layer or
from sync.

```sh
cd Packages/JournalKit && swift test
```

## Building and releasing

- The Xcode project is generated from `project.yml` by XcodeGen and isn't checked in.
- `scripts/testflight.sh` archives a clean checkout of `HEAD` for iOS and macOS and uploads
  both to App Store Connect. The build number is the commit count, so every upload needs a
  new commit.
  It signs in with an App Store Connect API key when
  `~/.appstoreconnect/waypoint-journal.env` names one (see the script's header), and falls
  back to Xcode's signed-in account otherwise; Xcode's account can sign itself out, the key
  doesn't.
- `.ai-delegate/Dockerfile` is a Linux image with Swift, used to build and test
  `JournalCore` away from a Mac.
