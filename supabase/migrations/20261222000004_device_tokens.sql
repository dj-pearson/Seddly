-- Push tokens: one row per device instead of one column per user.

ALTER TABLE public.users DROP COLUMN IF EXISTS device_token;

CREATE TABLE IF NOT EXISTS public.device_tokens (
    token TEXT PRIMARY KEY,
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    platform TEXT NOT NULL CHECK (platform IN ('ios', 'android')),
    registered_at TIMESTAMPTZ NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_device_tokens_user ON public.device_tokens(user_id, registered_at);

ALTER TABLE public.device_tokens ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.device_tokens FROM anon, authenticated;
GRANT ALL ON public.device_tokens TO service_role;

-- register_device_token() and list_push_targets() are in 20261222000006_push_on_change,
-- which holds their only definition.

-- Apple reports when a token stopped being valid. A device that registered again
-- after that moment is alive, so keep it.
CREATE OR REPLACE FUNCTION public.prune_device_token(p_token TEXT, p_invalid_since TIMESTAMPTZ DEFAULT NULL)
RETURNS void
LANGUAGE sql SECURITY DEFINER
SET search_path = ''
AS $$
    DELETE FROM public.device_tokens
    WHERE token = p_token AND (p_invalid_since IS NULL OR registered_at <= p_invalid_since);
$$;

REVOKE ALL ON FUNCTION public.prune_device_token(TEXT, TIMESTAMPTZ) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.prune_device_token(TEXT, TIMESTAMPTZ) TO service_role;
