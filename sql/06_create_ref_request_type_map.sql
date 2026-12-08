-- Reference table: maps request type names that were renamed, split, or misspelled
-- to one canonical name. Types not listed here map to themselves
-- (use COALESCE(m.canonical_type, s.type) after a LEFT JOIN).
--
-- This is a hand-maintained lookup, so the script never drops the table.
-- It is safe to re-run: existing rows are updated, not duplicated.

CREATE TABLE IF NOT EXISTS ref.request_type_map (
  reason         TEXT NOT NULL,
  raw_type       TEXT NOT NULL,
  canonical_type TEXT NOT NULL,
  note           TEXT,
  PRIMARY KEY (reason, raw_type)
);

-- Carts Damaged By Collection Crews split into garbage/recycling and size variants
-- in October 2022. Monthly counts show combined volume continued unchanged.
INSERT INTO ref.request_type_map (reason, raw_type, canonical_type, note) VALUES
('Water and Waste', 'Carts Damaged By Collection Crews GARBAGE 240L',    'Carts Damaged By Collection Crews', 'split Oct 2022; combined monthly volume unchanged'),
('Water and Waste', 'Carts Damaged By Collection Crews GARBAGE 360L',    'Carts Damaged By Collection Crews', 'split Oct 2022; combined monthly volume unchanged'),
('Water and Waste', 'Carts Damaged By Collection Crews RECYCLING 240L',  'Carts Damaged By Collection Crews', 'split Oct 2022; combined monthly volume unchanged'),
('Water and Waste', 'Carts Damaged By Collection Crews RECYCLING 360L',  'Carts Damaged By Collection Crews', 'split Oct 2022; combined monthly volume unchanged'),
('Water and Waste', 'Carts Damaged By Collection Crews RECYCLYING 360L', 'Carts Damaged By Collection Crews', 'misspelling of RECYCLING; part of the Oct 2022 split')
ON CONFLICT (reason, raw_type) DO UPDATE
  SET canonical_type = EXCLUDED.canonical_type,
      note           = EXCLUDED.note;

-- Add further rows only after testing a candidate month by month: the old type must
-- fall as the new one rises, with combined volume staying level.

-- Checks (read-only)
-- 1. Expect 5 rows
SELECT count(*) FROM ref.request_type_map;

-- 2. Expect 91181 cases on the 2026-11-25 snapshot
SELECT count(*) AS mapped_cases
FROM clean.service_requests s
JOIN ref.request_type_map m ON m.reason = s.reason AND m.raw_type = s.type;

-- 3. Merged type by year: should show no gap at the 2022 changeover
SELECT extract(year FROM s.opened_at)::int AS yr, count(*) AS cases
FROM clean.service_requests s
LEFT JOIN ref.request_type_map m ON m.reason = s.reason AND m.raw_type = s.type
WHERE COALESCE(m.canonical_type, s.type) = 'Carts Damaged By Collection Crews'
GROUP BY 1 ORDER BY 1;
