-- Refunds, quotas and anonymous accounts across deletion and sign-in.
CREATE FUNCTION test.anon() RETURNS UUID LANGUAGE sql AS $$
    INSERT INTO auth.users (is_anonymous) VALUES (true) RETURNING id
$$;
CREATE FUNCTION test.extract(p_user UUID) RETURNS TEXT LANGUAGE sql AS $$
    SELECT allowed::text FROM public.consume_rate_limit(p_user, 'extract:day', 3, 86400)
$$;

-- A refund survives account deletion, for both stores, then goes with the paid period.
SELECT test.anon() AS a, test.anon() AS b, test.anon() AS c \gset
SELECT * FROM public.record_purchase(:'a', 'apple', 'h1', test.state('pro_plus', 'active', '300 days'), now());
SELECT public.process_subscription_event('apple', 'h-e1', 'REFUND', 'h1', test.state('pro_plus', 'revoked', '300 days'), now() + INTERVAL '1 second');
SELECT * FROM public.record_purchase(:'a', 'google', 'h2', test.state('pro_plus', 'active', '300 days', '-50 years'), now());
SELECT public.process_subscription_event('google', 'h-e2', '12', 'h2', test.state('pro_plus', 'revoked', '300 days', '-50 years'), now() + INTERVAL '1 second');
SELECT public.delete_account(:'a');
SELECT test.eq((SELECT tier || ' ' || status FROM public.record_purchase(:'b', 'apple', 'h1', test.state('pro_plus', 'active', '300 days'), now())), 'free revoked', 'a refunded Apple purchase stays refunded after deletion');
SELECT test.eq((SELECT tier || ' ' || status FROM public.record_purchase(:'b', 'google', 'h2', test.state('pro_plus', 'active', '300 days', '-50 years'), now())), 'free revoked', 'so does a Google one');
SELECT public.delete_account(:'b');
SELECT test.eq((SELECT tier FROM public.record_purchase(:'c', 'apple', 'h1', test.state('pro_plus', 'active', '300 days'), now())), 'free', 'and after deleting twice');
SELECT test.eq((SELECT tier FROM public.record_purchase(:'c', 'apple', 'h1', test.state('pro_plus', 'active', '330 days', '30 days'), now())), 'pro_plus', 'buying again works');

-- Deleting the user directly, as the dashboard does, is covered too.
SELECT public.process_subscription_event('apple', 'h-e3', 'REFUND', 'h1', test.state('pro_plus', 'revoked', '330 days', '30 days'), now() + INTERVAL '1 second');
DELETE FROM auth.users WHERE id = :'c';
SELECT test.anon() AS a \gset
SELECT test.eq((SELECT tier FROM public.record_purchase(:'a', 'apple', 'h1', test.state('pro_plus', 'active', '330 days', '30 days'), now())), 'free', 'a dashboard deletion remembers the refund');

-- A refund that arrives when nobody holds the purchase outlives its event.
SELECT public.process_subscription_event('apple', 'h-e4', 'REFUND', 'h3', test.state('pro_plus', 'revoked', '300 days'), now() + INTERVAL '1 second');
UPDATE public.subscription_events SET received_at = now() - INTERVAL '91 days' WHERE purchase_key = 'h3';
SELECT public.hard_delete_expired_records();
SELECT test.eq((SELECT count(*)::text FROM public.subscription_events WHERE purchase_key = 'h3'), '0', 'an unmatched event goes after 90 days');
SELECT test.eq((SELECT tier FROM public.record_purchase(:'a', 'apple', 'h3', test.state('pro_plus', 'active', '300 days'), now())), 'free', 'its refund does not');

-- An upgrade to a shorter plan must not free the older, longer proof early.
SELECT test.anon() AS a, test.anon() AS b \gset
SELECT * FROM public.record_purchase(:'a', 'apple', 'h4', test.state('pro', 'active', '300 days'), now());
SELECT * FROM public.record_purchase(:'a', 'apple', 'h4', test.state('pro_plus', 'active', '30 days', '0'), now());
SELECT public.delete_account(:'a');
SELECT test.ok((SELECT keep_until > now() + INTERVAL '299 days' FROM public.purchase_records WHERE purchase_hash = public.purchase_hash('apple', 'h4')), 'the record lasts as long as the longest proof');
UPDATE public.purchase_records SET keep_until = now() - INTERVAL '1 second' WHERE purchase_hash = public.purchase_hash('apple', 'h4');
SELECT public.hard_delete_expired_records();
SELECT test.eq((SELECT count(*)::text FROM public.purchase_records WHERE purchase_hash = public.purchase_hash('apple', 'h4')), '0', 'and no longer');

