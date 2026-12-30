# Dashboard specification (Power BI; Tableau equivalent noted)

**Audience:** Operations Manager, Rebalancing Lead, Fleet Manager. **Refresh:** daily at 05:00 local time after the pipeline runs. **Source:** the star-schema extracts in [outputs/bi/](../outputs/bi) plus `proposed_rebalancing_worklist.csv`.

## Data model

| Table | Grain | Key columns | Relationship |
|---|---|---|---|
| `bi_fact_station_day` | Station × service date | station_id, service_date, departures, arrivals, net_flow, bike_deficit, bike_surplus, am_departures, am_arrivals, am_net_flow | Many-to-one to both dimensions |
| `bi_dim_station` | Station | station_id, station_name, area, lat, lng, dock_capacity, worklist_priority | One-to-many to fact |
| `bi_dim_date` | Day | date, month, period, day_type, iso_weekday | One-to-many to fact (mark as date table) |

## Measures (DAX)

```DAX
Departures      = SUM ( bi_fact_station_day[departures] )
Arrivals        = SUM ( bi_fact_station_day[arrivals] )
Abs Net Flow    = SUMX ( bi_fact_station_day, ABS ( bi_fact_station_day[net_flow] ) )
Imbalance Ratio % = DIVIDE ( [Abs Net Flow], [Departures] + [Arrivals] ) * 100
Bike Deficit    = SUM ( bi_fact_station_day[bike_deficit] )
Days            = DISTINCTCOUNT ( bi_dim_date[date] )
Avg Daily Bike Deficit = DIVIDE ( CALCULATE ( [Bike Deficit] ), [Days] )
AM Abs Net Flow =
    CALCULATE ( SUMX ( bi_fact_station_day, ABS ( bi_fact_station_day[am_net_flow] ) ),
                bi_dim_date[day_type] = "weekday" )
AM Imbalance Ratio % =
    DIVIDE ( [AM Abs Net Flow],
             CALCULATE ( SUM ( bi_fact_station_day[am_departures] ) + SUM ( bi_fact_station_day[am_arrivals] ),
                         bi_dim_date[day_type] = "weekday" ) ) * 100
Avg Weekday AM Net Flow =
    CALCULATE ( AVERAGE ( bi_fact_station_day[am_net_flow] ), bi_dim_date[day_type] = "weekday" )
AM Pressure Ratio =
    DIVIDE ( ABS ( [Avg Weekday AM Net Flow] ), MAX ( bi_dim_station[dock_capacity] ) )
```

`Imbalance Ratio %` must be evaluated at station-day grain before summing; the measure above does this because `ABS` is applied row by row in `SUMX`. Do not compute it from monthly totals of net flow, which cancel out.

## Pages

| Page | Visuals | Purpose |
|---|---|---|
| 1. Overview | KPI cards: trips per day, member share, e-bike share, imbalance ratio (day), AM imbalance ratio, undocked per 1,000. Line: trips per day by month. | Monthly service review |
| 2. Morning peak | Line: AM vs whole-day imbalance ratio by month. Column: weekday departures by hour. Map: stations sized by \|AM net flow\|, red = empties, blue = fills. | Show where the workload comes from |
| 3. Worklist | Table of the 15 priority stations: direction, avg AM net flow, capacity, AM pressure ratio (conditional formatting above 1), action. Drill-through to station detail. | Daily dispatch |
| 4. Station detail | Daily net flow line with ±10 reference lines, weekday vs weekend split, high-imbalance day %. | Root-cause and override decisions |
| 5. Fleet | Undocked trips per 1,000 by month and bike type; undocked over 24 h. | Asset recovery |
| 6. Data quality | Table of `dq_checks.csv` with severity icons; last refresh time; zero-trip days. | Trust in the numbers |

**Slicers:** period (development/holdout), month, area (JC/HB), day type. **Row-level security:** none needed; no rider data. **Tableau:** use the same three extracts with relationships on station_id and date; the measures translate to calculated fields with `{FIXED station_id, service_date : ...}` for the absolute values.

## Acceptance checks for the dashboard

- Overview cards equal `kpi_overall.csv` and `pipeline_summary.json`.
- The September-November weekday AM imbalance ratio equals the `holdout_weekday_am_imbalance_pct` value in `pipeline_summary.json`.
- The worklist page matches `proposed_rebalancing_worklist.csv` row for row.
