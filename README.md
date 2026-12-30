# Jersey City Bike-Share Rebalancing Operations

Business analyst case study on bike-share station rebalancing in Jersey City and Hoboken: where stations run empty or full, when it happens, and which stations a rebalancing crew should prepare before the weekday morning peak. Twelve months of public trip histories are turned into a data-quality-checked DuckDB model, station-level KPIs, a priority worklist tested on held-out months, a BRD with user stories and UAT, a BPMN process map, a Power Automate workflow specification and a Power BI dashboard design.

**Author:** Himanshu Raghav ([GitHub: HimanshuRag](https://github.com/HimanshuRag)) · Business Analyst & Operations

## Data source and scope

- **Dataset:** Citi Bike System Data, Jersey City trip histories, published by Lyft Bikes and Scooters, LLC ([system data](https://citibikenyc.com/system-data), [download bucket](https://s3.amazonaws.com/tripdata/index.html)).
- **Files:** 12 monthly files, `JC-202512` to `JC-202611`: **987,285** published rows. After removing duplicate copies and two trips from November 2025, **987,265** trips started between 1 December 2025 and 30 November 2026 at **114** Jersey City (`JC`) and Hoboken (`HB`) stations.
- **Station capacity:** public GBFS `station_information` feed, snapshot taken 30 December 2026 ([station_capacity_snapshot.csv](data/reference/station_capacity_snapshot.csv)).
- **Licence:** [NYCBS Data Use Policy](https://citibikenyc.com/data-sharing-policy). Raw files are not redistributed; see [data attribution](data/reference/ATTRIBUTION.md). This is an independent analysis, not affiliated with or endorsed by Lyft or Citi Bike.
- **Real data, nothing synthetic.** All historical figures come from the published files. Crew processes, thresholds, targets and the pilot design are proposals for this case study, not the operator's actual policies.
- **Download:** `python scripts/download_data.py` downloads each file and checks its SHA-256 checksum, columns and row count against [the source manifest](data/reference/source_manifest.json).

## Business problem

Commuters move bikes in one direction every morning: from residential streets to PATH stations, ferry terminals and the waterfront. Stations at one end run out of bikes and stations at the other run out of docks, so riders cannot start or end trips. A rebalancing team with limited vans and crew hours needs to know which stations to prepare, in which direction and by how much, and needs a way to measure whether its work and any rider incentives actually help.

## Key findings

| Measure | Result |
|---|---:|
| Trips analysed | 987,265 |
| Trips per calendar day | 2,704.8 |
| Member share of trips | 75.86% |
| E-bike share of trips | 63.12% |
| Median trip duration | 6.21 min |
| Weekday imbalance ratio, whole day (Sep-Nov 2026) | 5.21% |
| Weekday imbalance ratio, 07:00-09:59 (Sep-Nov 2026) | 47.18% |
| Holdout AM peak imbalance covered by a 15-station list | 43.55% |

1. **The problem is the morning peak, not the day.** Over a whole weekday, only **5.21%** of dock movements in September-November 2026 were not offset at the same station. Between 07:00 and 09:59 the figure was **47.18%**: almost half of all morning pickups and returns leave a station emptier or fuller. On an average weekday morning in that period, stations that emptied were short **321.3** bikes in total.
2. **A short, stable list covers much of it.** Ranking stations on December 2025 - August 2026 only, the top 15 covered **43.55%** of weekday-AM imbalance in the September-November holdout, against **40.98%** for the 15 busiest stations and **45.1%** for a list chosen with hindsight. All **15** kept the same direction (empties or fills) in the holdout.
3. **Two stations exceed what one visit can fix.** Grove St PATH gained **68.75** bikes net on an average weekday morning in the holdout, against a capacity of **42** docks. **2** of the 15 worklist stations have more net AM arrivals than docks, so emptying them before 07:00 is not enough; they need a mid-peak collection or a dock valet.
4. **Undocked trips are a winter and e-bike issue.** Trips without an end station ran at **20.61** per 1,000 in January 2026 and **3.04** per 1,000 in July 2026. E-bikes had **7.36** per 1,000 against **1.63** for classic bikes, but only **1** of the e-bike cases lasted over 24 hours, compared with **563** of **593** classic-bike cases, which are the candidates for lost-bike recovery.

## Demand and rider mix

Daily trips ranged from **921.7** per day in February 2026 to **3,663.3** in June 2026. The member share fell from **86.32%** in January to **71.95%** in August as casual riding grew in summer.

| Rider | Bike | Trips | Share | Median minutes | Over 45 min |
|---|---|---:|---:|---:|---:|
| Member | Classic | 293,553 | 29.73% | 5.95 | 1.32% |
| Member | Electric | 455,428 | 46.13% | 5.59 | 0.74% |
| Casual | Classic | 70,567 | 7.15% | 10.82 | 7.81% |
| Casual | Electric | 167,717 | 16.99% | 7.33 | 2.97% |

![Monthly demand and rider mix](outputs/charts/01_monthly_demand.svg)

Weekday departures peak at 17:00 (**310.93** per day) with a second peak at 08:00 (**228.24**); weekend demand peaks at midday (**177.78** at 12:00).

![Departures by hour](outputs/charts/02_hourly_profile.svg)

## Morning-peak imbalance

| Month | Weekday AM departures per day | AM bike deficit per day | AM imbalance ratio | Whole-day imbalance ratio |
|---|---:|---:|---:|---:|
| 2026-02 | 178.0 | 101.3 | 56.17% | 10.91% |
| 2026-06 | 656.5 | 307.1 | 46.27% | 5.37% |
| 2026-10 | 732.9 | 346.3 | 46.81% | 5.44% |

The whole-day ratio counts all days; the AM ratio counts weekdays only. Full output: [kpi_am_peak_monthly.csv](outputs/tables/kpi_am_peak_monthly.csv) and [kpi_rebalancing_monthly.csv](outputs/tables/kpi_rebalancing_monthly.csv).

![Imbalance ratio by month](outputs/charts/03_imbalance_ratio_day_vs_peak.svg)

## Station priority list and holdout test

Stations were ranked by average weekday-AM |net flow| on the development months only and checked against September-November 2026. The alternative is the common approach of serving the busiest stations first.

| List size | Share of stations | Ranked by imbalance | Ranked by volume | Hindsight |
|---|---:|---:|---:|---:|
| Top 10 | 9.26% | 36.27% | 35.54% | 37.06% |
| Top 15 | 13.89% | 43.55% | 40.98% | 45.1% |
| Top 20 | 18.52% | 50.47% | 46.67% | 51.78% |
| Top 30 | 27.78% | 62.43% | 55.49% | 62.9% |

Imbalance ranking beats volume ranking at every list size, and the gap grows with the list: the busiest stations include many that balance themselves. The development ranking is close to the hindsight upper bound, so the pattern is stable across seasons. Full output: [kpi_priority_evaluation.csv](outputs/tables/kpi_priority_evaluation.csv).

![Holdout test of priority lists](outputs/charts/05_priority_holdout_capture.svg)

### Proposed weekday worklist (from September-November 2026)

| # | Station | AM net flow | Docks | Pressure ratio | Proposed action |
|---:|---|---:|---:|---:|---|
| 1 | Grove St PATH (JC115) | +68.75 | 42 | 1.64 | Empty by 07:00 and add a mid-peak collection or dock valet |
| 2 | River St & 1 St (HB609) | +47.85 | 24 | 1.99 | Empty by 07:00 and add a mid-peak collection or dock valet |
| 3 | Bergen Ave & Sip Ave (JC109) | +23.48 | 33 | 0.71 | Free about 24 docks by 07:00 |
| 9 | Hamilton Park (JC009) | -11.75 | 26 | 0.45 | Stock about 12 bikes by 07:00 |
| 10 | 12 St & Sinatra Dr N (HB201) | -11.46 | 28 | 0.41 | Stock about 12 bikes by 07:00 |

All 15 stations: [proposed_rebalancing_worklist.csv](outputs/tables/proposed_rebalancing_worklist.csv). Positive AM net flow means more bikes arrive than leave between 07:00 and 09:59.

![Worklist AM net flow](outputs/charts/04_worklist_am_net_flow.svg)

## Recommendations

1. **Plan crews around the 07:00-09:59 window.** Use the weekday-AM worklist, refreshed weekly on a rolling 13 weeks, instead of whole-day or busiest-station views. Report the AM imbalance ratio monthly alongside the whole-day ratio.
2. **Fix the two over-capacity hubs differently.** Grove St PATH and River St & 1 St cannot absorb their morning arrivals even when empty at 07:00. Pilot a dock valet or a mid-peak collection there, and assess added docks with the city.
3. **Prioritise by imbalance, not volume.** The 30-station imbalance list covered **62.43%** of holdout AM imbalance against **55.49%** for the 30 busiest stations.
4. **Test a rider incentive with a within-station crossover pilot.** Randomise incentive and control weeks for each of the 15 worklist stations. With a holdout baseline of **19.25** bikes of average weekday-AM |net flow| per station and a week-to-week standard deviation of **5.14**, detecting a 15% reduction needs about **50** station-weeks per arm, about **7** weeks for 15 stations (two-sided 5% significance, 80% power). Detecting 10% needs about **15** weeks. Recalculate with current data before launch. Full output: [pilot_sample_size.csv](outputs/tables/pilot_sample_size.csv).
5. **Separate lost bikes from off-dock e-bike trip ends.** Open a recovery case only for undocked trips still open after 24 hours, and track undocked e-bike trips as a customer-experience KPI. Expect higher rates in winter.

## Data-quality audit

| Check | Severity | Result | Treatment |
|---|---|---:|---|
| source rows | info | 987,285 | Rows in the 12 published monthly files. |
| duplicate ride_id copies | warning | 18 | Same ride in the April and May files; one copy kept. |
| duplicate copies with conflicting values | critical | 0 | Pipeline stops if two copies disagree. |
| unparseable timestamps or required values | critical | 0 | Pipeline stops if any required value is invalid. |
| started before analysis window | warning | 2 | Trips from 30 Nov 2025; excluded. |
| analysis trips | info | 987,265 | Unique rides started in the window. |
| missing start station | warning | 3 | Kept in demand totals; excluded from station flows. |
| missing end station | warning | 5,180 | Departure only; reported as undocked trips. |
| ended at a New York City station | info | 2,875 | Cross-river trips; departure only. |
| negative duration (DST fall-back) | warning | 18 | All started in the repeated 01:00 hour on 1 Nov 2026; one hour added. |
| trip spans DST spring-forward gap | warning | 6 | One hour removed. |
| started in ambiguous fall-back hour | info | 187 | Retained; only negative cases can be corrected. |
| negative duration after correction | critical | 0 | Must be zero. |
| duration over 24 hours | warning | 590 | Kept for flows; excluded from duration KPIs. |
| station ID with more than one name | warning | 1 | JC118 standardised to its most frequent name. |
| calendar days with no trips | warning | 1 | 23 Feb 2026; kept as a zero day. |

All checks: [dq_checks.csv](outputs/tables/dq_checks.csv). The publisher already removes staff servicing trips and trips under 60 seconds; the pipeline confirms that no trip is under 60 seconds.

## Business analysis and dashboard documents

| Document | Contents |
|---|---|
| [KPI definitions](docs/kpi_definitions.md) | Formulas, grain, owners and interpretation |
| [BRD, user stories and UAT](docs/brd_user_stories_uat.md) | Business requirements, acceptance criteria, 12 UAT cases and traceability |
| [Process map and Power Automate spec](docs/process_map_automation.md) | As-is and to-be swimlanes, three flows and controls |
| [BPMN 2.0 model](docs/to_be_rebalancing.bpmn) | Editable to-be process with diagram layout (bpmn.io, Camunda Modeler) |
| [Dashboard specification](docs/dashboard_spec.md) | Power BI star schema, DAX measures, six pages, Tableau notes |

## How to reproduce

Run from the repository root with Python 3.10 or later:

```bash
python -m venv .venv
source .venv/bin/activate
python -m pip install -r requirements.txt
python scripts/download_data.py
python scripts/run_pipeline.py
python -m pytest tests -v
```

The download is about 36 MB of zipped CSV files. The pipeline creates `outputs/bikeshare_rebalancing.duckdb`. To inspect a result:

```bash
python -c "import duckdb; c=duckdb.connect('outputs/bikeshare_rebalancing.duckdb', read_only=True); print(c.sql('SELECT * FROM kpi_am_peak_monthly'))"
```

SQL files in `sql/` run in numeric order after the pipeline loads the raw trips and the capacity snapshot.

## Repository structure

```text
data/reference/     Source manifest, capacity snapshot and attribution
scripts/            Download and analysis pipeline
sql/                Staging and data-quality checks, demand KPIs, rebalancing analysis
docs/               KPI definitions, requirements, process map, BPMN and dashboard specification
outputs/tables/     Generated analysis tables and pipeline_summary.json
outputs/charts/     SVG charts
outputs/bi/         Star-schema extracts for Power BI or Tableau
tests/              Data, pipeline and documentation checks
```

## Limitations

- **Net flow is a proxy.** The trip files contain no bike counts or dock status, so empty and full events are not observed directly. Net flow measures rider-driven pressure before any rebalancing.
- **Arrivals from New York City are missing.** Trips that start in Manhattan and end in Jersey City are published in the New York files, which were not loaded. Waterfront stations such as Exchange Pl may receive more bikes than shown.
- **Capacity is a December 2026 snapshot** and may differ from capacity during the analysis period.
- **The holdout is one season.** September-November follows a summer development period; ranking should be refreshed as seasons change.
- **No cost data.** Crew hours, van moves and rider complaints are not published, so the analysis does not estimate savings.
- **Pilot sizing assumes independent station-weeks.** Weather and events affect all stations in the same week; the pilot analysis should model week effects.
