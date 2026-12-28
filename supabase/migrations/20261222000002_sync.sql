-- Sync: make the documented push, pull and tombstone cycle pass row level security.

-- ---------------------------------------------------------------------------
-- Columns and constraints
-- ---------------------------------------------------------------------------

ALTER TABLE public.commitments ALTER COLUMN user_id SET DEFAULT auth.uid();
ALTER TABLE public.entities ALTER COLUMN user_id SET DEFAULT auth.uid();
ALTER TABLE public.custom_workflows ALTER COLUMN user_id SET DEFAULT auth.uid();

ALTER TABLE public.custom_workflows
    ADD COLUMN IF NOT EXISTS updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    ADD COLUMN IF NOT EXISTS deleted_at TIMESTAMPTZ;

-- Ids are created on the device, so two devices can each create "Comcast" before
-- they sync. A unique name would then reject one device's whole batch forever.
ALTER TABLE public.entities DROP CONSTRAINT IF EXISTS entities_user_id_name_key;
CREATE INDEX IF NOT EXISTS idx_entities_user_name ON public.entities(user_id, lower(name)) WHERE deleted_at IS NULL;

-- A workflow reference must stay within one user's data.
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'custom_workflows_id_user_key'
                   AND conrelid = 'public.custom_workflows'::regclass) THEN
        ALTER TABLE public.custom_workflows ADD CONSTRAINT custom_workflows_id_user_key UNIQUE (id, user_id);
    END IF;
END;
$$;
UPDATE public.commitments c SET workflow_id = NULL
WHERE workflow_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.custom_workflows w WHERE w.id = c.workflow_id AND w.user_id = c.user_id
);
ALTER TABLE public.commitments DROP CONSTRAINT IF EXISTS commitments_workflow_id_fkey;
DO $$
BEGIN
    IF NOT EXISTS (SELECT 1 FROM pg_constraint WHERE conname = 'commitments_workflow_owner_fkey'
                   AND conrelid = 'public.commitments'::regclass) THEN
        ALTER TABLE public.commitments
            ADD CONSTRAINT commitments_workflow_owner_fkey
            FOREIGN KEY (workflow_id, user_id) REFERENCES public.custom_workflows(id, user_id)
            ON DELETE SET NULL (workflow_id);
    END IF;
END;
$$;
CREATE INDEX IF NOT EXISTS idx_commitments_workflow ON public.commitments(workflow_id) WHERE workflow_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_privacy_audit_commitment ON public.privacy_audit_log(commitment_id) WHERE commitment_id IS NOT NULL;

-- Pull cursor.
CREATE INDEX IF NOT EXISTS idx_commitments_sync ON public.commitments(user_id, updated_at, id);
CREATE INDEX IF NOT EXISTS idx_entities_sync ON public.entities(user_id, updated_at, id);
CREATE INDEX IF NOT EXISTS idx_workflows_sync ON public.custom_workflows(user_id, updated_at, id);

-- Covered by the unique constraint or by a composite index above.
DROP INDEX IF EXISTS public.idx_users_apple_user_id;
DROP INDEX IF EXISTS public.idx_commitments_user_id;
DROP INDEX IF EXISTS public.idx_entities_user_id;
DROP INDEX IF EXISTS public.idx_workflows_user_id;
DROP INDEX IF EXISTS public.idx_privacy_audit_user_id;

-- ---------------------------------------------------------------------------
-- Server timestamps and permanent tombstones
-- ---------------------------------------------------------------------------

-- Ids whose tombstone was removed after 30 days: nothing but the id remains. A
-- device that was away longer learns from it what to delete, and cannot bring the
-- row back. Clients read it like the synced tables, by deleted_at.
CREATE TABLE IF NOT EXISTS public.purged_ids (
    kind TEXT NOT NULL CHECK (kind IN ('commitments', 'entities', 'custom_workflows')),
    id UUID NOT NULL,
    user_id UUID NOT NULL REFERENCES public.users(id) ON DELETE CASCADE,
    deleted_at TIMESTAMPTZ NOT NULL,
    PRIMARY KEY (kind, id)
);
CREATE INDEX IF NOT EXISTS idx_purged_ids_sync ON public.purged_ids(user_id, deleted_at, id);
ALTER TABLE public.purged_ids ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.purged_ids FROM anon, authenticated;
GRANT ALL ON public.purged_ids TO service_role;
GRANT SELECT ON public.purged_ids TO authenticated;
DROP POLICY IF EXISTS purged_ids_select_own ON public.purged_ids;
CREATE POLICY purged_ids_select_own ON public.purged_ids
    FOR SELECT TO authenticated USING ((SELECT auth.uid()) = user_id);

-- Who holds an id already, and whether it was purged. Row level security hides
-- other accounts' rows from the caller, hence SECURITY DEFINER and no grant.
CREATE OR REPLACE FUNCTION public.synced_id_owner(p_kind TEXT, p_id UUID, OUT owner UUID, OUT purged BOOLEAN)
LANGUAGE plpgsql STABLE SECURITY DEFINER
SET search_path = ''
AS $$
BEGIN
    SELECT p.user_id INTO owner FROM public.purged_ids p WHERE p.kind = p_kind AND p.id = p_id;
    purged := FOUND;
    IF NOT purged THEN
        EXECUTE format('SELECT t.user_id FROM public.%I t WHERE t.id = $1', p_kind) INTO owner USING p_id;
    END IF;
