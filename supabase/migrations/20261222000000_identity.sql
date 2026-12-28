-- Identity: one public.users row per auth user, writable only by the backend.

-- ---------------------------------------------------------------------------
-- users: tie to auth.users
-- ---------------------------------------------------------------------------

-- Anonymous Pro accounts and Google accounts have no Apple id.
ALTER TABLE public.users ALTER COLUMN apple_user_id DROP NOT NULL;
-- An id that no auth user owns is never valid, so do not generate one.
ALTER TABLE public.users ALTER COLUMN id DROP DEFAULT;

DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'users_id_auth_fkey'
                   AND conrelid = 'public.users'::regclass) THEN
        ALTER TABLE public.users
            ADD CONSTRAINT users_id_auth_fkey
            FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;
    END IF;
END;
$$;

-- An anonymous account whose purchase moved to another account of the same
-- customer. See move_purchase_owner in the next migration.
ALTER TABLE public.users
    ADD COLUMN IF NOT EXISTS superseded_by UUID REFERENCES public.users(id) ON DELETE SET NULL,
    ADD COLUMN IF NOT EXISTS superseded_at TIMESTAMPTZ;
CREATE INDEX IF NOT EXISTS idx_users_superseded_by ON public.users(superseded_by) WHERE superseded_by IS NOT NULL;

INSERT INTO public.users (id)
SELECT id FROM auth.users
ON CONFLICT (id) DO NOTHING;

CREATE OR REPLACE FUNCTION public.handle_new_auth_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    INSERT INTO public.users (id) VALUES (NEW.id) ON CONFLICT (id) DO NOTHING;
    RETURN NEW;
END;
$$;

REVOKE ALL ON FUNCTION public.handle_new_auth_user() FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users;
CREATE TRIGGER on_auth_user_created
    AFTER INSERT ON auth.users
    FOR EACH ROW EXECUTE FUNCTION public.handle_new_auth_user();

-- ---------------------------------------------------------------------------
-- users: clients may read their own row and nothing else
-- ---------------------------------------------------------------------------

DROP POLICY IF EXISTS "users_select_own" ON public.users;
CREATE POLICY "users_select_own" ON public.users
    FOR SELECT TO authenticated USING ((SELECT auth.uid()) = id);

-- ---------------------------------------------------------------------------
-- Table privileges. Supabase's default privileges have granted ALL to the API
-- roles in some releases and nothing in others, so state every grant.
-- Row level security still applies on top of these. The synced tables
-- (commitments, entities, custom_workflows) get theirs in 20261222000002_sync, so
-- that re-running this file cannot take away the writes that one grants.
-- ---------------------------------------------------------------------------

REVOKE ALL ON
    public.users, public.privacy_audit_log, public.auth_events, public.processing_log
FROM anon, authenticated;

GRANT ALL ON
    public.users, public.privacy_audit_log, public.auth_events, public.processing_log
TO service_role;

GRANT SELECT ON public.users, public.privacy_audit_log, public.auth_events TO authenticated;
