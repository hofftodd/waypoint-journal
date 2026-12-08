# Choosing the models

The journal uses a language model for three things. None of them needs a paid service: the
app can use Apple's on-device model, Apple's Private Cloud Compute, and your own
OpenAI-compatible server (Settings → your own server), in the order Settings gives.

| Step | Code | What the model gets | What can go wrong |
|---|---|---|---|
| Choose the activity | `ActivityChooser` | A few lines of signals and the rules' scores | Picks "travel" for a hike |
| Research the place | `DiscoveryRunner`, `DiscoverySteps` | Web pages in chunks, a strict JSON format | Invented quotes, facts about somewhere else, values that don't fit their field |
| Write title, summary, prompts | `DayWriter` | The day's facts | Invented details, the prompt's own example echoed back |

## Choosing in the app

Settings → **Which model does what** has a picker for each of the three steps
(`IntelligenceSettings.jobModels`, `modelChain(for:)`):

| Choice | What it is |
|---|---|
| Automatic | Apple's models and your server, in the order the sections below set (as before) |
| Apple, on this device | Free, private, offline; an 8K context window |
| Apple Private Cloud Compute | Apple's larger model. Hidden: it needs the `com.apple.developer.private-cloud-compute` entitlement, which Apple grants only to accounts in the App Store Small Business Program, and this app's account isn't joining it (decided 2026-12-05). The code stays, gated on `WaypointPrivateCloudCompute` in Info.plist |
| My model server | An OpenAI-compatible server (ai-swap): addresses, model, context window, API key |
| Claude Haiku (paid) | Claude Haiku 5.5 through Anthropic's API, with the user's own key |
| Claude Sonnet (paid) | Claude Sonnet 5.5, same key: about 17 times Haiku's cost for a day |
| Claude Opus (paid) | Claude Opus 5.5, same key: about 36 times Haiku's cost; the only model that got every activity and quote right |

A chosen model goes first, with the on-device model behind it unless "If it can't be
reached, use the on-device model" is off; then research waits and retries, and the activity
and summary fall back to the app's rules. A choice that isn't set up falls back to Automatic.

**Busy is not unreachable.** A model that answers but turns the work away (ai-swap's 503
while a benchmark holds the machine, a rate limit) throws `ResearchModelError.busy`. The
chain doesn't move on to a lesser model: research and the summary wait and try again every
ten minutes for as long as it takes, and the sidebar says the model is busy. Only a model
that can't be reached at all falls back.

**Test** buttons send one small request (`ModelCheck`) and show the result or the error.

**Claude** is the only choice that costs money. Nothing goes to Anthropic unless the user
adds a key and picks Claude for a step. `ModelSpend` adds up the token counts the API
returns, each model at its own price (`AnthropicModel.price(of:)`), and Settings shows the
month's spend for all three together (on this device). The key is in iCloud Keychain.

## Chunks are sized per model

A page is cut to the context window of the model that reads it (`DiscoverySteps.read`): a
32K model gets most pages in one piece, the 8K on-device model in several. A model that
can't be reached is skipped for the rest of the run, and the next model starts the page
again with its own chunks. `OpenAICompatibleModel` assumes 32,768 tokens unless told
otherwise.

## journal-eval

`journal-eval` runs those three steps, with the app's own code, over a set of days, once per
model, and writes a Markdown report (and the raw results as JSON beside it).

```sh
cd Packages/JournalKit
swift run journal-eval \
  --model apple.device \
  --model qwen3.8-flash-next@http://studio.local:8080 \
  --real-days 3 --out ~/Desktop/journal-models.md
```

- `--model`: `apple.device`, `apple.pcc`, `NAME@http://host:port` for a server, `haiku`, `sonnet` (Claude Sonnet 5.5) or `opus` (Claude Opus 5.5)
  (Claude Haiku 5.5, optionally `haiku@low`, `@medium`, `@high` for its effort setting).
  The app calls Anthropic only when the user adds a key and picks a Claude model for a step.
- Keys come from the environment (`JOURNAL_EVAL_API_KEY` for a server, `ANTHROPIC_API_KEY`
  for Haiku) or from the login keychain, which keeps them off the command line:
  `security add-generic-password -U -a "$USER" -s journal-eval-server -w` (or
  `-s journal-eval-anthropic`). It asks for the key without showing it.
- For a model that reports token counts, the report adds the cost per day and per year.
- `--real-days N`: also use the N most recent days of the journal on this Mac (read only).
  Their coordinates and place names go where the app already sends them: the map and
  encyclopedia services, and the model under test.
