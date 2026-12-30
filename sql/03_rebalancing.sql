-- 03_rebalancing.sql
-- Station-day flow balance, rebalancing workload proxy and evaluation of a station priority list.
-- Net flow = arrivals - departures. Negative = the station loses bikes over the day (donor, empty risk);
-- positive = it gains bikes (receiver, full-dock risk). Staff rebalancing trips are removed by the
-- publisher, so these flows show rider-driven imbalance before any operator intervention.
-- Development period: Dec 2025 - Aug 2026. Holdout period: Sep - Nov 2026.

CREATE OR REPLACE TABLE fct_station_day AS
WITH dep AS (
    SELECT start_station_id AS station_id, start_date AS service_date,
           COUNT(*) AS departures,
           COUNT(*) FILTER (WHERE day_type = 'weekday' AND start_hour BETWEEN 7 AND 9) AS am_departures
    FROM fct_trips
    WHERE start_station_id IS NOT NULL
    GROUP BY ALL
),
arr AS (
    SELECT end_station_id AS station_id, end_date AS service_date,
           COUNT(*) AS arrivals,
           COUNT(*) FILTER (WHERE ISODOW(ended_at) <= 5 AND HOUR(ended_at) BETWEEN 7 AND 9) AS am_arrivals
    FROM fct_trips
    WHERE end_type = 'system station' AND end_date < DATE '2026-12-01'
    GROUP BY ALL
),
span AS (
    SELECT station_id, MIN(service_date) AS first_date, MAX(service_date) AS last_date
    FROM (SELECT station_id, service_date FROM dep UNION ALL SELECT station_id, service_date FROM arr)
    GROUP BY station_id
),
cal AS (
    SELECT CAST(UNNEST(GENERATE_SERIES(TIMESTAMP '2025-12-01', TIMESTAMP '2026-11-30', INTERVAL 1 DAY)) AS DATE) AS service_date
),
grid AS (
    SELECT s.station_id, c.service_date
    FROM span s JOIN cal c ON c.service_date BETWEEN s.first_date AND s.last_date
)
SELECT
    g.station_id,
    g.service_date,
    STRFTIME(g.service_date, '%Y-%m') AS month,
    CASE WHEN g.service_date < DATE '2026-09-01' THEN 'development' ELSE 'holdout' END AS period,
    CASE WHEN ISODOW(g.service_date) <= 5 THEN 'weekday' ELSE 'weekend' END AS day_type,
    COALESCE(d.departures, 0) AS departures,
    COALESCE(a.arrivals, 0) AS arrivals,
    COALESCE(a.arrivals, 0) - COALESCE(d.departures, 0) AS net_flow,
    ABS(COALESCE(a.arrivals, 0) - COALESCE(d.departures, 0)) AS abs_net_flow,
    GREATEST(COALESCE(d.departures, 0) - COALESCE(a.arrivals, 0), 0) AS bike_deficit,
    GREATEST(COALESCE(a.arrivals, 0) - COALESCE(d.departures, 0), 0) AS bike_surplus,
    COALESCE(d.am_departures, 0) AS am_departures,
    COALESCE(a.am_arrivals, 0) AS am_arrivals,
    COALESCE(a.am_arrivals, 0) - COALESCE(d.am_departures, 0) AS am_net_flow
FROM grid g
LEFT JOIN dep d USING (station_id, service_date)
LEFT JOIN arr a USING (station_id, service_date);

-- System-wide daily workload proxy: bikes that would have to be delivered to deficit stations
-- to restore each station's start-of-day stock, if nothing were moved during the day.
CREATE OR REPLACE TABLE kpi_system_daily AS
SELECT
    service_date, month, period, day_type,
    SUM(departures) AS departures,
    SUM(arrivals) AS arrivals,
    SUM(bike_deficit) AS bike_deficit,
    SUM(abs_net_flow) AS abs_net_flow,
    ROUND(100.0 * SUM(abs_net_flow) / NULLIF(SUM(departures + arrivals), 0), 2) AS imbalance_ratio_pct
FROM fct_station_day
GROUP BY ALL
ORDER BY service_date;

CREATE OR REPLACE TABLE kpi_rebalancing_monthly AS
SELECT
    month,
    COUNT(*) AS days,
    ROUND(AVG(departures), 1) AS avg_daily_departures,
    ROUND(AVG(bike_deficit), 1) AS avg_daily_bike_deficit,
    MAX(bike_deficit) AS max_daily_bike_deficit,
    ROUND(100.0 * SUM(abs_net_flow) / SUM(departures + arrivals), 2) AS imbalance_ratio_pct
FROM kpi_system_daily
GROUP BY month
ORDER BY month;

CREATE OR REPLACE TABLE kpi_rebalancing_by_day_type AS
SELECT
    period, day_type, COUNT(*) AS days,
    ROUND(AVG(departures), 1) AS avg_daily_departures,
    ROUND(AVG(bike_deficit), 1) AS avg_daily_bike_deficit,
    ROUND(100.0 * SUM(abs_net_flow) / SUM(departures + arrivals), 2) AS imbalance_ratio_pct
