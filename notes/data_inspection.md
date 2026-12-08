# Data Inspection: Winnipeg 311 Requests

Raw record of what was checked, how, what came back, and what it means. Decisions built on these findings live in `pipeline_design.md`.

## Overview

- **Source:** City of Winnipeg Open Data portal, "311 Requests" (dataset id `u7f6-5326`)
- **Portal page:** https://data.winnipeg.ca/Contact-Centre-311/311-Requests/u7f6-5326
- **API endpoint:** `https://data.winnipeg.ca/resource/u7f6-5326.json` (Socrata, queried with SoQL)
- **Snapshots:** Checks 1-21 use the API, data through 2026-11-17 (inspected 2026-11-18 to 2026-11-19). Checks 22-37 use the bulk export loaded into PostgreSQL, snapshot 2026-11-25. The dataset updates daily, so counts drift between snapshots. Re-run the queries before quoting numbers elsewhere.
- **Total rows:** 18,599,788 (API snapshot); 18,612,902 (loaded export, 13,114 more)
- **Date range:** 2008-06-17 to 2026-11-17 (2008 and 2026 are partial years)

In all queries below, `BASE` = `https://data.winnipeg.ca/resource/u7f6-5326.json`.

## Schema

Portal shows 12 columns. API field names:

| Field | As returned | Notes |
|---|---|---|
| `case_id` | text, 64-char hash | Repeats across rows (see Checks 5, 8-10) |
| `interaction_id` | text, 12 digits | Treat as text, not a number |
| `channel_type` | text | Channels change over time (Check 21) |
| `subject` | text | Information Request / Service Request / VOF |
| `reason` | text | Department (e.g. Public Works, Water and Waste) |
| `type` | text | Specific issue (e.g. Snow Removal, Missed Garbage) |
| `open_date` | ISO text, e.g. `2019-07-15T19:31:00.000` | No timezone |
| `closed_date` | ISO text | Equals `open_date` on NA-status rows |
| `case_status` | text | Closed / Open / In-Progress / NA |
| `neighbourhood` | text | Omitted from JSON when null |
| `ward` | text | Omitted from JSON when null |
| `geometry` | object: `{"type":"Point","coordinates":[lon, lat]}` | Longitude first; omitted when null. Portal's table view shows it as `POINT (...)` text |

Hierarchy: `subject` -> `reason` (department) -> `type` (specific issue).

Note: the API leaves out fields that are null, so a record can look like it has fewer columns than another.

## Setup log

- Git repo initialized locally; remote is `https://github.com/stanleyodimegwu/311-Requests` (public). Notes live in `notes/`; planned folders `sql/` and `scripts/`.
- PostgreSQL 18 installed via Postgres.app; pgAdmin 4 used as the query tool. Database `winnipeg_311` created, with schemas `raw`, `clean`, `analytics`, and `ref`. Connection details and credentials are not stored in the repo.
- `raw.requests` created (12 text columns in file order, plus `loaded_at`), tested on a sample, then loaded in full from `311_Requests_20261125.csv` (Checks 22-24). Unique index on (`case_id`, `interaction_id`) created (Check 25). CSV files are kept out of Git.

## Checks

