# Winnipeg 311: what 18.6 million service contacts can and cannot tell us

A PostgreSQL and Python pipeline that loads the City of Winnipeg's public 311 data, cleans it into one row per service request, and answers three questions: which requests attract repeat contacts, how requests vary by season, and which request types are growing. Most of the work went into finding out what the data can support, so the findings come with their caveats.

![Service request cases by department](charts/growth_by_department.png)

## Questions and findings

All figures are from the 2026-11-25 export of the City's 311 Requests dataset. "Cases" are service requests, one row per case. Details and every check behind these numbers are in [`notes/data_inspection.md`](notes/data_inspection.md).

### 1. Which requests attract repeat contacts on the same case?

The answer depends on the era, because the share of cases with two or more linked interactions changed with how the City logged contacts.

![Repeat contacts by year](charts/repeat_reports_by_year.png)

- The share rose from about 1.4% (2010) to 7.6% (2019), then fell to about 2% from 2021. In 2016-2020 most extra interactions came from the Self Service channel (85-89% among channels with over 500), which was retired after 2021.
- Excluding form-named request types, the share fell from 2.4% (2022) to 0.8% (2025). One form type (a property tax instalment plan form) has a second interaction on 92.6% of its cases, and I estimate it accounts for about two-thirds of 2025's repeat cases.
- Within an era, the same kinds of type lead: potholes (17-24% in 2016-2020), hazardous tree reports, gushing water leaks, frozen catch basins, and dead animal pickup.
- Caveat: an interaction linked to a case may be a different resident or a follow-up. The data does not say which, and 13.6% of interactions link to more than one case. Results describe contacts linked to a case, not distinct reporters.

### 2. Are there seasonal patterns?

Yes, strongly at the level of individual request types. Department curves hide this because they mix opposing patterns.

![Seasonality of four request types](charts/seasonality_types.png)

- Frozen Catch Basin Priority 3: 99.4% of cases fall in February to April.
- Snow Removal Back Lanes: 81.7% in January to March. Boulevard Mowing: 78.4% in June to August.
- Tax Notice - Property peaks in the late spring, which looks like an administrative calendar and not weather (not verified).
- Public Works as a whole peaks in spring and summer even though its snow types peak in winter, because other types outweigh them.
- Caveat: the ranking covers the pre-2022 request types (types with 5,000+ cases and 8+ years of history). Some date-named pothole types may be seasonal because of how they are labelled, which I have not tested.

### 3. Which request types are growing?

Very little growth is sustained growth in an existing type. Most of what looks like growth is a step that coincides with a new request type, a new form, or a policy event.

