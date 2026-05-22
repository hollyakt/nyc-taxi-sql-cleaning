-- PIVOT: turn long (trips per hour) into wide (one row per day-of-week,
-- one column per hour-of-day). Useful for heatmaps and quick visual scans
-- of when demand peaks.
--
-- DuckDB supports the SQL standard PIVOT syntax.
CREATE OR REPLACE TABLE fact.demand_pivot AS
WITH long_form AS (
    SELECT
        dayname(pickup_ts)                 AS dow,
        extract('hour' FROM pickup_ts)     AS hour_of_day,
        COUNT(*)                           AS trips
    FROM staging.trips
    WHERE is_clean
    GROUP BY dow, hour_of_day
)
PIVOT long_form
ON hour_of_day IN (0,1,2,3,4,5,6,7,8,9,10,11,12,13,14,15,16,17,18,19,20,21,22,23)
USING SUM(trips)
GROUP BY dow
ORDER BY CASE dow
    WHEN 'Monday'    THEN 1 WHEN 'Tuesday'   THEN 2 WHEN 'Wednesday' THEN 3
    WHEN 'Thursday'  THEN 4 WHEN 'Friday'    THEN 5 WHEN 'Saturday'  THEN 6
    ELSE 7 END;

SELECT * FROM fact.demand_pivot;
