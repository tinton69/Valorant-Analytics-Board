# VALDATA — Valorant player stats explorer

A [datamb.football](https://datamb.football)-style stats app for professional Valorant, using data scraped per-tournament from [vlr.gg](https://www.vlr.gg/stats).

## Run it

Just open `index.html` in a browser — it's fully self-contained (data is embedded via `events.js`).

Or serve it locally:

```powershell
powershell -ExecutionPolicy Bypass -File serve.ps1   # http://localhost:8712
```

## Features

- **Event tickers** (top of every page) — one chip per scraped tournament. Tick/untick any combination and every tab instantly recomputes against the resulting player pool. Untick everything but two events to see, say, only Masters London + China Evolution Series stats; tick everything for the full picture.
- **Map / Agent filter** (top of every page, below the event tickers) — restrict every stat to games played on one map, or games where the player was on one specific agent. The two are mutually exclusive (picking one clears the other). Only maps/agents that have actually been scraped appear in the dropdowns; if a ticked event doesn't have data for the current selection yet, a note under the dropdowns says which ones and you can fill the gap with `scrape-filters.ps1`.
- **Players** — sortable leaderboard, cells tinted by percentile rank (red = low, blue = high) within the current event/map/agent selection. Filter by name/team, role, and minimum rounds.
- **Top Players** — top 5 per role (Duelist/Initiator/Controller/Sentinel/Flex), ranked by any stat, with a minimum-rounds floor.
- **Player profile** (click any row) — percentile "pizza" chart grouped into Overall / Firepower / Entry / Support, full percentile bars, agent pool, which ticked events the numbers were aggregated from, and the 5 most statistically similar players. Percentiles can be computed vs **all players** or vs **players of the same role**.
- **Compare** — pick any two players, then use the stat tickers to choose exactly which stats appear on the radar + mirrored bars.
- **Scatter** — plot any two stats against each other, colored by role (with its own role tickers to isolate specific roles), with median lines, hover tooltips, and labeled outliers.

Roles (Duelist / Initiator / Controller / Sentinel / Flex) are inferred from each player's agent-pick rates. FDPR ("first deaths per round") percentiles are inverted — lower is better.

### How aggregation works

When a player appears in more than one ticked event, their combined stat line is computed, not averaged blindly:

- **Exact from summed raw counts**: K:D, KPR, APR, FKPR, FDPR, FK:FD, CL%, kills/deaths/assists/first kills/first deaths, maps, rounds. (vlr.gg doesn't expose raw damage or KAST-component counts, so these can be summed and re-divided exactly.)
- **Rounds-weighted average**: Rating 2.0, ACS, KAST, ADR, HS% — vlr.gg only reports these as per-event rates, so they're blended proportional to rounds played in each ticked event.
- **Agent pool**: merged and re-weighted by rounds played per event.
- **Max, not sum**: K-max (most kills in a single map).

## Refresh the data / track a new tournament

The easiest way to add a tournament is `-Add` — paste an event code, a vlr.gg URL, or just search text, and it resolves the event, registers it, scrapes it, and rebuilds `events.js`, all in one command:

```powershell
powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -Add 2988                                   # by numeric event id
powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -Add "https://www.vlr.gg/event/2765/valorant-masters-london-2026"  # by pasted URL
powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -Add "champions 2026"                       # by free-text search on vlr.gg
powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -Add 2988, 2952                             # multiple at once
```

The numeric id, if you want to grab it yourself instead of searching, is in any vlr.gg event URL — e.g. `vlr.gg/event/stats/2765/valorant-masters-london-2026` → `2765`.

Other ways to run it:

```powershell
powershell -ExecutionPolicy Bypass -File scrape-events.ps1                       # refresh every event already in events.json
powershell -ExecutionPolicy Bypass -File scrape-events.ps1 -EventIds 2765,2977   # force-refresh specific events already tracked
```

Each event's scraped rows are cached in `.cache\event_<id>.json`, so `events.js` is always rebuilt from *every* event in `events.json`, not just whatever this particular run touched — running `-Add` or `-EventIds` for one event never drops the others. Reload the page after scraping to pick up changes.

There's also a legacy pooled-view scraper for a quick rolling-timespan snapshot (no per-event breakdown, no tickers):

```powershell
powershell -ExecutionPolicy Bypass -File scrape.ps1              # defaults: last 90 days, min 100 rounds, all regions
```

`index.html` prefers `events.js` when present and only falls back to `data.js` (wrapped as one synthetic "event") if `events.js` is missing.

### Map / Agent data

Map and agent breakdowns are a separate, opt-in scrape (`scrape-filters.ps1`) layered on top of the event data, since fully covering every map×agent×event combination would mean thousands of extra requests. What's actually scraped:

```powershell
powershell -ExecutionPolicy Bypass -File scrape-filters.ps1
    # Default: every map in maps.json (the 7 in the current competitive pool) x every
    # tracked event. Bounded and cheap (~11 events x 7 maps = 77 requests), so this is
    # safe to just run.

powershell -ExecutionPolicy Bypass -File scrape-filters.ps1 -Agents jett,raze,omen
    # Specific agents x every tracked event.

powershell -ExecutionPolicy Bypass -File scrape-filters.ps1 -Agents all
    # Every one of the ~28 agents x every tracked event -- opt-in because it's a lot
    # of requests (~300+), unlike maps which are cheap enough to scrape by default.

powershell -ExecutionPolicy Bypass -File scrape-filters.ps1 -Maps ascent,bind -EventIds 2765
    # Specific maps for specific events only.
```

Like the event scraper, each slice is cached (`.cache\slice_<eventId>_<map|agent>_<key>.json`) and `filters.js` is always rebuilt from every cached slice, so a partial run never drops earlier ones.

## Files

| File | Purpose |
|---|---|
| `index.html` | The whole app (no dependencies, works offline) |
| `events.json` | Registry of tracked tournaments (id + display name) — `-Add` edits this automatically |
| `events.js` | Scraped per-event player data (`window.VLR_EVENTS`) — primary data source, rebuilt from `.cache\` on every run |
| `maps.json` / `agents.json` | Catalogs of scrapable maps/agents (id or key + display label) for `scrape-filters.ps1` |
| `filters.js` | Scraped map/agent-filtered player data (`window.VLR_FILTERS`) — optional, powers the Map/Agent dropdowns |
| `.cache\event_<id>.json` | Per-event scrape cache, so unaffected events aren't re-fetched on every run |
| `.cache\slice_<eventId>_<kind>_<key>.json` | Per-map/per-agent scrape cache, same idea |
| `scrape-events.ps1` | Per-event vlr.gg scraper — resolves `-Add` codes, scrapes, and rebuilds `events.js` |
| `scrape-filters.ps1` | Per-map/per-agent vlr.gg scraper — rebuilds `filters.js` |
| `scrape-lib.ps1` | Shared vlr.gg stats-table parser + CLI array-argument helper used by both scrapers |
| `data.js` / `scrape.ps1` | Legacy pooled (rolling-timespan) scraper, used as a fallback if `events.js` doesn't exist |
| `serve.ps1` | Optional tiny static server |

## Automatic updates

`.github/workflows/update-data.yml` runs `update.ps1` on GitHub every 6 hours and commits any new data. Run it by hand from the repo's Actions tab. After committing from your PC, run `git pull` first, since the workflow also commits.
