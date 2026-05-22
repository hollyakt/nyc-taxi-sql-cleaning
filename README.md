# NYC Taxi SQL Cleaning Pipeline

End-to-end SQL data-cleaning project over the **NYC Yellow Taxi** trip records (TLC public dataset). Built on **DuckDB**, it walks the data through five layers — profile, clean, dimension build, reshape, analytics — and showcases three advanced SQL patterns explicitly:

- **Recursive CTEs** to traverse the taxi-zone hierarchy
- **Slowly Changing Dimension Type 2** for versioned zone history with point-in-time queries
- **PIVOT / UNPIVOT** for wide↔long reshape of demand and quality-flag tables

The pipeline reads NYC TLC parquet directly from CloudFront over HTTPS — no pre-download or auth required.

## What it does, end to end

```
TLC parquet (CloudFront)
        │
        ▼
   raw.trips_yellow              ← exact copy of 1 month of yellow trips
   raw.taxi_zones_v1             ← zone lookup CSV
        │
        ▼   sql/01_profile/*
   dq.issue_catalog              ← named DQ issues with row counts & %
        │
        ▼   sql/02_clean/*
   staging.trips                 ← typed, with dq_flags bitmask + is_clean
   dq.outlier_review             ← IQR (Tukey) outliers, flagged not dropped
        │
        ▼   sql/03_dimensions/*
   dim.zone, dim.zone_edges      ← parent-child edges
   dim.zone_hierarchy            ← recursive walk: (root, descendant, depth, path[])
   dim.zone_scd2                 ← Type-2 with valid_from / valid_to / is_current
        │
        ▼   sql/04_reshape/*
   fact.demand_pivot             ← PIVOT: dow × hour_of_day
   dq.trip_issues_long           ← UNPIVOT: trip_id × failing-check
        │
        ▼   sql/05_analytics/*
   demand by zone × borough · point-in-time ("as-of") analysis
```

## Quickstart

```bash
pip install -r requirements.txt
python src/pipeline.py --month 2024-01 --row-limit 500000 --fresh
```

The runner walks `sql/*/*.sql` in numeric order, executing each file against `data/taxi.duckdb` and printing a preview of the result. Each SQL file is self-contained — you can open `data/taxi.duckdb` in the DuckDB CLI afterward and re-run any of them ad-hoc.

```bash
duckdb data/taxi.duckdb
> .read sql/05_analytics/02_as_of_query.sql
```

## What's actually in each layer

### 1. Profile — `sql/01_profile/`

[`01_data_profile.sql`](sql/01_profile/01_data_profile.sql) — count / null% / min / p01 / p50 / p99 / max for every numeric column. A real run surfaces things like:

| column          | min     | p01   | p50  | p99    | max      |
| --------------- | ------- | ----- | ---- | ------ | -------- |
| fare_amount     | -404.10 | -7.90 | 13.5 | 88.10  | 1616.50  |
| trip_distance   | 0.00    | 0.00  | 1.87 | 21.35  | 10879.28 |
| passenger_count | 0       | 0     | 1    | 5      | 8        |

[`02_quality_flags.sql`](sql/01_profile/02_quality_flags.sql) — twelve named issue checks emitted into `dq.issue_catalog`. From a real run of January 2024:

| issue                  | n      | % of rows |
| ---------------------- | ------ | --------- |
| same_pu_do             | 10,846 | 5.42      |
| negative_total         | 3,021  | 1.51      |
| negative_fare          | 3,013  | 1.51      |
| impossible_passengers  | 2,015  | 1.01      |
| dropoff_le_pickup      | 53     | 0.03      |

### 2. Clean — `sql/02_clean/`

[`01_staging.sql`](sql/02_clean/01_staging.sql) — typed copy of `raw.trips_yellow` with an 8-bit `dq_flags` bitmask attached per row. The cleaning philosophy is **flag, don't delete** — every raw row carries forward and downstream queries filter on `is_clean = TRUE`. The bitmask also unpacks to a `dq_failed_checks` list column for human inspection.

[`02_outliers.sql`](sql/02_clean/02_outliers.sql) — Tukey IQR fences (`Q1 − 1.5·IQR`, `Q3 + 1.5·IQR`) for fare and distance computed from the *clean* subset, then applied to all clean rows. Outliers go into `dq.outlier_review`, not into the trash.

### 3. Dimensions — `sql/03_dimensions/`

**Recursive CTE — taxi zone hierarchy.** The TLC zone lookup is implicitly three-level (zone → borough → service_zone). [`01_zone_hierarchy_recursive.sql`](sql/03_dimensions/01_zone_hierarchy_recursive.sql) builds an explicit edge list, then walks it with a `WITH RECURSIVE` CTE to produce a `(root, descendant, depth, path[])` table. After the walk:

