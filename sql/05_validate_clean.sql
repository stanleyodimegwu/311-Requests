-- Read-only checks to run after building the clean tables.

-- 1. case_interactions has the same rows as the raw filter (clean_rows = raw_rows)
SELECT (SELECT count(*) FROM clean.case_interactions) AS clean_rows,
       (SELECT count(*) FROM raw.requests
         WHERE subject = 'Service Request'
           AND case_status IN ('Closed', 'Open', 'In-Progress')) AS raw_rows;

-- 2. Coordinates are nulled as a pair (expect 0)
SELECT count(*) FROM clean.case_interactions
WHERE (longitude IS NULL) <> (latitude IS NULL);

-- 3. No coordinates outside the Winnipeg box (expect 0)
SELECT count(*) FROM clean.case_interactions
WHERE longitude IS NOT NULL
  AND (longitude NOT BETWEEN -97.5 AND -96.8 OR latitude NOT BETWEEN 49.6 AND 50.1);

-- 4. service_requests has one row per distinct case in the raw filter (clean_cases = raw_cases)
SELECT (SELECT count(*) FROM clean.service_requests) AS clean_cases,
       (SELECT count(DISTINCT case_id) FROM raw.requests
         WHERE subject = 'Service Request'
           AND case_status IN ('Closed', 'Open', 'In-Progress')) AS raw_cases;

-- 5. opened_at is never NULL; closed_at is NULL only for Open and In-Progress
SELECT case_status, count(*) AS total,
       count(*) FILTER (WHERE opened_at IS NULL) AS null_opened,
       count(*) FILTER (WHERE closed_at IS NULL) AS null_closed
FROM clean.service_requests GROUP BY 1 ORDER BY 1;

-- 6. Cases that close before they open (3 on the 2026-11-25 snapshot).
--    Keep in clean; exclude from resolution-time analysis.
SELECT count(*) FROM clean.service_requests WHERE closed_at < opened_at;
