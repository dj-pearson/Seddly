-- Push tokens: one row per device instead of one column per user.

ALTER TABLE public.users DROP COLUMN device_token;

CREATE TABLE public.device_tokens (
    token TEXT PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    platform TEXT NOT NULL CHECK (platform IN ('ios', 'android')),
    registered_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX idx_device_tokens_user ON public.device_tokens(user_id, registered_at);

ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.device_tokens FROM anon, authenticated;
GRANT ALL ON public.device_tokens TO service_role;

-- A token identifies a device, so registering moves it to the current account.
CREATE FUNCTION public.register_device_token(p_token TEXT, p_platform TEXT)
RETURNS void
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_user UUID := auth.uid();
BEGIN
    IF v_user IS NULL THEN
        RAISE EXCEPTION 'not signed in' USING ERRCODE = '42501';
    END IF;
    IF p_platform IS NULL OR p_platform NOT IN ('ios', 'android') THEN
        RAISE EXCEPTION 'p_platform must be ios or android' USING ERRCODE = '22023';
    END IF;
    IF p_token IS NULL
       OR (p_platform = 'ios' AND p_token !~ '^[0-9A-Fa-f]{64,200}$')
       OR (p_platform = 'android' AND p_token !~ '^[A-Za-z0-9_:.-]{20,4096}$') THEN
        RAISE EXCEPTION 'p_token is not a valid % token', p_platform USING ERRCODE = '22023';
    END IF;

    INSERT INTO public.device_tokens (token, user_id, platform)
    VALUES (CASE WHEN p_platform = 'ios' THEN lower(p_token) ELSE p_token END, v_user, p_platform)
    ON CONFLICT (token) DO UPDATE SET
        user_id = EXCLUDED.user_id, platform = EXCLUDED.platform, registered_at = now();

    DELETE FROM public.device_tokens d
    WHERE d.user_id = v_user AND d.token NOT IN (
        SELECT k.token FROM public.device_tokens k
        WHERE k.user_id = v_user ORDER BY k.registered_at DESC, k.token LIMIT 10
    );
END;
$$;

-- One page of iOS devices whose owner still has a paid tier.
CREATE FUNCTION public.list_push_targets(p_after TEXT, p_limit INT)
RETURNS TABLE (token TEXT)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT d.token FROM public.device_tokens d
    WHERE d.platform = 'ios' AND d.token > COALESCE(p_after, '')
      AND public.has_entitlement(d.user_id, 'pro')
    ORDER BY d.token
    LIMIT p_limit;
$$;

-- Apple reports when a token stopped being valid. A device that registered again
-- after that moment is alive, so keep it.
CREATE FUNCTION public.prune_device_token(p_token TEXT, p_invalid_since TIMESTAMPTZ DEFAULT NULL)
RETURNS void
LANGUAGE sql SECURITY DEFINER
SET search_path = ''
AS $$
    DELETE FROM public.device_tokens
    WHERE token = p_token AND (p_invalid_since IS NULL OR registered_at <= p_invalid_since);
$$;

REVOKE ALL ON FUNCTION
    public.register_device_token(TEXT, TEXT),
    public.list_push_targets(TEXT, INT),
    public.prune_device_token(TEXT, TIMESTAMPTZ)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.register_device_token(TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION
    public.list_push_targets(TEXT, INT),
    public.prune_device_token(TEXT, TIMESTAMPTZ)
TO service_role;
