-- Seasonality by request type, 2009-2025 (full years).
-- peak_month_pct: share of the type's cases that fall in its busiest month (flat = about 8.3).
-- peak_3mo_pct: share in its busiest three consecutive months (flat = about 25).
-- Windows wrap around the year end (Nov-Dec-Jan counts as one window).
-- Requires analytics.monthly_requests_by_type (script 07). Rebuilt each time it runs.
BEGIN;

DROP TABLE IF EXISTS analytics.type_seasonality;

CREATE TABLE analytics.type_seasonality AS
WITH base AS (
  SELECT reason, type, month_start, cases
  FROM analytics.monthly_requests_by_type
  WHERE month_start >= '2009-01-01' AND month_start < '2026-01-01'
), yrs AS (
  SELECT reason, type,
         count(DISTINCT extract(year FROM month_start)) AS years_active,
         sum(cases) AS total_cases
  FROM base GROUP BY 1, 2
), by_month AS (
  SELECT reason, type, extract(month FROM month_start)::int AS mon, sum(cases) AS cases
  FROM base GROUP BY 1, 2, 3
), full_months AS (            -- one row per month 1..12, zero when a type has no cases
  SELECT y.reason, y.type, m.mon, COALESCE(b.cases, 0) AS cases
  FROM yrs y
  CROSS JOIN generate_series(1, 12) AS m(mon)
  LEFT JOIN by_month b ON b.reason = y.reason AND b.type = y.type AND b.mon = m.mon
), windows AS (                -- every 3-month window, wrapping at the year end
  SELECT f.reason, f.type, f.mon AS window_start, sum(g.cases) AS window_cases
  FROM full_months f
  JOIN full_months g
    ON g.reason = f.reason AND g.type = f.type
   AND ((g.mon - f.mon + 12) % 12) < 3
  GROUP BY 1, 2, 3
), best_window AS (
  SELECT DISTINCT ON (reason, type) reason, type, window_start, window_cases
  FROM windows
  ORDER BY reason, type, window_cases DESC, window_start
), peak AS (
  SELECT DISTINCT ON (reason, type) reason, type, mon AS peak_month, cases AS peak_cases
  FROM full_months
  ORDER BY reason, type, cases DESC, mon
)
SELECT y.reason, y.type, y.years_active, y.total_cases,
       p.peak_month,
       round(100.0 * p.peak_cases / y.total_cases, 1) AS peak_month_pct,
       w.window_start AS peak_3mo_start,
       round(100.0 * w.window_cases / y.total_cases, 1) AS peak_3mo_pct
FROM yrs y
JOIN peak p USING (reason, type)
JOIN best_window w USING (reason, type);

ALTER TABLE analytics.type_seasonality ADD PRIMARY KEY (reason, type);

COMMIT;

-- Checks (read-only)
-- 1. These two counts must match
SELECT count(*) AS rows_in_table FROM analytics.type_seasonality;
SELECT count(*) AS distinct_types FROM (
  SELECT DISTINCT reason, type FROM analytics.monthly_requests_by_type
  WHERE month_start >= '2009-01-01' AND month_start < '2026-01-01') t;

-- 2. peak_3mo_pct can never be below 25 or below peak_month_pct (expect 0 rows)
SELECT count(*) FROM analytics.type_seasonality
WHERE peak_3mo_pct < 25 OR peak_3mo_pct < peak_month_pct;

-- 3. The most seasonal types with enough history to trust
SELECT reason, type, years_active, total_cases, peak_month, peak_month_pct, peak_3mo_start, peak_3mo_pct
FROM analytics.type_seasonality
WHERE total_cases >= 5000 AND years_active >= 8
ORDER BY peak_3mo_pct DESC
LIMIT 25;
