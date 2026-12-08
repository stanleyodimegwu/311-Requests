"""Build the clean, ref, and analytics layers from raw, check the results, and
optionally prove that running the build again changes nothing.

Run from the project root with the virtual environment active:

    python scripts/run_pipeline.py                build everything, then run the checks
    python scripts/run_pipeline.py --checks-only  run the checks without rebuilding
    python scripts/run_pipeline.py --rerun-test   build twice and compare table fingerprints

The raw table must already be loaded (see scripts/load_raw.psql). The raw table is checked
before anything is rebuilt, so bad raw data stops the run while the existing tables are
untouched. The run stops at the first failed step and exits with a non-zero code.
"""
import argparse
import os
import sys
import time
from pathlib import Path

import psycopg
from dotenv import load_dotenv

ROOT = Path(__file__).resolve().parent.parent
SQL_DIR = ROOT / "sql"

SETUP_SCRIPTS = ["00_create_schemas.sql", "01_create_raw_requests.sql"]
BUILD_SCRIPTS = [
    "03_build_clean_case_interactions.sql",
    "04_build_clean_service_requests.sql",
    "06_create_ref_request_type_map.sql",
    "07_build_calendar_and_monthly.sql",
    "08_build_yearly_by_department.sql",
    "09_build_type_seasonality.sql",
    "10_build_repeat_reports.sql",
]
# Each SQL file may end with read-only check queries after this marker. They are for
# people running the file by hand; the pipeline runs its own checks below instead.
CHECK_MARKER = "-- Checks (read-only)"

FINGERPRINT_TABLES = [
    "clean.case_interactions",
    "clean.service_requests",
    "ref.request_type_map",
    "ref.calendar",
    "analytics.monthly_requests_by_type",
    "analytics.yearly_requests_by_department",
    "analytics.type_seasonality",
    "analytics.case_interaction_counts",
    "analytics.repeat_reports_by_type",
    "analytics.repeat_reports_by_year",
]

SERVICE_FILTER = "subject = 'Service Request' AND case_status IN ('Closed', 'Open', 'In-Progress')"
DATE_PATTERN = r"^\d{4} [A-Z][a-z]{2} \d{2} \d{2}:\d{2}:\d{2} (AM|PM)$"
GEOMETRY_PATTERN = r"^POINT \(-?[0-9.]+ -?[0-9.]+\)$"

# Each check is a description and a query that returns one row with one boolean.
CHECKS = [
    ("raw.requests has rows",
     "SELECT count(*) > 0 FROM raw.requests"),
    ("raw key index on (case_id, interaction_id) exists",
     "SELECT EXISTS (SELECT 1 FROM pg_indexes WHERE schemaname = 'raw' "
     "AND indexname = 'requests_case_interaction')"),
    ("raw dates, interaction IDs, and geometry all have the expected format",
     f"""SELECT count(*) = 0 FROM raw.requests
         WHERE open_date !~ '{DATE_PATTERN}'
            OR closed_date !~ '{DATE_PATTERN}'
            OR replace(interaction_id, ',', '') !~ '^\\d{{12}}$'
            OR geometry !~ '{GEOMETRY_PATTERN}'"""),
    ("clean.case_interactions has one row per raw service request row",
     f"""SELECT (SELECT count(*) FROM clean.case_interactions)
              = (SELECT count(*) FROM raw.requests WHERE {SERVICE_FILTER})"""),
    ("clean.case_interactions coordinates are set in pairs and lie inside Winnipeg",
     """SELECT count(*) = 0 FROM clean.case_interactions
         WHERE (longitude IS NULL) <> (latitude IS NULL)
            OR (longitude IS NOT NULL AND (longitude NOT BETWEEN -97.5 AND -96.8
                                           OR latitude NOT BETWEEN 49.6 AND 50.1))"""),
    ("clean.service_requests has one row per distinct raw service request case",
     f"""SELECT (SELECT count(*) FROM clean.service_requests)
              = (SELECT count(DISTINCT case_id) FROM raw.requests WHERE {SERVICE_FILTER})"""),
    ("opened_at is never NULL, and closed_at is NULL only for Open and In-Progress cases",
     """SELECT count(*) = 0 FROM clean.service_requests
         WHERE opened_at IS NULL
            OR (closed_at IS NULL) <> (case_status IN ('Open', 'In-Progress'))"""),
    ("every service request case has interaction counts",
     """SELECT (SELECT count(*) FROM analytics.case_interaction_counts)
              = (SELECT count(*) FROM clean.service_requests)"""),
    ("interaction counts add up to the rows in clean.case_interactions",
     """SELECT (SELECT sum(interactions) FROM analytics.case_interaction_counts)
              = (SELECT count(*) FROM clean.case_interactions)"""),
    ("monthly table total equals the number of cases",
     """SELECT (SELECT sum(cases) FROM analytics.monthly_requests_by_type)
              = (SELECT count(*) FROM clean.service_requests)"""),
    ("yearly department total equals the monthly total for 2009-2025",
     """SELECT (SELECT sum(cases) FROM analytics.yearly_requests_by_department)
              = (SELECT sum(cases) FROM analytics.monthly_requests_by_type
                 WHERE month_start >= '2009-01-01' AND month_start < '2026-01-01')"""),
    ("repeat-report tables add up to the number of cases and extra interactions",
     """SELECT (SELECT sum(cases) FROM analytics.repeat_reports_by_type)
              = (SELECT count(*) FROM clean.service_requests)
          AND (SELECT sum(extra_interactions) FROM analytics.repeat_reports_by_type)
              = (SELECT count(*) FROM clean.case_interactions)
              - (SELECT count(*) FROM clean.service_requests)"""),
    ("type_seasonality has one row per type in 2009-2025",
     """SELECT (SELECT count(*) FROM analytics.type_seasonality)
              = (SELECT count(*) FROM (SELECT DISTINCT reason, type
                    FROM analytics.monthly_requests_by_type
                    WHERE month_start >= '2009-01-01' AND month_start < '2026-01-01') t)"""),
    ("ref.calendar has one row for every day between its first and last date",
     "SELECT count(*) = max(cal_date) - min(cal_date) + 1 FROM ref.calendar"),
    ("ref.request_type_map is not empty",
     "SELECT count(*) > 0 FROM ref.request_type_map"),
]


