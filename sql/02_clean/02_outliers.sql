-- IQR-based outlier detection. We compute lower/upper fences (Tukey: Q1 - 1.5*IQR,
-- Q3 + 1.5*IQR) for fare and distance, then mark trips outside the fences.
-- Result lives in dq.outlier_review for inspection — no rows dropped.
CREATE OR REPLACE TABLE dq.outlier_review AS
WITH bounds AS (
    SELECT
        quantile_cont(fare_amount, 0.25)                AS fare_q1,
        quantile_cont(fare_amount, 0.75)                AS fare_q3,
        quantile_cont(trip_distance, 0.25)              AS dist_q1,
        quantile_cont(trip_distance, 0.75)              AS dist_q3
    FROM staging.trips
    WHERE is_clean
),
fenced AS (
    SELECT
        fare_q1,  fare_q3,  fare_q3  - fare_q1                AS fare_iqr,
        dist_q1,  dist_q3,  dist_q3  - dist_q1                AS dist_iqr,
        fare_q1 - 1.5 * (fare_q3 - fare_q1) AS fare_lo,
        fare_q3 + 1.5 * (fare_q3 - fare_q1) AS fare_hi,
        dist_q1 - 1.5 * (dist_q3 - dist_q1) AS dist_lo,
        dist_q3 + 1.5 * (dist_q3 - dist_q1) AS dist_hi
    FROM bounds
)
SELECT
    t.trip_id,
    t.fare_amount,
    t.trip_distance,
    (t.fare_amount  NOT BETWEEN f.fare_lo  AND f.fare_hi)  AS fare_outlier,
    (t.trip_distance NOT BETWEEN f.dist_lo AND f.dist_hi)  AS distance_outlier
FROM staging.trips t, fenced f
WHERE t.is_clean
  AND (
      t.fare_amount   NOT BETWEEN f.fare_lo  AND f.fare_hi
   OR t.trip_distance NOT BETWEEN f.dist_lo AND f.dist_hi
  );

-- Summary: how many outliers total, and how they overlap.
SELECT
    COUNT(*)                                                    AS outlier_rows,
    SUM(fare_outlier::INTEGER)                                  AS fare_outliers,
    SUM(distance_outlier::INTEGER)                              AS distance_outliers,
    SUM((fare_outlier AND distance_outlier)::INTEGER)           AS both_outliers
FROM dq.outlier_review;
