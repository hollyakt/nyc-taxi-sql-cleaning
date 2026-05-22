-- Slowly Changing Dimension Type 2 — initial build.
--
-- A Type-2 SCD keeps a row for every *version* of a dimension record.
-- Each row carries (valid_from, valid_to, is_current). When a zone's
-- borough or service_zone changes (the TLC has reassigned zones over the
-- years), we close the old row and open a new one.
--
-- This file does the *initial* load: every zone gets one open-ended row.
-- 03_zone_scd2_merge.sql then demonstrates merging in a v2 snapshot.

CREATE OR REPLACE SEQUENCE dim.seq_zone_sk START 1;

CREATE OR REPLACE TABLE dim.zone_scd2 (
    zone_sk      BIGINT PRIMARY KEY,
    zone_id      INTEGER NOT NULL,        -- natural key (LocationID)
    zone_name    VARCHAR,
    borough      VARCHAR,
    service_zone VARCHAR,
    valid_from   DATE NOT NULL,
    valid_to     DATE,                    -- NULL means "currently valid"
    is_current   BOOLEAN NOT NULL,
    row_hash     VARCHAR                  -- stored for cheap change detection
);

-- Seed: every v1 zone becomes a current open-ended SCD2 row.
INSERT INTO dim.zone_scd2
SELECT
    nextval('dim.seq_zone_sk')                          AS zone_sk,
    zone_id,
    zone_name,
    borough,
    service_zone,
    DATE '2009-01-01'                                   AS valid_from,
    NULL                                                AS valid_to,
    TRUE                                                AS is_current,
    md5(concat_ws('|', zone_name, borough, service_zone)) AS row_hash
FROM dim.zone;

SELECT
    COUNT(*)                              AS total_versions,
    SUM(is_current::INTEGER)              AS current_versions,
    MIN(valid_from)                       AS earliest_valid_from
FROM dim.zone_scd2;
