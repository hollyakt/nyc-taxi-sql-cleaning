"""Orchestrate the SQL pipeline: walk sql/*/ in numeric order, executing
each .sql file against a DuckDB database. The first query result of each
file is printed so the run reads like a build log.

Parameters used by individual SQL files are passed through DuckDB's
positional binding via duckdb.execute(query, parameters).
"""
from __future__ import annotations

import argparse
import re
import sys
import time
from pathlib import Path

import duckdb


_LINE_COMMENT = re.compile(r"--[^\n]*")


def split_statements(sql: str) -> list[str]:
    """Strip line comments, then split on ';' that aren't inside string literals.
    Adequate for the small set of files in sql/.
    """
    sql = _LINE_COMMENT.sub("", sql)
    statements, buf, in_single, in_double = [], [], False, False
    for ch in sql:
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        if ch == ";" and not (in_single or in_double):
            stmt = "".join(buf).strip()
            if stmt:
                statements.append(stmt)
            buf = []
        else:
            buf.append(ch)
    tail = "".join(buf).strip()
    if tail:
        statements.append(tail)
    return statements

ROOT = Path(__file__).resolve().parents[1]
DB_PATH = ROOT / "data" / "taxi.duckdb"
SQL_DIR = ROOT / "sql"

# TLC's CloudFront mirror — one month of Yellow Taxi trips. Swap month
# freely; the schema has been stable since 2015.
DEFAULT_MONTH = "2024-01"


def month_url(month: str) -> str:
    return f"https://d37ci6vzurychx.cloudfront.net/trip-data/yellow_tripdata_{month}.parquet"


def _scripts() -> list[Path]:
    return sorted(SQL_DIR.glob("*/*.sql"))


def _print_relation(con: duckdb.DuckDBPyConnection, stmt: str, bind: list | None) -> None:
    """Try to render a statement's result as a table; silently skip non-SELECTs."""
    try:
        rel = con.sql(stmt) if not bind else con.execute(stmt, bind).fetch_df()
    except duckdb.ParserException:
        return
    except Exception:
        return
    try:
        if hasattr(rel, "fetchall"):
            rows = rel.fetchall()
            desc = rel.description if hasattr(rel, "description") else None
        else:
            # already a DataFrame
            rows = list(rel.itertuples(index=False, name=None))
            desc = [(c, None) for c in rel.columns]
        if not rows:
            return
        cols = [d[0] for d in desc] if desc else [f"c{i}" for i in range(len(rows[0]))]
        print("    " + " | ".join(cols))
        for r in rows[:8]:
            print("    " + " | ".join(str(v) for v in r))
        if len(rows) > 8:
            print(f"    ... ({len(rows) - 8} more rows)")
    except Exception:
        pass


def _execute(con: duckdb.DuckDBPyConnection, sql: str, params: dict | None = None) -> None:
    """Execute possibly-multi-statement SQL with $named parameter substitution.
    DDL statements get executed silently; SELECTs/CTEs get a preview printed.
    """
    # Strip line comments first so $vars inside comment headers
    # don't get counted as bind parameters.
    sql_clean = _LINE_COMMENT.sub("", sql)
    rendered = sql_clean
    ordered_values: list = []
    for key, value in (params or {}).items():
        token = f"${key}"
        n = rendered.count(token)
        if n == 0:
            continue
        rendered = rendered.replace(token, "?")
        ordered_values.extend([value] * n)

    statements = split_statements(rendered)
    for stmt in statements:
        n_q = stmt.count("?")
        bind = ordered_values[:n_q] if n_q else None
        ordered_values = ordered_values[n_q:]
        # Always execute (DDL has side effects); separately try to render a preview.
        try:
            if bind:
                con.execute(stmt, bind)
            else:
                con.execute(stmt)
        except duckdb.Error as e:
            raise RuntimeError(f"Failed: {stmt[:80]}...\n  {e}") from None
        if stmt.lstrip().upper().startswith(("SELECT", "WITH")):
            _print_relation(con, stmt, bind)


PARAMS_FOR_FILE = {
    "01_load_raw.sql":       lambda args: {"month_url": month_url(args.month),
                                           "row_limit": args.row_limit},
    "03_zone_scd2_merge.sql": lambda args: {"as_of_date": "2024-06-01"},
    "02_as_of_query.sql":    lambda args: {"as_of_date": "2024-03-01"},
}


def run(args) -> None:
    DB_PATH.parent.mkdir(parents=True, exist_ok=True)
    if DB_PATH.exists() and args.fresh:
        DB_PATH.unlink()

    con = duckdb.connect(str(DB_PATH))
    try:
        con.execute("INSTALL httpfs")
        con.execute("LOAD httpfs")
    except Exception:
        pass

    scripts = _scripts()
    if not scripts:
        print("No SQL scripts found.", file=sys.stderr)
        sys.exit(1)

    for path in scripts:
        rel = path.relative_to(SQL_DIR)
        print(f"\n>>> {rel}")
        t0 = time.time()
        params = PARAMS_FOR_FILE.get(path.name, lambda _: {})(args)
        try:
            _execute(con, path.read_text(), params)
        except Exception as e:
            print(f"  ERROR: {e}", file=sys.stderr)
            raise
        print(f"  ({time.time() - t0:.2f}s)")

    con.close()
    print(f"\nDone. DuckDB file: {DB_PATH}")


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--month", default=DEFAULT_MONTH,
                    help="YYYY-MM, e.g. 2024-01")
    ap.add_argument("--row-limit", type=int, default=500_000,
                    help="LIMIT applied to the parquet read (default 500k)")
    ap.add_argument("--fresh", action="store_true",
                    help="Drop the existing DB before running")
    args = ap.parse_args()
    run(args)


if __name__ == "__main__":
    main()
