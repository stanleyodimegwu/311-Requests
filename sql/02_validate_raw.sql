-- Read-only checks to run after any load into raw.requests.

-- Row count and subject split
SELECT subject, count(*) FROM raw.requests GROUP BY subject;

-- Keys: distinct counts and NULL keys (expect null_keys = 0)
SELECT count(*) AS total_rows,
       count(DISTINCT case_id) AS distinct_cases,
       count(DISTINCT interaction_id) AS distinct_interactions,
       count(*) FILTER (WHERE case_id IS NULL OR interaction_id IS NULL) AS null_keys
FROM raw.requests;

-- Duplicate (case_id, interaction_id) pairs (expect 0)
SELECT count(*) AS duplicate_pairs FROM (
  SELECT case_id, interaction_id FROM raw.requests
  GROUP BY case_id, interaction_id HAVING count(*) > 1
) t;

-- Formats (all four expect 0; NULLs are not counted)
SELECT
  count(*) FILTER (WHERE open_date !~ '^\d{4} [A-Z][a-z]{2} \d{2} \d{2}:\d{2}:\d{2} (AM|PM)$') AS bad_open,
  count(*) FILTER (WHERE closed_date !~ '^\d{4} [A-Z][a-z]{2} \d{2} \d{2}:\d{2}:\d{2} (AM|PM)$') AS bad_closed,
  count(*) FILTER (WHERE replace(interaction_id, ',', '') !~ '^\d{12}$') AS bad_interaction,
  count(*) FILTER (WHERE geometry !~ '^POINT \(-?[0-9.]+ -?[0-9.]+\)$') AS bad_geometry
FROM raw.requests;

-- Dates parse without error (ok_closed = total rows minus Open and In-Progress rows)
SELECT count(to_timestamp(open_date, 'YYYY Mon DD HH12:MI:SS AM')) AS ok_open,
       count(to_timestamp(closed_date, 'YYYY Mon DD HH12:MI:SS AM')) AS ok_closed
FROM raw.requests;

-- closed_date is NULL only on Open and In-Progress
SELECT case_status,
       count(*) FILTER (WHERE closed_date IS NULL) AS null_closed,
       count(*) AS total
FROM raw.requests GROUP BY 1 ORDER BY 1;