FROM kpi_system_daily
GROUP BY ALL
ORDER BY period, day_type;

-- Weekday morning peak (07:00-09:59): commuters move bikes in one direction, so stations empty or fill
-- within three hours even when the full day nets out. This is the window rebalancing crews must prepare for.
CREATE OR REPLACE TABLE kpi_am_peak_monthly AS
SELECT
    month,
    COUNT(DISTINCT service_date) AS weekdays,
    ROUND(SUM(am_departures) / COUNT(DISTINCT service_date), 1) AS avg_am_departures,
    ROUND(SUM(GREATEST(-am_net_flow, 0)) / COUNT(DISTINCT service_date), 1) AS avg_am_bike_deficit,
    ROUND(SUM(GREATEST(am_net_flow, 0)) / COUNT(DISTINCT service_date), 1) AS avg_am_dock_pressure,
    ROUND(100.0 * SUM(ABS(am_net_flow)) / NULLIF(SUM(am_departures + am_arrivals), 0), 2) AS am_imbalance_ratio_pct
FROM fct_station_day
WHERE day_type = 'weekday'
GROUP BY month
ORDER BY month;

-- Station profile by period. High-imbalance day: |daily net flow| of 10 or more bikes.
CREATE OR REPLACE TABLE kpi_station_imbalance AS
WITH p AS (
    SELECT station_id, period, service_date, day_type, departures, arrivals, net_flow, abs_net_flow,
           am_net_flow FROM fct_station_day
    UNION ALL
    SELECT station_id, 'full year', service_date, day_type, departures, arrivals, net_flow, abs_net_flow,
           am_net_flow FROM fct_station_day
)
SELECT
    p.station_id, s.station_name, s.area, p.period,
    COUNT(*) AS active_days,
    COUNT(*) FILTER (WHERE day_type = 'weekday') AS active_weekdays,
    SUM(departures) AS departures,
    SUM(arrivals) AS arrivals,
    SUM(abs_net_flow) AS sum_abs_net_flow,
    ROUND(AVG(departures), 2) AS avg_daily_departures,
    ROUND(AVG(net_flow), 2) AS avg_daily_net_flow,
    ROUND(AVG(abs_net_flow), 2) AS avg_daily_abs_net_flow,
    ROUND(100.0 * AVG((abs_net_flow >= 10)::INT), 2) AS high_imbalance_day_pct,
    COALESCE(SUM(ABS(am_net_flow)) FILTER (WHERE day_type = 'weekday'), 0) AS sum_am_abs_net_flow,
    ROUND(COALESCE(AVG(am_net_flow) FILTER (WHERE day_type = 'weekday'), 0), 2) AS avg_weekday_am_net_flow,
    ROUND(COALESCE(AVG(ABS(am_net_flow)) FILTER (WHERE day_type = 'weekday'), 0), 2) AS avg_weekday_am_abs_net_flow,
    CASE WHEN AVG(net_flow) < 0 THEN 'loses bikes' ELSE 'gains bikes' END AS daily_direction,
    CASE WHEN COALESCE(AVG(am_net_flow) FILTER (WHERE day_type = 'weekday'), 0) < 0
         THEN 'empties (bike deficit)' ELSE 'fills (dock pressure)' END AS am_peak_direction
FROM p JOIN dim_station s USING (station_id)
GROUP BY ALL;

-- Rank stations on development data only, then measure how much holdout weekday-AM imbalance each list covers.
-- Compared with ranking by trip volume (the default "busiest stations first" approach) and a hindsight upper bound.
CREATE OR REPLACE TABLE kpi_priority_evaluation AS
WITH dev AS (
    SELECT station_id, avg_weekday_am_abs_net_flow, avg_daily_departures, avg_weekday_am_net_flow
    FROM kpi_station_imbalance WHERE period = 'development'
),
hold AS (
    SELECT station_id, sum_am_abs_net_flow, avg_weekday_am_net_flow, avg_weekday_am_abs_net_flow
    FROM kpi_station_imbalance WHERE period = 'holdout' AND active_weekdays > 0
),
ranked AS (
    SELECT
        h.station_id, h.sum_am_abs_net_flow,
        SIGN(d.avg_weekday_am_net_flow) = SIGN(h.avg_weekday_am_net_flow) AS same_direction,
        ROW_NUMBER() OVER (ORDER BY d.avg_weekday_am_abs_net_flow DESC NULLS LAST, h.station_id) AS rank_imbalance,
        ROW_NUMBER() OVER (ORDER BY d.avg_daily_departures DESC NULLS LAST, h.station_id) AS rank_volume,
        ROW_NUMBER() OVER (ORDER BY h.avg_weekday_am_abs_net_flow DESC, h.station_id) AS rank_hindsight
    FROM hold h LEFT JOIN dev d USING (station_id)
),
n AS (SELECT UNNEST([10, 15, 20, 30]) AS top_n),
total AS (SELECT SUM(sum_am_abs_net_flow) AS t, COUNT(*) AS stations FROM ranked)
SELECT
    n.top_n,
    MAX(total.stations) AS holdout_stations,
    ROUND(100.0 * n.top_n / MAX(total.stations), 2) AS share_of_stations_pct,
    ROUND(100.0 * SUM(r.sum_am_abs_net_flow) FILTER (WHERE r.rank_imbalance <= n.top_n) / MAX(total.t), 2) AS capture_imbalance_rank_pct,
    ROUND(100.0 * SUM(r.sum_am_abs_net_flow) FILTER (WHERE r.rank_volume <= n.top_n) / MAX(total.t), 2) AS capture_volume_rank_pct,
    ROUND(100.0 * SUM(r.sum_am_abs_net_flow) FILTER (WHERE r.rank_hindsight <= n.top_n) / MAX(total.t), 2) AS capture_hindsight_pct,
    COUNT(*) FILTER (WHERE r.rank_imbalance <= n.top_n AND r.same_direction) AS same_direction_stations,
    COUNT(*) FILTER (WHERE r.rank_imbalance <= n.top_n AND r.rank_volume <= n.top_n) AS overlap_with_volume_list
