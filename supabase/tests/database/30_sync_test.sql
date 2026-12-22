-- US-205: the documented push, pull and delete cycle, as two users.
INSERT INTO auth.users (id) VALUES
    ('a0000000-0000-4000-8000-000000000003'), ('b0000000-0000-4000-8000-000000000003'), ('c0000000-0000-4000-8000-000000000003');
SELECT * FROM public.record_purchase('a0000000-0000-4000-8000-000000000003', 'apple', 's-a', test.state('pro_plus', 'active', '30 days'), now());
SELECT * FROM public.record_purchase('b0000000-0000-4000-8000-000000000003', 'apple', 's-b', test.state('pro_plus', 'active', '30 days'), now());
SELECT * FROM public.record_purchase('c0000000-0000-4000-8000-000000000003', 'apple', 's-c', test.state('pro', 'active', '30 days'), now());

-- What PostgREST runs for POST ?on_conflict=id with merge-duplicates.
CREATE FUNCTION test.push(p_id UUID, p_summary TEXT, p_deleted TIMESTAMPTZ DEFAULT NULL, p_workflow UUID DEFAULT NULL)
RETURNS public.commitments LANGUAGE sql AS $$
    INSERT INTO public.commitments (id, entity_name, summary, full_text, source, category, deleted_at, workflow_id, updated_at)
    VALUES (p_id, 'Acme', p_summary, 'full', 'share_sheet', 'housing', p_deleted, p_workflow, '2001-01-01')
    ON CONFLICT (id) DO UPDATE SET entity_name = EXCLUDED.entity_name, summary = EXCLUDED.summary,
        full_text = EXCLUDED.full_text, source = EXCLUDED.source, category = EXCLUDED.category,
        deleted_at = EXCLUDED.deleted_at, workflow_id = EXCLUDED.workflow_id, updated_at = EXCLUDED.updated_at
    RETURNING *
$$;

SELECT test.act_as('a0000000-0000-4000-8000-000000000003');
SELECT test.eq((SELECT user_id::text FROM test.push('10000000-0000-4000-8000-000000000001', 'v1')), 'a0000000-0000-4000-8000-000000000003', 'push without user_id belongs to the caller');
SELECT test.ok((SELECT updated_at > now() - INTERVAL '1 minute' FROM public.commitments), 'the server stamps updated_at on insert');
SELECT test.eq((SELECT summary FROM test.push('10000000-0000-4000-8000-000000000001', 'v2')), 'v2', 'a second push updates the row');
SELECT test.ok((SELECT updated_at > now() - INTERVAL '1 minute' FROM public.commitments), 'the server stamps updated_at on update');
INSERT INTO public.commitments (entity_name, summary, full_text) SELECT 'Batch', 'n' || i, '' FROM generate_series(1, 20) i;
SELECT test.eq((SELECT count(DISTINCT updated_at)::text FROM public.commitments WHERE entity_name = 'Batch'), '20', 'rows of one batch get distinct cursors');
SELECT test.fails($$INSERT INTO public.commitments (user_id, entity_name, summary, full_text) VALUES ('b0000000-0000-4000-8000-000000000003', 'x', 'x', 'x')$$, '42501', 'a user cannot push into another account');
SELECT test.fails($$UPDATE public.commitments SET user_id = 'b0000000-0000-4000-8000-000000000003'$$, '42501', 'a user cannot give rows away');
SELECT test.fails($$DELETE FROM public.commitments$$, '42501', 'clients cannot hard delete');
INSERT INTO public.entities (name) VALUES ('Comcast'), ('Comcast');
SELECT test.eq((SELECT count(*)::text FROM public.entities), '2', 'two devices may create the same entity');

-- Workflows stay within one account.
INSERT INTO public.custom_workflows (id, name) VALUES ('20000000-0000-4000-8000-000000000001', 'Mine');
SELECT test.eq((SELECT workflow_id::text FROM test.push('10000000-0000-4000-8000-000000000001', 'v3', NULL, '20000000-0000-4000-8000-000000000001')), '20000000-0000-4000-8000-000000000001', 'a commitment can use the user''s own workflow');

SELECT test.act_as('b0000000-0000-4000-8000-000000000003');
SELECT test.eq((SELECT count(*)::text FROM public.commitments), '0', 'pull does not return another user''s rows');
SELECT test.eq(test.affected($$UPDATE public.commitments SET summary = 'hacked'$$)::text, '0', 'a user cannot edit another user''s rows');
SELECT test.fails($$SELECT test.push('10000000-0000-4000-8000-000000000001', 'hacked')$$, 'PT409', 'a user cannot take over another user''s id');
SELECT test.fails($$SELECT test.push('10000000-0000-4000-8000-000000000002', 'x', NULL, '20000000-0000-4000-8000-000000000001')$$, '23503', 'a commitment cannot use another user''s workflow');

