-- UNPIVOT: turn the wide DQ flag bitmask in staging.trips into a long
-- (trip_id, issue) report, one row per failing check.
-- Useful for plotting "which DQ issues affect which trips" or driving an
-- ops dashboard.
CREATE OR REPLACE TABLE dq.trip_issues_long AS
WITH wide AS (
    SELECT
        trip_id,
        ((dq_flags >> 0) & 1)::BOOLEAN AS null_pickup,
        ((dq_flags >> 1) & 1)::BOOLEAN AS null_dropoff,
        ((dq_flags >> 2) & 1)::BOOLEAN AS dropoff_le_pickup,
        ((dq_flags >> 3) & 1)::BOOLEAN AS duration_over_24h,
        ((dq_flags >> 4) & 1)::BOOLEAN AS impossible_passengers,
        ((dq_flags >> 5) & 1)::BOOLEAN AS bad_distance,
        ((dq_flags >> 6) & 1)::BOOLEAN AS negative_money,
        ((dq_flags >> 7) & 1)::BOOLEAN AS missing_location
    FROM staging.trips
    WHERE dq_flags <> 0
)
UNPIVOT wide
ON null_pickup, null_dropoff, dropoff_le_pickup, duration_over_24h,
   impossible_passengers, bad_distance, negative_money, missing_location
INTO NAME issue VALUE failed
;

-- The unpivot returns every (trip_id, issue) pair, including failed=FALSE.
-- Filter to only the actual failures.
CREATE OR REPLACE TABLE dq.trip_issues_long AS
SELECT trip_id, issue
FROM dq.trip_issues_long
WHERE failed;

-- Quick summary: how often does each issue appear?
SELECT issue, COUNT(*) AS n_trips
FROM dq.trip_issues_long
GROUP BY issue
ORDER BY n_trips DESC;
