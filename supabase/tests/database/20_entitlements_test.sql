-- US-201, US-202, US-203: purchases, store events and has_entitlement.
INSERT INTO auth.users (id) VALUES
    ('a0000000-0000-4000-8000-000000000002'), ('b0000000-0000-4000-8000-000000000002');
\set A '''a0000000-0000-4000-8000-000000000002'''
\set B '''b0000000-0000-4000-8000-000000000002'''

SELECT test.eq((SELECT row(e.*)::text FROM public.get_entitlement(:A) e), '(free,expired,)', 'no purchase means free');
SELECT test.eq(public.has_entitlement(:A, 'pro')::text, 'false', 'free is not pro');

SELECT test.eq((SELECT tier || ' ' || status FROM public.record_purchase(:A, 'apple', 't1', test.state('pro', 'active', '30 days'), now())),
    'pro active', 'an active purchase grants its tier');
SELECT test.eq(public.has_entitlement(:A, 'pro')::text, 'true', 'pro satisfies pro');
SELECT test.eq(public.has_entitlement(:A, 'pro_plus')::text, 'false', 'pro does not satisfy pro_plus');
SELECT test.fails($$SELECT public.has_entitlement('a0000000-0000-4000-8000-000000000002', 'free')$$, '22023', 'an unknown tier is an error, not a pass');
SELECT test.act_as(:B);
SELECT test.eq(public.has_entitlement(:A, 'pro')::text, 'false', 'a user cannot probe another user''s tier');
SELECT test.act_as_admin();

-- Expiry counts even when no EXPIRED event ever arrived.
UPDATE public.subscriptions SET expires_at = now() - INTERVAL '1 second' WHERE purchase_key = 't1';
SELECT test.eq(public.has_entitlement(:A, 'pro')::text, 'false', 'a lapsed purchase grants nothing');
SELECT test.eq((SELECT tier || ' ' || status FROM public.get_entitlement(:A)), 'free expired', 'a lapsed purchase reads as free, expired');

-- Renewal, refund and a late renewal for the same period.
SELECT test.eq(public.process_subscription_event('apple', 'e1', 'DID_RENEW', 't1', test.state('pro', 'active', '30 days', '0'), now()), 'applied', 'a renewal applies');
SELECT test.eq(public.has_entitlement(:A, 'pro')::text, 'true', 'a renewal restores access');
SELECT test.eq(public.process_subscription_event('apple', 'e1', 'DID_RENEW', 't1', test.state('pro', 'active', '30 days', '0'), now()), 'duplicate', 'the same notification applies once');
SELECT test.eq(public.process_subscription_event('apple', 'e2', 'REFUND', 't1', test.state('pro', 'revoked', '-1 day', '-1 day'), now() + INTERVAL '1 minute'), 'stale', 'a refund of an earlier period leaves the current one alone');
SELECT test.eq(public.process_subscription_event('apple', 'e3', 'REFUND', 't1', test.state('pro', 'revoked', '30 days', '0'), now() + INTERVAL '2 minutes'), 'applied', 'a refund of the current period applies');
SELECT test.eq((SELECT tier || ' ' || status FROM public.get_entitlement(:A)), 'free revoked', 'a refund revokes access');
SELECT test.eq(public.process_subscription_event('apple', 'e4', 'DID_RENEW', 't1', test.state('pro', 'active', '30 days', '0'), now() + INTERVAL '1 minute'), 'stale', 'a delayed renewal cannot undo a refund');
SELECT test.eq((SELECT tier FROM public.record_purchase(:A, 'apple', 't1', test.state('pro', 'active', '30 days', '0'), now())), 'free', 'an old signed transaction cannot undo a refund');

-- Grace period survives a client re-sending its transaction.
SELECT * FROM public.record_purchase(:A, 'apple', 't2', test.state('pro_plus', 'active', '-1 minute'), now());
SELECT test.eq(public.process_subscription_event('apple', 'g1', 'DID_FAIL_TO_RENEW', 't2', test.state('pro_plus', 'grace_period', '6 days'), now() + INTERVAL '1 second'), 'applied', 'grace period applies');
SELECT test.eq((SELECT tier || ' ' || status FROM public.record_purchase(:A, 'apple', 't2', test.state('pro_plus', 'active', '-1 minute'), now() + INTERVAL '1 hour')), 'pro_plus grace_period', 'a client cannot end its own grace period');

