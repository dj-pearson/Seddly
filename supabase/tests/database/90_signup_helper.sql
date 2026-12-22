-- Lets the function tests create auth users, as GoTrue would, through PostgREST.
CREATE FUNCTION public.test_sign_up(p_id UUID) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path = ''
AS $$ INSERT INTO auth.users (id, is_anonymous) VALUES (p_id, true) $$;
REVOKE ALL ON FUNCTION public.test_sign_up(UUID) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.test_sign_up(UUID) TO service_role;
