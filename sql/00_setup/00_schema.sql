-- DuckDB schemas keep the layers cleanly separated.
CREATE SCHEMA IF NOT EXISTS raw;       -- exact copy of the source
CREATE SCHEMA IF NOT EXISTS staging;   -- typed, cleaned, with DQ flags
CREATE SCHEMA IF NOT EXISTS dim;       -- conformed dimensions (incl. SCD2)
CREATE SCHEMA IF NOT EXISTS fact;      -- analytical facts
CREATE SCHEMA IF NOT EXISTS dq;        -- data-quality reporting
