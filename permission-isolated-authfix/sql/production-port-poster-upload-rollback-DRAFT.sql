-- UNAPPLIED rollback fragment for production-port-poster-upload-DRAFT.sql.
-- Restore original policy before dropping the new helper. No object data changes.
BEGIN;
ALTER POLICY "Store directory administrators can upload posters" ON storage.objects
WITH CHECK (bucket_id = 'store-event-posters' AND name ~ '^[0-9a-f-]{36}/[0-9a-f-]{36}[.](jpg|png|webp)$' AND public.can_manage_store_directory());
DROP FUNCTION private.bees_can_upload_store_poster(text);
COMMIT;
