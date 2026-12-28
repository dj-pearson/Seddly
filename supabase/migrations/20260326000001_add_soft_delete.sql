-- Add soft delete support for commitments and entities
-- Privacy Policy requires 30-day retention after deletion

ALTER TABLE commitments ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;
ALTER TABLE entities ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Index for efficient soft delete queries
CREATE INDEX IF NOT EXISTS idx_commitments_deleted_at ON commitments(deleted_at) WHERE deleted_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_entities_deleted_at ON entities(deleted_at) WHERE deleted_at IS NOT NULL;

-- The row level security policies for these tables are in 20261222000002_sync,
-- and the retention job, hard_delete_expired_records(), in 20261222000003_privacy.
