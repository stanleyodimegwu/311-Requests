-- Clean layer: one row per (case_id, interaction_id) pair, service requests only.
-- Interaction ID has its commas removed. Coordinates outside the Winnipeg box
-- (longitude -97.5 to -96.8, latitude 49.6 to 50.1) are set to NULL as a pair.
-- Rebuilt from raw each time it runs.
BEGIN;

DROP TABLE IF EXISTS clean.case_interactions;

CREATE TABLE clean.case_interactions AS
WITH pts AS (
  SELECT *,
         substring(geometry FROM 'POINT \((-?[0-9.]+) ')::numeric AS lon,
         substring(geometry FROM ' (-?[0-9.]+)\)')::numeric AS lat
  FROM raw.requests
  WHERE subject = 'Service Request'
    AND case_status IN ('Closed', 'Open', 'In-Progress')
), flagged AS (
  SELECT *, (lon BETWEEN -97.5 AND -96.8 AND lat BETWEEN 49.6 AND 50.1) AS in_box
  FROM pts
)
SELECT case_id,
       replace(interaction_id, ',', '') AS interaction_id,
       channel_type, neighbourhood, ward,
       CASE WHEN in_box THEN lon END AS longitude,
       CASE WHEN in_box THEN lat END AS latitude
FROM flagged;

ALTER TABLE clean.case_interactions ADD PRIMARY KEY (case_id, interaction_id);

COMMIT;
