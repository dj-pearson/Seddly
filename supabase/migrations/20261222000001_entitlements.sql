-- Entitlements: verified store purchases are the only source of a paid tier.

-- The tier used to live on users as a mutable cache. It is now derived from
-- subscriptions, so there is one place to update and nothing to drift.
DROP INDEX IF EXISTS public.idx_users_subscription;
DROP INDEX IF EXISTS public.idx_users_subscription_expires;
DROP INDEX IF EXISTS public.idx_users_apple_transaction_id;
ALTER TABLE public.users
    DROP COLUMN subscription_tier,
    DROP COLUMN subscription_status,
    DROP COLUMN subscription_expires_at,
    DROP COLUMN apple_transaction_id;

CREATE TABLE public.subscriptions (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform TEXT NOT NULL CHECK (platform IN ('apple', 'google')),
    -- Apple originalTransactionId, or Google purchase token.
    purchase_key TEXT NOT NULL CHECK (length(purchase_key) BETWEEN 1 AND 4096),
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    product_id TEXT NOT NULL,
    tier TEXT NOT NULL CHECK (tier IN ('pro', 'pro_plus')),
    status TEXT NOT NULL CHECK (status IN ('pending', 'active', 'grace_period', 'expired', 'revoked')),
    expires_at TIMESTAMPTZ,
    environment TEXT NOT NULL CHECK (environment IN ('production', 'sandbox')),
    -- Start of the billing period this state describes, and when the store said
    -- so. Together they order events: see apply_subscription_state.
    period_start TIMESTAMPTZ NOT NULL,
    state_signed_at TIMESTAMPTZ NOT NULL,
    -- Signing time of the proof that last bound the purchase to user_id.
    presented_at TIMESTAMPTZ NOT NULL,
    created_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (platform, purchase_key)
);
CREATE INDEX idx_subscriptions_user ON public.subscriptions(user_id);
CREATE TRIGGER subscriptions_updated_at BEFORE UPDATE ON public.subscriptions
    FOR EACH ROW EXECUTE FUNCTION public.update_updated_at();

-- Every store notification, once. 'unmatched' rows wait for the purchase to be
-- presented by a client and are then replayed.
CREATE TABLE public.subscription_events (
    id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
    platform TEXT NOT NULL CHECK (platform IN ('apple', 'google')),
    event_id TEXT NOT NULL,
    event_type TEXT NOT NULL,
    purchase_key TEXT NOT NULL,
    state JSONB NOT NULL,
    signed_at TIMESTAMPTZ NOT NULL,
    outcome TEXT NOT NULL CHECK (outcome IN ('applied', 'stale', 'unmatched')),
    received_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    UNIQUE (platform, event_id)
);
CREATE INDEX idx_subscription_events_purchase ON public.subscription_events(platform, purchase_key);
CREATE INDEX idx_subscription_events_received ON public.subscription_events(received_at);

ALTER TABLE public.subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_events ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.subscriptions, public.subscription_events FROM anon, authenticated;
GRANT ALL ON public.subscriptions, public.subscription_events TO service_role;

-- ---------------------------------------------------------------------------
-- Reading entitlements
-- ---------------------------------------------------------------------------

CREATE FUNCTION public.tier_rank(p_tier TEXT)
RETURNS INT
LANGUAGE sql IMMUTABLE
SET search_path = ''
AS $$ SELECT CASE p_tier WHEN 'pro_plus' THEN 2 WHEN 'pro' THEN 1 WHEN 'free' THEN 0 END $$;

