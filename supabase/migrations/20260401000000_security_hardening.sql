-- Loop 5 Security Hardening Migration
-- US-099: Fix soft delete RLS policies
-- US-100: Add database constraints for data integrity
-- US-101: Enable pg_cron hard delete job for GDPR compliance
-- US-102: Fix processing_log INSERT policy
-- US-105: Add server-side auth event logging table

-- ============================================================================
-- US-099: soft delete RLS policies
-- The granular commitments and entities policies are in 20261222000002_sync,
-- which replaced the ones first written here.
-- ============================================================================

-- ============================================================================
-- US-100: Add database constraints for data integrity
-- ============================================================================

-- Clean up any existing invalid data before adding constraints
UPDATE commitments SET confidence = 0 WHERE confidence < 0;
UPDATE commitments SET confidence = 10 WHERE confidence > 10;
UPDATE commitments SET dollar_amount = 0 WHERE dollar_amount < 0;

DO $$
BEGIN
    -- CHECK constraint for confidence range (0-10)
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_confidence_range'
                   AND conrelid = 'public.commitments'::regclass) THEN
        ALTER TABLE commitments ADD CONSTRAINT chk_confidence_range
            CHECK (confidence >= 0 AND confidence <= 10);
    END IF;

    -- CHECK constraint for dollar_amount non-negative
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_dollar_amount_non_negative'
                   AND conrelid = 'public.commitments'::regclass) THEN
        ALTER TABLE commitments ADD CONSTRAINT chk_dollar_amount_non_negative
            CHECK (dollar_amount IS NULL OR dollar_amount >= 0);
    END IF;

    -- entity_name and summary already have NOT NULL from initial schema, verify they're non-empty
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_entity_name_not_empty'
                   AND conrelid = 'public.commitments'::regclass) THEN
        ALTER TABLE commitments ADD CONSTRAINT chk_entity_name_not_empty
            CHECK (length(trim(entity_name)) > 0);
    END IF;

    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'chk_summary_not_empty'
                   AND conrelid = 'public.commitments'::regclass) THEN
        ALTER TABLE commitments ADD CONSTRAINT chk_summary_not_empty
            CHECK (length(trim(summary)) > 0);
    END IF;
END;
$$;

-- ============================================================================
-- US-101: hard delete job for GDPR compliance
-- hard_delete_expired_records() and its schedule are in 20261222000003_privacy.
-- ============================================================================

-- ============================================================================
-- US-102: Fix processing_log INSERT policy
-- ============================================================================

-- Only allow service role (Edge Functions) to insert
-- Regular authenticated users cannot insert into processing_log
-- Note: Service role bypasses RLS entirely, so this policy blocks
-- authenticated users while service role access is unaffected.
DROP POLICY IF EXISTS "processing_log_deny_user_insert" ON processing_log;
CREATE POLICY "processing_log_deny_user_insert" ON processing_log
    FOR INSERT WITH CHECK (false);

-- ============================================================================
-- US-105: Add server-side auth event logging table
-- ============================================================================

CREATE TABLE IF NOT EXISTS auth_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    user_id UUID REFERENCES users(id) ON DELETE CASCADE,
    event_type TEXT NOT NULL CHECK (event_type IN (
        'auth_success', 'auth_failed', 'auth_missing',
        'subscription_check_failed', 'rate_limited',
        'token_refresh', 'sign_out', 'account_deleted'
    )),
    ip_address TEXT,
    user_agent TEXT,
    details TEXT,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now()
);

-- Enable RLS
ALTER TABLE auth_events ENABLE ROW LEVEL SECURITY;

-- Users can read their own auth events
DROP POLICY IF EXISTS "auth_events_select_own" ON auth_events;
CREATE POLICY "auth_events_select_own" ON auth_events
    FOR SELECT USING (auth.uid() = user_id);

-- Only service role can insert (Edge Functions)
-- Regular users cannot insert auth events directly
DROP POLICY IF EXISTS "auth_events_deny_user_insert" ON auth_events;
CREATE POLICY "auth_events_deny_user_insert" ON auth_events
    FOR INSERT WITH CHECK (false);

-- Index for efficient querying
CREATE INDEX IF NOT EXISTS idx_auth_events_user_created ON auth_events(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_auth_events_type ON auth_events(event_type, created_at DESC);