- `--case ID`, `--only activity|research|writing`: run part of it.
- `--context N`, `--timeout S`: the server models' context window and reply timeout.
- `--check`: exit with status 1 if a regression check fails. The checks run on every run
  and are listed under **Checks** in the report: the Rogue day must read two pages about
  the Rogue River and one about Grave Creek, and its summary must name the Rogue River;
  every kept fact's quote must be on the page it cites; and no postcode or street address
  may appear in a search, the places line, a fact, the title, the summary or a prompt (the
  Rogue day has a stop named only "97532" for that). The same checks run with no model and
  no network in `swift test`: `EvalChecksTests` on recorded runs, and `RogueDayTests` (Mac
  only), which runs research and writing on recorded pages with a scripted model.

The built-in days are public places of the kinds the journal is for: fishing the Deschutes
and the Mataura, skiing Mt. Bachelor, hiking Tumalo Falls and the Routeburn, rafting the
Rogue, a day in Queenstown. Web pages are fetched once and shared, so every model reads the
same pages for the same search.

### Reading the report

- **Activity right**: the model's choice against the day's known activity.
- **Facts proposed / passed quote check**: every fact must come with a quote copied from the
  page; `FactVerifier` drops the ones whose quote isn't there. A low share means the model
  invents.
- **Didn't fit field**: a fact aimed at a field of the wrong kind (a sentence for a number).
- **Bad replies**: replies that weren't the JSON asked for.
- The quote check can't tell whether a fact is about the right place or worth keeping. The
  facts and summaries are listed per day for that; read them.

## What the first comparison changed (2026-12-05)

Eight days (seven public places and one real hike), each step run once per model.

| | Apple on-device | Claude Haiku 5.5 | Claude Sonnet 5.5 |
|---|---|---|---|
| Activity right | 0 of 8 | 5 of 8 | 6 of 8 |
| Facts passing the quote check | 17 of 119 | 141 of 143 | 162 of 165 |
| Days research failed outright | 2 | 0 | 0 |
| Research time per day | 1.5 to 4 min | about 90 s | about 85 s |
| Cost per day | free | $0.006 | $0.097 |

Reading the facts and summaries showed faults that were the app's, not any model's, now fixed:

- **Research filled fields for the traveller's own experience** ("Highlight: Disc golf",
  "Hatch: salmonflies, May to mid-June" on an October day), and the summary then said "our
  highlight was disc golf". Research now fills only fields about the place
  (`FieldSpec.researchFills`), a name field takes only a name, and the writer is told that
  "About the place" facts are background, not the traveller's day.
- **Pages were read for being nearby, not for being relevant** (a high school, a radio
  station, a whole state), and the day's subject could be missed (rafting the Rogue read
  about Grave Creek). The subject's page now comes first (`PageRelevance.subjects`), and
  pages of the wrong kind are dropped by their one-line description (`isOffTopic`).
- **The on-device model could write until its window overflowed,** which lost the whole
  day's research. Its replies are capped, and a failed plan falls back to searching for
  the day's own place names.

## Like-for-like comparison after the fixes (2026-12-05)

The same eight days, on the code with the fixes above.

| | Apple on-device | Claude Haiku 5.5 | Claude Sonnet 5.5 | Claude Opus 5.5 |
|---|---|---|---|---|
| Activity right | 1 of 8 | 5 of 8 | 5 of 8 | 8 of 8 |
| Facts passing the quote check | 7 of 114 | 104 of 111 | 153 of 159 | 200 of 200 |
| Research time per day | 82 s | 77 s | 88 s | 106 s |
| Cost per day | free | $0.005 | $0.086 | $0.19 |
| 50 days away a year | free | $0.26 | $4.30 | $9.40 |

- The on-device model still chooses "travel" for nearly every day and invents nearly every
  quote. Its summaries are harmless but empty. It isn't usable for research or the activity.
- Haiku and Sonnet miss the same three activities: fishing and rafting days whose only
  evidence is a long stop by a river. The "did you go fishing?" question covers these.
  Sonnet finds about half as many facts again as Haiku, at 16 times the cost.
- Opus got every activity right and every quote, and writes the best summaries, at 36
  times Haiku's cost.
- After this run, the day's named stops were made subjects as well (a day fishing the
  Mataura had read an art gallery, not the river).

## Local models on the R9700 (2026-12-05)

The same eight days, on six models that ai-swap serves on the Linux box's Radeon AI PRO R9700
(32 GB), one model at a time, on the code with all the fixes above (named stops as subjects
included).

