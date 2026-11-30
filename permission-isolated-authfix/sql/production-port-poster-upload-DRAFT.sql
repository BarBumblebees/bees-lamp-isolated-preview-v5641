-- UNAPPLIED production-port fragment. Requires production-shaped isolated schema and grant table.
-- Do not execute on production. New uploads only; no UPDATE/DELETE grants.
BEGIN;
CREATE FUNCTION private.bees_can_upload_store_poster(p_name text)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO ''
AS $$
 SELECT CASE WHEN p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
 THEN public.is_shop_staff() IS TRUE AND EXISTS (
 SELECT 1 FROM public.staff_profiles sp JOIN public.stores s ON s.id=split_part(p_name,'/',1)::uuid
 WHERE sp.id=auth.uid() AND sp.active AND sp.retired_at IS NULL
 AND (sp.role='super_admin' OR (sp.role='store_admin' AND s.active AND EXISTS (
 SELECT 1 FROM private.bees_store_management_grants g WHERE g.staff_id=sp.id AND g.store_id=s.id)))
 ) ELSE false END;
$$;
REVOKE ALL ON FUNCTION private.bees_can_upload_store_poster(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION private.bees_can_upload_store_poster(text) TO authenticated;
ALTER POLICY "Store directory administrators can upload posters" ON storage.objects
WITH CHECK (bucket_id='store-event-posters' AND private.bees_can_upload_store_poster(name));
COMMIT;
