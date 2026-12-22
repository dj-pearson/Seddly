-- Privacy: read-only audit trail, complete account deletion, enforced retention.

-- ---------------------------------------------------------------------------
-- Users can read their audit log and auth events. Only the backend writes them.
-- ---------------------------------------------------------------------------

DROP POLICY "privacy_audit_own_data" ON public.privacy_audit_log;
CREATE POLICY "privacy_audit_select_own" ON public.privacy_audit_log
    FOR SELECT TO authenticated USING ((SELECT auth.uid()) = user_id);

-- ---------------------------------------------------------------------------
-- Account deletion, in one transaction
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.delete_account(p_user_id UUID)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_table REGCLASS;
    v_left BIGINT;
BEGIN
    -- Events carry no user id, so remove them through the purchases they name.
    DELETE FROM public.subscription_events e
    USING public.subscriptions s
    WHERE s.user_id = p_user_id AND e.platform = s.platform AND e.purchase_key = s.purchase_key;

    -- Cascades to public.users and from there to every table that references it.
    DELETE FROM auth.users WHERE id = p_user_id;

    -- Check rather than assume: a table added later without ON DELETE CASCADE
    -- must fail the deletion, not leave data behind.
    IF EXISTS (SELECT 1 FROM public.users WHERE id = p_user_id) THEN
        RAISE EXCEPTION 'account deletion incomplete: public.users';
    END IF;
    FOR v_table IN
        SELECT a.attrelid::regclass FROM pg_catalog.pg_attribute a
        JOIN pg_catalog.pg_class c ON c.oid = a.attrelid
        WHERE c.relnamespace = 'public'::regnamespace AND c.relkind IN ('r', 'p')
          AND a.attname = 'user_id' AND NOT a.attisdropped
    LOOP
        EXECUTE format('SELECT count(*) FROM %s WHERE user_id = $1', v_table) INTO v_left USING p_user_id;
        IF v_left > 0 THEN
            RAISE EXCEPTION 'account deletion incomplete: % rows in %', v_left, v_table;
        END IF;
    END LOOP;
END;
$$;

-- ---------------------------------------------------------------------------
-- Retention
-- ---------------------------------------------------------------------------

DROP FUNCTION public.hard_delete_expired_records();

CREATE FUNCTION public.hard_delete_expired_records()
RETURNS JSONB
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_result JSONB := '{}'::jsonb;
    v_count BIGINT;
BEGIN
    DELETE FROM public.commitments WHERE deleted_at < now() - INTERVAL '30 days';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('commitments', v_count);

    DELETE FROM public.entities WHERE deleted_at < now() - INTERVAL '30 days';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('entities', v_count);

    DELETE FROM public.custom_workflows WHERE deleted_at < now() - INTERVAL '30 days';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('custom_workflows', v_count);

    -- Holds IP addresses.
    DELETE FROM public.auth_events WHERE created_at < now() - INTERVAL '90 days';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('auth_events', v_count);

    DELETE FROM public.processing_log WHERE processed_at < now() - INTERVAL '12 months';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('processing_log', v_count);

    DELETE FROM public.subscription_events WHERE received_at < now() - INTERVAL '90 days';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('subscription_events', v_count);

    DELETE FROM public.rate_limits
    WHERE window_started_at + make_interval(secs => window_seconds) < now() - INTERVAL '1 day';
    GET DIAGNOSTICS v_count = ROW_COUNT;
    v_result := v_result || jsonb_build_object('rate_limits', v_count);

    RETURN v_result;
END;
$$;

CREATE INDEX idx_custom_workflows_deleted_at ON public.custom_workflows(deleted_at) WHERE deleted_at IS NOT NULL;
CREATE INDEX idx_auth_events_created ON public.auth_events(created_at);

REVOKE ALL ON FUNCTION public.delete_account(UUID), public.hard_delete_expired_records()
    FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.delete_account(UUID), public.hard_delete_expired_records()
    TO service_role;

-- pg_cron is preloaded on hosted Supabase and in the self-hosted image, but not
-- on a plain Postgres. Warn there instead of failing the migration.
DO $$
BEGIN
    CREATE EXTENSION IF NOT EXISTS pg_cron;
    PERFORM cron.schedule(
        'seddly-retention', '17 3 * * *', 'SELECT public.hard_delete_expired_records()');
EXCEPTION WHEN OTHERS THEN
    RAISE WARNING 'Retention is NOT scheduled (%). Run public.hard_delete_expired_records() daily from another scheduler.', SQLERRM;
END;
$$;
