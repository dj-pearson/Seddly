-- Seddly Initial Database Schema
-- Only used by Pro+ tier for cloud sync and by Edge Functions
--
-- Every migration can run again without error or effect. Statements whose
-- objects a later migration drops or replaces live only where the final form is
-- created, so re-running this file cannot bring an old policy, index or trigger back.

-- Users table (Pro+ accounts only — free/Pro users have no server-side account)
CREATE TABLE IF NOT EXISTS users (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    apple_user_id TEXT UNIQUE NOT NULL,
    apple_transaction_id TEXT,
    email TEXT,
    device_token TEXT,
    subscription_tier TEXT NOT NULL DEFAULT 'free' CHECK (subscription_tier IN ('free', 'pro', 'pro_plus')),
    subscription_status TEXT NOT NULL DEFAULT 'active' CHECK (subscription_status IN ('active', 'billing_retry', 'expired', 'refunded')),
    subscription_expires_at TIMESTAMPTZ,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Commitments table (Pro+ sync only)
CREATE TABLE IF NOT EXISTS commitments (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    entity_name TEXT NOT NULL,
    summary TEXT NOT NULL,
    full_text TEXT NOT NULL,
    deadline TIMESTAMPTZ,
    dollar_amount DECIMAL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'fulfilled', 'overdue', 'disputed', 'dismissed')),
    confidence INT NOT NULL DEFAULT 0,
    ai_reasoning TEXT,
    source TEXT NOT NULL DEFAULT 'manual' CHECK (source IN ('auto', 'manual', 'share_sheet')),
    screenshot_date TIMESTAMPTZ,
    notes TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Entities table (Pro+ sync only)
CREATE TABLE IF NOT EXISTS entities (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID NOT NULL REFERENCES users(id) ON DELETE CASCADE,
    name TEXT NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE(user_id, name)
);

-- Processing log (analytics — all tiers via anonymous device ID)
CREATE TABLE IF NOT EXISTS processing_log (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    device_id TEXT NOT NULL,
    screenshots_processed INT NOT NULL DEFAULT 0,
    commitments_extracted INT NOT NULL DEFAULT 0,
    false_positive_dismissals INT NOT NULL DEFAULT 0,
    manual_additions INT NOT NULL DEFAULT 0,
    processed_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Indexes. The per-user and subscription indexes this file used to create are
-- covered or made obsolete by 20261222000001_entitlements and 20261222000002_sync.
CREATE INDEX IF NOT EXISTS idx_commitments_status ON commitments(user_id, status);
CREATE INDEX IF NOT EXISTS idx_commitments_deadline ON commitments(user_id, deadline) WHERE deadline IS NOT NULL;

-- Row Level Security
ALTER TABLE users ENABLE ROW LEVEL SECURITY;
ALTER TABLE commitments ENABLE ROW LEVEL SECURITY;
ALTER TABLE entities ENABLE ROW LEVEL SECURITY;
ALTER TABLE processing_log ENABLE ROW LEVEL SECURITY;

-- Policies: see 20261222000000_identity (users), 20261222000002_sync (commitments,
-- entities) and 20260401000000_security_hardening (processing_log).

-- Updated_at trigger
CREATE OR REPLACE FUNCTION update_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = now();
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS users_updated_at ON users;
CREATE TRIGGER users_updated_at BEFORE UPDATE ON users
    FOR EACH ROW EXECUTE FUNCTION update_updated_at();
-- commitments and entities are stamped by stamp_synced_row (20261222000002_sync).

-- pg_cron job for silent push (runs twice daily at 8am and 8pm UTC)
-- Note: This requires pg_cron extension enabled on your Supabase instance
-- SELECT cron.schedule('send-morning-push', '0 8 * * *', $$SELECT net.http_post(url := 'YOUR_SUPABASE_URL/functions/v1/send-silent-push', body := '{}'::jsonb)$$);
-- SELECT cron.schedule('send-evening-push', '0 20 * * *', $$SELECT net.http_post(url := 'YOUR_SUPABASE_URL/functions/v1/send-silent-push', body := '{}'::jsonb)$$);