| | qwen3.8-27b | thinkingcap-qwen3.8-27b | flint | inkling-2-mini | gemma-4-26b-a4b | nemotron-3.5-lightning-30b-a3b |
|---|---|---|---|---|---|---|
| Activity right | 5 of 8 | 4 of 8 | 4 of 8 | 3 of 8 | 4 of 8 | 1 of 8 |
| Facts passing the quote check | 146 of 149 | 164 of 175 | 168 of 192 | 159 of 193 | 70 of 71 | 156 of 213 |
| Didn't fit field | 19 | 25 | 0 | 14 | 1 | 6 |
| Summaries the model wrote | 8 of 8 | 8 of 8 | 8 of 8 | 8 of 8 | 2 of 8 | 8 of 8 |
| Research time per day | 18 min | 9 min | 12 min | 2.5 min | 12 min | 5.5 min |
| Writing time per day | 46 s | 16 s | 47 s | 9 s | 8 min | 59 s |

- **qwen3.8-27b** is the best of them, about level with Haiku: the same five activities
  right and 98% of quotes real. It is the slowest, at 18 minutes of research a day. That's
  fine for an overnight backfill but slow on the day itself.
- **thinkingcap-qwen3.8-27b** is twice as fast, with 94% of quotes real, but it fills more
  fields with values of the wrong kind (dropped, not kept). It wrote "the recorded grade
  for the outing was I" on the Rogue, a Class III to IV run.
- **flint** finds the most facts that pass, but it reads around the subject (on the
  Deschutes day, half of what it kept was about White River Falls). Its summaries are plain.
- **inkling-2-mini** is five times faster than the rest and writes the fullest summaries,
  but one fact in six fails the quote check. On the Rogue day it wrote about Grave Creek
  as if that was where the day was spent.
- **gemma-4-26b-a4b** proposes few facts, nearly all real. Its summary step failed on six
  of eight days, so the app's template was used instead. Not usable for writing.
- **nemotron-3.5-lightning-30b-a3b** chose "travel" for every day. Its summaries pad with
  visitor-centre hours and gauge names. Not usable for the activity.
- All six miss the same days the Claude models miss: fishing and rafting days whose only
  evidence is a long stop by a river. Most call the Deschutes and Mataura days "travel",
  and most call the Rogue "fishing".
- The named stops as subjects worked: every model read the Mataura River, not a gallery.
  Every model also read "Horse Range (Oregon)" for the Rogue day. Mountain pages are now
  dropped on fishing and rafting days (`PageRelevance.highGround`); a re-run of the Rogue
  day no longer reads it.
- Setup: `--model NAME@http://mini-ubuntu.local:8080`, context 32,768, one model loaded
  at a time; flint took 12.8 minutes for one day, the full six about 9.5 hours.

## The Mac Studio's qwen3.8-flash-next (2026-12-07)

The same eight days on the largest model the Mac Studio keeps loaded (M5 Ultra, 120 GB
model), on the code with the mountain-page fix. 48 minutes for all eight.

| | qwen3.8-flash-next (Studio) | qwen3.8-27b (R9700) | Claude Haiku 5.5 |
|---|---|---|---|
| Activity right | 5 of 8 | 5 of 8 | 5 of 8 |
| Facts passing the quote check | 196 of 198 | 146 of 149 | 104 of 111 |
| Didn't fit field | 3 | 19 | |
| Research time per day | 5.6 min | 18 min | 77 s |
| Writing time per day | 18 s | 46 s | |
| Cost per day | free | free | $0.005 |

- The best local model so far: as many activities right as Haiku, nearly twice the facts
  with 99% of quotes real, three times faster than the R9700's best, and it rarely aims a
  fact at a field of the wrong kind.
- It misses the same three days as every model but Opus: the Deschutes and Mataura fishing
  days come back as "travel" and the Rogue rafting day as "fishing".
- Its summaries are accurate but stiff: short sentences that repeat their opening ("We
  rafted on a class 3 river. We rafted on a river whose lower run is 6 miles long").
- Two faults that are the app's, seen in this run. On the Rogue day no page about the
  Rogue River was read (only Grave Creek and the ranger station), so the summary has the
  day on Grave Creek. And on the real day the summary listed a postcode and a street
  address among "the day's places": stops named only by an address shouldn't reach the writer.
  Both fixed the same day. The map service (Overpass) had been at capacity and its error
  was taken as "nothing nearby": it's now tried again, and research waits for it on its
  first tries (`DiscoveryRunner.MapUnavailable`). Address-only stops are left out of what
  the models get (`PlaceNames`). A re-run read the Rogue River's pages and named no address.
- Setup: `--model qwen3.8-flash-next@http://studio.local:8080`, context 32,768.
