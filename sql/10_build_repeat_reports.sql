-- Repeat reports: how many interactions are linked to each service request case,
-- summarized by request type and by year.
--
-- "Repeat" here means a case with 2 or more linked interactions. An interaction is a
-- contact linked to a case; the data does not say whether extra interactions are
-- different residents or follow-ups by the same resident.
--
-- Two versions of each measure:
--   all interactions       - every interaction linked to the case
--   strict (single_case)   - only interactions that link to exactly one service request
--                            case. About 13.6% of interactions link to several cases, and one
--                            inspected example (12 Transit cases opened within 12 minutes
--                            on 2008-10-06) did not look like a resident reporting the same issue.
--
-- Requires clean.case_interactions (03), clean.service_requests (04), ref.request_type_map (06).
-- Rebuilt each time it runs.
BEGIN;

DROP TABLE IF EXISTS analytics.repeat_reports_by_type;
DROP TABLE IF EXISTS analytics.repeat_reports_by_year;
DROP TABLE IF EXISTS analytics.case_interaction_counts;

CREATE TABLE analytics.case_interaction_counts AS
WITH link AS (
  SELECT interaction_id, count(*) AS cases_per_interaction
  FROM clean.case_interactions
  GROUP BY interaction_id
)
SELECT i.case_id,
       count(*) AS interactions,
       count(*) FILTER (WHERE l.cases_per_interaction = 1) AS single_case_interactions
FROM clean.case_interactions i
JOIN link l USING (interaction_id)
GROUP BY i.case_id;

ALTER TABLE analytics.case_interaction_counts ADD PRIMARY KEY (case_id);

CREATE TABLE analytics.repeat_reports_by_type AS
SELECT s.reason,
       COALESCE(m.canonical_type, s.type) AS type,
       count(*) AS cases,
       count(*) FILTER (WHERE c.interactions >= 2) AS repeat_cases,
       round(100.0 * count(*) FILTER (WHERE c.interactions >= 2) / count(*), 1) AS repeat_rate_pct,
       sum(c.interactions - 1) AS extra_interactions,
       round(1000.0 * sum(c.interactions - 1) / count(*), 1) AS extra_per_1000_cases,
       count(*) FILTER (WHERE c.single_case_interactions >= 2) AS repeat_cases_strict,
       round(100.0 * count(*) FILTER (WHERE c.single_case_interactions >= 2) / count(*), 1) AS repeat_rate_strict_pct
FROM clean.service_requests s
JOIN analytics.case_interaction_counts c USING (case_id)
LEFT JOIN ref.request_type_map m ON m.reason = s.reason AND m.raw_type = s.type
GROUP BY 1, 2;

ALTER TABLE analytics.repeat_reports_by_type ADD PRIMARY KEY (reason, type);

CREATE TABLE analytics.repeat_reports_by_year AS
SELECT extract(year FROM s.opened_at)::int AS yr,
       count(*) AS cases,
       count(*) FILTER (WHERE c.interactions >= 2) AS repeat_cases,
       round(100.0 * count(*) FILTER (WHERE c.interactions >= 2) / count(*), 2) AS repeat_rate_pct,
       count(*) FILTER (WHERE c.single_case_interactions >= 2) AS repeat_cases_strict,
       round(100.0 * count(*) FILTER (WHERE c.single_case_interactions >= 2) / count(*), 2) AS repeat_rate_strict_pct,
       max(c.interactions) AS max_interactions_on_one_case
FROM clean.service_requests s
JOIN analytics.case_interaction_counts c USING (case_id)
GROUP BY 1;

ALTER TABLE analytics.repeat_reports_by_year ADD PRIMARY KEY (yr);

COMMIT;

-- Checks (read-only)
-- 1. Expect 4502209 (one row per service request case)
SELECT count(*) FROM analytics.case_interaction_counts;

-- 2. Expect 4846788 (every interaction row is counted once)
SELECT sum(interactions) FROM analytics.case_interaction_counts;

-- 3. Expect cases = 4502209 and extra_interactions = 344579
SELECT sum(cases) AS cases, sum(extra_interactions) AS extra_interactions
FROM analytics.repeat_reports_by_type;

-- 4. Is the pattern consistent across years? (2008 and 2026 are partial years)
SELECT * FROM analytics.repeat_reports_by_year ORDER BY yr;

-- 5. How concentrated are the extra interactions? Share held by the 100 busiest cases
SELECT round(100.0 * sum(interactions - 1) FILTER (WHERE rk <= 100) / sum(interactions - 1), 1) AS pct_of_extra_in_top100_cases
FROM (SELECT interactions, row_number() OVER (ORDER BY interactions DESC) AS rk
      FROM analytics.case_interaction_counts) t;

-- 6. Types contributing the most extra interactions
SELECT reason, type, cases, repeat_rate_pct, extra_interactions, extra_per_1000_cases, repeat_rate_strict_pct
FROM analytics.repeat_reports_by_type
ORDER BY extra_interactions DESC
LIMIT 15;

-- 7. Types with the highest repeat rate (enough cases to trust)
SELECT reason, type, cases, repeat_rate_pct, extra_per_1000_cases, repeat_rate_strict_pct
FROM analytics.repeat_reports_by_type
WHERE cases >= 2000
ORDER BY repeat_rate_pct DESC
LIMIT 15;
