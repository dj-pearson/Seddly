-- Privacy: read-only audit trail, complete account deletion, enforced retention.

-- ---------------------------------------------------------------------------
-- Users can read their audit log and auth events. Only the backend writes them.
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "privacy_audit_select_own" ON public.privacy_audit_log;
CREATE POLICY "privacy_audit_select_own" ON public.privacy_audit_log
    FOR SELECT TO authenticated USING ((SELECT auth.uid()) = user_id);

-- ---------------------------------------------------------------------------
-- Account deletion, in one transaction
-- ---------------------------------------------------------------------------

-- Supabase Auth enables row level security on its tables without any policy. A role
-- that cannot bypass it changes no rows and gets no error, so ask first.
CREATE OR REPLACE FUNCTION public.require_auth_table_access(p_table TEXT)
RETURNS void
LANGUAGE plpgsql STABLE
SET search_path = ''
AS $$
BEGIN
    IF row_security_active(p_table) THEN
        RAISE EXCEPTION 'row level security hides % from %', p_table, current_user USING ERRCODE = '42501';
    END IF;
END;
$$;

-- Supabase Auth logs every sign-in and refresh with the user's id and email.
-- Not every self-hosted version has the table or lets us write to it. Returns
-- false, with a warning, when the rows could not be removed.
CREATE OR REPLACE FUNCTION public.erase_auth_audit_log(p_user_ids UUID[])
RETURNS BOOLEAN
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    PERFORM public.require_auth_table_access('auth.audit_log_entries');
    DELETE FROM auth.audit_log_entries
    WHERE payload->>'actor_id' = ANY (p_user_ids::text[])
       OR payload->'traits'->>'user_id' = ANY (p_user_ids::text[]);
    RETURN true;
EXCEPTION WHEN undefined_table OR undefined_column OR insufficient_privilege THEN
    RAISE WARNING 'auth.audit_log_entries was NOT erased (%). Give % SELECT, DELETE and BYPASSRLS.', SQLERRM, current_user;
    RETURN false;
END;
$$;

-- Also removes the anonymous accounts this one replaced: same person, same purchase.
CREATE OR REPLACE FUNCTION public.delete_account(p_user_id UUID)
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_users UUID[];
    v_table REGCLASS;
    v_left BIGINT;
BEGIN
    SELECT array_agg(id) || p_user_id INTO v_users FROM public.users WHERE superseded_by = p_user_id;
    v_users := COALESCE(v_users, ARRAY[p_user_id]);

    -- Cascades to public.users and from there to every table that references it.
    DELETE FROM auth.users WHERE id = ANY (v_users);

    -- Check rather than assume: a table added later without ON DELETE CASCADE
    -- must fail the deletion, not leave data behind.
    IF EXISTS (SELECT 1 FROM public.users WHERE id = ANY (v_users)) THEN
        RAISE EXCEPTION 'account deletion incomplete: public.users';
    END IF;
    FOR v_table IN
        SELECT a.attrelid::regclass FROM pg_catalog.pg_attribute a
        JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
        WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
          AND a.attname = 'user_id' AND NOT a.attisdropped
    LOOP
        EXECUTE format('SELECT count(*) FROM %s WHERE user_id = ANY ($1)', v_table) INTO v_left USING v_users;
        IF v_left > 0 THEN
            RAISE EXCEPTION 'account deletion incomplete: % rows in %', v_left, v_table;
        END IF;
    END LOOP;

    RETURN jsonb_build_object('auth_audit_log_erased', public.erase_auth_audit_log(v_users));
END;
$$;

-- ---------------------------------------------------------------------------
-- Retention
-- ---------------------------------------------------------------------------

-- Supabase Auth never cleans up after itself. Its audit log goes after 90 days.
-- An idle session loses its IP address and device, but stays: ending it would
-- lock an anonymous customer out of their account.
CREATE OR REPLACE FUNCTION public.purge_auth_records()
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_result JSONB := '{}'::jsonb;
    v_count BIGINT;
BEGIN
    BEGIN
        PERFORM public.require_auth_table_access('auth.audit_log_entries');
        DELETE FROM auth.audit_log_entries WHERE created_at < now() - INTERVAL '90 days';
        GET DIAGNOSTICS v_count = ROW_COUNT;
        v_result := v_result || jsonb_build_object('audit_log_entries', v_count);
    EXCEPTION WHEN undefined_table OR undefined_column OR insufficient_privilege THEN
        RAISE WARNING 'auth.audit_log_entries is NOT purged (%). Give % SELECT, DELETE and BYPASSRLS.', SQLERRM, current_user;
    END;
    BEGIN
        PERFORM public.require_auth_table_access('auth.sessions');
        UPDATE auth.sessions SET ip = NULL, user_agent = NULL
        WHERE (ip IS NOT NULL OR user_agent IS NOT NULL)
          AND COALESCE(refreshed_at AT TIME ZONE 'UTC', created_at) < now() - INTERVAL '90 days';
        GET DIAGNOSTICS v_count = ROW_COUNT;
        v_result := v_result || jsonb_build_object('sessions', v_count);
    EXCEPTION WHEN undefined_table OR undefined_column OR insufficient_privilege THEN
        RAISE WARNING 'auth.sessions keeps old IP addresses (%). Give % SELECT, UPDATE and BYPASSRLS.', SQLERRM, current_user;
    END;
    RETURN v_result;
