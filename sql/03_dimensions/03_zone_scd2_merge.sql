-- Merge a v2 snapshot of taxi zones into the SCD2 dimension.
--
-- Procedure for SCD-Type-2 merge:
--   1. Detect which natural keys (zone_id) have a changed business-attribute
--      hash compared to the currently-open row.
--   2. For each changed natural key: close the current row (set valid_to =
--      AS_OF_DATE - 1, is_current = false) and insert a new open row.
--   3. Brand-new zone_ids that don't exist yet: just insert one new open row.
--   4. Zones present in v1 but absent in v2: leave open (no logical deletion);
--      a real warehouse might set an end-date instead.
--
-- Parameters:
--   $as_of_date            DATE — when the v2 snapshot becomes effective.
--
-- For demonstration we synthesize a "v2" snapshot by perturbing v1: pick
-- ~5 zones and rename them. This is what would happen in production if the
-- TLC reclassified a Bronx zone.

-- Build a synthetic v2 snapshot in raw.taxi_zones_v2 by tweaking v1.
CREATE OR REPLACE TABLE raw.taxi_zones_v2 AS
SELECT
    LocationID,
    -- Rename a handful of zones to force SCD2 inserts
    CASE
        WHEN LocationID IN (1, 13, 79, 138, 230) THEN Zone || ' (renamed 2024)'
        ELSE Zone
    END                                       AS Zone,
    -- Move zone 138 from Queens to Manhattan (demonstration only)
    CASE WHEN LocationID = 138 THEN 'Manhattan' ELSE Borough END AS Borough,
    service_zone
FROM raw.taxi_zones_v1;

-- Compare current SCD2 rows with the v2 snapshot.
WITH v2 AS (
    SELECT LocationID AS zone_id, Zone AS zone_name, Borough AS borough, service_zone,
           md5(concat_ws('|', Zone, Borough, service_zone)) AS row_hash
    FROM raw.taxi_zones_v2
),
current_scd2 AS (
    SELECT * FROM dim.zone_scd2 WHERE is_current
),
changes AS (
    SELECT v2.*, c.zone_sk AS prior_zone_sk
    FROM v2
    LEFT JOIN current_scd2 c USING (zone_id)
    WHERE c.zone_sk IS NULL                     -- new zone_id
       OR c.row_hash <> v2.row_hash              -- attribute change
)
-- Step 1: close the rows we're about to supersede.
UPDATE dim.zone_scd2
SET valid_to   = ($as_of_date::DATE) - INTERVAL 1 DAY,
    is_current = FALSE
WHERE zone_sk IN (SELECT prior_zone_sk FROM changes WHERE prior_zone_sk IS NOT NULL);

-- Step 2: insert the new versions.
INSERT INTO dim.zone_scd2
SELECT
    nextval('dim.seq_zone_sk'),
    c.zone_id,
    c.zone_name,
    c.borough,
    c.service_zone,
    $as_of_date::DATE                AS valid_from,
    NULL                             AS valid_to,
    TRUE                             AS is_current,
    c.row_hash
FROM (
    WITH v2 AS (
        SELECT LocationID AS zone_id, Zone AS zone_name, Borough AS borough, service_zone,
               md5(concat_ws('|', Zone, Borough, service_zone)) AS row_hash
        FROM raw.taxi_zones_v2
    ),
    current_scd2 AS (
        SELECT * FROM dim.zone_scd2 WHERE is_current
    )
    SELECT v2.*, c.zone_sk AS prior_zone_sk
    FROM v2 LEFT JOIN current_scd2 c USING (zone_id)
    WHERE c.zone_sk IS NULL OR c.row_hash <> v2.row_hash
) c;

-- Report: how the SCD2 looks after the merge.
SELECT
    COUNT(*)                          AS total_versions,
    SUM(is_current::INTEGER)          AS current_versions,
    COUNT(DISTINCT zone_id)           AS distinct_zone_ids,
    SUM(CASE WHEN NOT is_current THEN 1 ELSE 0 END) AS closed_versions
FROM dim.zone_scd2;

-- Spot-check the zones we modified — show their full history.
SELECT zone_id, zone_sk, zone_name, borough, valid_from, valid_to, is_current
FROM dim.zone_scd2
WHERE zone_id IN (1, 13, 79, 138, 230)
ORDER BY zone_id, valid_from;
