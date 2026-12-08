# Pipeline Design: Winnipeg 311

**Status:** Draft. The raw and clean layers are built and verified (export snapshot 2026-11-25), and the first analytics tables exist. Items marked **Confirmed** were verified on that load. Items marked **Proposed** are design choices not yet validated. Findings and evidence referenced below are in `data_inspection.md` (check numbers refer to that file).

## 1. Goal

Build a repeatable pipeline that loads the City of Winnipeg 311 request data into PostgreSQL, cleans it into a trustworthy set of service requests, and answers three core questions for 2009 to 2025:

1. Which request types generate the most repeat reports on the same case?
2. Are there seasonal patterns in 311 requests?
3. Which request types are growing? (answered at department level with case studies, because type names change over time)

**Stretch questions** (built only after the core three are finished):

- S1. Do certain locations or neighbourhoods have more frequent requests?
- S2. Which wards and neighbourhoods have the slowest recorded time to close?

Why this split: the core questions need only dates, request type, and the case and interaction structure, so they avoid the location gap (missing for a growing share of recent requests, see Known limitations). The stretch questions depend on location and on `closed_date`, so their results are reported alongside the missing share and limited to the years where location is reliable.

## 2. Source

- **Dataset:** [311 Requests, City of Winnipeg Open Data](https://data.winnipeg.ca/Contact-Centre-311/311-Requests/u7f6-5326/data_preview)
- **Endpoint:** `https://data.winnipeg.ca/resource/u7f6-5326.json` (Socrata API, queried with SoQL)
- **Rows at API inspection:** 18,599,788, data through 2026-11-17 (the dataset updates daily)
- **Rows loaded:** 18,612,902 from the portal's bulk export `311_Requests_20261125.csv` (snapshot 2026-11-25)
- **Columns (12):**

| # | Column | Description |
|---|---|---|
| 1 | Case ID | Identifier for a case. **Not unique in the raw data**: about 1.9% of rows share a case ID with another row |
| 2 | Interaction ID | A contact linked to a case. Many-to-many with cases: a case can have many interactions, and 13.6% of interactions link to 2 or more cases (Check 26) |
| 3 | Channel Type | Communication method used to make the request (channel names changed over time) |
| 4 | Subject | Information Request, Service Request, or VOF |
| 5 | Reason | Department responsible (e.g. Public Works) |
| 6 | Type | Specific issue (e.g. Snow Removal, Missed Garbage) |
| 7 | Open Date | When the request was submitted |
| 8 | Closed Date | When the case was closed (equals Open Date on NA-status rows) |
| 9 | Case Status | Closed, Open, In-Progress, or NA |
| 10 | Neighbourhood | Neighbourhood the request location falls in |
| 11 | Ward | City council ward the request location falls in |
| 12 | Geometry | Request location as a point (longitude, latitude) |

**Format of the bulk export (Check 22)**, which differs from the API:

- Interaction ID is written with thousands separators, e.g. `"101,003,126,728"` (the API returns `101003126728`).
- Dates are 12-hour text, e.g. `2011 Jun 25 07:09:44 AM` (the API returns ISO timestamps). No timezone in either.
- Geometry is well-known text, `POINT (-97.168073964862 49.955056059997)`, longitude first (the API returns a nested object).
- Empty fields are written as nothing between commas, which the Postgres CSV loader reads as NULL.

## 3. Architecture

```
Socrata API / bulk export  ->  raw  ->  clean  ->  analytics  ->  dashboard
```

- **Raw:** the data exactly as it arrived, never edited.
- **Clean:** service request filter applied, bad rows removed, one row per case, neighbourhood names fixed, columns typed.
- **Analytics:** tables built to answer the core questions, plus the stretch questions if reached.

**Database:** PostgreSQL 18, database `winnipeg_311`
**Tools:** PostgreSQL and SQL (storage and transformations), Python with pandas, matplotlib, and SQLAlchemy (charts), SoQL (API queries during inspection), and Git and GitHub. **Planned, not yet used:** Power BI Desktop for a dashboard, run in a Windows virtual machine (Parallels) on a Mac, loading CSV exports of the small `analytics` tables.

## 4. Layers

| Layer | Schema | Contents | Rules |
|---|---|---|---|
| Raw | `raw` | **Confirmed:** `raw.requests` holds all 18,612,902 rows, all subjects, as delivered by the export. All 12 columns stored as text exactly as exported (commas in Interaction ID, text dates, WKT geometry), plus `loaded_at` | Never modified. No filtering. Only loaded or refreshed by the ingestion step. Unique index on (`case_id`, `interaction_id`) |
| Clean | `clean` | **Proposed:** one row per service request case, typed columns (timestamps, numeric latitude and longitude), standardized neighbourhood. A second table, **required for core question 1**, keeps one row per (`case_id`, `interaction_id`) pair so repeat reports and channel detail are not lost | Built only from raw using SQL. Applies the decisions in section 7. Removed rows are counted by reason |
| Analytics | `analytics` | **Proposed:** one table or view per question (see section 8); stretch tables are built last | Built only from clean. Restricted to the years each question supports |

Why raw holds all subjects (**Confirmed**, loaded in full): the service request filter can change later without re-downloading. The cost is storage and load time.

Small lookup tables (neighbourhood mapping, channel grouping, dates) live in a `ref` schema.

## 5. Ingestion

- **First load (Confirmed):** the portal's bulk export (`311_Requests_20261125.csv`) loaded into `raw.requests` with psql `\copy`, after a test on a 50,034-row sample taken from every 372nd row so it spans the whole file. Result: 18,612,902 rows, matching the file's line count minus the header, so no field contains a line break.
- **Refreshes (Proposed):** a Python script using the API. **Format risk:** the API's values differ from the export's (Interaction ID without commas, ISO dates, geometry as an object), so rows loaded straight from the API would not match the export's `interaction_id` text and would bypass the unique index, creating duplicates. Before building this, compare a small API CSV with the export and either normalize API rows to the export's format at a staging step or normalize both to one canonical format. Pull rows where `open_date` or `closed_date` is later than the last successful load minus a safety overlap (for example 7 days), page through results with `$limit` and `$offset`, and sort on a stable column so rows are not skipped or repeated between pages.
- **Catching status changes (Proposed):** a case loaded as Open or In-Progress appears later as Closed. Filtering on `closed_date` finds those cases, and the safety overlap catches late updates. About 141,000 cases are currently Open or In-Progress (126,330 Open, 14,806 In-Progress), so re-pulling them is also feasible if the date filter proves unreliable. This depends on `closed_date` actually being set when a case closes, which must be tested (see Open questions).
- **Audit:** an occasional full reload to compare row counts and confirm the incremental path has not drifted.

## 6. Rerun safety

- **Raw unique key (Confirmed):** (`case_id`, `interaction_id`). Zero duplicate pairs and zero NULLs in either column across 18,612,902 rows (Check 25), enforced by the unique index `requests_case_interaction`. Never count or join on `interaction_id` alone, because it is not unique per case.
- **Clean unique key (Confirmed):** `case_id` in `clean.service_requests`, with a primary key. Type, dates, and status never differ between rows of a case (Check 30), so they come from raw. Location differs in 63% of multi-row cases, so the case takes its first interaction's location (lowest `interaction_id`), and every interaction keeps its own location in `clean.case_interactions`.
- **Loading pattern (Proposed):** load into a staging table, then upsert into raw (`INSERT ... ON CONFLICT (case_id, interaction_id)`). Rebuild clean from raw inside a transaction.
- **Proof that a rerun changes nothing (Confirmed):** `scripts/run_pipeline.py --rerun-test` builds the derived layers twice and compares a row count and an order-independent checksum (a sum of per-row md5 values) for each of the ten derived tables. On the 2026-11-25 snapshot all ten were identical across two builds, and the raw row count was unchanged. Every step and check is recorded in `public.load_log` (step, status, seconds).

## 7. Data decisions

Rows are **Confirmed** when built and verified, and **Proposed** otherwise.

| Decision | Rule | Evidence |
|---|---|---|
| Raw scope | **Confirmed:** raw holds all subjects, loaded in full | 18,612,902 rows (Check 24) |
| Service request definition | **Confirmed:** `subject = 'Service Request'` and `case_status` in Closed, Open, In-Progress | 4,846,788 interaction rows, 4,502,209 cases (Checks 6, 31) |
| NA status, Information Request, VOF subject | **Confirmed:** excluded from the main definition. Some NA types may be real work, to revisit | NA service requests 2,384,336 on the API snapshot, all with `closed_date` = `open_date` (Check 16) |
| Grain | **Confirmed:** one row per `case_id` in `clean.service_requests`; interactions in `clean.case_interactions` | 344,579 extra rows, all service requests (Check 31) |
| Interaction ID, dates, geometry | **Confirmed:** commas stripped; dates parsed to plain `timestamp`; geometry split into longitude and latitude | Checks 22, 27 |
| Coordinates outside Winnipeg | **Confirmed:** set to NULL as a pair (box -97.5 to -96.8, 49.6 to 50.1) | 265 service request points nulled (Check 29) |
| Missing location | Keep in all core analyses. Exclude only from the location stretch questions, and report the missing share | 21.6% overall, 12-18% for 2012-2023, 33-48% from 2024 (Check 17) |
| Years used | 2009 to 2025 for the core questions. About 2012 to 2023 for the location stretch questions | Partial years 2008 and 2026 (Check 7) |
| Growth question | **Confirmed:** department level is the headline. Type-level growth only for types stable across the comparison window, with 2022 excluded. Case studies (Carts Damaged, Parking Infraction, Potholes, tax credit) explain the caveats | Taxonomy churn and 2025 drivers (Checks 32, 33, 35) |
| Form-named types | Reported separately in growth and repeat analyses (type name contains "vof") | 3.3% of cases in 2021, 11.8% in 2022, 31.6% in 2025 (Check 38) |
| Type mappings | **Confirmed:** only tested splits go in `ref.request_type_map` (Carts Damaged, 5 variants). Candidates untested: dog/cat, bulky pick up. Parking is not a rename | Check 33 |
| Seasonality | Type level: 5,000+ cases and 8+ active years, using the busiest month and busiest three months. Department curves are summaries only. Findings cover the pre-2022 taxonomy | Check 34 |
| Repeat report | Cases with 2 or more linked interactions, with a strict version (interactions linked to one case only). Compare types within one era. Flag form types with near-automatic second interactions (only TIPP Form_vof, 92.6%) and report the rate excluding form-named types. The latest month may be slightly understated because new cases have had less time to gain a second interaction, but a monthly check shows the 2024-2026 decline is mostly real | Check 36 |
| Resolution time (stretch S2) | Closed cases only, in days. Exclude the 3 bad-date cases, compare within request type, use the median, require a minimum case count, and report open cases separately | 4,367,270 closed cases in clean (Check 31) |
| Neighbourhood cleaning (stretch) | Mapping table for the five capitalization variant pairs, not blind title-casing | Check 19 |

## 8. Tables

| Table | One row = | Used for question | Status |
|---|---|---|---|
| `raw.requests` | One (`case_id`, `interaction_id`) pair as exported | Source for everything | Built |
| `clean.case_interactions` | One interaction linked to a service request case | 1 | Built |
| `clean.service_requests` | One service request case | 1, 2, 3 | Built |
| `ref.request_type_map` | A raw type name mapped to a canonical name | 3 | Built (5 rows) |
| `ref.calendar` | One calendar date with year, month, and season | 2, 3 | Built (row count not yet checked) |
| `analytics.monthly_requests_by_type` | A month, department, and type with a case count | 2, 3 | Built |
| `analytics.yearly_requests_by_department` | A year and department with a case count and share of the year | 3 | Built |
| `analytics.type_seasonality` | A type with peak month and peak three-month share | 2 | Built |
| `analytics.case_interaction_counts` | A service request case with its interaction counts | 1 | Built |
| `analytics.repeat_reports_by_type` | A department and type with repeat rate and extra interactions | 1 | Built |
| `analytics.repeat_reports_by_year` | A year with repeat rate | 1 | Built |
| `ref.neighbourhood_map` | A raw neighbourhood spelling and its standard name | S1, S2 | Planned |
| `ref.channel_group` | A raw channel name and its group | Optional channel analysis | Planned |
| `analytics.requests_by_area` | A year and neighbourhood (and ward) with a case count | S1 | Planned (stretch) |
| `analytics.resolution_by_area_type` | A ward or neighbourhood, type, and year with median days to close | S2 | Planned (stretch) |
| `public.load_log` | One pipeline step or check with its status and seconds | Rerun safety | Built |

Optional later, for stretch question S1: a `ref.population` table (census data) to compare areas per capita.

## 9. Known limitations

- **Type names churn:** only 34% of cases are in types that span 2010-2025, and 2022 was a taxonomy overhaul. Type-level growth across 2022 is unreliable.
- **New intake paths add volume:** the `_vof` form types (and a Parking reporting path) account for much of the recent growth. More cases can mean easier reporting, not more problems. Form types appear on phone and e-mail channels from 2025, so `_vof` marks a form-based intake, not necessarily a web visitor.
- **One-off events:** the 2025 Assessment and Taxation jump coincides with the provincial Homeowners Affordability Tax Credit replacing the Education Property Tax Credit, not a lasting rise in demand.
- **Repeat reports depend on logging:** the 2015-2020 level was driven by the Self Service channel (retired after 2021), and excluding form-named types the rate fell from 2.4% (2022) to 0.8% (2025), A monthly check suggests this decline is mostly real, though the latest month may be slightly understated. An interaction can be a different resident or a follow-up, and 13.6% of interactions link to several cases. Form types such as TIPP Form_vof generate near-automatic second interactions.
- **Seasonality scope:** the type-level ranking covers the pre-2022 taxonomy. Department curves mix opposing patterns, and date-named pothole types may be seasonal because of their labels.
- **Missing location (affects the stretch questions):** the missing ward share was 12-18% for 2012-2023, then 33-48% from 2024. It rose within the same channels, so channel mix does not explain it. Location can also differ between a case's interactions, so a case's ward is wrong for about 1,001 cases.
- **Channels changed over time:** Self Service, Mobile, and SMS In disappear after 2021, and VOF grows from 2020, so raw channel names are not comparable across years.
- **Snapshot date:** the data updates daily, so figures are tied to the 2026-11-25 export.
- **Closed date:** it records when the case was closed in the City's system and may not equal when the problem was fixed. Confirm in the dataset documentation.
- **Ward boundaries:** only the current 15 wards appear, even for old records, which suggests current boundaries were applied retroactively (unverified).
- **NA rows excluded:** some may represent real work.
- **Neighbourhood variants:** the five variant pairs were found by scanning the list by eye, so others may exist.

## 10. Open questions

- **VOF:** reported to be the tag for online web-form submissions that require city action (source not confirmed). The VOF subject samples were agent submissions on phone and e-mail channels with status NA, and `_vof` types appear on phone and e-mail from 2025. Check how the subject and channel overlap.
- Why does the repeat rate among non-form types keep falling (logging changes, or fewer follow-ups)?
- What process creates TIPP Form_vof's second interaction?
- Do the pothole date windows ("Nov 1", "Apr 1", "May 16") mark when requests were received?
- Are the dog/cat (2018) and bulky pick up (2012) types renames? Test month by month.
- What does the "(TT)" suffix on type names mean?
- What do other shared interactions (linked to many cases) look like? Only one 2008 example was inspected.
- Why did the type taxonomy change in 2022, and what drove the rest of the 2022 Public Works spike?
- Why did location capture drop from 2024?
- Ward labels in an early year vs a recent year (the earlier result was not labelled).
- Does the API's CSV output match the export's format? The refresh design depends on this.
- Does `closed_date` reliably update when a case closes? The refresh design depends on this.

## 11. Build status

- [x] PostgreSQL 18, database `winnipeg_311`, schemas `raw`, `clean`, `analytics`, `ref`
- [x] `raw.requests` created, tested on a sample, fully loaded (18,612,902 rows), key verified (Checks 23-25)
- [x] Raw format and parse safety verified on the full table (Checks 27, 28)
- [x] `clean.case_interactions` and `clean.service_requests` built and verified (Check 31)
- [x] `ref.request_type_map` (Carts Damaged) and `ref.calendar`
- [x] Analytics: monthly by type, yearly by department, type seasonality, repeat reports
- [x] Calendar row count check (6,940 rows)
- [x] Repeat-report checks (2023-2025 ranking, form types, rate excluding form types)
- [x] Check whether the recent repeat-rate decline is a measurement effect (mostly real)
- [ ] Charts and plain-English findings for the three core questions
- [ ] Update `ref.request_type_map` only for tested renames
- [ ] Stretch: neighbourhood mapping, location frequency, time to close
- [x] `scripts/run_pipeline.py` checks raw before building, runs the SQL scripts in order, runs 12 checks on the results, and stops on a failure (about 4 minutes for a full build on the 2026-11-25 snapshot)
- [x] Rerun test: two builds gave identical row counts and checksums for all ten derived tables (about 10 minutes), and each step and check is logged in `public.load_log`
- [ ] Refresh script (after comparing an API CSV with the export)
- [ ] README
- [ ] Dashboard in Power BI Desktop (planned, after the pipeline runner; Windows VM via Parallels, data from CSV exports of the analytics tables)
