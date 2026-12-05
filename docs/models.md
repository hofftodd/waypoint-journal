# Choosing the models

The journal uses a language model for three things. None of them needs a paid service: the
app can use Apple's on-device model, Apple's Private Cloud Compute, and your own
OpenAI-compatible server (Settings → your own server), in the order Settings gives.

| Step | Code | What the model gets | What can go wrong |
|---|---|---|---|
| Choose the activity | `ActivityChooser` | A few lines of signals and the rules' scores | Picks "travel" for a hike |
| Research the place | `DiscoveryRunner`, `DiscoverySteps` | Web pages in chunks, a strict JSON format | Invented quotes, facts about somewhere else, values that don't fit their field |
| Write title, summary, prompts | `DayWriter` | The day's facts | Invented details, the prompt's own example echoed back |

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

- `--model`: `apple.device`, `apple.pcc`, `NAME@http://host:port` for a server, or `haiku`
  (Claude Haiku 5.5, optionally `haiku@low`, `@medium`, `@high` for its effort setting).
  Haiku is there to compare against and to cost; the app itself never calls Anthropic.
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