-- The best live purchase, or 'free' with the status of the most recent lapsed one.
CREATE FUNCTION public.get_entitlement(p_user_id UUID)
RETURNS TABLE (tier TEXT, status TEXT, expires_at TIMESTAMPTZ)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
    WITH ranked AS (
        SELECT s.*,
               (s.status IN ('active', 'grace_period') AND s.expires_at > now()) AS live
        FROM public.subscriptions s
        WHERE s.user_id = p_user_id
    ), best AS (
        SELECT * FROM ranked r
        ORDER BY r.live DESC NULLS LAST,
                 CASE WHEN r.live THEN public.tier_rank(r.tier) END DESC NULLS LAST,
                 r.expires_at DESC NULLS LAST
        LIMIT 1
    )
    SELECT CASE WHEN b.live THEN b.tier ELSE 'free' END,
           CASE WHEN b.live THEN b.status
                WHEN b.status = 'revoked' THEN 'revoked'
                ELSE 'expired' END,
           b.expires_at
    FROM (SELECT 1) one LEFT JOIN best b ON true;
$$;

-- The only entitlement check. Callable by clients because row level security
-- policies use it; a signed-in caller gets false for anyone but themselves.
CREATE FUNCTION public.has_entitlement(uid UUID, min_tier TEXT)
RETURNS BOOLEAN
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    IF min_tier IS NULL OR min_tier NOT IN ('pro', 'pro_plus') THEN
        RAISE EXCEPTION 'unknown tier %', min_tier USING ERRCODE = '22023';
    END IF;
    IF auth.uid() IS NOT NULL AND auth.uid() IS DISTINCT FROM uid THEN
        RETURN false;
    END IF;
    RETURN EXISTS (
        SELECT 1 FROM public.get_entitlement(uid) e
        WHERE public.tier_rank(e.tier) >= public.tier_rank(min_tier)
    );
END;
$$;

-- ---------------------------------------------------------------------------
-- Writing entitlements
-- ---------------------------------------------------------------------------

-- Applies one verified store state to an existing purchase. Notifications arrive
-- late, twice and out of order, so state only ever moves forward:
--   * a later billing period always wins (renewal, upgrade, resubscribe);
--   * within one period the later signature wins, so a delayed DID_RENEW cannot
--     undo a REFUND, and a refund of an old period cannot revoke the current one.
CREATE FUNCTION public.apply_subscription_state(
    p_platform TEXT, p_purchase_key TEXT, p_state JSONB, p_signed_at TIMESTAMPTZ
) RETURNS TEXT
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_current public.subscriptions%ROWTYPE;
    v_period TIMESTAMPTZ := (p_state->>'period_start')::timestamptz;
    v_status TEXT := p_state->>'status';
    v_expires TIMESTAMPTZ := (p_state->>'expires_at')::timestamptz;
BEGIN
    SELECT * INTO v_current FROM public.subscriptions
    WHERE platform = p_platform AND purchase_key = p_purchase_key
    FOR UPDATE;
    IF NOT FOUND THEN
        RETURN 'unmatched';
    END IF;

    IF v_period < v_current.period_start
       OR (v_period = v_current.period_start AND p_signed_at < v_current.state_signed_at) THEN
        RETURN 'stale';
    END IF;

    -- A client's signed transaction does not carry the grace period. Keep the one
    -- Apple told us about rather than cutting the user off early.
    IF COALESCE((p_state->>'from_client')::boolean, false)
       AND v_period = v_current.period_start
       AND v_status = 'active'
       AND v_current.status = 'grace_period'
       AND v_current.expires_at > v_expires THEN
        RETURN 'stale';
    END IF;

    UPDATE public.subscriptions SET
        product_id = p_state->>'product_id',
        tier = p_state->>'tier',
        status = v_status,
        expires_at = v_expires,
        environment = p_state->>'environment',
        period_start = v_period,
        state_signed_at = p_signed_at
    WHERE id = v_current.id;
    RETURN 'applied';
END;
$$;

-- Records a purchase a signed-in user has proved they hold, moves it to them if
-- the proof is at least as new as the last one, and replays waiting events.
CREATE FUNCTION public.record_purchase(
    p_user_id UUID, p_platform TEXT, p_purchase_key TEXT, p_state JSONB,
    p_signed_at TIMESTAMPTZ, p_replaces_key TEXT DEFAULT NULL
) RETURNS TABLE (tier TEXT, status TEXT, expires_at TIMESTAMPTZ)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_current public.subscriptions%ROWTYPE;
    v_event public.subscription_events%ROWTYPE;
    v_state JSONB := p_state || '{"from_client": true}'::jsonb;
