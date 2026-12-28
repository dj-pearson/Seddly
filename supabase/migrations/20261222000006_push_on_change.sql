-- Silent pushes go only to devices with something to pull, instead of waking
-- every paid device on every scheduled run.

-- When send-silent-push last reached this device, minus a margin for writes
-- that were stamped before they committed. NULL: never reached.
ALTER TABLE public.device_tokens ADD COLUMN IF NOT EXISTS last_pushed_at TIMESTAMPTZ;

-- A token identifies a device, so registering moves it to the current account.
-- A device that moves to another account has not seen any of its rows.
CREATE OR REPLACE FUNCTION public.register_device_token(p_token TEXT, p_platform TEXT)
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

    INSERT INTO public.device_tokens AS t (token, user_id, platform)
    VALUES (CASE WHEN p_platform = 'ios' THEN lower(p_token) ELSE p_token END, v_user, p_platform)
    ON CONFLICT (token) DO UPDATE SET
        user_id = EXCLUDED.user_id, platform = EXCLUDED.platform, registered_at = now(),
        -- Another account's rows are all new to this device.
        last_pushed_at = CASE WHEN t.user_id = EXCLUDED.user_id THEN t.last_pushed_at END;

    DELETE FROM public.device_tokens d
    WHERE d.user_id = v_user AND d.token NOT IN (
        SELECT k.token FROM public.device_tokens k
        WHERE k.user_id = v_user ORDER BY k.registered_at DESC, k.token LIMIT 10
    );
END;
$$;

-- One page of iOS devices whose owner still has a paid tier and that have a
-- reason to wake: never pushed, a synced row of their owner changed or was
-- purged since the last push, or a day has passed (so a device still retries
-- its own pending uploads and refreshes its entitlement).
CREATE OR REPLACE FUNCTION public.list_push_targets(p_after TEXT, p_limit INT)
RETURNS TABLE (token TEXT)
LANGUAGE sql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
    SELECT d.token FROM public.device_tokens d
    WHERE d.platform = 'ios' AND d.token > COALESCE(p_after, '')
      AND public.has_entitlement(d.user_id, 'pro')
      AND (
          d.last_pushed_at IS NULL
          OR d.last_pushed_at < now() - INTERVAL '1 day'
          OR EXISTS (SELECT 1 FROM public.commitments c
                     WHERE c.user_id = d.user_id AND c.updated_at > d.last_pushed_at)
          OR EXISTS (SELECT 1 FROM public.entities e
                     WHERE e.user_id = d.user_id AND e.updated_at > d.last_pushed_at)
          OR EXISTS (SELECT 1 FROM public.custom_workflows w
                     WHERE w.user_id = d.user_id AND w.updated_at > d.last_pushed_at)
          OR EXISTS (SELECT 1 FROM public.purged_ids p
                     WHERE p.user_id = d.user_id AND p.deleted_at > d.last_pushed_at)
      )
    ORDER BY d.token
    LIMIT p_limit;
$$;

-- Records that these devices were reached by a run that started at p_at. Never
-- moves the mark back, so a slow run cannot hide changes from a later one.
CREATE OR REPLACE FUNCTION public.mark_devices_pushed(p_tokens TEXT[], p_at TIMESTAMPTZ)
RETURNS void
LANGUAGE sql SECURITY DEFINER
SET search_path = ''
AS $$
    UPDATE public.device_tokens
    SET last_pushed_at = p_at
    WHERE token = ANY (p_tokens) AND (last_pushed_at IS NULL OR last_pushed_at < p_at);
$$;

REVOKE ALL ON FUNCTION
    public.register_device_token(TEXT, TEXT),
    public.list_push_targets(TEXT, INT),
    public.mark_devices_pushed(TEXT[], TIMESTAMPTZ)
FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.register_device_token(TEXT, TEXT) TO authenticated;
GRANT EXECUTE ON FUNCTION
    public.list_push_targets(TEXT, INT),
    public.mark_devices_pushed(TEXT[], TIMESTAMPTZ)
TO service_role;
