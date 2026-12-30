-- 01_staging_dq.sql
-- Stage the raw trip histories, correct known timestamp issues and record data-quality checks.
-- Input: raw_trips (all columns VARCHAR, plus source_file), loaded by scripts/run_pipeline.py.
-- Analysis window: trips that STARTED from 2025-12-01 00:00 up to, but not including, 2026-12-01 00:00 (local time).

CREATE OR REPLACE TABLE stg_trips_typed AS
SELECT
    ride_id,
    rideable_type,
    member_casual,
    TRY_CAST(started_at AS TIMESTAMP) AS started_at,
    TRY_CAST(ended_at AS TIMESTAMP)   AS ended_at,
    NULLIF(TRIM(start_station_id), '')   AS start_station_id,
    NULLIF(TRIM(start_station_name), '') AS start_station_name,
    NULLIF(TRIM(end_station_id), '')     AS end_station_id,
    NULLIF(TRIM(end_station_name), '')   AS end_station_name,
    TRY_CAST(start_lat AS DOUBLE) AS start_lat,
    TRY_CAST(start_lng AS DOUBLE) AS start_lng,
    TRY_CAST(end_lat AS DOUBLE)   AS end_lat,
    TRY_CAST(end_lng AS DOUBLE)   AS end_lng,
    source_file,
    -- The same ride can appear in two consecutive monthly files; keep the copy from the earlier file.
    ROW_NUMBER() OVER (PARTITION BY ride_id ORDER BY source_file) AS ride_copy
FROM raw_trips;

-- Daylight-saving corrections (America/New_York, times are local):
--   * 2026-03-08 02:00 -> 03:00: a trip spanning the gap is recorded one hour too long.
--   * 2026-11-01 02:00 -> 01:00: a trip that started in the repeated hour can show an end time
--     before its start time; it is one hour longer than recorded.
CREATE OR REPLACE TABLE stg_trips AS
WITH base AS (
    SELECT *, EPOCH(ended_at - started_at) AS raw_seconds
    FROM stg_trips_typed
    WHERE ride_copy = 1
)
SELECT
    ride_id, rideable_type, member_casual, started_at, ended_at,
    start_station_id, start_station_name, end_station_id, end_station_name,
    start_lat, start_lng, end_lat, end_lng, source_file, raw_seconds,
    CASE
        WHEN raw_seconds < 0
             AND started_at >= TIMESTAMP '2026-11-01 01:00:00'
             AND started_at <  TIMESTAMP '2026-11-01 02:00:00' THEN 'fall_back_negative'
        WHEN started_at <  TIMESTAMP '2026-03-08 02:00:00'
             AND ended_at >= TIMESTAMP '2026-03-08 03:00:00' THEN 'spring_forward_span'
        ELSE 'none'
    END AS dst_adjustment,
    raw_seconds + CASE
        WHEN raw_seconds < 0
             AND started_at >= TIMESTAMP '2026-11-01 01:00:00'
             AND started_at <  TIMESTAMP '2026-11-01 02:00:00' THEN 3600
        WHEN started_at <  TIMESTAMP '2026-03-08 02:00:00'
             AND ended_at >= TIMESTAMP '2026-03-08 03:00:00' THEN -3600
        ELSE 0
    END AS duration_seconds,
    CASE
        WHEN end_station_id IS NULL THEN 'no end station'
        WHEN end_station_id LIKE 'JC%' OR end_station_id LIKE 'HB%' THEN 'system station'
        ELSE 'NYC station'
    END AS end_type,
    started_at >= TIMESTAMP '2025-12-01 00:00:00' AND started_at < TIMESTAMP '2026-12-01 00:00:00' AS in_window
FROM base;

-- One row per Jersey City / Hoboken station; the most frequent name is used where an ID has two names.
CREATE OR REPLACE TABLE dim_station AS
WITH ends AS (
    SELECT start_station_id AS station_id, start_station_name AS station_name, start_lat AS lat, start_lng AS lng
    FROM stg_trips WHERE in_window AND start_station_id IS NOT NULL
    UNION ALL
    SELECT end_station_id, end_station_name, end_lat, end_lng
    FROM stg_trips WHERE in_window AND end_type = 'system station'
),
names AS (
    SELECT station_id, station_name, COUNT(*) AS n,
           ROW_NUMBER() OVER (PARTITION BY station_id ORDER BY COUNT(*) DESC, station_name) AS rn
    FROM ends GROUP BY station_id, station_name
)
SELECT
    e.station_id,
    MAX(n.station_name) FILTER (WHERE n.rn = 1) AS station_name,
    CASE WHEN e.station_id LIKE 'HB%' THEN 'Hoboken (HB)' ELSE 'Jersey City (JC)' END AS area,
    ROUND(MEDIAN(e.lat), 5) AS lat,
    ROUND(MEDIAN(e.lng), 5) AS lng,
    COUNT(DISTINCT e.station_name) AS name_variants
FROM ends e
JOIN names n USING (station_id)
GROUP BY e.station_id;

