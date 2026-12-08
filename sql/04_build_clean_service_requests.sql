-- Clean layer: one row per service request case.
-- Type, dates, and status never differ within a case, so they come from raw.
-- Location comes from the case's first interaction (lowest interaction_id).
-- It differs between interactions in about 63% of multi-row cases, but only
-- 1,001 cases span more than one ward.
-- Requires clean.case_interactions (script 03). Rebuilt each time it runs.
BEGIN;

DROP TABLE IF EXISTS clean.service_requests;

CREATE TABLE clean.service_requests AS
SELECT DISTINCT ON (r.case_id)
       r.case_id,
       r.reason,
       r.type,
       r.case_status,
       to_timestamp(r.open_date, 'YYYY Mon DD HH12:MI:SS AM')::timestamp   AS opened_at,
       to_timestamp(r.closed_date, 'YYYY Mon DD HH12:MI:SS AM')::timestamp AS closed_at,
       i.neighbourhood, i.ward, i.longitude, i.latitude
FROM raw.requests r
JOIN clean.case_interactions i
  ON i.case_id = r.case_id
 AND i.interaction_id = replace(r.interaction_id, ',', '')
WHERE r.subject = 'Service Request'
  AND r.case_status IN ('Closed', 'Open', 'In-Progress')
ORDER BY r.case_id, i.interaction_id;

ALTER TABLE clean.service_requests ADD PRIMARY KEY (case_id);

COMMIT;