END;
$$;

CREATE OR REPLACE FUNCTION public.hard_delete_expired_records()
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_result JSONB := '{}'::jsonb;
    v_count BIGINT;
    v_table TEXT;
    v_users UUID[];
BEGIN
    -- Pushes wait for this lock, so none can restore a row while it is purged.
    PERFORM pg_advisory_xact_lock(hashtextextended('seddly-purge', 0));
    FOREACH v_table IN ARRAY ARRAY['commitments', 'entities', 'custom_workflows'] LOOP
        EXECUTE format(
            'WITH gone AS (
                DELETE FROM public.%1$I WHERE deleted_at < now() - INTERVAL ''30 days''
                RETURNING id, user_id, deleted_at
            )
            INSERT INTO public.purged_ids (kind, id, user_id, deleted_at)
            SELECT %1$L, id, user_id, deleted_at FROM gone', v_table);
        GET DIAGNOSTICS v_count = ROW_COUNT;
        v_result := v_result || jsonb_build_object(v_table, v_count);
    END LOOP;

    -- Holds IP addresses.
    DELETE FROM public.auth_events WHERE created_at < now() - INTERVAL '90 days';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('auth_events', v_count);

    DELETE FROM public.processing_log WHERE processed_at < now() - INTERVAL '12 months';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('processing_log', v_count);

    -- A refund for a purchase nobody holds must outlive its event.
    PERFORM public.remember_purchase(platform, purchase_key, state, signed_at, (state->>'expires_at')::timestamptz)
    FROM public.subscription_events
    WHERE outcome = 'unmatched' AND received_at < now() - INTERVAL '90 days'
    ORDER BY signed_at;
    DELETE FROM public.subscription_events WHERE received_at < now() - INTERVAL '90 days';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('subscription_events', v_count);

    DELETE FROM public.rate_limits
    WHERE window_started_at + make_interval(secs => window_seconds) < now() - INTERVAL '1 day';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('rate_limits', v_count);

    DELETE FROM public.purchase_records WHERE keep_until < now();
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('purchase_records', v_count);

    -- Anonymous accounts that lost their purchase to another account and did not
    -- reclaim it. Their sessions have had time to notice.
    WITH gone AS (
        DELETE FROM auth.users a USING public.users u
        WHERE u.id = a.id AND a.is_anonymous AND u.superseded_at < now() - INTERVAL '30 days'
          AND NOT EXISTS (SELECT 1 FROM public.subscriptions s WHERE s.user_id = u.id)
        RETURNING a.id
    )
    SELECT array_agg(id) INTO v_users FROM gone;
    IF v_users IS NOT NULL THEN
        PERFORM public.erase_auth_audit_log(v_users);
    END IF;
    v_result := v_result || jsonb_build_object('superseded_accounts', COALESCE(cardinality(v_users), 0));

    RETURN v_result || jsonb_build_object('auth', public.purge_auth_records());
END;
$$;

CREATE INDEX IF NOT EXISTS idx_custom_workflows_deleted_at ON public.custom_workflows(deleted_at) WHERE deleted_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_auth_events_created ON public.auth_events(created_at);

-- pg_cron is preloaded on hosted Supabase and in the self-hosted image, but not
-- on a plain Postgres. Warn there instead of failing the migration. The deploy
-- workflow checks the result. Run this again after enabling pg_cron.
CREATE OR REPLACE FUNCTION public.schedule_retention()
RETURNS BOOLEAN
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    CREATE EXTENSION IF NOT EXISTS pg_cron;
    PERFORM cron.schedule(
        'seddly-retention', '17 3 * * *', 'SELECT public.hard_delete_expired_records()');
    RETURN true;
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Retention is NOT scheduled (%). Enable pg_cron and run SELECT public.schedule_retention(), or run public.hard_delete_expired_records() daily from another scheduler.', SQLERRM;
    RETURN false;
END;
$$;

-- For the deploy workflow. SECURITY DEFINER because pg_cron shows a role only its own jobs.
CREATE OR REPLACE FUNCTION public.assert_retention_scheduled()
RETURNS void
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF to_regclass('cron.job') IS NOT NULL THEN
        IF EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'seddly-retention' AND active) THEN
            RETURN;
        END IF;
    END IF;
    RAISE EXCEPTION 'retention is not scheduled: enable pg_cron, then run SELECT public.schedule_retention()';
END;
$$;

REVOKE ALL ON FUNCTION
    public.require_auth_table_access(TEXT),
    public.assert_retention_scheduled(),
    public.erase_auth_audit_log(UUID[]),
    public.delete_account(UUID),
    public.purge_auth_records(),
    public.hard_delete_expired_records(),
    public.schedule_retention()
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.delete_account(UUID), public.hard_delete_expired_records()
    TO service_role;

SELECT public.schedule_retention();

DO $$
BEGIN
    -- Fails, with the reason, where the table is missing or out of reach. Naming a
    -- user nobody has erases nothing.
    IF NOT public.erase_auth_audit_log(ARRAY['00000000-0000-0000-0000-000000000000'::uuid]) THEN
        RAISE WARNING 'Deleted accounts would keep their id and email in the auth log.';
    END IF;
END;
$$;
