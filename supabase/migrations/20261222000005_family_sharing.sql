-- Apple Family Sharing. A family member's signed transaction carries
-- inAppOwnershipType FAMILY_SHARED, which the edge functions pass on as
-- "family_shared": true in the state. Until now record_purchase treated it like
-- the purchaser's own proof and moved the purchase to whoever presented it last,
-- so family members took the subscription from the purchaser and from each other.
--
-- Now every family member who presents a shared purchase gets a row of their
-- own, and the purchaser's row is never touched by a shared proof:
--   * purchase group: '<originalTransactionId>:family', in subscriptions.family_of
--   * member row key: '<originalTransactionId>:family:<user id>'
-- Shared notifications are stored under the group key and applied to every
-- member row. Neither key can collide with a store identifier, because neither
-- Apple's ids nor Google's tokens contain ':family'.
--
-- This file holds the only definition of the three functions below (the
-- versions without family sharing were removed from 20261222000001_entitlements),
-- so every migration can be re-run without bringing an old version back.

ALTER TABLE public.subscriptions ADD COLUMN IF NOT EXISTS family_of TEXT;
CREATE INDEX IF NOT EXISTS idx_subscriptions_family ON public.subscriptions(platform, family_of) WHERE family_of IS NOT NULL;

-- What is left of a purchase when its account is gone (see purchase_records).
-- A trigger, so that it also covers the cascade from auth.users and accounts
-- deleted in the dashboard. Store events name the purchase, so they go too.
-- A deleted member row is remembered under its group, so a refund outlives the
-- account for every family member, as it does for the purchaser.
CREATE OR REPLACE FUNCTION public.remember_deleted_subscription()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    PERFORM public.remember_purchase(
        OLD.platform, COALESCE(OLD.family_of, OLD.purchase_key),
        jsonb_build_object(
            'product_id', OLD.product_id, 'tier', OLD.tier, 'status', OLD.status,
            'expires_at', OLD.expires_at, 'environment', OLD.environment, 'period_start', OLD.period_start),
        OLD.state_signed_at, OLD.latest_expires_at);
    -- Group events belong to the other members as well, and stay.
    DELETE FROM public.subscription_events
    WHERE platform = OLD.platform AND purchase_key = OLD.purchase_key;
    RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS subscriptions_remember ON public.subscriptions;
CREATE TRIGGER subscriptions_remember AFTER DELETE ON public.subscriptions
    FOR EACH ROW EXECUTE FUNCTION public.remember_deleted_subscription();

-- Records a purchase a signed-in user has proved they hold, moves it to them if
-- the proof is at least as new as the last one, and replays waiting events.
CREATE OR REPLACE FUNCTION public.record_purchase(
    p_user_id UUID, p_platform TEXT, p_purchase_key TEXT, p_state JSONB,
    p_signed_at TIMESTAMPTZ, p_replaces_key TEXT DEFAULT NULL
) RETURNS TABLE (tier TEXT, status TEXT, expires_at TIMESTAMPTZ)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_current public.subscriptions%ROWTYPE;
    v_event public.subscription_events%ROWTYPE;
    v_record public.purchase_records%ROWTYPE;
    v_state JSONB := p_state || '{"from_client": true}'::jsonb;
    v_shared BOOLEAN := COALESCE((p_state->>'family_shared')::boolean, false);
    -- The family group, or NULL for the purchaser's own proof.
    v_group TEXT := CASE WHEN v_shared THEN p_purchase_key || ':family' END;
    -- The row this proof is about.
    v_key TEXT := CASE WHEN v_shared THEN p_purchase_key || ':family:' || p_user_id ELSE p_purchase_key END;