-- The daily quota belongs to the purchase.
SELECT * FROM public.record_purchase(:'b', 'apple', 'h5', test.state('pro', 'active', '30 days'), now());
SELECT test.eq(test.extract(:'b') || test.extract(:'b'), 'truetrue', 'the first account uses two of three');
SELECT public.delete_account(:'b');
SELECT test.anon() AS a, test.anon() AS b \gset
SELECT * FROM public.record_purchase(:'a', 'apple', 'h5', test.state('pro', 'active', '30 days'), now());
SELECT test.eq(test.extract(:'a') || test.extract(:'a'), 'truefalse', 'deleting the account does not refill the quota');
SELECT public.refund_rate_limit(:'a', 'extract:day', 86400);
SELECT test.eq(test.extract(:'a') || test.extract(:'a'), 'truefalse', 'a refund returns one unit to the purchase');
UPDATE public.rate_limits SET window_started_at = now() - INTERVAL '25 hours' WHERE subject = 'purchase:' || public.purchase_hash('apple', 'h5');
SELECT * FROM public.record_purchase(:'b', 'apple', 'h5', test.state('pro', 'active', '30 days'), now());
SELECT test.eq(test.extract(:'b') || test.extract(:'b') || test.extract(:'b') || test.extract(:'b'), 'truetruetruefalse', 'an expired window does not follow a moved purchase');
SELECT * FROM public.record_purchase(:'b', 'google', 'h6', test.state('pro', 'active', '40 days'), now());
SELECT test.eq(test.extract(:'b') || test.extract(:'b') || test.extract(:'b'), 'truetruetrue', 'a second purchase has its own quota');
SELECT * FROM public.record_purchase(:'b', 'google', 'h7', test.state('pro_plus', 'active', '30 days'), now(), 'h6');
SELECT test.eq(test.extract(:'b'), 'false', 'a plan change keeps the usage of the token it replaces');
UPDATE public.rate_limits SET window_started_at = now() - INTERVAL '25 hours' WHERE subject LIKE 'purchase:%';
SELECT * FROM public.record_purchase(:'b', 'google', 'h8', test.state('pro_plus', 'active', '30 days'), now(), 'h7');
SELECT test.eq(test.extract(:'b'), 'true', 'but not of an expired window');

-- Signing in moves the purchase off an anonymous account and cleans up after it.
INSERT INTO auth.users (email) VALUES ('signed-in@example.com') RETURNING id AS s \gset
SELECT test.anon() AS a, test.anon() AS b \gset
SELECT * FROM public.record_purchase(:'a', 'apple', 'h9', test.state('pro_plus', 'active', '30 days'), now());
INSERT INTO public.privacy_audit_log (user_id, event_type, destination, data_summary) VALUES (:'a', 'ai_extraction', 'x', 'x');
SELECT * FROM public.record_purchase(:'b', 'apple', 'h9', test.state('pro_plus', 'active', '30 days'), now());
SELECT test.eq((SELECT superseded_by::text FROM public.users WHERE id = :'a'), :'b', 'an anonymous account without a purchase is superseded');
SELECT * FROM public.record_purchase(:'a', 'apple', 'h9', test.state('pro_plus', 'active', '30 days'), now());
SELECT test.ok((SELECT superseded_at IS NULL FROM public.users WHERE id = :'a'), 'a device that still holds the session gets it back');
SELECT * FROM public.record_purchase(:'b', 'apple', 'h9', test.state('pro_plus', 'active', '30 days'), now());
SELECT * FROM public.record_purchase(:'s', 'apple', 'h9', test.state('pro_plus', 'active', '30 days'), now());
SELECT test.eq((SELECT count(*)::text FROM public.users WHERE superseded_by = :'s'), '2', 'a chain of anonymous accounts leads to the last one');
SELECT test.eq((SELECT count(*)::text FROM public.privacy_audit_log WHERE user_id = :'s'), '1', 'the AI history moves along');
UPDATE public.users SET superseded_at = now() - INTERVAL '31 days' WHERE id = :'a';
SELECT public.hard_delete_expired_records();
SELECT test.eq((SELECT string_agg(id::text, ',') FROM auth.users WHERE id IN (:'a', :'b')), :'b', 'it is removed after 30 days, not before');
SELECT public.delete_account(:'s');
SELECT test.eq((SELECT count(*)::text FROM auth.users WHERE id IN (:'b', :'s')), '0', 'deleting the account takes the ones it replaced');

SELECT test.anon() AS a, test.anon() AS b \gset
INSERT INTO auth.users (email) VALUES ('other@example.com') RETURNING id AS s \gset
SELECT * FROM public.record_purchase(:'a', 'apple', 'i1', test.state('pro', 'active', '30 days'), now());
SELECT * FROM public.record_purchase(:'a', 'apple', 'i2', test.state('pro', 'active', '30 days'), now());
SELECT * FROM public.record_purchase(:'b', 'apple', 'i1', test.state('pro', 'active', '30 days'), now());
SELECT * FROM public.record_purchase(:'s', 'apple', 'i3', test.state('pro', 'active', '30 days'), now());
SELECT * FROM public.record_purchase(:'b', 'apple', 'i3', test.state('pro', 'active', '30 days'), now());
SELECT test.eq((SELECT count(*)::text FROM public.users WHERE id IN (:'a', :'s') AND superseded_at IS NOT NULL), '0', 'an account with another purchase, or a sign-in, is kept');
