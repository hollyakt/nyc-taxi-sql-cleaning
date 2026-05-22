-- Pull a single month of NYC Yellow Taxi trips directly from TLC's CloudFront
-- bucket into raw.trips_yellow. DuckDB reads remote parquet natively; no
-- pre-download step needed.
--
-- Parameters injected by src/pipeline.py via DuckDB's $variable binding:
--   $month_url          -- e.g. https://d37ci6vzurychx.cloudfront.net/.../yellow_tripdata_2024-01.parquet
--   $row_limit          -- LIMIT clause; pass a large number for all rows
INSTALL httpfs;
LOAD httpfs;

CREATE OR REPLACE TABLE raw.trips_yellow AS
SELECT *
FROM read_parquet($month_url)
LIMIT $row_limit;

-- Taxi zone lookup: the TLC publishes a small CSV that maps zone IDs
-- to (Borough, Zone, service_zone). We treat this as a v1 snapshot of the
-- dimension; later SQL files in 03_dimensions/ build the SCD2 on top.
CREATE OR REPLACE TABLE raw.taxi_zones_v1 AS
SELECT *
FROM read_csv_auto(
    'https://d37ci6vzurychx.cloudfront.net/misc/taxi_zone_lookup.csv'
);

-- Quick row counts so the loader can sanity-check the pull.
SELECT 'trips_yellow'      AS table_name, COUNT(*) AS rows FROM raw.trips_yellow
UNION ALL
SELECT 'taxi_zones_v1'     AS table_name, COUNT(*) FROM raw.taxi_zones_v1;