-- Analysis fact: one row per unique ride that started in the window.
CREATE OR REPLACE TABLE fct_trips AS
SELECT
    t.*,
    CAST(started_at AS DATE) AS start_date,
    CAST(ended_at AS DATE)   AS end_date,
    STRFTIME(started_at, '%Y-%m') AS month,
    HOUR(started_at) AS start_hour,
    CASE WHEN ISODOW(started_at) <= 5 THEN 'weekday' ELSE 'weekend' END AS day_type,
    duration_seconds / 60.0 AS duration_min,
    duration_seconds > 0 AND duration_seconds <= 86400 AS valid_duration
FROM stg_trips t
WHERE in_window;

CREATE OR REPLACE TABLE dq_checks AS
SELECT * FROM (VALUES
    (1,  'source rows', 'info',
        (SELECT COUNT(*) FROM raw_trips), 'Rows in the 12 published monthly files.'),
    (2,  'duplicate ride_id copies', 'warning',
        (SELECT COUNT(*) FROM stg_trips_typed WHERE ride_copy > 1),
        'Same ride published in two consecutive monthly files; the later copy is removed.'),
    (3,  'duplicate copies with conflicting values', 'critical',
        (SELECT COUNT(*) FROM (SELECT ride_id FROM stg_trips_typed GROUP BY ride_id
                               HAVING COUNT(*) > 1 AND COUNT(DISTINCT (started_at, ended_at, start_station_id, end_station_id, rideable_type, member_casual)) > 1)),
        'Pipeline stops if two copies of one ride disagree.'),
    (4,  'unparseable timestamps or required values', 'critical',
        (SELECT COUNT(*) FROM stg_trips_typed WHERE started_at IS NULL OR ended_at IS NULL OR ride_id IS NULL
            OR rideable_type NOT IN ('classic_bike', 'electric_bike') OR member_casual NOT IN ('member', 'casual')),
        'Pipeline stops if any required value is invalid.'),
    (5,  'started before analysis window', 'warning',
        (SELECT COUNT(*) FROM stg_trips WHERE started_at < TIMESTAMP '2025-12-01'),
        'Trips from 30 Nov 2025 published in the December file; excluded.'),
    (6,  'started after analysis window', 'warning',
        (SELECT COUNT(*) FROM stg_trips WHERE started_at >= TIMESTAMP '2026-12-01'), 'Excluded.'),
    (7,  'analysis trips', 'info',
        (SELECT COUNT(*) FROM fct_trips), 'Unique rides that started in the 12-month window.'),
    (8,  'missing start station', 'warning',
        (SELECT COUNT(*) FROM fct_trips WHERE start_station_id IS NULL),
        'Counted in demand totals; excluded from station flows.'),
    (9,  'missing end station', 'warning',
        (SELECT COUNT(*) FROM fct_trips WHERE end_type = 'no end station'),
        'Bike not returned to a station; counted as a departure only and reported as an undocked trip.'),
    (10, 'ended at a New York City station', 'info',
        (SELECT COUNT(*) FROM fct_trips WHERE end_type = 'NYC station'),
        'Cross-river trips leave the local network; counted as departures only.'),
    (11, 'negative duration (DST fall-back)', 'warning',
        (SELECT COUNT(*) FROM fct_trips WHERE dst_adjustment = 'fall_back_negative'),
        'All started in the repeated 01:00 hour on 1 Nov 2026; one hour added.'),
    (12, 'trip spans DST spring-forward gap', 'warning',
        (SELECT COUNT(*) FROM fct_trips WHERE dst_adjustment = 'spring_forward_span'),
        'One hour removed from the recorded duration.'),
    (13, 'started in ambiguous fall-back hour', 'info',
        (SELECT COUNT(*) FROM fct_trips WHERE started_at >= TIMESTAMP '2026-11-01 01:00' AND started_at < TIMESTAMP '2026-11-01 02:00'),
        'Includes the negative-duration trips; others cannot be corrected and are retained.'),
    (14, 'negative duration after correction', 'critical',
        (SELECT COUNT(*) FROM fct_trips WHERE duration_seconds < 0), 'Must be zero after DST correction.'),
    (15, 'duration under 60 seconds', 'info',
        (SELECT COUNT(*) FROM fct_trips WHERE duration_seconds < 60),
        'Publisher removes trips under 60 seconds; expected to be zero.'),
    (16, 'duration over 24 hours', 'warning',
        (SELECT COUNT(*) FROM fct_trips WHERE duration_seconds > 86400),
        'Retained for flows and undocked-bike KPIs; excluded from duration KPIs.'),
    (17, 'station ID with more than one name', 'warning',
        (SELECT COUNT(*) FROM dim_station WHERE name_variants > 1),
        'Name standardised to the most frequent spelling.'),
    (18, 'start coordinates missing or outside study area', 'warning',
        (SELECT COUNT(*) FROM fct_trips WHERE start_lat IS NULL OR start_lat NOT BETWEEN 40.65 AND 40.80
            OR start_lng NOT BETWEEN -74.15 AND -73.95),
        'The same 3 trips that have no start station; no coordinates outside the Jersey City and Hoboken bounding box.'),
    (19, 'local stations', 'info',
        (SELECT COUNT(*) FROM dim_station), 'Jersey City (JC) and Hoboken (HB) station IDs seen in the window.')
) AS v(check_id, check_name, severity, result, treatment);