FROM n CROSS JOIN ranked r CROSS JOIN total
GROUP BY n.top_n
ORDER BY n.top_n;

-- Pareto of holdout weekday-AM imbalance across stations.
CREATE OR REPLACE TABLE kpi_imbalance_pareto AS
SELECT
    ROW_NUMBER() OVER (ORDER BY sum_am_abs_net_flow DESC, station_id) AS station_rank,
    station_id, station_name, sum_am_abs_net_flow,
    ROUND(100.0 * SUM(sum_am_abs_net_flow) OVER (ORDER BY sum_am_abs_net_flow DESC, station_id ROWS UNBOUNDED PRECEDING)
          / SUM(sum_am_abs_net_flow) OVER (), 2) AS cumulative_share_pct
FROM kpi_station_imbalance
WHERE period = 'holdout' AND active_weekdays > 0
ORDER BY station_rank;

-- Proposed weekday worklist from the latest three months (holdout), top 15 by average weekday-AM |net flow|.
-- Capacity comes from a public station_information snapshot (data/reference/station_capacity_snapshot.csv).
-- AM pressure ratio = |average weekday-AM net flow| / dock capacity. Above 1, one visit before 07:00 cannot
-- absorb the peak even if the station starts completely empty (or full), so an in-peak intervention is needed.
CREATE OR REPLACE TABLE proposed_rebalancing_worklist AS
WITH top AS (
    SELECT *
    FROM kpi_station_imbalance
    WHERE period = 'holdout'
    QUALIFY ROW_NUMBER() OVER (ORDER BY avg_weekday_am_abs_net_flow DESC, station_id) <= 15
)
SELECT
    ROW_NUMBER() OVER (ORDER BY t.avg_weekday_am_abs_net_flow DESC, t.station_id) AS priority,
    t.station_id, t.station_name, t.area, t.am_peak_direction,
    t.avg_weekday_am_net_flow, t.avg_weekday_am_abs_net_flow,
    c.capacity AS dock_capacity,
    ROUND(ABS(t.avg_weekday_am_net_flow) / NULLIF(c.capacity, 0), 2) AS am_pressure_ratio,
    t.avg_daily_departures, t.avg_daily_net_flow, t.daily_direction,
    CASE
        WHEN c.capacity IS NULL OR c.capacity = 0 THEN 'Confirm capacity before planning'
        WHEN t.avg_weekday_am_net_flow < 0 AND ABS(t.avg_weekday_am_net_flow) <= c.capacity
            THEN 'Stock about ' || CAST(CEIL(-t.avg_weekday_am_net_flow) AS INT) || ' bikes by 07:00'
        WHEN t.avg_weekday_am_net_flow < 0
            THEN 'Fill by 07:00 and add a mid-peak delivery'
        WHEN t.avg_weekday_am_net_flow <= c.capacity
            THEN 'Free about ' || CAST(CEIL(t.avg_weekday_am_net_flow) AS INT) || ' docks by 07:00'
        ELSE 'Empty by 07:00 and add a mid-peak collection or dock valet'
    END AS proposed_am_action
FROM top t
LEFT JOIN ref_station_capacity c USING (station_id)
ORDER BY priority;

-- Station-week outcome for pilot sizing: mean weekday-AM |net flow| per worklist station and full holdout week.
CREATE OR REPLACE TABLE pilot_station_weeks AS
SELECT station_id, DATE_TRUNC('week', service_date) AS week_start,
       COUNT(*) AS weekdays, AVG(ABS(am_net_flow)) AS avg_am_abs_net_flow
FROM fct_station_day
WHERE period = 'holdout' AND day_type = 'weekday'
  AND station_id IN (SELECT station_id FROM proposed_rebalancing_worklist)
GROUP BY ALL
HAVING COUNT(*) = 5;
