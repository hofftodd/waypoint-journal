# New Zealand data sources

Checked 2026-11-29 by hand (curl). Fixtures in `Packages/JournalKit/Tests/JournalCoreTests/Fixtures/hilltop-*.xml`.

## Hilltop servers (regional councils): one `HilltopProvider` client

Protocol (XML over HTTP GET, no key):
- `?Service=Hilltop&Request=SiteList&Location=LatLong&Measurement=Flow` → `<Site Name=…><Latitude/><Longitude/></Site>`; some sites have no coordinates; skip them.
- `?Service=Hilltop&Request=MeasurementList&Site=<name>` → `<DataSource>` with `<Measurement Name=…><Units>…</Units>` and `<From>/<To>` (last data time; use it to skip dead sites).
- `?Service=Hilltop&Request=GetData&Site=<name>&Measurement=Flow&From=YYYY-MM-DDTHH:MM:SS&To=…` → `<Data><E><T>time</T><I1>value</I1></E>…`. The units are in `<ItemInfo><Units>`.
- No data → `<HilltopServer><Error>No data from …</Error></HilltopServer>` (HTTP 200).
- Times carry no zone. Treat them as NZST (UTC+12) all year, which is the usual Hilltop convention. Verify that against a known reading before relying on hourly detail; daily min/mean/max are fine either way.
- **Units differ by server.** Horizons: Flow `l/s`, Stage `mm`. Otago: Flow `cumecs`, Stage `m`. Convert from the `<Units>` text: `l/s` ÷ 1000, `cumecs`/`m3/s`/`m³/s` as is, `mm` ÷ 1000, `m` as is, `°C`/`Deg C` as is.
- Water temperature measurement name is `Water Temperature` (sites list via `Measurement=Water%20Temperature`).

| Council | Endpoint | Status |
|---|---|---|
| Horizons (Manawatū-Whanganui) | `https://hilltopserver.horizons.govt.nz/data.hts` | live; 1,078 sites |
| Greater Wellington | `https://hilltop.gw.govt.nz/data.hts` | live; 2,674 sites |
| Northland | `http://hilltop.nrc.govt.nz/data.hts` | live; 605 sites (http only) |
| Otago | `https://gisdata.orc.govt.nz/hilltop/data.hts` and `global.hts` | **stale**: data ends 2024-11-06 (`data.hts`) and 2021 (`global.hts`). Site lists are still useful for names and coordinates (196 flow sites incl. Shotover at Peats, Shotover at Strohlers, Arrow, Dart at The Hillocks, Matukituki at West Wanaka, Nevis, Clutha, Taieri, Pomahaka; 221 water temperature sites). |
| Hawke's Bay | `data.hbrc.govt.nz/Envirodata/*.hts` | not reached from here; documented by HBRC |

## Otago live data: open

Since Nov 2024 Otago Regional Council publishes through an Aquatic Informatics AQUARIUS
WebPortal at `https://envdata.orc.govt.nz/AQWebPortal` (350+ sites, flow history). Its
pages sit behind a disclaimer page, and the usual WebPortal export paths returned empty
bodies without a browser session. Next steps, in order:
1. Open the portal in a browser, accept the disclaimer, and capture the JSON/CSV request a
   site chart makes (network tab). WebPortal usually has `Export/DataSet?…` and
   `Data/DatasetGrid?…` endpoints once the disclaimer cookie is set.
2. Ask ORC (via their data page) whether a public API or the Hilltop server is still fed.
3. Until then, Otago days get weather (WeatherKit) and Open-Meteo snow, and the fishing and
   rafting water fields stay for the user to fill in.

Kawarau River flow is gauged by NIWA / Contact Energy rather than ORC; not checked yet.

## Snow

No NZ snow-station network with a public API was found (NIWA Snow and Ice Network has no
documented API; ski fields publish reports only as web pages). NZ uses
`OpenMeteoSnowProvider` (modelled `snowfall_sum`, `snow_depth`), labelled as modelled.
