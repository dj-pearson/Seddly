-- Sync: make the documented push, pull and tombstone cycle pass row level security.

-- ---------------------------------------------------------------------------
-- Columns and constraints
-- ---------------------------------------------------------------------------

ALTER TABLE public.commitments ALTER COLUMN user_id SET DEFAULT auth.uid();
ALTER TABLE public.entities ALTER COLUMN user_id SET DEFAULT auth.uid();
ALTER TABLE public.custom_workflows ALTER COLUMN user_id SET DEFAULT auth.uid();

ALTER TABLE public.custom_workflows
    ADD COLUMN updated_at TIMESTAMPTZ NOT NULL DEFAULT now(),
    ADD COLUMN deleted_at TIMESTAMPTZ;

-- Ids are created on the device, so two devices can each create "Comcast" before
-- they sync. A unique name would then reject one device's whole batch forever.
ALTER TABLE public.entities DROP CONSTRAINT entities_user_id_name_key;
CREATE INDEX idx_entities_user_name ON public.entities(user_id, lower(name)) WHERE deleted_at IS NULL;

-- A workflow reference must stay within one user's data.
ALTER TABLE public.custom_workflows ADD CONSTRAINT custom_workflows_id_user_key UNIQUE (id, user_id);
UPDATE public.commitments c SET workflow_id = NULL
WHERE workflow_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.custom_workflows w WHERE w.id = c.workflow_id AND w.user_id = c.user_id
);
ALTER TABLE public.commitments DROP CONSTRAINT commitments_workflow_id_fkey;
ALTER TABLE public.commitments
    ADD CONSTRAINT commitments_workflow_owner_fkey
    FOREIGN KEY (workflow_id, user_id) REFERENCES public.custom_workflows(id, user_id)
    ON DELETE SET NULL (workflow_id);
CREATE INDEX idx_commitments_workflow ON public.commitments(workflow_id) WHERE workflow_id IS NOT NULL;
CREATE INDEX idx_privacy_audit_commitment ON public.privacy_audit_log(commitment_id) WHERE commitment_id IS NOT NULL;

-- Pull cursor.
CREATE INDEX idx_commitments_sync ON public.commitments(user_id, updated_at, id);
CREATE INDEX idx_entities_sync ON public.entities(user_id, updated_at, id);
CREATE INDEX idx_workflows_sync ON public.custom_workflows(user_id, updated_at, id);

-- Covered by the unique constraint or by a composite index above.
DROP INDEX public.idx_users_apple_user_id;
DROP INDEX public.idx_commitments_user_id;
DROP INDEX public.idx_entities_user_id;
DROP INDEX public.idx_workflows_user_id;
DROP INDEX public.idx_privacy_audit_user_id;

-- ---------------------------------------------------------------------------
-- Server timestamps and permanent tombstones
-- ---------------------------------------------------------------------------

-- clock_timestamp, not now(): rows in one batch get distinct, increasing stamps,
-- so a cursor on updated_at cannot stall on a batch larger than a page.
CREATE FUNCTION public.stamp_synced_row()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = ''
AS $$
BEGIN
    IF TG_OP = 'UPDATE' AND OLD.deleted_at IS NOT NULL THEN
        -- A device that missed the delete may push the row again. Keep the
        -- tombstone and return it, so that device deletes its copy.
        IF TG_TABLE_NAME = 'commitments' AND (to_jsonb(NEW)->>'workflow_id') IS NULL THEN
            -- ON DELETE SET NULL arrives as an update and must still take effect.
            OLD := jsonb_populate_record(OLD, '{"workflow_id": null}'::jsonb);
        END IF;
        RETURN OLD;
    END IF;
    NEW.updated_at := clock_timestamp();
    RETURN NEW;
END;
$$;
REVOKE ALL ON FUNCTION public.stamp_synced_row() FROM PUBLIC, anon, authenticated;

DROP TRIGGER commitments_updated_at ON public.commitments;
DROP TRIGGER entities_updated_at ON public.entities;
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

DROP POLICY "Users can view own commitments" ON public.commitments;
DROP POLICY "commitments_select_own" ON public.commitments;
DROP POLICY "commitments_insert_own" ON public.commitments;
DROP POLICY "commitments_update_own" ON public.commitments;
DROP POLICY "commitments_delete_own" ON public.commitments;
DROP POLICY "Users can view own entities" ON public.entities;
DROP POLICY "entities_select_own" ON public.entities;
DROP POLICY "entities_insert_own" ON public.entities;
DROP POLICY "entities_update_own" ON public.entities;
DROP POLICY "entities_delete_own" ON public.entities;
DROP POLICY "workflows_own_data" ON public.custom_workflows;

DO $$
DECLARE
    t TEXT;
BEGIN
    FOREACH t IN ARRAY ARRAY['commitments', 'entities', 'custom_workflows'] LOOP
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
        EXECUTE format('GRANT SELECT, INSERT, UPDATE ON public.%I TO authenticated', t);
    END LOOP;
END;
$$;