RAW_CHECKS = CHECKS[:3]     # run before building, so bad raw data never reaches the derived tables
BUILD_CHECKS = CHECKS[3:]   # run after building


def connect():
    load_dotenv(ROOT / ".env")
    return psycopg.connect(
        host=os.environ["PGHOST"],
        port=os.environ["PGPORT"],
        user=os.environ["PGUSER"],
        password=os.getenv("PGPASSWORD"),
        dbname=os.environ["PGDATABASE"],
        autocommit=True,
    )


def scalar(conn, sql):
    return conn.execute(sql).fetchone()[0]


def ensure_log(conn):
    conn.execute(
        """CREATE TABLE IF NOT EXISTS public.load_log (
               id      serial PRIMARY KEY,
               run_at  timestamptz DEFAULT now(),
               step    text,
               status  text,
               seconds numeric,
               detail  text)"""
    )


def log(conn, step, status, seconds, detail=""):
    conn.execute(
        "INSERT INTO public.load_log (step, status, seconds, detail) VALUES (%s, %s, %s, %s)",
        (step, status, round(seconds, 2), detail),
    )


def run_script(conn, name):
    sql = (SQL_DIR / name).read_text().split(CHECK_MARKER)[0]
    start = time.time()
    try:
        conn.execute(sql)
    except Exception as exc:
        conn.rollback()  # clear any half-open transaction before logging
        seconds = time.time() - start
        log(conn, name, "failed", seconds, str(exc).splitlines()[0][:300])
        print(f"  FAILED  {name}: {exc}")
        sys.exit(1)
    seconds = time.time() - start
    log(conn, name, "ok", seconds)
    print(f"  ok      {name}  ({seconds:.1f}s)")


def prepare(conn):
    """Create the schemas and raw table if needed, then check the raw data."""
    for name in SETUP_SCRIPTS:
        run_script(conn, name)
    raw_rows = scalar(conn, "SELECT count(*) FROM raw.requests")
    if raw_rows == 0:
        print("raw.requests is empty. Load the export first (see scripts/load_raw.psql).")
        sys.exit(1)
    print(f"  raw.requests has {raw_rows:,} rows")
    print("\nChecking raw before building")
    if run_checks(conn, RAW_CHECKS):
        print("\nRaw data failed its checks, so nothing was rebuilt.")
        sys.exit(1)


def build(conn):
    for name in BUILD_SCRIPTS:
        run_script(conn, name)


def run_checks(conn, checks):
    failed = 0
    for description, sql in checks:
        start = time.time()
        try:
            passed = bool(scalar(conn, sql))
        except Exception as exc:
            conn.rollback()
            passed = False
            description = f"{description} (error: {str(exc).splitlines()[0][:120]})"
        seconds = time.time() - start
        log(conn, f"check: {description}", "pass" if passed else "FAIL", seconds)
        print(f"  {'pass' if passed else 'FAIL'}    {description}")
        failed += 0 if passed else 1
    return failed


def fingerprint(conn):
    """Row count and an order-independent checksum for every derived table."""
    result = {}
    for table in FINGERPRINT_TABLES:
        result[table] = conn.execute(
            f"""SELECT count(*),
                       COALESCE(sum((('x' || substr(md5(t::text), 1, 15))::bit(60)::bigint)::numeric), 0)
                FROM {table} t"""
        ).fetchone()
    result["raw.requests (row count only)"] = (scalar(conn, "SELECT count(*) FROM raw.requests"), 0)
    return result


def rerun_test(conn):
    prepare(conn)
    print("\nBuild 1")
    build(conn)
    first = fingerprint(conn)
    print("\nBuild 2")
    build(conn)
    second = fingerprint(conn)
    print("\nComparing the two builds")
    differences = 0
    for table, (count1, sum1) in first.items():
        count2, sum2 = second[table]
        same = (count1, sum1) == (count2, sum2)
        differences += 0 if same else 1
        print(f"  {'same' if same else 'DIFFERENT'}  {table}: {count1:,} rows")
    return differences


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument("--checks-only", action="store_true", help="run the checks without rebuilding")
    parser.add_argument("--rerun-test", action="store_true", help="build twice and compare the results")
    args = parser.parse_args()

    conn = connect()
    ensure_log(conn)
    started = time.time()

    if args.rerun_test:
        differences = rerun_test(conn)
        print("\nChecks after building")
        problems = differences + run_checks(conn, BUILD_CHECKS)
    elif args.checks_only:
        print("Checks")
        problems = run_checks(conn, CHECKS)
    else:
        prepare(conn)
        print("\nBuild")
        build(conn)
        print("\nChecks after building")
        problems = run_checks(conn, BUILD_CHECKS)

    print(f"\nFinished in {time.time() - started:.0f}s. "
          f"{'All good.' if problems == 0 else f'{problems} problem(s) found.'}")
    sys.exit(1 if problems else 0)


if __name__ == "__main__":
    main()
