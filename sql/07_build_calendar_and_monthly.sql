-- Reference calendar and the first analytics table (seasonality and type growth).
-- Requires clean.service_requests (script 04) and ref.request_type_map (script 06).
-- Both tables are rebuilt each time the script runs.
BEGIN;

-- ref.calendar: one row per date. Seasons are meteorological (Dec-Feb = Winter).
DROP TABLE IF EXISTS ref.calendar;

CREATE TABLE ref.calendar AS
SELECT d::date AS cal_date,
       extract(year FROM d)::int AS yr,
       extract(month FROM d)::int AS mon,
       to_char(d, 'Mon') AS month_name,
       CASE WHEN extract(month FROM d) IN (12, 1, 2) THEN 'Winter'
            WHEN extract(month FROM d) IN (3, 4, 5)  THEN 'Spring'
            WHEN extract(month FROM d) IN (6, 7, 8)  THEN 'Summer'
            ELSE 'Fall' END AS season
FROM generate_series('2008-01-01'::date, '2026-12-31'::date, interval '1 day') AS d;

ALTER TABLE ref.calendar ADD PRIMARY KEY (cal_date);

-- analytics.monthly_requests_by_type: one row per month, department, and type.
-- Type names go through ref.request_type_map so renamed types are counted together.
DROP TABLE IF EXISTS analytics.monthly_requests_by_type;

CREATE TABLE analytics.monthly_requests_by_type AS
SELECT date_trunc('month', s.opened_at)::date AS month_start,
       s.reason,
       COALESCE(m.canonical_type, s.type) AS type,
       count(*) AS cases
FROM clean.service_requests s
LEFT JOIN ref.request_type_map m
  ON m.reason = s.reason AND m.raw_type = s.type
GROUP BY 1, 2, 3;

ALTER TABLE analytics.monthly_requests_by_type
  ADD PRIMARY KEY (month_start, reason, type);

COMMIT;

-- Checks (read-only)
-- 1. Total must equal the row count of clean.service_requests (4502209 on the 2026-11-25 snapshot)
SELECT sum(cases) AS monthly_total,
       (SELECT count(*) FROM clean.service_requests) AS clean_total
FROM analytics.monthly_requests_by_type;

-- 2. Yearly totals must match counts taken straight from clean.service_requests
--    (2009 = 167818, 2025 = 295795 on the 2026-11-25 snapshot)
SELECT extract(year FROM month_start)::int AS yr, sum(cases) AS cases
FROM analytics.monthly_requests_by_type GROUP BY 1 ORDER BY 1;

-- Seasonality: average share of each year's cases that fall in each month, by department.
-- A flat line would be about 8.3% a month. Full years only (2009-2025).
WITH m AS (
  SELECT month_start, reason, sum(cases) AS cases
  FROM analytics.monthly_requests_by_type
  WHERE month_start >= '2009-01-01' AND month_start < '2026-01-01'
  GROUP BY 1, 2
), shares AS (
  SELECT reason,
         extract(month FROM month_start)::int AS mon,
         cases * 100.0 / sum(cases) OVER (PARTITION BY reason, extract(year FROM month_start)) AS pct_of_year
  FROM m
)
SELECT reason, mon, round(avg(pct_of_year), 1) AS avg_pct_of_year
FROM shares
WHERE reason IN ('Water and Waste', 'Public Works', 'Parking Authority', 'Animal Services Agency')
GROUP BY 1, 2 ORDER BY 1, 2;
