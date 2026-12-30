-- 02_demand_kpis.sql
-- Demand, rider mix, trip duration and undocked-bike KPIs. Definitions: docs/kpi_definitions.md.

-- Calendar of the analysis window. Per-day KPIs divide by calendar days, so a day with no trips counts as zero.
CREATE OR REPLACE TABLE dim_calendar AS
SELECT CAST(UNNEST(GENERATE_SERIES(TIMESTAMP '2025-12-01', TIMESTAMP '2026-11-30', INTERVAL 1 DAY)) AS DATE) AS calendar_date;

CREATE OR REPLACE TABLE kpi_overall AS
SELECT
    COUNT(*) AS trips,
    (SELECT COUNT(*) FROM dim_calendar) AS days,
    (SELECT COUNT(*) FROM dim_calendar WHERE calendar_date NOT IN (SELECT start_date FROM fct_trips)) AS zero_trip_days,
    ROUND(COUNT(*) / (SELECT COUNT(*) FROM dim_calendar), 1) AS trips_per_day,
    ROUND(100.0 * AVG((member_casual = 'member')::INT), 2) AS member_share_pct,
    ROUND(100.0 * AVG((rideable_type = 'electric_bike')::INT), 2) AS ebike_share_pct,
    ROUND(MEDIAN(duration_min) FILTER (WHERE valid_duration), 2) AS median_duration_min,
    ROUND(100.0 * AVG((duration_min > 45)::INT) FILTER (WHERE valid_duration), 2) AS over_45_min_pct,
    COUNT(*) FILTER (WHERE end_type = 'no end station') AS undocked_trips,
    ROUND(1000.0 * COUNT(*) FILTER (WHERE end_type = 'no end station') / COUNT(*), 2) AS undocked_per_1000,
    COUNT(*) FILTER (WHERE end_type = 'NYC station') AS cross_river_trips,
    COUNT(DISTINCT start_station_id) AS start_stations
FROM fct_trips;

CREATE OR REPLACE TABLE kpi_by_month AS
WITH month_days AS (
    SELECT STRFTIME(calendar_date, '%Y-%m') AS month, COUNT(*) AS days FROM dim_calendar GROUP BY 1
)
SELECT
    month,
    COUNT(*) AS trips,
    MAX(md.days) AS days,
    ROUND(COUNT(*) / MAX(md.days), 1) AS trips_per_day,
    ROUND(100.0 * AVG((member_casual = 'member')::INT), 2) AS member_share_pct,
    ROUND(100.0 * AVG((rideable_type = 'electric_bike')::INT), 2) AS ebike_share_pct,
    ROUND(MEDIAN(duration_min) FILTER (WHERE valid_duration), 2) AS median_duration_min,
    COUNT(*) FILTER (WHERE end_type = 'no end station') AS undocked_trips,
    ROUND(1000.0 * COUNT(*) FILTER (WHERE end_type = 'no end station') / COUNT(*), 2) AS undocked_per_1000
FROM fct_trips
JOIN month_days md USING (month)
GROUP BY month
ORDER BY month;

CREATE OR REPLACE TABLE kpi_by_rider_bike AS
SELECT
    member_casual,
    rideable_type,
    COUNT(*) AS trips,
    ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS share_pct,
    ROUND(MEDIAN(duration_min) FILTER (WHERE valid_duration), 2) AS median_duration_min,
    ROUND(QUANTILE_CONT(duration_min, 0.9) FILTER (WHERE valid_duration), 2) AS p90_duration_min,
    ROUND(100.0 * AVG((duration_min > 45)::INT) FILTER (WHERE valid_duration), 2) AS over_45_min_pct,
    ROUND(1000.0 * COUNT(*) FILTER (WHERE end_type = 'no end station') / COUNT(*), 2) AS undocked_per_1000
FROM fct_trips
GROUP BY member_casual, rideable_type
ORDER BY member_casual DESC, rideable_type;

-- Average departures per calendar day, by weekday/weekend and start hour.
CREATE OR REPLACE TABLE kpi_hourly_profile AS
WITH day_counts AS (
    SELECT CASE WHEN ISODOW(calendar_date) <= 5 THEN 'weekday' ELSE 'weekend' END AS day_type, COUNT(*) AS n_days
    FROM dim_calendar GROUP BY 1
)
SELECT f.day_type, f.start_hour, COUNT(*) AS trips,
       ROUND(COUNT(*) / MAX(d.n_days), 2) AS avg_trips_per_day
FROM fct_trips f JOIN day_counts d USING (day_type)
GROUP BY f.day_type, f.start_hour
ORDER BY f.day_type, f.start_hour;

-- Undocked trips: no end station recorded. Over 24h = bike not recovered within a day.
CREATE OR REPLACE TABLE kpi_undocked AS
SELECT
    rideable_type,
    COUNT(*) AS trips,
    COUNT(*) FILTER (WHERE end_type = 'no end station') AS undocked_trips,
    ROUND(1000.0 * COUNT(*) FILTER (WHERE end_type = 'no end station') / COUNT(*), 2) AS undocked_per_1000,
    COUNT(*) FILTER (WHERE end_type = 'no end station' AND duration_seconds > 86400) AS undocked_over_24h,
    COUNT(*) FILTER (WHERE end_type <> 'no end station' AND duration_seconds > 86400) AS docked_over_24h
FROM fct_trips
GROUP BY rideable_type
ORDER BY rideable_type;

-- Calendar completeness check, added here because it needs dim_calendar.
INSERT INTO dq_checks
SELECT 20, 'calendar days with no trips', 'warning',
       (SELECT COUNT(*) FROM dim_calendar WHERE calendar_date NOT IN (SELECT start_date FROM fct_trips)),
       'No trips recorded on 23 Feb 2026; kept as a zero day in per-day KPIs and flagged on the dashboard.';
