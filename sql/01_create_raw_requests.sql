-- Raw layer: every value stored as text, exactly as exported. Safe to re-run.
CREATE TABLE IF NOT EXISTS raw.requests (
    case_id        TEXT,
    interaction_id TEXT,   -- export writes it with commas, e.g. 101,003,126,728
    channel_type   TEXT,
    subject        TEXT,
    reason         TEXT,
    type           TEXT,
    open_date      TEXT,   -- e.g. 2011 Jun 25 07:09:44 AM
    closed_date    TEXT,
    case_status    TEXT,
    neighbourhood  TEXT,
    ward           TEXT,
    geometry       TEXT,   -- e.g. POINT (-97.168073964862 49.955056059997), longitude first
    loaded_at      TIMESTAMPTZ DEFAULT now()
);

-- Raw key: one row per (case_id, interaction_id) pair
CREATE UNIQUE INDEX IF NOT EXISTS requests_case_interaction
    ON raw.requests (case_id, interaction_id);