BEGIN
    -- One writer per purchase, including when no row exists to lock yet.
    PERFORM pg_advisory_xact_lock(hashtextextended(p_platform || ':' || p_purchase_key, 0));

    SELECT * INTO v_current FROM public.subscriptions s
    WHERE s.platform = p_platform AND s.purchase_key = p_purchase_key
    FOR UPDATE;

    IF NOT FOUND THEN
        INSERT INTO public.subscriptions (
            platform, purchase_key, user_id, product_id, tier, status, expires_at,
            environment, period_start, state_signed_at, presented_at
        ) VALUES (
            p_platform, p_purchase_key, p_user_id, p_state->>'product_id', p_state->>'tier',
            p_state->>'status', (p_state->>'expires_at')::timestamptz, p_state->>'environment',
            (p_state->>'period_start')::timestamptz, p_signed_at, p_signed_at
        );
    ELSE
        -- Equal is allowed: after sign-in a device re-sends the same signed proof.
        IF p_signed_at >= v_current.presented_at THEN
            UPDATE public.subscriptions SET user_id = p_user_id, presented_at = p_signed_at
            WHERE id = v_current.id;
            IF v_current.user_id <> p_user_id THEN
                -- Usage follows the purchase, so moving it between throwaway
                -- accounts does not refill the daily quota.
                INSERT INTO public.rate_limits AS r (user_id, action, window_started_at, window_seconds, used)
                SELECT p_user_id, o.action, o.window_started_at, o.window_seconds, o.used
                FROM public.rate_limits o
                WHERE o.user_id = v_current.user_id AND o.window_seconds >= 86400
                ON CONFLICT ON CONSTRAINT rate_limits_pkey DO UPDATE SET
                    used = GREATEST(r.used, EXCLUDED.used),
                    window_started_at = GREATEST(r.window_started_at, EXCLUDED.window_started_at);
            END IF;
        END IF;
        PERFORM public.apply_subscription_state(p_platform, p_purchase_key, v_state, p_signed_at);
    END IF;

    -- Google issues a new token on upgrade or resubscribe; the old one is dead.
    IF p_replaces_key IS NOT NULL THEN
        UPDATE public.subscriptions s SET status = 'expired'
        WHERE s.platform = p_platform AND s.purchase_key = p_replaces_key
          AND s.status <> 'revoked';
    END IF;

    FOR v_event IN
        SELECT * FROM public.subscription_events ev
        WHERE ev.platform = p_platform AND ev.purchase_key = p_purchase_key AND ev.outcome = 'unmatched'
        ORDER BY ev.signed_at
    LOOP
        UPDATE public.subscription_events SET
            outcome = public.apply_subscription_state(p_platform, p_purchase_key, v_event.state, v_event.signed_at)
        WHERE id = v_event.id;
    END LOOP;

    RETURN QUERY SELECT * FROM public.get_entitlement(p_user_id);
END;
$$;

