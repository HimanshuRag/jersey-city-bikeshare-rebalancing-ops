# KPI definitions

All KPIs are calculated in DuckDB by the SQL files in [sql/](../sql). Times are local (America/New_York). The analysis window is trips that started from 1 December 2025 up to, but not including, 1 December 2026. Targets marked *proposed* are suggestions for this case study, not the operator's published service levels.

| KPI | Formula | Grain | Owner | Interpretation / proposed target |
|---|---|---|---|---|
| Trips | Count of unique `ride_id` that started in the window | Day, month, station | Operations Analyst | Demand baseline. Duplicate copies of a ride across monthly files are counted once. |
| Trips per day | Trips / calendar days in the period | Month, year | Operations Analyst | Calendar days are used, so a day with no recorded trips counts as zero. |
| Member share % | Member trips / trips | Month | Marketing | Commuter dependence. Falls in summer as casual riding rises. |
| E-bike share % | Electric-bike trips / trips | Month | Fleet Manager | Drives battery-swap and charging workload. |
| Median trip duration (min) | Median of corrected duration, trips over 0 s and up to 24 h | Month, rider type, bike type | Operations Analyst | Durations are corrected for the two daylight-saving changes. |
| Long-trip share % | Trips over 45 min / trips with valid duration | Rider type, bike type | Customer Service | Indicator of overtime-fee disputes; 45 minutes is an analysis threshold, not a stated pricing rule. |
| Undocked trips per 1,000 | Trips with no end station × 1,000 / trips | Month, bike type | Fleet Manager | Bikes not returned to a station. Proposed target: below 4 per 1,000 outside winter. |
| Undocked over 24 h | Trips with no end station and duration over 24 h | Bike type | Fleet Manager / Asset Recovery | Candidate lost or stolen bikes; feeds the recovery queue. |
| Station departures / arrivals | Trips starting at / ending at a local station on the service date | Station-day | Operations Analyst | Arrivals exclude trips with no end station and trips ending at New York City stations. |
| Net flow | Arrivals − departures | Station-day, station-hour window | Rebalancing Lead | Negative: the station loses bikes (empty risk). Positive: it gains bikes (full-dock risk). |
| Bike deficit | Σ max(departures − arrivals, 0) over stations | Day | Rebalancing Lead | Bikes that would need to be delivered to restore every station's start-of-day stock. A workload proxy, not observed truck moves. |
| Imbalance ratio % | Σ \|net flow\| / Σ (departures + arrivals) | Day, month | Rebalancing Lead | Share of dock movements not offset at the same station in the same window. |
| Weekday AM net flow | Arrivals − departures between 07:00 and 09:59 on Monday-Friday | Station-day | Rebalancing Lead | Main operational KPI: the commuter peak empties residential stations and fills transit hubs. |
| AM bike deficit / dock pressure | Σ max(−AM net flow, 0) and Σ max(AM net flow, 0) across stations, per weekday | Day | Rebalancing Lead | Bikes needed at emptying stations and docks needed at filling stations before 07:00. |
| AM pressure ratio | \|average weekday AM net flow\| / dock capacity | Station | Rebalancing Lead | Above 1: one visit before 07:00 cannot absorb the peak, so a mid-peak visit or dock valet is required. Capacity is from a public snapshot. |
| High-imbalance day % | Station-days with \|daily net flow\| ≥ 10 / active station-days | Station | Rebalancing Lead | Persistence of a station's problem. |
| Priority-list coverage % | Holdout weekday-AM \|net flow\| at listed stations / all holdout weekday-AM \|net flow\| | List size (top 10/15/20/30) | Operations Manager | How much of the peak problem a fixed list addresses. The list is ranked on development months only. |
| Direction stability | Listed stations whose AM-peak sign is the same in development and holdout | List | Operations Manager | Whether "stock bikes" vs "clear docks" instructions remain valid. |

## Grain and periods

- **Station-day:** each local station from its first to last observed activity in the window, with zero-filled days. Stations are Jersey City (`JC`) and Hoboken (`HB`) IDs.
- **Development period:** December 2025 to August 2026. **Holdout period:** September to November 2026.
- **Service date:** start date for departures, end date for arrivals.

## Known exclusions

- Arrivals from trips that started in New York City are published in the New York files and are not loaded. Cross-river traffic out of the local network is reported separately.
- Staff rebalancing trips are removed by the publisher, so net flow describes rider demand before operator intervention.