| depth | nodes_at_depth |
| ----- | -------------- |
| 0     | 5 (service zones — Yellow Zone, Boro Zone, Airports, EWR, N/A) |
| 1     | 10 (boroughs)  |
| 2     | 265 (zones)    |

**SCD Type 2.** [`02_zone_scd2_init.sql`](sql/03_dimensions/02_zone_scd2_init.sql) seeds `dim.zone_scd2` with one open-ended row per zone (valid_from = 2009-01-01, valid_to = NULL, is_current = TRUE), plus a stored MD5 row-hash for cheap change detection.

[`03_zone_scd2_merge.sql`](sql/03_dimensions/03_zone_scd2_merge.sql) synthesizes a v2 snapshot (renames 5 zones, moves zone 138 from Queens → Manhattan), then performs the SCD-2 merge: close the superseded rows (`valid_to = as_of - 1 day`, `is_current = FALSE`) and insert the new versions. After the merge:

| zone_id | zone_name                       | borough   | valid_from   | valid_to     | is_current |
| ------- | ------------------------------- | --------- | ------------ | ------------ | ---------- |
| 138     | LaGuardia Airport               | Queens    | 2009-01-01   | 2024-05-31   | false      |
| 138     | LaGuardia Airport (renamed 2024)| Manhattan | 2024-06-01   | *(null)*     | true       |

### 4. Reshape — `sql/04_reshape/`

**PIVOT.** [`01_pivot_hour_dow.sql`](sql/04_reshape/01_pivot_hour_dow.sql) pivots `(dow, hour) → trips` into a `dow × 24-column hour` matrix using DuckDB's standard `PIVOT` syntax — the kind of table you'd drop straight into a heatmap.

**UNPIVOT.** [`02_unpivot_quality_flags.sql`](sql/04_reshape/02_unpivot_quality_flags.sql) does the reverse: unpacks the wide `dq_flags` bitmask in `staging.trips` into a long `(trip_id, issue)` table for issue-level reporting and dashboarding.

### 5. Analytics — `sql/05_analytics/`

[`01_demand_by_zone_borough.sql`](sql/05_analytics/01_demand_by_zone_borough.sql) — joins clean trips to the *current* SCD-2 row for each zone, rolls up to (service_zone, borough), and uses `RANK() OVER (PARTITION BY service_zone)` to rank boroughs within each service zone.

[`02_as_of_query.sql`](sql/05_analytics/02_as_of_query.sql) — the payoff of the SCD-2 design. Given any `$as_of_date`, it joins each trip to whichever version of the zone was valid at pickup time:

```sql
WHERE valid_from <= $as_of_date
  AND ($as_of_date < valid_to OR valid_to IS NULL)
```

This makes historical reports stay consistent even after the dimension is updated.

## Schemas

| Schema    | Purpose                                                                |
| --------- | ---------------------------------------------------------------------- |
| `raw`     | Untouched copies of source parquet / CSV.                              |
| `staging` | Typed, cleaned rows with DQ flags. No row deletion.                    |
| `dim`     | Conformed dimensions, incl. recursive hierarchy and SCD-2 history.     |
| `fact`    | Analytical facts (e.g. `fact.demand_pivot`).                           |
| `dq`      | Data-quality reporting tables (issue catalog, outliers, issues long).  |

DDL: [`sql/00_setup/00_schema.sql`](sql/00_setup/00_schema.sql).

## Why DuckDB

- Single-file embedded warehouse; no server to run.
- SQL standard support for `PIVOT`, `UNPIVOT`, `WITH RECURSIVE`, `LIST`, `MD5`, `quantile_cont`, etc.
- Reads remote parquet directly over HTTPS via `httpfs`, so the loader is `read_parquet('https://…')` — no pre-stage to disk.
- The DDL and queries port cleanly to Postgres or BigQuery with cosmetic changes (`PIVOT` becomes a CASE-WHEN aggregate; `LIST` → `ARRAY_AGG`).

## Repo layout

```
nyc-taxi-sql-cleaning/
├── src/
│   └── pipeline.py              # walks sql/* in order, runs each file
├── sql/
│   ├── 00_setup/                # schemas + parquet load
│   ├── 01_profile/              # data profile + DQ issue catalog
│   ├── 02_clean/                # staging with dq_flags bitmask + outliers
│   ├── 03_dimensions/           # recursive zone hierarchy + SCD2
│   ├── 04_reshape/              # PIVOT / UNPIVOT
│   └── 05_analytics/            # final analytical queries inc. as-of
├── data/                        # DuckDB file lives here (gitignored)
└── requirements.txt
```

## References

- TLC Trip Record Data: https://www.nyc.gov/site/tlc/about/tlc-trip-record-data.page
- DuckDB recursive CTE docs: https://duckdb.org/docs/sql/query_syntax/with#recursive-ctes
- Kimball, *The Data Warehouse Toolkit* — chapter on SCD Type 2.
