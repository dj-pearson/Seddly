-- Add Phase 4 fields to commitments table for full sync support.
-- workflow_id gets its foreign key, which also checks the owner, in 20261222000002_sync.
ALTER TABLE commitments
ADD COLUMN IF NOT EXISTS calendar_event_id TEXT,
ADD COLUMN IF NOT EXISTS custom_status_label TEXT,
ADD COLUMN IF NOT EXISTS workflow_id UUID;
