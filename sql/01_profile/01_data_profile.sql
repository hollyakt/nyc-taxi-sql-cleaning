-- Generic, schema-light data profile of raw.trips_yellow.
-- For every numeric column we emit: count, null %, min, p01, p50, p99, max.
-- This is the kind of report you run before deciding on cleaning thresholds.
WITH n AS (SELECT COUNT(*) AS total FROM raw.trips_yellow)
SELECT
    'passenger_count'   AS column_name,
    (SELECT total FROM n) AS rows,
    SUM(passenger_count IS NULL) AS nulls,
    ROUND(100.0 * SUM(passenger_count IS NULL) / (SELECT total FROM n), 2) AS null_pct,
    MIN(passenger_count) AS min,
    quantile_cont(passenger_count, 0.01) AS p01,
    quantile_cont(passenger_count, 0.50) AS p50,
    quantile_cont(passenger_count, 0.99) AS p99,
    MAX(passenger_count) AS max
FROM raw.trips_yellow
UNION ALL
SELECT 'trip_distance', (SELECT total FROM n),
       SUM(trip_distance IS NULL),
       ROUND(100.0 * SUM(trip_distance IS NULL) / (SELECT total FROM n), 2),
       MIN(trip_distance), quantile_cont(trip_distance, 0.01),
       quantile_cont(trip_distance, 0.50), quantile_cont(trip_distance, 0.99),
       MAX(trip_distance)
FROM raw.trips_yellow
UNION ALL
SELECT 'fare_amount', (SELECT total FROM n),
       SUM(fare_amount IS NULL),
       ROUND(100.0 * SUM(fare_amount IS NULL) / (SELECT total FROM n), 2),
       MIN(fare_amount), quantile_cont(fare_amount, 0.01),
       quantile_cont(fare_amount, 0.50), quantile_cont(fare_amount, 0.99),
       MAX(fare_amount)
FROM raw.trips_yellow
UNION ALL
SELECT 'tip_amount', (SELECT total FROM n),
       SUM(tip_amount IS NULL),
       ROUND(100.0 * SUM(tip_amount IS NULL) / (SELECT total FROM n), 2),
       MIN(tip_amount), quantile_cont(tip_amount, 0.01),
       quantile_cont(tip_amount, 0.50), quantile_cont(tip_amount, 0.99),
       MAX(tip_amount)
FROM raw.trips_yellow
UNION ALL
SELECT 'total_amount', (SELECT total FROM n),
       SUM(total_amount IS NULL),
       ROUND(100.0 * SUM(total_amount IS NULL) / (SELECT total FROM n), 2),
       MIN(total_amount), quantile_cont(total_amount, 0.01),
       quantile_cont(total_amount, 0.50), quantile_cont(total_amount, 0.99),
       MAX(total_amount)
FROM raw.trips_yellow
ORDER BY column_name;
