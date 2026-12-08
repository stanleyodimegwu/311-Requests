-- Layers of the pipeline. Safe to re-run.
CREATE SCHEMA IF NOT EXISTS raw;        -- data exactly as exported, never edited
CREATE SCHEMA IF NOT EXISTS clean;      -- filtered, typed, one row per case
CREATE SCHEMA IF NOT EXISTS analytics;  -- tables that answer the questions
CREATE SCHEMA IF NOT EXISTS ref;        -- hand-maintained lookups (mappings, calendar)