-- Handles one store notification. The event row and the state change commit
-- together, so a failure leaves nothing behind and the store's retry is clean.
-- p_owner_hint: user id the store attached to the purchase (Google only).
CREATE FUNCTION public.process_subscription_event(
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
BEGIN
    PERFORM pg_advisory_xact_lock(hashtextextended(p_platform || ':' || p_purchase_key, 0));

    INSERT INTO public.subscription_events (platform, event_id, event_type, purchase_key, state, signed_at, outcome)
    VALUES (p_platform, p_event_id, p_event_type, p_purchase_key, p_state, p_signed_at, 'unmatched')
    ON CONFLICT (platform, event_id) DO NOTHING
    RETURNING id INTO v_id;
    IF v_id IS NULL THEN
        RETURN 'duplicate';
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

-- ---------------------------------------------------------------------------
-- Rate limits and daily quotas
-- ---------------------------------------------------------------------------

CREATE TABLE public.rate_limits (
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    action TEXT NOT NULL,
    window_started_at TIMESTAMPTZ NOT NULL,
    window_seconds INT NOT NULL CHECK (window_seconds > 0),
    used INT NOT NULL,
    PRIMARY KEY (user_id, action)
);
ALTER TABLE public.rate_limits ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.rate_limits FROM anon, authenticated;
GRANT ALL ON public.rate_limits TO service_role;

-- Takes one unit. The single upsert holds the row lock while it decides, so
-- parallel requests cannot all read the same count and slip past the limit.
CREATE FUNCTION public.consume_rate_limit(
    p_user_id UUID, p_action TEXT, p_limit INT, p_window_seconds INT
) RETURNS TABLE (allowed BOOLEAN, retry_after_seconds INT)
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_window INTERVAL := make_interval(secs => p_window_seconds);
    v_started TIMESTAMPTZ;
BEGIN
    IF p_limit < 1 THEN
        RETURN QUERY SELECT false, p_window_seconds;
        RETURN;
    END IF;

    INSERT INTO public.rate_limits AS r (user_id, action, window_started_at, window_seconds, used)
    VALUES (p_user_id, p_action, clock_timestamp(), p_window_seconds, 1)
    ON CONFLICT ON CONSTRAINT rate_limits_pkey DO UPDATE SET
        window_started_at = CASE WHEN r.window_started_at + v_window <= clock_timestamp()
            THEN clock_timestamp() ELSE r.window_started_at END,
        used = CASE WHEN r.window_started_at + v_window <= clock_timestamp()
            THEN 1 ELSE r.used + 1 END,
        window_seconds = EXCLUDED.window_seconds
    WHERE r.used < p_limit OR r.window_started_at + v_window <= clock_timestamp();

    IF FOUND THEN
        RETURN QUERY SELECT true, 0;
        RETURN;
    END IF;

    SELECT window_started_at INTO v_started FROM public.rate_limits
    WHERE user_id = p_user_id AND action = p_action;
    RETURN QUERY SELECT false,
        GREATEST(1, CEIL(EXTRACT(EPOCH FROM v_started + v_window - clock_timestamp()))::int);
END;
$$;

-- Gives a unit back when our side failed, so an outage does not use up a quota.
CREATE FUNCTION public.refund_rate_limit(p_user_id UUID, p_action TEXT)
RETURNS void
LANGUAGE sql SECURITY DEFINER
SET search_path = ''
AS $$
    UPDATE public.rate_limits SET used = GREATEST(used - 1, 0)
    WHERE user_id = p_user_id AND action = p_action;
$$;

-- ---------------------------------------------------------------------------
-- Function privileges
-- ---------------------------------------------------------------------------

REVOKE ALL ON FUNCTION
    public.tier_rank(TEXT),
    public.get_entitlement(UUID),
    public.has_entitlement(UUID, TEXT),
    public.apply_subscription_state(TEXT, TEXT, JSONB, TIMESTAMPTZ),
    public.record_purchase(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT),
    public.process_subscription_event(TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT, UUID),
    public.consume_rate_limit(UUID, TEXT, INT, INT),
    public.refund_rate_limit(UUID, TEXT)
FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION
    public.get_entitlement(UUID),
    public.has_entitlement(UUID, TEXT),
    public.record_purchase(UUID, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT),
    public.process_subscription_event(TEXT, TEXT, TEXT, TEXT, JSONB, TIMESTAMPTZ, TEXT, UUID),
    public.consume_rate_limit(UUID, TEXT, INT, INT),
    public.refund_rate_limit(UUID, TEXT)
TO service_role;

GRANT EXECUTE ON FUNCTION public.has_entitlement(UUID, TEXT) TO authenticated;