-- Tombstones.
SELECT test.act_as('a0000000-0000-4000-8000-000000000003');
SELECT test.eq(test.affected($$UPDATE public.commitments SET deleted_at = '2126-01-01' WHERE id = '10000000-0000-4000-8000-000000000001'$$)::text, '1', 'the owner can soft delete');
SELECT test.ok((SELECT deleted_at BETWEEN now() - INTERVAL '1 minute' AND clock_timestamp() FROM public.commitments WHERE id = '10000000-0000-4000-8000-000000000001'), 'the server stamps deleted_at on update');
SELECT test.eq((SELECT count(*)::text FROM public.commitments WHERE deleted_at IS NOT NULL), '1', 'pull returns the tombstone');
SELECT test.ok((SELECT deleted_at IS NOT NULL AND summary = 'v3' FROM test.push('10000000-0000-4000-8000-000000000001', 'stale edit')), 'a stale push gets the tombstone back and changes nothing');

-- ON DELETE SET NULL still reaches a tombstoned commitment.
SELECT test.act_as_admin();
SELECT test.ok((SELECT workflow_id IS NULL FROM public.commitments WHERE id = '10000000-0000-4000-8000-000000000001'), 'the stale push cleared the workflow');
INSERT INTO public.commitments (id, user_id, entity_name, summary, full_text, workflow_id, deleted_at)
VALUES ('10000000-0000-4000-8000-000000000009', 'a0000000-0000-4000-8000-000000000003', 'x', 'x', 'x', '20000000-0000-4000-8000-000000000001', '2001-01-01');
SELECT test.ok((SELECT deleted_at > now() - INTERVAL '1 minute' AND deleted_at = updated_at FROM public.commitments WHERE id = '10000000-0000-4000-8000-000000000009'), 'the server stamps deleted_at on insert');
DELETE FROM public.custom_workflows WHERE id = '20000000-0000-4000-8000-000000000001';
SELECT test.ok((SELECT workflow_id IS NULL AND user_id IS NOT NULL FROM public.commitments WHERE id = '10000000-0000-4000-8000-000000000009'), 'deleting a workflow clears it from tombstones too');

-- Sync is a Pro+ feature.
SELECT test.act_as('c0000000-0000-4000-8000-000000000003');
SELECT test.fails($$SELECT test.push('10000000-0000-4000-8000-000000000003', 'x')$$, '42501', 'Pro cannot push');
SELECT test.act_as_admin();
UPDATE public.subscriptions SET expires_at = now() - INTERVAL '1 day' WHERE purchase_key = 's-a';
SELECT test.act_as('a0000000-0000-4000-8000-000000000003');
SELECT test.eq((SELECT count(*)::text FROM public.commitments), '22', 'a lapsed user can still read their data');
SELECT test.fails($$UPDATE public.commitments SET summary = 'x' WHERE deleted_at IS NULL$$, '42501', 'a lapsed user cannot edit');
SELECT test.eq(test.affected($$UPDATE public.commitments SET deleted_at = now() WHERE deleted_at IS NULL$$)::text, '20', 'a lapsed user can still delete');
SELECT test.act_as_admin();

-- Purged rows never come back, and do not hold up the rest of a batch.
UPDATE public.subscriptions SET expires_at = now() + INTERVAL '30 days' WHERE purchase_key = 's-a';
ALTER TABLE public.commitments DISABLE TRIGGER commitments_stamp;
UPDATE public.commitments SET deleted_at = now() - INTERVAL '31 days' WHERE id = '10000000-0000-4000-8000-000000000001';
ALTER TABLE public.commitments ENABLE TRIGGER commitments_stamp;
SELECT public.hard_delete_expired_records();
SELECT test.act_as('a0000000-0000-4000-8000-000000000003');
SELECT test.eq((SELECT kind || ' ' || id FROM public.purged_ids), 'commitments 10000000-0000-4000-8000-000000000001', 'a purged id can be pulled');
WITH pushed AS (
    INSERT INTO public.commitments (id, entity_name, summary, full_text) VALUES
        ('10000000-0000-4000-8000-000000000001', 'x', 'offline edit', 'x'), ('10000000-0000-4000-8000-000000000008', 'x', 'new', 'x')
    ON CONFLICT (id) DO UPDATE SET summary = EXCLUDED.summary RETURNING summary
)
SELECT test.eq((SELECT string_agg(summary, ',') FROM pushed), 'new', 'a stale push skips the purged row and keeps the rest');
SELECT test.fails($$DELETE FROM public.purged_ids$$, '42501', 'clients cannot clear purged ids');
SELECT test.act_as('b0000000-0000-4000-8000-000000000003');
SELECT test.eq((SELECT count(*)::text FROM public.purged_ids), '0', 'purged ids are private');
SELECT test.fails($$SELECT test.push('10000000-0000-4000-8000-000000000001', 'x')$$, 'PT409', 'a purged id is never reused by another account');
SELECT test.act_as_admin();
