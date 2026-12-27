-- US-207, US-208, US-209: deletion, retention and device tokens.
INSERT INTO auth.users (id) VALUES ('a0000000-0000-4000-8000-000000000004'), ('b0000000-0000-4000-8000-000000000004');
SELECT * FROM public.record_purchase('a0000000-0000-4000-8000-000000000004', 'apple', 'p-a', test.state('pro_plus', 'active', '30 days'), now());
SELECT public.process_subscription_event('apple', 'p-e1', 'DID_RENEW', 'p-a', test.state('pro_plus', 'active', '30 days', '0'), now());
SELECT public.consume_rate_limit('a0000000-0000-4000-8000-000000000004', 'x', 3, 60);

-- Device tokens.
\set IOS '''' `printf 'AB%062d' 1` ''''
SELECT test.act_as('a0000000-0000-4000-8000-000000000004');
SELECT public.register_device_token(:IOS, 'ios');
SELECT test.fails($$SELECT public.register_device_token('nope', 'ios')$$, '22023', 'a malformed token is rejected');
SELECT test.fails($$SELECT public.register_device_token(repeat('a', 64), 'web')$$, '22023', 'an unknown platform is rejected');
SELECT test.act_as_admin();
SELECT test.eq((SELECT string_agg(token, ',') FROM public.list_push_targets(NULL, 10)), lower(:IOS), 'a paid user''s device is a push target');
SELECT test.eq((SELECT count(*)::text FROM public.list_push_targets(lower(:IOS), 10)), '0', 'paging continues after the last token');
SELECT public.mark_devices_pushed(ARRAY[lower(:IOS)], now() - INTERVAL '1 minute');
SELECT test.eq((SELECT count(*)::text FROM public.list_push_targets(NULL, 10)), '0', 'a pushed device with nothing new is skipped');
INSERT INTO public.entities (id, user_id, name) VALUES ('e0000000-0000-4000-8000-000000000004', 'a0000000-0000-4000-8000-000000000004', 'push');
SELECT test.eq((SELECT string_agg(token, ',') FROM public.list_push_targets(NULL, 10)), lower(:IOS), 'a change since the last push wakes the device');
DELETE FROM public.entities WHERE id = 'e0000000-0000-4000-8000-000000000004';
SELECT public.mark_devices_pushed(ARRAY[lower(:IOS)], now() - INTERVAL '2 days');
SELECT test.ok((SELECT last_pushed_at > now() - INTERVAL '2 minutes' FROM public.device_tokens), 'the push mark never moves back');
UPDATE public.device_tokens SET last_pushed_at = now() - INTERVAL '25 hours';
SELECT test.eq((SELECT count(*)::text FROM public.list_push_targets(NULL, 10)), '1', 'a device is woken at least daily');
SELECT public.prune_device_token(lower(:IOS), now() - INTERVAL '1 day');
SELECT test.eq((SELECT count(*)::text FROM public.device_tokens), '1', 'a token registered after it was reported dead is kept');
SELECT test.act_as('b0000000-0000-4000-8000-000000000004');
SELECT public.register_device_token(:IOS, 'ios');
SELECT test.act_as_admin();
SELECT test.eq((SELECT user_id::text FROM public.device_tokens), 'b0000000-0000-4000-8000-000000000004', 'a device belongs to the last account that used it');
SELECT test.ok((SELECT last_pushed_at IS NULL FROM public.device_tokens), 'a device that changes account is pushed again');
SELECT test.eq((SELECT count(*)::text FROM public.list_push_targets(NULL, 10)), '0', 'a free user is not a push target');
SELECT public.prune_device_token(lower(:IOS));
SELECT test.eq((SELECT count(*)::text FROM public.device_tokens), '0', 'a dead token is removed');
SELECT test.act_as('a0000000-0000-4000-8000-000000000004');
SELECT public.register_device_token(repeat('0', 62) || lpad(i::text, 2, '0'), 'ios') FROM generate_series(1, 12) i;
SELECT test.act_as_admin();
SELECT test.eq((SELECT count(*)::text FROM public.device_tokens), '10', 'at most ten devices per user');

