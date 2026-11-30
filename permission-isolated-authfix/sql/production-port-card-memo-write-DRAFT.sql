-- UNAPPLIED; actor/store/member/card lock order matches other card mutations.
BEGIN;
CREATE OR REPLACE FUNCTION public.save_registered_card_note_v1(p_card_id uuid,p_note text)
RETURNS text LANGUAGE plpgsql SECURITY DEFINER SET search_path='' AS $$
DECLARE v_store uuid;v_member uuid;v_note text:=btrim(coalesce(p_note,''));
BEGIN
 PERFORM 1 FROM public.staff_profiles WHERE id=auth.uid() FOR SHARE;
 PERFORM private.bees_require_permission('card.memo.write');
 SELECT c.member_id,c.issued_store_id INTO v_member,v_store FROM private.member_card_credentials c
 WHERE c.id=p_card_id AND c.member_id IS NOT NULL AND c.revoked_at IS NULL AND c.replaced_by IS NULL;
 IF NOT FOUND THEN RAISE EXCEPTION 'active registered card not found' USING ERRCODE='42501'; END IF;
 PERFORM private.bees_lock_card_permission(v_store,'card.memo.write');
 PERFORM 1 FROM public.members WHERE id=v_member FOR UPDATE;
 PERFORM 1 FROM private.member_card_credentials c WHERE c.id=p_card_id AND c.member_id=v_member
 AND c.issued_store_id IS NOT DISTINCT FROM v_store AND c.revoked_at IS NULL AND c.replaced_by IS NULL FOR SHARE;
 IF NOT FOUND THEN RAISE EXCEPTION 'card changed; reload' USING ERRCODE='42501'; END IF;
 IF char_length(v_note)>60 OR v_note ~ '[[:cntrl:]]' THEN RAISE EXCEPTION 'memo must be within 60 characters without control characters' USING ERRCODE='22023'; END IF;
 IF v_note='' THEN DELETE FROM private.member_customer_notes WHERE member_id=v_member;
 ELSE INSERT INTO private.member_customer_notes(member_id,note) VALUES(v_member,v_note) ON CONFLICT(member_id) DO UPDATE SET note=excluded.note; END IF;
 RETURN v_note;
END; $$;
COMMIT;
