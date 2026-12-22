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
SELECT public.prune_device_token(lower(:IOS), now() - INTERVAL '1 day');
SELECT test.eq((SELECT count(*)::text FROM public.device_tokens), '1', 'a token registered after it was reported dead is kept');
SELECT test.act_as('b0000000-0000-4000-8000-000000000004');
SELECT public.register_device_token(:IOS, 'ios');
SELECT test.act_as_admin();
SELECT test.eq((SELECT user_id::text FROM public.device_tokens), 'b0000000-0000-4000-8000-000000000004', 'a device belongs to the last account that used it');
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
    'auth_events commitments custom_workflows device_tokens entities privacy_audit_log rate_limits subscriptions',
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

-- Retention.
INSERT INTO public.commitments (user_id, entity_name, summary, full_text, deleted_at) VALUES
    ('b0000000-0000-4000-8000-000000000004', 'old', 'x', 'x', now() - INTERVAL '31 days'),
    ('b0000000-0000-4000-8000-000000000004', 'recent', 'x', 'x', now() - INTERVAL '29 days');
INSERT INTO public.auth_events (event_type, created_at) VALUES ('auth_failed', now() - INTERVAL '91 days'), ('auth_failed', now());
INSERT INTO public.processing_log (device_id, processed_at) VALUES ('d', now() - INTERVAL '13 months'), ('d', now());
SELECT public.hard_delete_expired_records();
SELECT test.eq((SELECT string_agg(entity_name, ',' ORDER BY entity_name) FROM public.commitments WHERE user_id = 'b0000000-0000-4000-8000-000000000004'), 'recent,x', 'soft-deleted rows go after 30 days');
SELECT test.eq((SELECT count(*)::text FROM public.auth_events WHERE user_id IS NULL), '1', 'auth events go after 90 days, unowned ones too');
SELECT test.eq((SELECT count(*)::text FROM public.processing_log), '1', 'processing log goes after 12 months');
