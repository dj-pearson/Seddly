-- Privacy audit log table (Pro+ sync)
CREATE TABLE IF NOT EXISTS privacy_audit_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    timestamp TIMESTAMPTZ NOT NULL DEFAULT now(),
    event_type TEXT NOT NULL CHECK (event_type IN ('ai_extraction', 'dispute_summary', 'cloud_sync')),
    destination TEXT NOT NULL,
    data_summary TEXT NOT NULL,
    text_length_sent INT NOT NULL DEFAULT 0,
    commitment_id UUID REFERENCES commitments(id) ON DELETE SET NULL
);

-- (user_id) alone is covered by the composite indexes; see 20261222000002_sync.
CREATE INDEX IF NOT EXISTS idx_privacy_audit_event_type ON privacy_audit_log(user_id, event_type);

-- Custom workflows table (Pro+ sync)
CREATE TABLE IF NOT EXISTS custom_workflows (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    steps JSONB NOT NULL DEFAULT '[]'::jsonb,
    is_default BOOLEAN NOT NULL DEFAULT false,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Row Level Security. The policies are in 20261222000003_privacy (privacy_audit_log)
-- and 20261222000002_sync (custom_workflows).
ALTER TABLE privacy_audit_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE custom_workflows ENABLE ROW LEVEL SECURITY;