BEGIN
    -- One writer per purchase, including when no row exists to lock yet. The
    -- store's id, not v_key, so members, purchaser and events take turns.
    PERFORM pg_advisory_xact_lock(hashtextextended(p_platform || ':' || p_purchase_key, 0));

    UPDATE public.users SET superseded_by = NULL, superseded_at = NULL
    WHERE id = p_user_id AND superseded_at IS NOT NULL;

    SELECT * INTO v_current FROM public.subscriptions s
    WHERE s.platform = p_platform AND s.purchase_key = v_key
    FOR UPDATE;

    IF NOT FOUND THEN
        INSERT INTO public.subscriptions (
            platform, purchase_key, family_of, user_id, product_id, tier, status, expires_at, latest_expires_at,
            environment, period_start, state_signed_at, presented_at
        ) VALUES (
            p_platform, v_key, v_group, p_user_id, p_state->>'product_id', p_state->>'tier',
            p_state->>'status', (p_state->>'expires_at')::timestamptz, (p_state->>'expires_at')::timestamptz,
            p_state->>'environment', (p_state->>'period_start')::timestamptz, p_signed_at, p_signed_at
        );
        -- Pick up where an earlier account with this purchase left off. A group
        -- record is shared by the members, so it is read, not taken.
        IF v_shared THEN
            SELECT * INTO v_record FROM public.purchase_records r
            WHERE r.purchase_hash = public.purchase_hash(p_platform, v_group);
        ELSE
            DELETE FROM public.purchase_records r
            WHERE r.purchase_hash = public.purchase_hash(p_platform, p_purchase_key)
            RETURNING * INTO v_record;
        END IF;
        IF FOUND THEN
            PERFORM public.apply_subscription_state(p_platform, v_key, v_record.state, v_record.signed_at);
            UPDATE public.subscriptions s SET latest_expires_at = GREATEST(s.latest_expires_at, v_record.keep_until)
            WHERE s.platform = p_platform AND s.purchase_key = v_key;
        END IF;
    ELSE
        -- Equal is allowed: after sign-in a device re-sends the same signed proof.
        -- A member row's key names its user, so only the purchaser's row can move.
        IF p_signed_at >= v_current.presented_at THEN
            UPDATE public.subscriptions SET presented_at = p_signed_at WHERE id = v_current.id;
            IF v_current.user_id <> p_user_id THEN
                PERFORM public.move_purchase_owner(v_current.id, v_current.user_id, p_user_id);
            END IF;
        END IF;
        PERFORM public.apply_subscription_state(p_platform, v_key, v_state, p_signed_at);
    END IF;

    -- Google issues a new token on upgrade or resubscribe; the old one is dead.
    IF p_replaces_key IS NOT NULL THEN
        UPDATE public.subscriptions s SET status = 'expired'
        WHERE s.platform = p_platform AND s.purchase_key = p_replaces_key
          AND s.status <> 'revoked';
        -- Changing plan does not refill today's quota.
        INSERT INTO public.rate_limits AS r (subject, action, window_started_at, window_seconds, used)
        SELECT 'purchase:' || public.purchase_hash(p_platform, p_purchase_key),
               o.action, o.window_started_at, o.window_seconds, o.used
        FROM public.rate_limits o
        WHERE o.subject = 'purchase:' || public.purchase_hash(p_platform, p_replaces_key)
          AND o.window_started_at + make_interval(secs => o.window_seconds) > now()
        ON CONFLICT ON CONSTRAINT rate_limits_pkey DO UPDATE SET used = GREATEST(r.used, EXCLUDED.used);
    END IF;

    -- Events that waited for this purchase: the group's for a member, the
    -- purchase's own otherwise.
    FOR v_event IN
        SELECT * FROM public.subscription_events ev
        WHERE ev.platform = p_platform AND ev.purchase_key = COALESCE(v_group, p_purchase_key)
          AND ev.outcome = 'unmatched'
        ORDER BY ev.signed_at
    LOOP
        UPDATE public.subscription_events SET
            outcome = public.apply_subscription_state(p_platform, v_key, v_event.state, v_event.signed_at)
        WHERE id = v_event.id;
    END LOOP;

    RETURN QUERY SELECT * FROM public.get_entitlement(p_user_id);
END;
$$;

-- Handles one store notification. The event row and the state change commit
-- together, so a failure leaves nothing behind and the store's retry is clean.
-- p_owner_hint: user id the store attached to the purchase (Google only).
CREATE OR REPLACE FUNCTION public.process_subscription_event(
    p_platform TEXT, p_event_id TEXT, p_event_type TEXT, p_purchase_key TEXT,
    p_state JSONB, p_signed_at TIMESTAMPTZ,
    p_replaces_key TEXT DEFAULT NULL, p_owner_hint UUID DEFAULT NULL
) RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_id UUID;
    v_owner UUID;
    v_outcome TEXT;
    v_result TEXT;
    v_member TEXT;
    v_group TEXT := CASE WHEN COALESCE((p_state->>'family_shared')::boolean, false)
        THEN p_purchase_key || ':family' END;
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(p_platform || ':' || p_purchase_key, 0));

    INSERT INTO public.subscription_events (platform, event_id, event_type, purchase_key, state, signed_at, outcome)
    VALUES (p_platform, p_event_id, p_event_type, COALESCE(v_group, p_purchase_key), p_state, p_signed_at, 'unmatched')
    ON CONFLICT (platform, event_id) DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
        RETURN 'duplicate';
    END IF;

    IF v_group IS NOT NULL THEN
        -- A shared notification does not say which member it is for, so it
        -- applies to all of them and never to the purchaser.
        v_outcome := 'unmatched';
        FOR v_member IN
            SELECT s.purchase_key FROM public.subscriptions s
            WHERE s.platform = p_platform AND s.family_of = v_group
            ORDER BY s.purchase_key
        LOOP
            v_result := public.apply_subscription_state(p_platform, v_member, p_state, p_signed_at);
            IF v_result = 'applied' OR v_outcome = 'unmatched' THEN
                v_outcome := v_result;
            END IF;
        END LOOP;
        UPDATE public.subscription_events SET outcome = v_outcome WHERE id = v_id;
        RETURN v_outcome;
    END IF;

    v_outcome := public.apply_subscription_state(p_platform, p_purchase_key, p_state, p_signed_at);

    IF v_outcome = 'unmatched' THEN
        -- Follow an upgrade to its new token, else trust the id set at purchase.
        SELECT user_id INTO v_owner FROM public.subscriptions
        WHERE platform = p_platform AND purchase_key = p_replaces_key;
        IF v_owner IS NULL THEN
            SELECT id INTO v_owner FROM public.users WHERE id = p_owner_hint;
        END IF;
        IF v_owner IS NOT NULL THEN
            PERFORM public.record_purchase(v_owner, p_platform, p_purchase_key, p_state, p_signed_at, p_replaces_key);
            v_outcome := 'applied';
        END IF;
    END IF;

    UPDATE public.subscription_events SET outcome = v_outcome WHERE id = v_id;
    RETURN v_outcome;
END;
$$;

REVOKE ALL ON FUNCTION
    public.remember_deleted_subscription(),
    public.record_purchase(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT),
    public.process_subscription_event(TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT, UUID)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
    public.record_purchase(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT),
    public.process_subscription_event(TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT, UUID)
TO service_role;
