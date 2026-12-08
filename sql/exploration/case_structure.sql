-- Exploration queries used to understand the case / interaction structure.
-- Run against raw.requests (snapshot 2026-11-25). Results are in data_inspection.md.

-- How many cases does each interaction link to? (13.6% link to more than one)
SELECT n_cases, count(*) AS interactions
FROM (SELECT interaction_id, count(*) AS n_cases
      FROM raw.requests GROUP BY interaction_id) t
GROUP BY n_cases ORDER BY n_cases LIMIT 15;

-- Interactions linked to many cases (find one to inspect)
SELECT interaction_id, count(*) AS n_cases
FROM raw.requests
GROUP BY interaction_id
HAVING count(*) >= 16
ORDER BY n_cases DESC
LIMIT 3;

-- Do any cases span more than one subject or status? (expect 0; result was 0)
SELECT count(*) FROM (
  SELECT case_id FROM raw.requests
  GROUP BY case_id
  HAVING count(DISTINCT subject) > 1 OR count(DISTINCT case_status) > 1
) t;

-- What differs between rows of the same service request case?
-- Result: type, open and closed dates never differ; ward 1,002 cases;
-- geometry 97,799 cases; channel 100,345 cases.
SELECT
  count(*) FILTER (WHERE n_type > 1)    AS type_differs,
  count(*) FILTER (WHERE n_open > 1)    AS open_differs,
  count(*) FILTER (WHERE n_closed > 1)  AS closed_differs,
  count(*) FILTER (WHERE n_ward > 1)    AS ward_differs,
  count(*) FILTER (WHERE n_geo > 1)     AS geometry_differs,
  count(*) FILTER (WHERE n_chan > 1)    AS channel_differs
FROM (
  SELECT case_id,
         count(DISTINCT type) AS n_type,
         count(DISTINCT open_date) AS n_open,
         count(DISTINCT coalesce(closed_date, '(null)')) AS n_closed,
         count(DISTINCT coalesce(ward, '(null)')) AS n_ward,
         count(DISTINCT coalesce(geometry, '(null)')) AS n_geo,
         count(DISTINCT channel_type) AS n_chan
  FROM raw.requests
  WHERE subject = 'Service Request'
    AND case_status IN ('Closed', 'Open', 'In-Progress')
  GROUP BY case_id
  HAVING count(*) > 1
) t;

-- Multi-row cases: real differences vs point-or-ward-missing
SELECT count(*) AS multi_row_cases,
       count(*) FILTER (WHERE n_geo > 1) AS multiple_real_points,
       count(*) FILTER (WHERE n_geo >= 1 AND has_null_geo) AS point_vs_null,
       count(*) FILTER (WHERE n_ward > 1) AS multiple_real_wards,
       count(*) FILTER (WHERE n_ward >= 1 AND has_null_ward) AS ward_vs_null
FROM (
  SELECT case_id,
         count(DISTINCT geometry) AS n_geo, bool_or(geometry IS NULL) AS has_null_geo,
         count(DISTINCT ward) AS n_ward, bool_or(ward IS NULL) AS has_null_ward
  FROM raw.requests
  WHERE subject = 'Service Request' AND case_status IN ('Closed', 'Open', 'In-Progress')
  GROUP BY case_id HAVING count(*) > 1
) t;

-- Points outside the Winnipeg bounding box (placeholder points near -103.49, 0)
SELECT case_id, geometry, neighbourhood, ward
FROM raw.requests
WHERE geometry IS NOT NULL
  AND (substring(geometry FROM 'POINT \((-?[0-9.]+) ')::numeric NOT BETWEEN -97.5 AND -96.8
    OR substring(geometry FROM ' (-?[0-9.]+)\)')::numeric NOT BETWEEN 49.6 AND 50.1)
LIMIT 20;

-- Is the box safe? (268 outside, none with a ward or neighbourhood)
WITH pts AS (
  SELECT ward, neighbourhood,
         substring(geometry FROM 'POINT \((-?[0-9.]+) ')::numeric AS lon,
         substring(geometry FROM ' (-?[0-9.]+)\)')::numeric AS lat
  FROM raw.requests WHERE geometry IS NOT NULL
), flagged AS (
  SELECT *, (lon BETWEEN -97.5 AND -96.8 AND lat BETWEEN 49.6 AND 50.1) AS in_box FROM pts
)
SELECT count(*) FILTER (WHERE NOT in_box) AS outside_box,
       count(*) FILTER (WHERE NOT in_box AND (ward IS NOT NULL OR neighbourhood IS NOT NULL)) AS outside_but_has_area,
       count(*) FILTER (WHERE in_box AND (ward IS NULL OR neighbourhood IS NULL)) AS inside_but_no_area,
       min(lon) FILTER (WHERE in_box) AS min_lon, max(lon) FILTER (WHERE in_box) AS max_lon,
       min(lat) FILTER (WHERE in_box) AS min_lat, max(lat) FILTER (WHERE in_box) AS max_lat
FROM flagged;
