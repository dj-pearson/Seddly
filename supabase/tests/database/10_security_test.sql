-- US-199, US-200, US-208: who can read and write what.
INSERT INTO auth.users (id, email, is_anonymous) VALUES
    ('a0000000-0000-4000-8000-000000000001', 'a@example.test', false),
    ('b0000000-0000-4000-8000-000000000001', NULL, true);

SELECT test.eq((SELECT count(*)::text FROM public.users), '2', 'every auth user gets a users row, anonymous included');
SELECT test.ok((SELECT apple_user_id IS NULL FROM public.users LIMIT 1), 'apple_user_id may be null');
SELECT test.fails($$INSERT INTO public.users (id) VALUES (gen_random_uuid())$$, '23503', 'users.id must exist in auth.users');

INSERT INTO public.privacy_audit_log (user_id, event_type, destination, data_summary)
VALUES ('a0000000-0000-4000-8000-000000000001', 'ai_extraction', 'anthropic_api', 'x');
INSERT INTO public.auth_events (user_id, event_type) VALUES ('a0000000-0000-4000-8000-000000000001', 'rate_limited');

SELECT test.act_as('a0000000-0000-4000-8000-000000000001');
SELECT test.eq((SELECT count(*)::text FROM public.users), '1', 'a user sees only their own users row');
SELECT test.fails($$UPDATE public.users SET email = 'x'$$, '42501', 'a user cannot update users');
SELECT test.fails($$INSERT INTO public.users (id) VALUES (auth.uid())$$, '42501', 'a user cannot insert users');
SELECT test.fails($$DELETE FROM public.users$$, '42501', 'a user cannot delete users');
SELECT test.fails(
    $$INSERT INTO public.subscriptions (platform, purchase_key, user_id, product_id, tier, status, environment, period_start, state_signed_at, presented_at)
      VALUES ('apple', 'x', auth.uid(), 'p', 'pro_plus', 'active', 'production', now(), now(), now())$$,
    '42501', 'a user cannot insert a tier');
SELECT test.fails($$UPDATE public.subscriptions SET tier = 'pro_plus'$$, '42501', 'a user cannot update a tier');
SELECT test.fails($$DELETE FROM public.subscriptions$$, '42501', 'a user cannot delete a tier');
SELECT test.fails($$SELECT * FROM public.subscription_events$$, '42501', 'a user cannot read store events');
SELECT test.fails($$SELECT * FROM public.device_tokens$$, '42501', 'a user cannot read device tokens');
SELECT test.fails($$UPDATE public.rate_limits SET used = 0$$, '42501', 'a user cannot reset their quota');
SELECT test.fails(
    $$SELECT public.record_purchase(auth.uid(), 'apple', 'x', '{}', now())$$, '42501', 'a user cannot record a purchase');
SELECT test.fails(
    $$SELECT public.process_subscription_event('apple', 'e', 't', 'x', '{}', now())$$, '42501', 'a user cannot forge a store event');
SELECT test.fails($$SELECT public.refund_rate_limit(auth.uid(), 'x', 60)$$, '42501', 'a user cannot refund their quota');
SELECT test.fails($$SELECT public.delete_account('b0000000-0000-4000-8000-000000000001')$$, '42501', 'a user cannot delete another account');
SELECT test.fails($$SELECT public.hard_delete_expired_records()$$, '42501', 'a user cannot run the purge');

SELECT test.eq((SELECT count(*)::text FROM public.privacy_audit_log), '1', 'a user can read their audit log');
SELECT test.fails($$UPDATE public.privacy_audit_log SET data_summary = 'y'$$, '42501', 'a user cannot alter their audit log');
SELECT test.fails($$DELETE FROM public.privacy_audit_log$$, '42501', 'a user cannot erase their audit log');
SELECT test.fails(
    $$INSERT INTO public.privacy_audit_log (user_id, event_type, destination, data_summary) VALUES (auth.uid(), 'ai_extraction', 'x', 'x')$$,
    '42501', 'a user cannot add to their audit log');
SELECT test.fails($$DELETE FROM public.auth_events$$, '42501', 'a user cannot erase auth events');

SELECT test.act_as('b0000000-0000-4000-8000-000000000001');
SELECT test.eq((SELECT count(*)::text FROM public.privacy_audit_log), '0', 'a user cannot read another audit log');
SELECT test.act_as_admin();

-- anon: no table and no function of ours, including ones added later.
SELECT test.eq((
    SELECT string_agg(c.relname || ':' || p, ', ') FROM pg_class c,
        unnest(ARRAY['SELECT', 'INSERT', 'UPDATE', 'DELETE']) p
    WHERE c.relnamespace = 'public'::regnamespace AND c.relkind = 'r' AND has_table_privilege('anon', c.oid, p)
), NULL, 'anon has no privilege on any public table');
SELECT test.eq((
    SELECT string_agg(p.proname, ', ') FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef AND has_function_privilege('anon', p.oid, 'EXECUTE')
), NULL, 'anon cannot execute any security definer function');
SELECT test.eq((
    SELECT string_agg(p.proname, ', ' ORDER BY p.proname) FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef AND has_function_privilege('authenticated', p.oid, 'EXECUTE')
), 'has_entitlement, register_device_token', 'authenticated can execute only the two client functions');
SELECT test.eq((
    SELECT string_agg(p.proname, ', ') FROM pg_proc p
    WHERE p.pronamespace = 'public'::regnamespace AND p.prosecdef
      AND NOT COALESCE(p.proconfig @> ARRAY['search_path=""'], false)
), NULL, 'every security definer function pins search_path');
SELECT test.eq((
    SELECT string_agg(relname, ', ') FROM pg_class
    WHERE relnamespace = 'public'::regnamespace AND relkind = 'r' AND NOT relrowsecurity
), NULL, 'row level security is on for every public table');
