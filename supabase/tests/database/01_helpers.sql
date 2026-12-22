CREATE SCHEMA test;
GRANT USAGE ON SCHEMA test TO PUBLIC;

CREATE FUNCTION test.ok(p_pass BOOLEAN, p_name TEXT) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_pass IS NOT TRUE THEN RAISE EXCEPTION 'FAILED: %', p_name; END IF;
    RAISE NOTICE 'ok - %', p_name;
END;
$$;

CREATE FUNCTION test.eq(p_got TEXT, p_want TEXT, p_name TEXT) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    IF p_got IS DISTINCT FROM p_want THEN
        RAISE EXCEPTION 'FAILED: % (got %, want %)', p_name, p_got, p_want;
    END IF;
    RAISE NOTICE 'ok - %', p_name;
END;
$$;

-- Runs a statement that must fail with the given SQLSTATE.
CREATE FUNCTION test.fails(p_sql TEXT, p_sqlstate TEXT, p_name TEXT) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    BEGIN
        EXECUTE p_sql;
    EXCEPTION WHEN OTHERS THEN
        IF SQLSTATE = p_sqlstate THEN
            RAISE NOTICE 'ok - %', p_name;
            RETURN;
        END IF;
        RAISE EXCEPTION 'FAILED: % (got % %, want %)', p_name, SQLSTATE, SQLERRM, p_sqlstate;
    END;
    RAISE EXCEPTION 'FAILED: % (statement succeeded)', p_name;
END;
$$;

-- Runs a statement and returns the number of rows it touched.
CREATE FUNCTION test.affected(p_sql TEXT) RETURNS BIGINT LANGUAGE plpgsql AS $$
DECLARE n BIGINT;
BEGIN
    EXECUTE p_sql;
    GET DIAGNOSTICS n = ROW_COUNT;
    RETURN n;
END;
$$;

CREATE FUNCTION test.act_as(p_user UUID) RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('request.jwt.claims', jsonb_build_object('sub', p_user, 'role', 'authenticated')::text, false);
    PERFORM set_config('role', 'authenticated', false);
END;
$$;

CREATE FUNCTION test.act_as_admin() RETURNS void LANGUAGE plpgsql AS $$
BEGIN
    PERFORM set_config('role', 'none', false);
    PERFORM set_config('request.jwt.claims', '', false);
END;
$$;

-- A store state as the edge functions send it. Periods count from one fixed time,
-- so two calls can describe the same billing period.
CREATE TABLE test.clock AS SELECT now() AS started_at;
CREATE FUNCTION test.state(p_tier TEXT, p_status TEXT, p_expires INTERVAL, p_period INTERVAL DEFAULT '-1 day')
RETURNS JSONB LANGUAGE sql AS $$
    SELECT jsonb_build_object(
        'product_id', 'com.pearsonmedia.Seddly.' || replace(p_tier, '_', '') || '.monthly',
        'tier', p_tier, 'status', p_status, 'environment', 'production',
        'expires_at', now() + p_expires, 'period_start', (SELECT started_at FROM test.clock) + p_period)
$$;