-- One owner at a time; a newer proof moves the purchase.
SELECT test.eq((SELECT tier FROM public.record_purchase(:B, 'apple', 't2', test.state('pro_plus', 'active', '-1 minute'), now() - INTERVAL '1 hour')), 'free', 'an older proof does not move a purchase');
SELECT test.eq(public.has_entitlement(:A, 'pro_plus')::text, 'true', 'the owner keeps it');
SELECT public.consume_rate_limit(:A, 'extract:day', 5, 86400) FROM generate_series(1, 5);
SELECT test.eq((SELECT tier FROM public.record_purchase(:B, 'apple', 't2', test.state('pro_plus', 'active', '-1 minute'), now() + INTERVAL '1 hour')), 'pro_plus', 'an equally new proof moves a purchase');
SELECT test.eq(public.has_entitlement(:A, 'pro_plus')::text, 'false', 'the previous owner loses it');
SELECT test.eq((SELECT count(*)::text FROM public.subscriptions WHERE purchase_key = 't2'), '1', 'a purchase has exactly one owner');
SELECT test.eq((SELECT allowed::text FROM public.consume_rate_limit(:B, 'extract:day', 5, 86400)), 'false', 'daily usage moves with the purchase');

-- Events that arrive before the client are kept and replayed in order.
SELECT test.eq(public.process_subscription_event('apple', 'u2', 'DID_RENEW', 't3', test.state('pro', 'active', '60 days', '10 days'), now() + INTERVAL '10 days'), 'unmatched', 'an event for an unknown purchase is stored');
SELECT test.eq(public.process_subscription_event('apple', 'u1', 'SUBSCRIBED', 't3', test.state('pro', 'active', '30 days'), now()), 'unmatched', 'so is an older one');
SELECT * FROM public.record_purchase(:A, 'apple', 't3', test.state('pro', 'active', '30 days'), now());
SELECT test.ok((SELECT expires_at > now() + INTERVAL '59 days' FROM public.subscriptions WHERE purchase_key = 't3'), 'stored events are replayed when the purchase is presented');
SELECT test.eq((SELECT count(*)::text FROM public.subscription_events WHERE outcome = 'unmatched'), '0', 'no event is left waiting');

-- Google: a new token follows the old one to its owner and retires it.
SELECT * FROM public.record_purchase(:A, 'google', 'tok1', test.state('pro', 'active', '30 days'), now());
SELECT test.eq(public.process_subscription_event('google', 'm1', '4', 'tok2', test.state('pro_plus', 'active', '30 days', '0'), now(), 'tok1'), 'applied', 'an upgrade token is matched through the token it replaces');
SELECT test.eq((SELECT status FROM public.subscriptions WHERE purchase_key = 'tok1'), 'expired', 'the replaced token is retired');
SELECT test.eq((SELECT tier FROM public.get_entitlement(:A)), 'pro_plus', 'the upgrade reaches the user');
SELECT test.eq(public.process_subscription_event('google', 'm2', '4', 'tok3', test.state('pro', 'active', '30 days'), now(), NULL, :B), 'applied', 'a new token is matched through the account id');
SELECT test.eq(public.process_subscription_event('google', 'm3', '4', 'tok4', test.state('pro', 'active', '30 days'), now(), NULL, gen_random_uuid()), 'unmatched', 'an unknown account id is not trusted');
SELECT test.eq((SELECT tier || ' ' || status FROM public.record_purchase(:B, 'google', 'tok5', jsonb_set(test.state('pro', 'pending', '0'), '{expires_at}', 'null'), now())), 'pro_plus grace_period', 'a pending purchase adds nothing');

-- Rate limiter.
CREATE FUNCTION test.take(p_user UUID, p_action TEXT, p_limit INT, p_times INT) RETURNS TEXT LANGUAGE plpgsql AS $$
DECLARE result TEXT[];
BEGIN
    FOR i IN 1..p_times LOOP
        result := result || (SELECT allowed::text FROM public.consume_rate_limit(p_user, p_action, p_limit, 60));
    END LOOP;
    RETURN array_to_string(result, ',');
END;
$$;
SELECT test.eq(test.take(:A, 'x', 3, 4), 'true,true,true,false', 'the limit holds');
SELECT test.ok((SELECT retry_after_seconds BETWEEN 1 AND 60 FROM public.consume_rate_limit(:A, 'x', 3, 60)), 'a denial says when to retry');
SELECT public.refund_rate_limit(:A, 'x', 60);
SELECT test.eq(test.take(:A, 'x', 3, 2), 'true,false', 'a refund returns exactly one unit');
UPDATE public.rate_limits SET window_started_at = now() - INTERVAL '61 seconds' WHERE action = 'x';
SELECT test.eq((SELECT allowed::text FROM public.consume_rate_limit(:A, 'x', 3, 60)), 'true', 'a new window starts after the old one ends');