- Comparing 2015-2017 with 2023-2025: Assessment and Taxation +88%, Parking +23%, Community Services +7%, Public Works 0%, Transit -1%, Animal Services -4%, Water and Waste -15%.
- Only 34% of cases are in request types that exist for the whole period, and 2022 was an overhaul of type names (1,286 types in use that year, against 650 in 2009). Type-level growth across 2022 is unreliable, so the headline is at department level.
- Form-named types (type names containing "vof") were 0.1% of cases in 2020, 11.8% in 2022, and about 30% in 2025-2026.
- The 2025 jump in Assessment and Taxation coincides with Manitoba replacing the Education Property Tax Credit with the Homeowners Affordability Tax Credit, which the City handled through self-declaration forms ([province's page](https://www.gov.mb.ca/finance/tao/hatc.html)). That is a one-off event, not a lasting rise in demand.
- Parking infractions are not a rename: a web-form version of the request was added in 2021 alongside the old type, and combined cases rose from 7,160 (2020) to 16,367 (2025).

## Data and decisions

- **Source:** [311 Requests](https://data.winnipeg.ca/Contact-Centre-311/311-Requests/u7f6-5326/data_preview), City of Winnipeg Open Data. See the dataset page for the terms of use. Snapshot: 18,612,902 rows, data through November 2026.
- **What a row is:** one (case, interaction) pair. 60% of rows are Information Requests, which are excluded. A service request case here is `subject = 'Service Request'` with status Closed, Open, or In-Progress: **4,502,209 cases** and 4,846,788 interactions. Rows with status NA (no resolution time) are excluded.
- **Cleaning:** interaction IDs lose their thousands separators, dates are parsed from a 12-hour text format, and coordinates are split into longitude and latitude. Coordinates outside Winnipeg (placeholder points near longitude -103.5, latitude 0) are set to NULL. One row per case: type, dates, and status never differ within a case, and location comes from the first interaction.
- **Missing location:** about 22% of service requests have no ward, but 12-18% in 2012-2023 and 33-48% from 2024. This is why location questions are stretch goals and not part of the headline findings.
- **Request type mapping:** only tested splits are merged (the Carts Damaged types, which split in October 2022 with no change in combined volume). Other renames were tested and rejected, for example the parking types above.

## Architecture

```
Open data export (CSV)  ->  raw  ->  clean  ->  analytics  ->  charts
                              |         |          |
                          as exported  filtered,  tables for each
                          (text)       typed,     question
                                       one row
                                       per case
```

Schemas: `raw` (the export as delivered, never edited), `clean` (service requests, typed, one row per case, plus an interaction table), `analytics` (monthly, yearly, seasonality, and repeat-report tables), and `ref` (hand-maintained lookups such as the request type map and a calendar). Every script after `raw` is rebuilt from its source and can be run again, and a rerun test confirms that building twice gives identical results.

## How to run

Requires PostgreSQL, Python 3.9+, and the bulk CSV export from the dataset page (not included in this repo). Run from the project root. Developed and run on macOS with PostgreSQL 18 and Python 3.9; I have not run it on other setups.

1. Create a database and copy `.env.example` to `.env`, then fill in your connection settings (and password, if your server needs one). `.env` is never committed.
2. Create the schemas and the raw table: `psql DBNAME -f sql/00_create_schemas.sql`, then `sql/01_create_raw_requests.sql`.
3. Load the export from a psql session using `scripts/load_raw.psql`. Edit the file path in it first. The load takes several minutes.
4. Check the load with `sql/02_validate_raw.sql`.
5. Create a virtual environment, run `pip install -r requirements.txt`, and run `python scripts/run_pipeline.py`. It checks the raw data, builds the clean, ref, and analytics layers from the numbered scripts in `sql/`, runs 15 checks in total, and stops at the first failure. A full build took about 4 minutes on my laptop for the November 2026 snapshot. `--checks-only` runs the checks without rebuilding. `--rerun-test` builds twice and compares row counts and checksums for every derived table (about 10 minutes). Each step is logged in the `public.load_log` table.
6. Run the chart scripts in `scripts/` (for example `python scripts/chart_seasonality.py`). Charts are saved in `charts/`.

## Repository layout

```
sql/          numbered build scripts, validation checks, and exploration queries
scripts/      psql load command, database helper, and chart scripts
notes/        data_inspection.md (every check and result) and pipeline_design.md (design decisions)
charts/       the charts above
```

## Limitations

- Repeat counts describe how contacts were logged, and the logging changed over time. Compare types within one era.
- Request type names churn, and about 30% of recent cases are in form-named types. More cases can reflect easier reporting, not more problems.
- The City's closed date records when a case was closed in its system, which may not match when the issue was fixed. Time-to-close is not analysed here.
- Location is missing for a growing share of recent requests, and a case's ward is wrong for about 1,000 cases whose interactions list different wards.
- Seasonality findings cover the pre-2022 request types. The data updates daily, so figures are tied to the stated snapshot.
- Several causes are hypotheses, not findings (for example why repeat contacts fell, what the "VOF" tag means, and what drove the 2022 pothole increase). The open questions are listed in `notes/pipeline_design.md`.

## What is next

A refresh script for new data (the API and the bulk export format values differently, so this needs care), a Power BI dashboard built from exported summary tables, and a stretch analysis of requests by neighbourhood.
