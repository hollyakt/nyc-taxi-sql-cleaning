-- Typed, cleaned staging layer. Every row from raw.trips_yellow carries forward,
-- but each gets a `dq_flags` bitmask describing which checks it failed and
-- an `is_clean` convenience column.
--
-- Cleaning philosophy: flag, don't delete. Keep the failing rows queryable
-- under staging.trips so anomaly investigation is possible. Downstream
-- fact tables filter on `is_clean = TRUE`.
CREATE OR REPLACE TABLE staging.trips AS
WITH base AS (
    SELECT
        ROW_NUMBER() OVER ()                              AS trip_id,
        tpep_pickup_datetime                              AS pickup_ts,
        tpep_dropoff_datetime                             AS dropoff_ts,
        date_diff('second',
                  tpep_pickup_datetime,
                  tpep_dropoff_datetime)                  AS duration_seconds,
        CAST(passenger_count AS INTEGER)                  AS passenger_count,
        trip_distance,
        PULocationID                                      AS pu_location_id,
        DOLocationID                                      AS do_location_id,
        payment_type,
        fare_amount,
        tip_amount,
        tolls_amount,
        congestion_surcharge,
        total_amount
    FROM raw.trips_yellow
),
flagged AS (
    SELECT
        b.*,
        -- Bit 0: missing pickup
        (CASE WHEN pickup_ts  IS NULL THEN 1 ELSE 0 END) << 0
        -- Bit 1: missing dropoff
      | (CASE WHEN dropoff_ts IS NULL THEN 1 ELSE 0 END) << 1
        -- Bit 2: dropoff <= pickup
      | (CASE WHEN dropoff_ts <= pickup_ts THEN 1 ELSE 0 END) << 2
        -- Bit 3: duration over 24h
      | (CASE WHEN duration_seconds > 86400 THEN 1 ELSE 0 END) << 3
        -- Bit 4: impossible passenger count
      | (CASE WHEN passenger_count = 0 OR passenger_count > 6 THEN 1 ELSE 0 END) << 4
        -- Bit 5: negative or absurd distance
      | (CASE WHEN trip_distance < 0 OR trip_distance > 100 THEN 1 ELSE 0 END) << 5
        -- Bit 6: any negative money column
      | (CASE WHEN fare_amount < 0 OR tip_amount < 0 OR total_amount < 0
              THEN 1 ELSE 0 END) << 6
        -- Bit 7: missing pickup/dropoff zone
      | (CASE WHEN pu_location_id IS NULL OR do_location_id IS NULL
              THEN 1 ELSE 0 END) << 7
                                                       AS dq_flags
    FROM base b
)
SELECT
    *,
    (dq_flags = 0)              AS is_clean,
    -- Bitmask → list of failing checks for human consumption.
    CASE
        WHEN dq_flags = 0 THEN []
        ELSE [
            CASE WHEN (dq_flags >> 0) & 1 = 1 THEN 'null_pickup' END,
            CASE WHEN (dq_flags >> 1) & 1 = 1 THEN 'null_dropoff' END,
            CASE WHEN (dq_flags >> 2) & 1 = 1 THEN 'dropoff_le_pickup' END,
            CASE WHEN (dq_flags >> 3) & 1 = 1 THEN 'duration_over_24h' END,
            CASE WHEN (dq_flags >> 4) & 1 = 1 THEN 'impossible_passengers' END,
            CASE WHEN (dq_flags >> 5) & 1 = 1 THEN 'bad_distance' END,
            CASE WHEN (dq_flags >> 6) & 1 = 1 THEN 'negative_money' END,
            CASE WHEN (dq_flags >> 7) & 1 = 1 THEN 'missing_location' END
        ]
    END                         AS dq_failed_checks
FROM flagged;

SELECT
    COUNT(*)                                   AS total_rows,
    SUM(is_clean::INTEGER)                     AS clean_rows,
    ROUND(100.0 * SUM(is_clean::INTEGER) / COUNT(*), 2) AS clean_pct
FROM staging.trips;
