-- Yearly cases by department, full years only (2009-2025).
-- Department names are stable across all years, so this is the reliable growth view.
-- Requires analytics.monthly_requests_by_type (script 07). Rebuilt each time it runs.
BEGIN;

DROP TABLE IF EXISTS analytics.yearly_requests_by_department;

CREATE TABLE analytics.yearly_requests_by_department AS
WITH y AS (
  SELECT extract(year FROM month_start)::int AS yr, reason, sum(cases) AS cases
  FROM analytics.monthly_requests_by_type
  WHERE month_start >= '2009-01-01' AND month_start < '2026-01-01'
  GROUP BY 1, 2
)
SELECT yr, reason, cases,
       round(100.0 * cases / sum(cases) OVER (PARTITION BY yr), 2) AS pct_of_year
FROM y;

ALTER TABLE analytics.yearly_requests_by_department ADD PRIMARY KEY (yr, reason);

COMMIT;

-- Checks (read-only)
-- 1. Expect 4196894 on the 2026-11-25 snapshot (4,502,209 minus 2008 and 2026)
SELECT sum(cases) FROM analytics.yearly_requests_by_department;

-- 2. Expect 2009 = 167818 and 2025 = 295795
SELECT yr, sum(cases) FROM analytics.yearly_requests_by_department
WHERE yr IN (2009, 2025) GROUP BY 1 ORDER BY 1;

-- 3. The seven main departments across the years: look for sustained trends and
--    sudden share shifts (possible taxonomy changes such as 2022)
SELECT reason, yr, cases, pct_of_year
FROM analytics.yearly_requests_by_department
WHERE reason IN ('Water and Waste', 'Public Works', 'Transit - Winnipeg Transit',
                 'Community Services', 'Parking Authority',
                 'Assessment and Taxation', 'Animal Services Agency')
ORDER BY reason, yr;