### 1. Row count
- **Question:** Does the API work, and does it match the portal?
- **Query:** `BASE?$select=count(*)`
- **Result:** 18,599,788 (matches the portal's row count)
- **Takeaway:** Endpoint and SoQL syntax work.

### 2. Field names from sample rows
- **Query:** `BASE?$limit=3`
- **Result:** Three Information Request rows, `case_status` = NA, `closed_date` = `open_date`, no location fields.
- **Takeaway:** Information Requests are mixed into this dataset. Null fields are omitted from the JSON.

### 3. Subject values
- **Query:** `BASE?$select=subject,count(*)&$group=subject`
- **Result:**

| subject | rows |
|---|---|
| Information Request | 11,248,663 |
| Service Request | 7,226,328 |
| VOF | 124,797 |

- **Takeaway:** Sums to 18,599,788. About 60% of the dataset is Information Requests, which explains the size. Service Requests are about 7.2M rows.

### 4. Sample service requests (location field names)
- **Query:** `BASE?$where=subject='Service Request'&$limit=3`
- **Result:** Location fields are `neighbourhood`, `ward`, `geometry`. One of the three samples (a Water Billing Inquiry) has status NA, identical open/close times, and no location.
- **Takeaway:** Subject alone does not separate real service requests from inquiry-like records.

### 5. Distinct IDs
- **Queries:** `BASE?$select=count(distinct case_id)` and `BASE?$select=count(distinct interaction_id)`
- **Result:** distinct `case_id` = 18,255,278; distinct `interaction_id` = 15,858,086
- **Takeaway:** 344,510 rows (about 1.9%) share a `case_id` with another row. `interaction_id` has fewer distinct values than rows or cases, so it is not a unique row key and not a request identifier.

### 6. Case status for service requests
- **Query:** `BASE?$select=case_status,count(*)&$where=subject='Service Request'&$group=case_status`
- **Result:**

| case_status | rows |
|---|---|
| Closed | 4,700,856 |
| NA | 2,384,336 |
| Open | 126,330 |
| In-Progress | 14,806 |

- **Takeaway:** Sums to 7,226,328. Closed + Open + In-Progress = **4,841,992** "real" service requests. NA is 33% of service requests.

### 7. Date range
- **Query:** `BASE?$select=min(open_date),max(open_date)`
- **Result:** 2008-06-17T13:52:55 to 2026-11-17T01:01:05
- **Takeaway:** 2009-2025 are the only full years. Data is current to the day before inspection, so a refresh strategy is needed.

### 8. Most repeated case IDs
- **Query:** `BASE?$select=case_id,count(*)&$group=case_id&$having=count(*)>1&$order=count%20desc&$limit=5`
- **Result:** Top five case IDs have 3,714; 1,144; 872; 862; and 655 rows.
- **Takeaway:** Extreme repeats exist, but the top five account for only about 7,200 of the 344,510 extra rows. Most duplication is small groups.

### 9. The largest repeated case
- **Query:** `BASE?$where=case_id='2c3a7292760a390a47a06711a8d8bc380e630865b8f87134f2f7ae9fa1be53b7'&$limit=5`
- **Result:** Missed Recycling Collection Deficiency, opened 2016-01-18, closed 2016-01-21, Richmond Lakes, St. Norbert - Seine River. The five rows returned (of 3,714) are identical except `interaction_id`.
- **Takeaway:** Looks like one shared case with many residents' interactions attached. Counting rows vs counting cases gives very different volumes.

### 10. A typical two-row case
- **Queries:** `BASE?$select=case_id,count(*)&$group=case_id&$having=count(*)=2&$limit=3`, then `BASE?$where=case_id='0000d3d774f7b05a742829f9bc17f5e74fa398f93fce986287cd84342fe51821'`
- **Result:** Snow Removal Back Lanes, opened 2014-03-08, closed 2014-03-13, Daniel McIntyre ward. The two rows differ only in `interaction_id` and `channel_type` (e-mail In vs Voice In).
- **Takeaway:** Consistent with the large case. Only one two-row example has been checked so far.

### 11. VOF records
- **Query:** `BASE?$where=subject='VOF'&$limit=3`
- **Result:** All three samples: reason "Agent", type "Submission", status NA, `closed_date` = `open_date`, location present, opened 2025-04-25.
- **Takeaway:** VOF rows behave like non-service records. VOF also appears as a `channel_type` (Check 21). The meaning of "VOF" is not documented in what has been reviewed.

### 12. Types of NA service requests (top 10)
- **Query:** `BASE?$select=type,count(*)&$where=subject='Service Request' AND case_status='NA'&$group=type&$order=count desc&$limit=10`
- **Result:**

| type | rows |
|---|---|
| Follow Up Call- SLA not breached | 271,051 |
| Program Reg - Process a Registration | 222,657 |
| Parking Ticket Payment | 184,197 |
| Water Billing Inquiry (T & T) | 165,648 |
| CmS Other-Process a Registration | 80,953 |
| Transferred to the Utility Billing Centre | 78,456 |
| Follow up- SLA breached | 71,118 |
| Transfer to Indoor Pool ( T & T) | 67,161 |
| Leisure Guide Processed a Registration | 65,732 |
| Follow Up Call- New Info Provided | 60,332 |

- **Takeaway:** Mostly transactions, payments, registrations, and follow-ups. The top 10 cover only about half of the 2.38M NA rows.

### 13. Closed before opened
- **Query:** `BASE?$select=count(*)&$where=subject='Service Request' AND case_status='Closed' AND closed_date<open_date`
- **Result:** 3
- **Takeaway:** Negligible among 4.7M closed service requests. Exclude and document.

### 14. NA service requests by department
- **Query:** `BASE?$select=reason,count(*)&$where=subject='Service Request' AND case_status='NA'&$group=reason&$order=count desc`
- **Result:** Sums to 2,384,336.

| reason | rows |
|---|---|
| Community Services | 669,173 |
| Corporate Support Services | 493,909 |
| Parking Authority | 289,729 |
| Water and Waste | 285,364 |
| Public Works | 156,668 |
| Animal Services Agency | 109,808 |
| Transit - Winnipeg Transit | 95,892 |
| Planning, Property and Development | 94,582 |
| City Clerks | 63,315 |
| Golf Services | 33,135 |
| Fire Paramedic Service | 20,823 |
| Assessment and Taxation | 18,664 |
| Non City Services | 18,283 |
| Police - Winnipeg Police Service | 15,431 |
| Winnipeg Transit Plus | 13,701 |
| Corporate Finance | 3,564 |
| Accessibility | 2,293 |
| The Office of Sustainability | 1 |
| Community Development | 1 |

- **Takeaway:** NA spans every department, so it is not only billing or payments.

### 15. Public Works NA types (top 10)
- **Query:** `BASE?$select=type,count(*)&$where=subject='Service Request' AND case_status='NA' AND reason='Public Works'&$group=type&$order=count desc&$limit=10`
- **Result:**

| type | rows |
|---|---|
| Towing Inquiries (TT) | 29,162 |
| Request for Cut/Blvd Restoration (TT) | 24,064 |
| Park Rental - Transfer Park Booking to Parks (TT) | 14,928 |
| Traffic Signal Malfunction (TT) | 9,222 |
| Overnight Parking Ban Info | 6,564 |
| Buffer Zone Application & Misc. Faxes (TT) | 4,637 |
| Escalated Street Sign Inquiries (TT) | 3,338 |
| Public Safety Concern (TT) | 3,306 |
| Transferred for Street Maintenance Towing Inquiry | 3,288 |
| Active Transportation Inquiries (TT) | 3,106 |

- **Takeaway:** A mix of inquiries/transfers and some types that sound like field issues (traffic signal malfunction, boulevard restoration). The "(TT)" suffix is unexplained.

### 16. NA rows: closed date equals open date
- **Query:** `BASE?$select=count(*)&$where=subject='Service Request' AND case_status='NA' AND closed_date=open_date`
- **Result:** 2,384,336
- **Takeaway:** Every NA service request has `closed_date` = `open_date`, so none has a usable resolution time.

### 17. Missing location by year (real service requests)
- **Queries:**
  - Missing ward: `BASE?$select=date_extract_y(open_date) as yr,count(*)&$where=subject='Service Request' AND case_status in('Closed','Open','In-Progress') AND ward IS NULL&$group=yr&$order=yr`
  - Yearly totals: same query without `AND ward IS NULL`
  - Overall missing ward: `BASE?$select=count(*)&$where=subject='Service Request' AND case_status in('Closed','Open','In-Progress') AND ward IS NULL` = 1,047,804 (21.6% of 4,841,992)
- **Result:**

| Year | Total | Missing ward | Share missing |
|---|---|---|---|
| 2008 | 3,750 | 3,750 | 100.0% |
| 2009 | 171,573 | 64,698 | 37.7% |
| 2010 | 190,176 | 52,924 | 27.8% |
| 2011 | 199,454 | 57,773 | 29.0% |
| 2012 | 257,988 | 45,285 | 17.6% |
| 2013 | 311,803 | 46,229 | 14.8% |
| 2014 | 306,759 | 36,785 | 12.0% |
| 2015 | 265,623 | 33,662 | 12.7% |
| 2016 | 321,669 | 49,218 | 15.3% |
| 2017 | 344,746 | 52,866 | 15.3% |
| 2018 | 280,342 | 47,291 | 16.9% |
| 2019 | 290,870 | 45,487 | 15.6% |
| 2020 | 259,089 | 37,759 | 14.6% |
| 2021 | 222,293 | 32,259 | 14.5% |
| 2022 | 288,840 | 40,381 | 14.0% |
| 2023 | 256,194 | 38,169 | 14.9% |
| 2024 | 265,351 | 87,421 | 32.9% |
| 2025 | 302,985 | 130,204 | 43.0% |
| 2026 (to Nov 17) | 302,487 | 145,643 | 48.1% |

- **Takeaway:** Missing location was stable at about 12-18% from 2012 to 2023, then jumped to 33%, 43%, and 48%. Total volume did not surge, so more requests does not explain it. Location rankings that include 2024 onward rest on about half the requests.

### 18. Ward labels (all subjects, all years)
- **Query:** `BASE?$select=ward,count(*)&$group=ward&$order=ward`
- **Result:** 15 distinct names plus a null group; no capitalization or punctuation variants.

| ward | rows |
|---|---|
| Charleswood - Tuxedo - Westwood | 235,552 |
| Daniel McIntyre | 295,545 |
| Elmwood - East Kildonan | 256,296 |
| Fort Rouge - East Fort Garry | 295,556 |
| Mynarski | 396,877 |
| North Kildonan | 214,723 |
| Old Kildonan | 190,353 |
| Point Douglas | 301,252 |
| River Heights - Fort Garry | 272,347 |
| St. Boniface | 248,173 |
| St. James | 277,175 |
| St. Norbert - Seine River | 204,887 |
| St. Vital | 258,858 |
| Transcona | 258,533 |
| Waverley West | 182,150 |
| (null) | 14,711,511 |

- **Takeaway:** Ward labels are clean. These counts cover all subjects, so they are not service request volumes. Only the current 15 ward names appear even for 2008 data, which suggests records were assigned to current boundaries. Not confirmed (see Unanswered).

### 19. Neighbourhood labels
- **Query:** `BASE?$select=neighbourhood,count(*)&$group=neighbourhood&$order=neighbourhood&$limit=500`
- **Result:** Null neighbourhood = 14,711,619 (ward null = 14,711,511, a difference of 108). Five capitalization variant pairs found:

| Variant A | Rows | Variant B | Rows |
|---|---|---|---|
| Daniel Mcintyre | 48,626 | Daniel McIntyre | 11,924 |
| Mcmillan | 18,359 | McMillan | 5,418 |
| Leila-Mcphillips Triangle | 7,522 | Leila-McPhillips Triangle | 1,707 |
| Mcleod Industrial | 1,030 | McLeod Industrial | 195 |
| Westwood | 37,757 | WESTWOOD | 536 |

- **Takeaway:** A group-by would split each of these areas in two. Needs a mapping table, not blind title-casing. Rossmere-A / Rossmere-B and Waverley West B appear to be separate areas and should not be merged. The list was scanned by eye, so other variants may exist.

### 20. Channel mix over time (real service requests)
- **Query:** `BASE?$select=date_extract_y(open_date) as yr,channel_type,count(*)&$where=subject='Service Request' AND case_status in('Closed','Open','In-Progress')&$group=yr,channel_type&$order=yr&$limit=500`
- **Result (main channels; smaller channels omitted, so rows do not sum to Total):**

| Year | Voice In | e-mail In | Self Service | Mobile | VOF | Total |
|---|---|---|---|---|---|---|
| 2008 | 3,741 | - | - | - | - | 3,750 |
| 2009 | 167,831 | 3,508 | 119 | 4 | - | 171,573 |
| 2010 | 174,362 | 14,709 | 1,008 | 3 | - | 190,176 |
| 2011 | 180,323 | 18,068 | 1,002 | 8 | - | 199,454 |
| 2012 | 236,566 | 20,254 | 843 | - | - | 257,988 |
| 2013 | 284,653 | 23,836 | 1,903 | 663 | - | 311,803 |
| 2014 | 265,370 | 33,204 | 4,526 | 1,325 | - | 306,759 |
| 2015 | 215,676 | 29,623 | 15,658 | 562 | 3 | 265,623 |
| 2016 | 230,987 | 37,320 | 46,064 | 1,233 | 3 | 321,669 |
| 2017 | 249,664 | 41,527 | 46,888 | 936 | 2 | 344,746 |
| 2018 | 196,885 | 37,001 | 39,302 | 1,368 | 13 | 280,342 |
| 2019 | 218,045 | 19,632 | 44,400 | 2,859 | 52 | 290,870 |
| 2020 | 172,192 | 36,931 | 41,280 | 2,926 | 1,043 | 259,089 |
| 2021 | 153,333 | 47,778 | 9,514 | 2,570 | 3,981 | 222,293 |
| 2022 | 177,299 | 57,627 | - | - | 44,156 | 288,840 |
| 2023 | 168,084 | 45,285 | - | - | 33,867 | 256,194 |
| 2024 | 169,137 | 38,958 | - | - | 48,234 | 265,351 |
| 2025 | 173,922 | 24,584 | - | - | 91,398 | 302,985 |
| 2026 | 182,579 | 21,823 | - | - | 83,320 | 302,487 |

- **Takeaway:** Channels were retired and replaced: Self Service, Mobile, and SMS In disappear after 2021, and Voice Out after 2019. VOF is negligible until 2020, then reaches about 30% of 2025 volume. Raw channel names are not comparable across years. A channel grouping table would be needed for any channel analysis.

### 21. Missing location by channel, 2019 vs 2025
- **Queries:** For each year, missing-ward count by channel (`...AND ward IS NULL AND open_date>='YYYY-01-01T00:00:00' AND open_date<'YYYY+1-01-01T00:00:00'&$group=channel_type`) and channel totals (same without the null condition).
- **Result (share of requests missing ward):**

| Channel | 2019 | 2025 |
|---|---|---|
| Voice In | 15.5% (33,776 of 218,045) | 43.8% (76,114 of 173,922) |
| e-mail In | 11.7% (2,306 of 19,632) | 38.8% (9,538 of 24,584) |
| Face2Face | 7.1% (63 of 890) | 38.8% (1,352 of 3,485) |
| Social Media | 37.4% (1,655 of 4,420) | 54.8% (1,376 of 2,509) |
| Self Service | 16.7% (7,412 of 44,400) | channel absent |
| VOF | 53.8% (28 of 52; too few to trust) | 42.7% (39,015 of 91,398) |
| e-mail Out | too few rows | 41.3% (2,076 of 5,030) |
| Dept Create Case | channel absent | 34.8% (610 of 1,751) |

- **Takeaway:** The rate roughly tripled within Voice In and e-mail In, the large channels present in both years. Channel mix shift contributes (Voice In fell from 75% to 57% of requests) but cannot be the main explanation. The data does not say why location capture changed.

## Checks on the loaded export (snapshot 2026-11-25)

### 22. Export file format
- **Question:** How does the portal's bulk export differ from the API, and is the file complete?
- **Commands (terminal):** `wc -l data/311_Requests_20261125.csv`; `head -n 3`; `sed -n '2,4p' ... | cut -c1-400`; `grep -m 2 'POINT' data/sample.csv`
- **Result:**
  - 18,612,903 lines: the header plus 18,612,902 data rows, about 13,000 more than the API snapshot a week earlier.
  - Header: Case ID, Interaction ID, Channel Type, Subject, Reason, Type, Open Date, Closed Date, Case Status, Neighbourhood, Ward, Geometry (same order as the API fields).
  - Interaction ID has thousands separators: `"101,003,126,728"` (the API returns `101003126728`).
  - Dates are 12-hour text: `2011 Jun 25 07:09:44 AM` (the API returns ISO timestamps). No timezone.
  - Geometry is well-known text: `POINT (-97.168073964862 49.955056059997)`, longitude first.
  - Empty fields are written as nothing between commas (`"NA",,,`), not `""`.
- **Takeaway:** Raw keeps these values as received. Clean must strip the commas, parse the dates with a 12-hour format, and split the geometry. The first rows of the file are old Information Requests with no location, so a `head`-based sample would not test dates or geometry. A sample was cut from every 372nd row instead (`awk 'NR==1 || NR%372==0'`), giving 50,035 lines (50,034 rows).

### 23. Sample load into `raw.requests`
- **Command (psql):** `\copy raw.requests (case_id, ..., geometry) FROM '.../data/sample.csv' WITH (FORMAT csv, HEADER true)`
- **Result:** `COPY 50034`. By subject: Information Request 30,214, Service Request 19,460, VOF 360. Rows with no geometry: 39,534 (79.0%). Interaction IDs kept their commas, and dates and geometry matched the file.
- **Takeaway:** The sample's proportions (60.4%, 38.9%, 0.7%, 79.0% no location) match the full data, so it is representative for testing cleaning logic.

### 24. Full load
- **Command (psql):** same `\copy`, from `311_Requests_20261125.csv`
- **Result:** `COPY 18612902`, matching the file's line count minus the header. By subject (change since the API snapshot in brackets):

| subject | rows |
|---|---|
| Information Request | 11,253,785 (+5,122) |
| Service Request | 7,233,091 (+6,763) |
| VOF | 126,026 (+1,229) |

- **Takeaway:** Sums to 18,612,902, so no rows were lost, and no field contains a line break. The extra rows are about a week of new data.

### 25. Keys and ID relationships
- **Queries (SQL on `raw.requests`):** distinct counts; `GROUP BY case_id, interaction_id HAVING count(*) > 1`; NULL counts; interaction IDs with more than one distinct case.
- **Result:**
  - Distinct `case_id`: 18,268,323. Distinct `interaction_id`: 15,869,748.
  - Rows beyond one per case: 344,579 (about 1.9%).
  - Duplicate (`case_id`, `interaction_id`) pairs: 0. NULL `case_id`: 0. NULL `interaction_id`: 0.
  - Interaction IDs linked to more than one case: 2,164,005.
- **Takeaway:** The pair (`case_id`, `interaction_id`) uniquely identifies a raw row, so a unique index was created on it (`requests_case_interaction`). The relationship between cases and interactions is many-to-many, so never count or join on `interaction_id` alone.

### 26. How many cases each interaction links to
- **Query:** group `raw.requests` by `interaction_id`, count rows, then count interactions per bucket.
- **Result:**

| Cases per interaction | Interactions | Share |
|---|---|---|
| 1 | 13,705,743 | 86.4% |
| 2 | 1,819,891 | 11.5% |
| 3 | 248,064 | 1.6% |
| 4 | 56,057 | |
| 5 | 18,380 | |
| 6 | 7,831 | |
| 7 | 4,052 | |
| 8 | 2,338 | |
| 9 | 1,539 | |
| 10 | 1,194 | |
| 11 | 812 | |
| 12 | 638 | |
| 13 | 475 | |
| 14 | 349 | |
| 15 | 291 | |
| 16 or more | 2,094 | |

- **Takeaway:** 13.6% of interactions link to two or more cases, with a long tail to 16 or more. Why is not in the data. An example inspection was attempted with ID `101,013,738,945`, but it links to one case only, so it is not informative. A shared interaction (one linked to 16 or more cases) still needs to be inspected.

### 27. Format and parse checks on the full raw table
- **Queries:** regex mismatch counts for `open_date`, `closed_date`, `replace(interaction_id, ',', '')` (must be 12 digits), and `geometry` (must match `POINT (lon lat)`); then `to_timestamp(..., 'YYYY Mon DD HH12:MI:SS AM')` counted over every row. Developed first on a 91,214-row random slice (`TABLESAMPLE SYSTEM (0.5)`) that covered every year from 2008 to 2026.
- **Result:** 0 malformed values in all four columns. The date parse completed on every row: 18,612,902 `open_date` values and 18,471,681 `closed_date` values (total minus the 141,221 Open and In-Progress rows). `12:xx AM` converts to `00:xx` and `12:xx PM` stays `12:xx`.
- **Takeaway:** The raw formats are consistent and the parse cannot fail on this snapshot. A regex match alone does not prove a real date, so the full-table parse was run too.

### 28. closed_date NULLs by status (full table)
- **Result:** Closed 4,705,567 (0 NULL); In-Progress 14,806 (all NULL); NA 13,766,114 (0 NULL); Open 126,415 (all NULL). Sums to 18,612,902.
- **Takeaway:** `closed_date` is NULL exactly for Open and In-Progress cases.

### 29. Coordinates outside Winnipeg
- **Query:** points outside longitude -97.5 to -96.8 and latitude 49.6 to 50.1.
- **Result:** 268 points fall outside, none with a ward or neighbourhood. Examples sit near longitude -103.49, latitude 0. Points inside the box run from -97.36 to -96.96 and 49.72 to 49.99, and 580 inside-box points lack a ward or neighbourhood. 265 service request points were set to NULL in the clean layer.
- **Takeaway:** Having a geometry value does not mean having a location, so missing location is counted by `ward IS NULL`. The box is safe and not too tight.

### 30. Case structure
- **Result:**
  - No case spans more than one subject or status.
  - Among 155,411 service request cases with more than one row, `type`, `open_date`, and `closed_date` never differ. `ward` differs in 1,002 cases (1,001 with more than one real ward), `geometry` in 97,799 (63%), and `channel_type` in 100,345. A case never mixes a point with a missing point.
- **Takeaway:** Type, dates, and status are safe at case level. Location varies between a case's interactions, so the clean case table takes the first interaction's location (lowest interaction ID), which is wrong at ward level for about 1,001 cases. Channel is kept at the interaction level only.

### 31. Clean layer build
- **Result:**
  - `clean.case_interactions`: 4,846,788 rows, equal to the raw filter. 3,797,040 rows (78.3%) have coordinates. Coordinates are nulled in pairs. Primary key on (`case_id`, `interaction_id`) created.
  - `clean.service_requests`: 4,502,209 rows, equal to the number of distinct cases in the raw filter. Primary key on `case_id` created.
  - Status: Closed 4,367,270; Open 121,004; In-Progress 13,935. `opened_at` is never NULL, `closed_at` is NULL only for Open and In-Progress, and 3 cases close before they open.
  - Collapsing to one row per case removed 344,579 rows, equal to all the extra rows in the whole raw table.
- **Takeaway:** Cases repeated across rows are all service requests, because Information Requests, VOF, and NA-only cases have one row per case. This is an inference from matching totals.

### 32. Request type names over time
- **Result:**
  - 2,011 distinct (reason, type) combinations. 956 stopped appearing before 2025 and 1,346 first appeared after 2009. Only 231 types span 2010-2025, holding 34.2% of cases (retired before 2025: 36.1%; started after 2010: 29.7%).
  - Active types per year rose from 650 (2009) to 1,022 (2021), peaked at 1,286 in 2022, then fell to 939 in 2023.
  - Concentration: the top 25 types cover 35.9% of cases, the top 50 cover 48.4%, the top 100 cover 62.2%, and the top 200 cover 76.0%.
  - Department names are stable: 18 values, with seven holding 97.3% of cases (Water and Waste, Public Works, Transit, Community Services, Parking Authority, Assessment and Taxation, Animal Services). Six rare values total 3,611 cases (0.08%).
- **Takeaway:** Raw type names cannot be compared across the full period. Department is the reliable level for growth.

### 33. Type renames, splits, and new intake paths
- **Carts Damaged By Collection Crews:** the old type runs through September 2022, then four variants appear in October 2022 (GARBAGE/RECYCLING, 240L/360L, plus a misspelling "RECYCLYING 360L"). Combined monthly volume continues unchanged. Five variants mapped in `ref.request_type_map` (91,181 cases). The merged series runs 413 (2012), 9,337 (2013), 15,067 (2016), 5,808 (2019), 20,001 (2022), and 24,842 (2025).
- **Transit split (2017):** TR Employees,Schedules,Routes,SchoolService Report (7,890 cases in 2016) splits into Employees Complaints/Commendations and Schedules,Routes,SchoolService Report. Combined 7,864 in 2017, then declining: 7,241 (2019), 4,318, 2,831, 1,095 (2022).
- **Parking infractions:** `Parking Infraction Public Report_vof` (2021 onward) did not replace `Parking Infraction Report`. Combined cases rose from 7,160 (2020) to 16,941 (2026 to date). The old type fell from 7,911 (2024) to 3,092 (2025) and 57 (2026). Channel check: the `_vof` type sits in the VOF channel through 2024, but from 2025 it also appears on Voice In (3,489, then 6,447) and e-mail In. Phone volume across both types is steady at 6,000-6,600 interactions a year, so the growth comes from the VOF channel.
- **Potholes:** the old naming scheme (e.g. "Pothole May 16 Priority 3 Reg") ends in 2022 and is replaced by several new schemes (`P1/P2/P3_vof`, "Repair Request in Spring/Summer/Winter"). The pothole family jumped from 3,732 (2021) to 14,407 (2022), and about 10,700 of that comes from types other than the main replacement. 2026 to date (15,374) already exceeds 2025 (9,963). Whether real or a logging change is unknown.
- **Other:** two Water and Waste types both total exactly 11,292 cases, but their yearly counts differ, so it is a coincidence. Candidate renames not yet tested: dog/cat running at large (2018), bulky pick up (2012).
- **Takeaway:** Type-level growth across 2022 is unreliable. New `_vof` form types add volume, and a name change does not always mean a rename.

### 34. Seasonality
- **Department level** (average share of a year's cases per month, 2009-2025; a flat month is about 8.3%, but 28-day February's baseline is nearer 7.7%):

| Department | Peak | Trough | Years each month was the peak (of 17) |
|---|---|---|---|
| Public Works | June 11.9% | November 5.5% | June 5, March 4 |
| Animal Services | May 10.5% | December 6.2% | May 8 |
| Water and Waste | October 9.9% (May 9.7%) | February 6.5% | May 5, July 3, June 3 |
| Parking Authority | January 9.3% | April 7.1% | January 5, December 4 (scattered) |

- **Public Works is a mix of opposing types** (share of cases in Dec-Feb / Mar-Jul; flat is 24.7% / 42.0%): Snow Removal Street Priority 3: 71.2% / 21.8%; Snow Removal Back Lanes: 50.2% / 45.7%; Snow Plow Damage: 25.0% / 67.0%; Pothole May 16 Priority 3: 0.3% / 58.8%.
- **Type level** (`analytics.type_seasonality`, types with 5,000+ cases and 8+ active years; flat three-month share is 25%): Frozen Catch Basin Priority 3 Reg 99.4% in Feb-Apr; Pothole Apr 1 Priority 3 98.9% in Apr-Jun; Dutch Elm Disease Tree Inspection 84.4% in Jun-Aug; Snow Removal Back Lanes 81.7% in Jan-Mar; Snow Removal Front Approach about 79-81% in Dec-Feb; Boulevard Mowing 78.4% in Jun-Aug; Tax Notice - Property 62.5% in May-Jul. Preview Program Inquiries has two peaks (busiest month November, busiest three months Jan-Mar).
- **Takeaway:** Strong seasonality exists at type level and is concentrated in Public Works. The department curves are mixtures. The ranking covers the pre-2022 taxonomy. Date-named pothole types may be seasonal because of how they are labelled (hypothesis, not tested).

### 35. Growth by department and the 2025 drivers
- **Result:** `analytics.yearly_requests_by_department` totals 4,196,894 (2009-2025). 2015-17 vs 2023-25 average: Assessment and Taxation +88.2%, Parking Authority +23.0%, Community Services +6.8%, Public Works +0.4%, Transit -0.5%, Animal Services -4.1%, Water and Waste -14.9%. Transit and Public Works are flat on average but not year to year (Transit 11,694 in 2021, 30,195 in 2025; Public Works 87,589 in 2022).
- **2025 drivers:** of the 20 largest changes from 2024 to 2025, most are new or newly named `_vof` form types. In Assessment and Taxation: HATC Self Declaration Form_vof 2 to 10,622; Applying for Homeowners Affordability Tax Credit 10 to 3,011; Applying for Education & Property Tax Credit 2,417 to 0; TIPP forms +3,592 and +1,581. These five net +16,377 of the department's +17,056. In Transit: Primary Transit Network feedback and inquiry `_vof` types (+7,388, +2,608, +1,217). In Water and Waste: Carts Damaged +6,014 and Cart Tagged by Contractor Concern +2,627.
- **Source for the tax change:** the Government of Manitoba states that in 2025 the Education Property Tax Credit was replaced by a new $1,500 Homeowners Affordability Tax Credit (https://www.gov.mb.ca/finance/tao/hatc.html), and the City of Winnipeg accepted self-declaration forms until November 15, 2025 (Municipal and Northern Relations Bulletin 2025-10).
- **Takeaway:** Little growth is sustained growth in an existing type. The visible growth comes from new intake forms, a one-off policy change, and a new Parking reporting path. Water and Waste is the only large department that declined.

### 36. Repeat reports (interactions linked to a case)
- **Tables:** `analytics.case_interaction_counts` (4,502,209 cases, 4,846,788 interactions), `analytics.repeat_reports_by_type`, `analytics.repeat_reports_by_year`. A "strict" version counts only interactions that link to exactly one service request case.
- **By year (share of cases with 2+ interactions, strict in brackets):** 2009-2013 about 1.4-1.9% (1.0-1.4%); 2014 2.6%; 2015 3.9%; 2016 6.1% (5.2%); 2017 6.5%; 2018 6.8%; 2019 7.6%; 2020 7.5% (6.9%); 2021 2.2% (1.8%); 2022 2.4%; 2023 1.9%; 2024 2.2%; 2025 2.3% (2.2%). Largest interaction count on one case: 3,714 (2016), then hundreds through 2018, and 8 to 15 from 2023.
- **Concentration:** the 100 busiest cases hold 4.8% of all extra interactions.
- **Channels:** 2016-2020 extras come mostly from the Self Service channel (44,064 in 2016; 45,108 in 2017; 39,033 in 2020), about 85-89% of extras among channels with over 500. Self Service extras fall to 6,015 in 2021 and disappear from 2022. Voice In extras are 2,700-8,800 a year throughout.
- **By type:** the most extra interactions: Carts Damaged (13,677), Housing Complaint - Yard and Accessory Buildings (13,623), TR Lost Property Request (13,457), TIPP Form_vof (9,368), Dead Animal Pickup (9,099). Highest rates in 2016-2020 (types with 2,000+ cases): pothole types 17-24% (strict 10-17%), Forestry Tree - Fallen - Hazardous After 22.1%, Water Leak - Gushing 20.8%, Frozen Catch Basin Priority 3 20.3%, Peggo Loading Card Error 16.7%, Dead Animal Pickup 16.2%.
- **TIPP form artifact:** 92.6% of TIPP Form_vof cases have repeats, and 9,308 of 10,078 cases have exactly two interactions.
- **Era ranking 2023-2025** (types with 2,000+ cases): TIPP Form_vof 90.9%; Pothole Repair Request in Summer P3 15.3% (strict 10.0%); Frozen Catch Basin Report P3 14.1%; Traffic Signal Malfunction 13.0%; Dead Animal Pickup on City Property 12.8%. The same kinds of type led in 2016-2020, so the ranking is fairly stable even though the overall level changed.
- **Form-named types** (type name contains "vof", 2,000+ cases): almost all have near-zero repeat rates (Parking Infraction Public Report 0.2%, HATC Self Declaration Form 0.0%, License Update Request 0.0%, Primary Transit Network Feedback 0.0%). Exceptions: TIPP Form_vof 92.6% and the pothole form types (3.7-6.5%). TIPP's second interaction looks specific to that form's process, cause unverified.
- **Excluding form-named types, share of cases with 2+ interactions (strict in brackets):** 2019 7.55% (6.66%); 2020 7.48% (6.91%); 2021 2.11% (1.68%); 2022 2.38% (1.47%); 2023 1.62% (1.15%); 2024 1.56% (1.18%); 2025 0.83% (0.72%); 2026 to date 0.52% (0.44%). With all types, 2025 is 2.25%, and TIPP alone is roughly two-thirds of 2025's repeat cases (estimate from 4,718 TIPP cases at a 92.6% overall rate).
- **Takeaway:** The repeat rate depends on how interactions are logged. The 2015-2020 level is driven by the Self Service channel. Since 2021 it has declined (excluding form types: 2.4% in 2022 to 0.8% in 2025), though recent cases have had less time to gain a second interaction, so part of the recent decline may be a measurement effect (not yet tested). Rank types within one era, and flag form types with near-automatic second interactions.

### 37. A shared interaction (one interaction linked to many cases)
- **Result:** one interaction links to 12 Transit cases opened between 08:59:56 and 09:11:14 on 2008-10-06, each a different complaint type (staff complaints, bus shelter requests, schedules, and so on).
- **Takeaway:** This is the opposite direction from repeat reports (one interaction creating many cases). It does not look like a resident reporting the same issue repeatedly, but it is a single example from 2008, so it should not be generalised.

### 38. Form-named types as a share of cases
- **Derived from:** the yearly service request totals minus the totals for types whose name does not contain "vof" (Check 36).
- **Result:** 2020: 319 cases (0.15%); 2021: 7,038 (3.3%); 2022: 32,983 (11.8%); 2023: 21,886 (8.8%); 2024: 29,827 (11.5%); 2025: 93,482 (31.6%); 2026 to date: 91,558 (30.4%). None before 2020.
- **Takeaway:** By 2025 about 30% of service request cases are in form-named types, which is the main reason recent type-level growth cannot be taken at face value.

### 39. Calendar table
- **Result:** `ref.calendar` has 6,940 rows from 2008-01-01 to 2026-12-31, as expected.

## Findings by theme

- **Row grain:** Each raw row is a unique (`case_id`, `interaction_id`) pair, and cases and interactions are many-to-many. About 1.9% of raw rows repeat a case, and 13.6% of interactions link to more than one case. The repeated cases are all service requests.
- **Populations:** 60% of rows are Information Requests, 0.7% VOF, and 39% Service Requests. About 4.50M real service request cases (4.85M interactions).
- **Types:** Names churn heavily, with a taxonomy overhaul in 2022, so department is the reliable growth level and type-level claims need checking case by case.
- **Growth:** Mostly step changes tied to new intake forms and policy events, not sustained growth.
- **Seasonality:** Strong at type level (Public Works snow, potholes, catch basins, mowing, trees), weak or mixed at department level.
- **Repeat reports:** Era-dependent. Driven by the Self Service channel in 2015-2020. Excluding form-named types, the rate fell from 2.4% (2022) to 0.8% (2025), and part of that may be recent cases having had less time to gain a second interaction. TIPP Form_vof is an outlier at about 92%.
- **Form-named types:** about 30% of service request cases in 2025-2026, up from 3.3% in 2021.
- **Location:** About 22% of real service requests have no ward overall, but it was 12-18% for 2012-2023 and 33-48% since 2024. Placeholder points near (-103.49, 0) exist.
- **Channels:** Retired and replaced over time, so raw channel names are not comparable across years.
- **Export vs API:** the formats differ (Check 22), which matters for the refresh design.

## Revisions to earlier assumptions

- Expected multiple rows per request to explain 18.6M rows. Actual cause: 60% of the dataset is Information Requests, and duplication is only about 1.9%.
- Expected `subject = 'Service Request'` to be a clean filter. Actual: one-third of those rows are NA-status records with no resolution time.
- Expected NA rows to be only inquiry-like. Actual: they span every department and include some types that sound like field work.
- Expected a channel mix shift to explain rising missing location. Actual: the missing share rose within the same channels.
- Expected `interaction_id` to link to a single case. Actual: 13.6% of interactions link to two or more cases.
- Expected only `channel_type` to differ within a case. Actual: location differs too, in 63% of multi-row cases.
- Expected the 2021-2022 type changes to be renames. Actual: some are splits (Carts, Transit), some add volume (Parking), and some are unexplained (Potholes).
- Expected Public Works to peak in winter because of snow removal. Actual: its department curve peaks in spring and summer, because other types outweigh the snow types.
- Expected repeat reports to be stable across years. Actual: the rate tripled from 2015 and fell by about two-thirds in 2021.
- Retracted: the idea that Self Service's absence from the 2025 missing-location list implied automatic location capture. Self Service has no rows after 2021.
- Corrected: the `_vof` type was described as the web-form version of parking reports. From 2025 it also appears on phone and e-mail, so it marks a form-based intake, not necessarily a web visitor.

## Working decisions (proposed; finalize in `pipeline_design.md`)

1. Raw holds all subjects, loaded in full (confirmed).
2. Service request = `subject = 'Service Request'` and `case_status` in Closed, Open, In-Progress (built in clean).
3. Exclude NA-status rows, Information Requests, and VOF subjects from the main definition.
4. One row per `case_id`, with interaction-level data in a separate table. Location comes from the case's first interaction.
5. Coordinates outside the Winnipeg box are set to NULL as a pair.
6. Resolution time (stretch): Closed cases only, excluding the 3 bad-date cases.
7. Years: 2009-2025 for the core questions; 2012-2023 for location analysis (stretch).
8. Growth: department level as the headline, with case studies (Carts Damaged, Parking Infraction, Potholes, tax credit). Type-level growth only for types stable across the comparison window, with 2022 excluded.
9. Seasonality at type level (5,000+ cases and 8+ active years), with department curves as a summary.
10. Repeat reports: cases with 2+ linked interactions, with a strict version, compared within eras. Flag form types such as TIPP Form_vof.
11. Neighbourhood cleaning through a mapping table (not yet built; stretch).

## Unanswered

- Whether the pothole date windows ("Nov 1", "Apr 1", "May 16") reflect when requests were received (query not yet run).
- Whether the recent decline in the repeat rate is partly because recent cases have not had time to gain a second interaction (right-censoring). Check the rate by opening month.
- What process creates TIPP Form_vof's second interaction.
- What "VOF" means. Reported to be the tag for online web-form submissions that require city action (source not confirmed). It fits the VOF channel through 2024, but VOF-subject samples were agent submissions on phone and e-mail channels with status NA, and the `_vof` types appear on phone and e-mail from 2025.
- What the "(TT)" suffix on type names means.
- Whether other shared interactions look like the 2008 Transit example.
- Why 2022 changed the type taxonomy and what drove the rest of the 2022 Public Works spike.
- Why location capture dropped from 2024.
- Whether the dog/cat (2018) and bulky pick up (2012) types are renames. Untested.
- Ward labels in an early year vs a recent year. The earlier result was not labelled with its year.
- Whether the API's CSV output matches the export's format (needed for the refresh design).
