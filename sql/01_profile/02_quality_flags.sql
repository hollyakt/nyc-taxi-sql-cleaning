-- Catalog of data-quality issues found in raw.trips_yellow.
-- Each row of dq.issue_catalog is one named issue with a row count.
-- This is a *report*, not a filter — staging.trips applies the flags later.
CREATE OR REPLACE TABLE dq.issue_catalog AS
WITH counts AS (
    SELECT
        SUM(CASE WHEN tpep_pickup_datetime IS NULL THEN 1 ELSE 0 END)                 AS null_pickup,
        SUM(CASE WHEN tpep_dropoff_datetime IS NULL THEN 1 ELSE 0 END)                AS null_dropoff,
        SUM(CASE WHEN tpep_dropoff_datetime <= tpep_pickup_datetime THEN 1 ELSE 0 END) AS dropoff_le_pickup,
        SUM(CASE WHEN date_diff('hour', tpep_pickup_datetime, tpep_dropoff_datetime) > 24
                 THEN 1 ELSE 0 END)                                                   AS duration_over_24h,
        SUM(CASE WHEN passenger_count = 0 OR passenger_count > 6 THEN 1 ELSE 0 END)   AS impossible_passengers,
        SUM(CASE WHEN trip_distance < 0  THEN 1 ELSE 0 END)                           AS negative_distance,
        SUM(CASE WHEN trip_distance > 100 THEN 1 ELSE 0 END)                          AS trip_over_100mi,
        SUM(CASE WHEN fare_amount < 0   THEN 1 ELSE 0 END)                            AS negative_fare,
        SUM(CASE WHEN total_amount < 0  THEN 1 ELSE 0 END)                            AS negative_total,
        SUM(CASE WHEN tip_amount < 0    THEN 1 ELSE 0 END)                            AS negative_tip,
        SUM(CASE WHEN PULocationID IS NULL OR DOLocationID IS NULL THEN 1 ELSE 0 END) AS missing_location,
        SUM(CASE WHEN PULocationID = DOLocationID THEN 1 ELSE 0 END)                  AS same_pu_do,
        COUNT(*)                                                                      AS total_rows
    FROM raw.trips_yellow
)
SELECT issue, n,
       ROUND(100.0 * n / total_rows, 3) AS pct_of_rows
FROM counts
UNPIVOT (
    n FOR issue IN (
        null_pickup, null_dropoff, dropoff_le_pickup, duration_over_24h,
        impossible_passengers, negative_distance, trip_over_100mi,
        negative_fare, negative_total, negative_tip, missing_location, same_pu_do
    )
)
ORDER BY n DESC;

SELECT * FROM dq.issue_catalog;
