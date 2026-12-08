-- NOT YET RUN. Do request type names change over time?
-- Needed before measuring which request types are growing.

-- Biggest types with first and last year seen
SELECT reason, type,
       min(extract(year FROM opened_at))::int AS first_year,
       max(extract(year FROM opened_at))::int AS last_year,
       count(*) AS cases
FROM clean.service_requests
GROUP BY 1, 2
ORDER BY cases DESC
LIMIT 40;

-- How many types retired or started late?
SELECT count(*) AS types,
       count(*) FILTER (WHERE last_year < 2025) AS retired_before_2025,
       count(*) FILTER (WHERE first_year > 2009) AS started_after_2009
FROM (
  SELECT reason, type,
         min(extract(year FROM opened_at))::int AS first_year,
         max(extract(year FROM opened_at))::int AS last_year
  FROM clean.service_requests GROUP BY 1, 2
) t;