-- Account deletion: fill every table that can hold the user's data.
INSERT INTO public.custom_workflows (id, user_id, name) VALUES ('40000000-0000-4000-8000-000000000001', 'a0000000-0000-4000-8000-000000000004', 'w');
INSERT INTO public.commitments (id, user_id, entity_name, summary, full_text, workflow_id)
VALUES ('40000000-0000-4000-8000-000000000002', 'a0000000-0000-4000-8000-000000000004', 'x', 'x', 'x', '40000000-0000-4000-8000-000000000001');
INSERT INTO public.commitments (user_id, entity_name, summary, full_text, workflow_id, deleted_at)
VALUES ('a0000000-0000-4000-8000-000000000004', 'x', 'x', 'x', '40000000-0000-4000-8000-000000000001', now());
INSERT INTO public.entities (user_id, name) VALUES ('a0000000-0000-4000-8000-000000000004', 'x');
INSERT INTO public.privacy_audit_log (user_id, event_type, destination, data_summary, commitment_id)
VALUES ('a0000000-0000-4000-8000-000000000004', 'ai_extraction', 'x', 'x', '40000000-0000-4000-8000-000000000002');
INSERT INTO public.auth_events (user_id, event_type) VALUES ('a0000000-0000-4000-8000-000000000004', 'rate_limited');
INSERT INTO public.commitments (user_id, entity_name, summary, full_text) VALUES ('b0000000-0000-4000-8000-000000000004', 'x', 'x', 'x');
INSERT INTO public.purged_ids VALUES ('entities', gen_random_uuid(), 'a0000000-0000-4000-8000-000000000004', now());
INSERT INTO auth.audit_log_entries (payload, created_at) VALUES
    ('{"action": "login", "actor_id": "a0000000-0000-4000-8000-000000000004", "actor_username": "a@example.com"}', now()),
    ('{"action": "user_signedup", "actor_id": "x", "traits": {"user_id": "a0000000-0000-4000-8000-000000000004"}}', now()),
    ('{"action": "login", "actor_id": "b0000000-0000-4000-8000-000000000004"}', now());

CREATE FUNCTION test.rows_of(p_user UUID) RETURNS TEXT LANGUAGE plpgsql AS $$
DECLARE t REGCLASS; n BIGINT; result TEXT := '';
BEGIN
    FOR t IN SELECT attrelid::regclass FROM pg_attribute JOIN pg_class c ON c.oid = attrelid
             WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND attname = 'user_id' ORDER BY attrelid::regclass::text
    LOOP
        EXECUTE format('SELECT count(*) FROM %s WHERE user_id = $1', t) INTO n USING p_user;
        IF n > 0 THEN result := result || t || ' '; END IF;
    END LOOP;
    RETURN trim(result);
END;
$$;
SELECT test.eq(test.rows_of('a0000000-0000-4000-8000-000000000004'),
    'auth_events commitments custom_workflows device_tokens entities privacy_audit_log purged_ids rate_limits subscriptions',
    'the fixture covers every user table (extend it when a table is added)');

-- A table that forgot to cascade must fail the whole deletion.
CREATE TABLE public.leftover (user_id UUID);
INSERT INTO public.leftover VALUES ('a0000000-0000-4000-8000-000000000004');
SELECT test.fails($$SELECT public.delete_account('a0000000-0000-4000-8000-000000000004')$$, 'P0001', 'an incomplete deletion is an error');
SELECT test.eq((SELECT count(*)::text FROM auth.users WHERE id = 'a0000000-0000-4000-8000-000000000004'), '1', 'and rolls back entirely');
DROP TABLE public.leftover;

SELECT public.delete_account('a0000000-0000-4000-8000-000000000004');
SELECT test.eq(test.rows_of('a0000000-0000-4000-8000-000000000004'), '', 'no rows remain after deletion');
SELECT test.eq((SELECT count(*)::text FROM auth.users WHERE id = 'a0000000-0000-4000-8000-000000000004'), '0', 'the auth user is gone');
SELECT test.eq((SELECT count(*)::text FROM public.subscription_events WHERE purchase_key = 'p-a'), '0', 'store events of the user are gone');
SELECT test.eq(test.rows_of('b0000000-0000-4000-8000-000000000004'), 'commitments', 'another user is untouched');
SELECT test.eq((SELECT string_agg(payload->>'actor_id', ',') FROM auth.audit_log_entries), 'b0000000-0000-4000-8000-000000000004', 'the auth log forgets the deleted user only');
SELECT test.ok((SELECT NOT to_jsonb(r)::text ~ 'a0000000|p-a' FROM public.purchase_records r WHERE purchase_hash = public.purchase_hash('apple', 'p-a')), 'the purchase record names neither the user nor the purchase');

-- Retention.
ALTER TABLE public.commitments DISABLE TRIGGER commitments_stamp;
INSERT INTO public.commitments (user_id, entity_name, summary, full_text, deleted_at) VALUES
    ('b0000000-0000-4000-8000-000000000004', 'old', 'x', 'x', now() - INTERVAL '31 days'),
    ('b0000000-0000-4000-8000-000000000004', 'recent', 'x', 'x', now() - INTERVAL '29 days');