END;
$$;

-- clock_timestamp, not now(): rows in one batch get distinct, increasing stamps,
-- so a cursor on updated_at cannot stall on a batch larger than a page.
-- SECURITY DEFINER to call synced_id_owner, which clients must not reach.
CREATE OR REPLACE FUNCTION public.stamp_synced_row()
RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER
SET search_path = ''
AS $$
DECLARE
    v_known RECORD;
BEGIN
    IF TG_OP = 'INSERT' THEN
        -- Runs for upserts too, before Postgres looks for a conflict. The lock
        -- keeps a push from slipping between the purge and its record.
        PERFORM pg_advisory_xact_lock_shared(hashtextextended('seddly-purge', 0));
        SELECT * INTO v_known FROM public.synced_id_owner(TG_TABLE_NAME, NEW.id);
        IF v_known.owner IS NOT NULL AND v_known.owner IS DISTINCT FROM NEW.user_id THEN
            -- PostgREST answers PT409 with HTTP 409. Row level security would
            -- report the same 42501 as a missing subscription.
            RAISE EXCEPTION 'id_taken' USING ERRCODE = 'PT409', DETAIL = NEW.id::text,
                HINT = 'This id belongs to another account. Give the row a new id.';
        END IF;
        IF v_known.purged THEN
            -- Skip this row only. The client sees that the response omits it.
            RETURN NULL;
        END IF;
    ELSIF OLD.deleted_at IS NOT NULL THEN
        -- A device that missed the delete may push the row again. Keep the
        -- tombstone and return it, so that device deletes its copy.
        IF TG_TABLE_NAME = 'commitments' AND (to_jsonb(NEW)->>'workflow_id') IS NULL THEN
            -- ON DELETE SET NULL arrives as an update and must still take effect.
            OLD := jsonb_populate_record(OLD, '{"workflow_id": null}'::jsonb);
        END IF;
        RETURN OLD;
    END IF;
    NEW.updated_at := clock_timestamp();
    IF NEW.deleted_at IS NOT NULL THEN
        -- A device clock may be wrong by years, and retention counts from here.
        NEW.deleted_at := NEW.updated_at;
    END IF;
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.stamp_synced_row(), public.synced_id_owner(TEXT, UUID)
    FROM PUBLIC, anon, authenticated;

DROP TRIGGER IF EXISTS commitments_updated_at ON public.commitments;
DROP TRIGGER IF EXISTS entities_updated_at ON public.entities;
DROP TRIGGER IF EXISTS commitments_stamp ON public.commitments;
DROP TRIGGER IF EXISTS entities_stamp ON public.entities;
DROP TRIGGER IF EXISTS custom_workflows_stamp ON public.custom_workflows;
CREATE TRIGGER commitments_stamp BEFORE INSERT OR UPDATE ON public.commitments
    FOR EACH ROW EXECUTE FUNCTION public.stamp_synced_row();
CREATE TRIGGER entities_stamp BEFORE INSERT OR UPDATE ON public.entities
    FOR EACH ROW EXECUTE FUNCTION public.stamp_synced_row();
CREATE TRIGGER custom_workflows_stamp BEFORE INSERT OR UPDATE ON public.custom_workflows
    FOR EACH ROW EXECUTE FUNCTION public.stamp_synced_row();

-- ---------------------------------------------------------------------------
-- Policies: read your own rows always, write them only with Pro+.
-- Tombstones stay writable after a subscription lapses, so people can still
-- remove their data. There is no DELETE: a hard delete would not reach other
-- devices.
-- ---------------------------------------------------------------------------

DO $$
DECLARE
    t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['commitments', 'entities', 'custom_workflows'] LOOP
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_select_own', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_insert_own', t);
        EXECUTE format('DROP POLICY IF EXISTS %I ON public.%I', t || '_update_own', t);
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR SELECT TO authenticated USING ((SELECT auth.uid()) = user_id)',
            t || '_select_own', t);
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR INSERT TO authenticated WITH CHECK (
                (SELECT auth.uid()) = user_id
                AND (SELECT public.has_entitlement(auth.uid(), ''pro_plus'')))',
            t || '_insert_own', t);
        EXECUTE format(
            'CREATE POLICY %I ON public.%I FOR UPDATE TO authenticated
                USING ((SELECT auth.uid()) = user_id)
                WITH CHECK (
                    (SELECT auth.uid()) = user_id
                    AND (deleted_at IS NOT NULL OR (SELECT public.has_entitlement(auth.uid(), ''pro_plus''))))',
            t || '_update_own', t);
        -- Supabase's default privileges vary by release, so state every grant.
        EXECUTE format('REVOKE ALL ON public.%I FROM anon, authenticated', t);
        EXECUTE format('GRANT ALL ON public.%I TO service_role', t);
        EXECUTE format('GRANT SELECT, INSERT, UPDATE ON public.%I TO authenticated', t);
    END LOOP;
END;
$$;
