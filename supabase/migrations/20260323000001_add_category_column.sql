-- Add category column to commitments table (Phase 3 feature)
-- The inline CHECK is skipped together with the column when it already exists.
ALTER TABLE commitments
ADD COLUMN IF NOT EXISTS category TEXT NOT NULL DEFAULT 'uncategorized'
CHECK (category IN ('housing', 'freelance', 'purchases', 'personal', 'medical', 'insurance', 'uncategorized'));

-- Add index for category filtering
CREATE INDEX IF NOT EXISTS idx_commitments_category ON commitments(user_id, category);