ALTER TABLE public.commitments ENABLE TRIGGER commitments_stamp;
INSERT INTO auth.audit_log_entries (payload, created_at) VALUES ('{"actor_id": "old"}', now() - INTERVAL '91 days');
INSERT INTO auth.sessions (user_id, created_at, refreshed_at, ip, user_agent) VALUES
    ('b0000000-0000-4000-8000-000000000004', now() - INTERVAL '1 year', now() - INTERVAL '91 days', '192.0.2.1', 'idle'),
    ('b0000000-0000-4000-8000-000000000004', now() - INTERVAL '1 year', now(), '192.0.2.2', 'in use');
INSERT INTO public.auth_events (event_type, created_at) VALUES ('auth_failed', now() - INTERVAL '91 days'), ('auth_failed', now());
INSERT INTO public.processing_log (device_id, processed_at) VALUES ('d', now() - INTERVAL '13 months'), ('d', now());
SELECT public.hard_delete_expired_records();
SELECT test.eq((SELECT string_agg(entity_name, ',' ORDER BY entity_name) FROM public.commitments WHERE user_id = 'b0000000-0000-4000-8000-000000000004'), 'recent,x', 'soft-deleted rows go after 30 days');
SELECT test.eq((SELECT count(*)::text FROM public.auth_events WHERE user_id IS NULL), '1', 'auth events go after 90 days, unowned ones too');
SELECT test.eq((SELECT count(*)::text FROM public.processing_log), '1', 'processing log goes after 12 months');
SELECT test.eq((SELECT count(*)::text FROM auth.audit_log_entries), '1', 'the auth log goes after 90 days');
SELECT test.eq((SELECT count(*) || ' ' || string_agg(host(ip) || user_agent, ',') FROM auth.sessions), '2 192.0.2.2in use', 'an idle session loses its address but stays signed in');

-- A self-hosted Auth without the tables, or without the privileges, warns and goes on.
CREATE ROLE test_limited NOLOGIN;
GRANT USAGE ON SCHEMA auth TO test_limited;
GRANT EXECUTE ON FUNCTION public.require_auth_table_access(TEXT) TO test_limited;
ALTER FUNCTION public.erase_auth_audit_log(UUID[]) OWNER TO test_limited;
SELECT test.eq(public.erase_auth_audit_log(ARRAY[gen_random_uuid()])::text, 'false', 'missing privileges are reported');
GRANT SELECT, DELETE ON auth.audit_log_entries TO test_limited;
SELECT test.eq(public.erase_auth_audit_log(ARRAY[gen_random_uuid()])::text, 'true', 'the needed privileges are enough');
ALTER TABLE auth.audit_log_entries ENABLE ROW LEVEL SECURITY;
SELECT test.eq(public.erase_auth_audit_log(ARRAY[gen_random_uuid()])::text, 'false', 'rows hidden by row level security are not reported as erased');
ALTER TABLE auth.audit_log_entries DISABLE ROW LEVEL SECURITY;
ALTER FUNCTION public.erase_auth_audit_log(UUID[]) OWNER TO CURRENT_USER;
DROP OWNED BY test_limited;
REVOKE USAGE ON SCHEMA auth FROM test_limited;
DROP ROLE test_limited;
ALTER TABLE auth.audit_log_entries RENAME TO audit_gone;
ALTER TABLE auth.sessions RENAME TO sessions_gone;
SELECT test.eq(public.erase_auth_audit_log(ARRAY[gen_random_uuid()])::text, 'false', 'a missing auth log is reported');
SELECT test.eq((public.hard_delete_expired_records()->'auth')::text, '{}', 'retention runs without the auth tables');
ALTER TABLE auth.audit_gone RENAME TO audit_log_entries;
ALTER TABLE auth.sessions_gone RENAME TO sessions;

-- The deploy check.
SELECT test.fails('SELECT public.assert_retention_scheduled()', 'P0001', 'the deploy check fails without pg_cron');
CREATE SCHEMA cron;
CREATE TABLE cron.job (jobname TEXT, active BOOLEAN);
SELECT test.fails('SELECT public.assert_retention_scheduled()', 'P0001', 'and without the job');
INSERT INTO cron.job VALUES ('seddly-retention', true);
SELECT public.assert_retention_scheduled();
SELECT test.ok(true, 'and passes with it');
DROP SCHEMA cron CASCADE;
