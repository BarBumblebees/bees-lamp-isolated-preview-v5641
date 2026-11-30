-- Isolated function definitions only; not deployment or full rollback SQL.
CREATE OR REPLACE FUNCTION bees_port_trial_1130.can_delegate(p_target uuid, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT bees_port_trial_1130.is_current_staff() AND coalesce((SELECT a.id<>t.id AND ((a.role='super_admin' AND t.role IN ('staff','store_admin') AND NOT(t.role='staff' AND p_permission='staff.permission.grant')) OR (a.role='store_admin' AND t.role='staff' AND p_permission<>'staff.permission.grant' AND EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants g JOIN bees_port_trial_1130.stores st ON st.id=g.store_id AND st.active WHERE g.staff_id=a.id AND g.store_id=t.default_store_id) AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission='staff.permission.grant' AND o.enabled) AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission=p_permission AND o.enabled))) FROM bees_port_trial_1130.staff_profiles a CROSS JOIN bees_port_trial_1130.staff_profiles t WHERE a.id=auth.uid() AND t.id=p_target AND a.active AND t.active AND a.retired_at IS NULL AND t.retired_at IS NULL),false) AND coalesce(p_permission IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant'),false) $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.can_execute_store_permission(p_store_id uuid, p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT bees_port_trial_1130.can_operate_store(p_store_id) AND bees_port_trial_1130.has_permission(p_permission) $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.can_manage_store(p_store_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT bees_port_trial_1130.is_current_staff() AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles sp JOIN bees_port_trial_1130.stores st ON st.id=p_store_id WHERE sp.id=auth.uid() AND sp.active AND sp.retired_at IS NULL AND (sp.role='super_admin' OR (sp.role='store_admin' AND st.active AND EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants g WHERE g.staff_id=sp.id AND g.store_id=st.id)))) $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.can_operate_store(p_store_id uuid)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT bees_port_trial_1130.is_current_staff() AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles a JOIN bees_port_trial_1130.stores st ON st.id=p_store_id AND st.active WHERE a.id=auth.uid() AND a.active AND a.retired_at IS NULL AND (a.role='super_admin' OR (a.role='staff' AND a.default_store_id=st.id) OR (a.role='store_admin' AND EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants g WHERE g.staff_id=a.id AND g.store_id=st.id)))) $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.can_upload_poster(p_name text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT CASE WHEN p_name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$' THEN bees_port_trial_1130.is_current_staff() AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles sp JOIN bees_port_trial_1130.stores st ON st.id=split_part(p_name,'/',1)::uuid WHERE sp.id=auth.uid() AND sp.active AND sp.retired_at IS NULL AND (sp.role='super_admin' OR (sp.role='store_admin' AND st.active AND EXISTS(SELECT 1 FROM bees_port_trial_1130.bees_store_management_grants g WHERE g.staff_id=sp.id AND g.store_id=st.id)))) ELSE false END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.has_permission(p_permission text)
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT coalesce(p_permission IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant'),false) AND bees_port_trial_1130.is_current_staff() AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles a WHERE a.id=auth.uid() AND a.active AND a.retired_at IS NULL AND (a.role='super_admin' OR (a.role IN ('staff','store_admin') AND NOT(a.role='staff' AND p_permission='staff.permission.grant') AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_permission_overrides o WHERE o.staff_id=a.id AND o.permission=p_permission AND o.enabled)))) $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.is_current_staff()
 RETURNS boolean
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$ SELECT auth.uid() IS NOT NULL AND private.is_staff_business_session_current() IS TRUE AND EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND active AND retired_at IS NULL) $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.require_card_management(p_store_id uuid, p_action text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF p_action IS NULL OR p_action NOT IN ('rename','revoke','reissue','delete') THEN RAISE EXCEPTION '操作を確認してください' USING ERRCODE='22023'; END IF; PERFORM bees_port_trial_1130.require_store_permission(p_store_id,'card.manage'); IF p_action='delete' AND NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION '最高管理責任者のみ完全削除できます' USING ERRCODE='42501'; END IF; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.require_permission(p_permission text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF bees_port_trial_1130.has_permission(p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION '操作権限がありません' USING ERRCODE='42501'; END IF; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.require_store_permission(p_store_id uuid, p_permission text)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF bees_port_trial_1130.can_execute_store_permission(p_store_id,p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION '店舗または操作権限がありません' USING ERRCODE='42501'; END IF; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.revoke_staff_grants()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF NEW.role IS DISTINCT FROM OLD.role OR NEW.active IS NOT TRUE OR NEW.retired_at IS NOT NULL THEN DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id=NEW.id; END IF; RETURN NEW; END; $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.revoke_store_grants()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF NEW.active IS NOT TRUE THEN DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE store_id=NEW.id; END IF; RETURN NEW; END; $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.save_store_basics(p_store_id uuid, p_name text, p_instagram_url text, p_visit_points integer)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN PERFORM bees_port_trial_1130.require_store_permission(p_store_id,'store.manage'); IF p_name IS NULL OR char_length(btrim(p_name)) NOT BETWEEN 1 AND 80 OR btrim(p_name) ~ '[[:cntrl:]]' OR p_visit_points IS NULL OR p_visit_points NOT BETWEEN 1 AND 100000 THEN RAISE EXCEPTION 'invalid store settings' USING ERRCODE='22023'; END IF; PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR NO KEY UPDATE; PERFORM bees_port_trial_1130.require_store_permission(p_store_id,'store.manage'); IF EXISTS(SELECT 1 FROM bees_port_trial_1130.stores WHERE id<>p_store_id AND lower(name)=lower(btrim(p_name))) THEN RAISE EXCEPTION 'duplicate store name' USING ERRCODE='23505'; END IF; UPDATE bees_port_trial_1130.stores SET name=btrim(p_name),visit_points=p_visit_points WHERE id=p_store_id; RETURN FOUND; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.save_store_event(p_store_id uuid, p_event jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE v_date date; v_published boolean; v_poster text; BEGIN PERFORM bees_port_trial_1130.require_store_permission(p_store_id,'store.manage'); IF jsonb_typeof(p_event) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'invalid event' USING ERRCODE='22023'; END IF; v_date:=nullif(p_event->>'event_date','')::date; v_published:=coalesce((p_event->>'published')::boolean,false); v_poster:=nullif(p_event->>'poster_path',''); IF v_published AND (v_date IS NULL OR v_date<(now() AT TIME ZONE 'Asia/Tokyo')::date) THEN RAISE EXCEPTION 'invalid event date' USING ERRCODE='22023'; END IF; IF v_poster IS NOT NULL AND (v_poster !~ ('^'||p_store_id::text||'/[0-9a-f-]{36}[.](jpg|png|webp)$') OR NOT EXISTS(SELECT 1 FROM storage.objects WHERE bucket_id='bees-port-1130-posters' AND name=v_poster AND archived_at IS NULL AND is_delete_marker IS NOT TRUE)) THEN RAISE EXCEPTION 'invalid poster' USING ERRCODE='22023'; END IF; INSERT INTO bees_port_trial_1130.store_upcoming_events(store_id,event_name,event_date,event_hours,venue_name,venue_address,event_description,poster_path,published) VALUES(p_store_id,coalesce(btrim(p_event->>'event_name'),''),v_date,coalesce(btrim(p_event->>'event_hours'),''),coalesce(btrim(p_event->>'venue_name'),''),coalesce(btrim(p_event->>'venue_address'),''),coalesce(btrim(p_event->>'event_description'),''),v_poster,v_published) ON CONFLICT(store_id) DO UPDATE SET event_name=excluded.event_name,event_date=excluded.event_date,event_hours=excluded.event_hours,venue_name=excluded.venue_name,venue_address=excluded.venue_address,event_description=excluded.event_description,poster_path=excluded.poster_path,published=excluded.published; RETURN true; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.save_store_links(p_store_id uuid, p_links jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN PERFORM bees_port_trial_1130.require_store_permission(p_store_id,'store.manage'); IF jsonb_typeof(p_links) IS DISTINCT FROM 'array' OR jsonb_array_length(p_links)>5 THEN RAISE EXCEPTION 'invalid links' USING ERRCODE='22023'; END IF; PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR NO KEY UPDATE; PERFORM bees_port_trial_1130.require_store_permission(p_store_id,'store.manage'); DELETE FROM bees_port_trial_1130.store_links WHERE store_id=p_store_id; INSERT INTO bees_port_trial_1130.store_links(store_id,sort_order,kind,label,url) SELECT p_store_id,ord::integer,x->>'kind',btrim(x->>'label'),btrim(x->>'url') FROM jsonb_array_elements(p_links) WITH ORDINALITY AS t(x,ord); UPDATE bees_port_trial_1130.stores SET instagram_url=(SELECT url FROM bees_port_trial_1130.store_links WHERE store_id=p_store_id AND kind='instagram' ORDER BY sort_order LIMIT 1) WHERE id=p_store_id; RETURN true; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.save_store_profile(p_store_id uuid, p_profile jsonb)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN PERFORM bees_port_trial_1130.require_store_permission(p_store_id,'store.manage'); IF jsonb_typeof(p_profile) IS DISTINCT FROM 'object' THEN RAISE EXCEPTION 'invalid profile' USING ERRCODE='22023'; END IF; INSERT INTO bees_port_trial_1130.store_profiles(store_id,address,phone,business_hours,closed_days,description,map_enabled) VALUES(p_store_id,coalesce(btrim(p_profile->>'address'),''),coalesce(btrim(p_profile->>'phone'),''),coalesce(btrim(p_profile->>'business_hours'),''),coalesce(btrim(p_profile->>'closed_days'),''),coalesce(btrim(p_profile->>'description'),''),coalesce((p_profile->>'map_enabled')::boolean,false)) ON CONFLICT(store_id) DO UPDATE SET address=excluded.address,phone=excluded.phone,business_hours=excluded.business_hours,closed_days=excluded.closed_days,description=excluded.description,map_enabled=excluded.map_enabled; RETURN true; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.seed_all_permissions()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE n bigint:=0; BEGIN n:=n+bees_port_trial_1130.seed_legacy_permissions(); n:=n+bees_port_trial_1130.seed_basic_permissions(); n:=n+bees_port_trial_1130.seed_card_management_permissions(); n:=n+bees_port_trial_1130.seed_remaining_permissions(); RETURN n; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.seed_basic_permissions()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE n bigint; BEGIN INSERT INTO bees_port_trial_1130.staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,k,true FROM bees_port_trial_1130.staff_profiles a CROSS JOIN unnest(ARRAY['card.read','point.visit.award','checkout.execute']) k WHERE a.active AND a.retired_at IS NULL AND a.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING; GET DIAGNOSTICS n=ROW_COUNT; RETURN n; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.seed_card_management_permissions()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE n bigint; BEGIN INSERT INTO bees_port_trial_1130.staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,k,true FROM bees_port_trial_1130.staff_profiles a JOIN bees_port_trial_1130.stores st ON st.id=a.default_store_id AND st.active CROSS JOIN unnest(ARRAY['card.memo.write','card.manage']) k WHERE a.active AND a.retired_at IS NULL AND a.role='store_admin' ON CONFLICT(staff_id,permission) DO NOTHING; GET DIAGNOSTICS n=ROW_COUNT; RETURN n; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.seed_legacy_permissions()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE n bigint; BEGIN INSERT INTO bees_port_trial_1130.staff_permission_overrides(staff_id,permission,enabled) SELECT sp.id,v.permission,v.enabled FROM bees_port_trial_1130.staff_profiles sp CROSS JOIN LATERAL (VALUES ('point.encounter.award',sp.encounter_points_enabled),('card.issue',CASE WHEN sp.role='store_admin' THEN NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.card_activation_admin_denials d WHERE d.staff_id=sp.id) WHEN sp.role='staff' THEN EXISTS(SELECT 1 FROM bees_port_trial_1130.card_activation_grants g WHERE g.staff_id=sp.id AND g.store_id=sp.default_store_id) ELSE false END)) v(permission,enabled) WHERE sp.active AND sp.retired_at IS NULL AND sp.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING; GET DIAGNOSTICS n=ROW_COUNT; RETURN n; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.seed_managed_stores()
 RETURNS integer
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE n integer; BEGIN INSERT INTO bees_port_trial_1130.migration_markers(name) VALUES('initial_managed_stores') ON CONFLICT DO NOTHING; IF NOT FOUND THEN RETURN 0; END IF; INSERT INTO bees_port_trial_1130.bees_store_management_grants(staff_id,store_id) SELECT p.id,p.default_store_id FROM bees_port_trial_1130.staff_profiles p JOIN bees_port_trial_1130.stores t ON t.id=p.default_store_id WHERE p.role='store_admin' AND p.active AND p.retired_at IS NULL AND t.active ON CONFLICT DO NOTHING; GET DIAGNOSTICS n=ROW_COUNT; RETURN n; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.seed_remaining_permissions()
 RETURNS bigint
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ DECLARE n bigint; BEGIN INSERT INTO bees_port_trial_1130.staff_permission_overrides(staff_id,permission,enabled) SELECT a.id,v.k,(v.k='card.memo.read' AND a.role='store_admin' AND EXISTS(SELECT 1 FROM bees_port_trial_1130.stores st WHERE st.id=a.default_store_id AND st.active)) FROM bees_port_trial_1130.staff_profiles a CROSS JOIN unnest(ARRAY['card.memo.read','store.manage','staff.manage','staff.permission.grant']) v(k) WHERE a.active AND a.retired_at IS NULL AND a.role IN ('staff','store_admin') ON CONFLICT(staff_id,permission) DO NOTHING; GET DIAGNOSTICS n=ROW_COUNT; RETURN n; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.set_legacy_permission(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF p_permission IS NULL OR p_permission NOT IN ('card_registration','encounter_points') THEN RAISE EXCEPTION 'invalid legacy permission' USING ERRCODE='22023'; END IF; RETURN bees_port_trial_1130.set_permission(p_staff_id,CASE p_permission WHEN 'card_registration' THEN 'card.issue' ELSE 'point.encounter.award' END,p_enabled); END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.set_managed_store(p_staff_id uuid, p_store_id uuid, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
BEGIN
IF p_staff_id IS NULL OR p_store_id IS NULL OR p_enabled IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true OR NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
IF p_enabled THEN
IF NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role='store_admin' AND active AND retired_at IS NULL) THEN RAISE EXCEPTION 'invalid target' USING ERRCODE='42501'; END IF;
PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id AND active FOR SHARE;
IF NOT FOUND THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF;
INSERT INTO bees_port_trial_1130.bees_store_management_grants VALUES(p_staff_id,p_store_id) ON CONFLICT DO NOTHING;
ELSE DELETE FROM bees_port_trial_1130.bees_store_management_grants WHERE staff_id=p_staff_id AND store_id=p_store_id;
END IF; RETURN true; END; $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.set_permission(p_staff_id uuid, p_permission text, p_enabled boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN
IF p_staff_id IS NULL OR p_enabled IS NULL OR p_permission IS NULL OR p_permission NOT IN ('card.read','point.visit.award','point.encounter.award','checkout.execute','card.memo.read','card.memo.write','card.issue','card.manage','store.manage','staff.manage','staff.permission.grant') THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF;
IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id IN(auth.uid(),p_staff_id) ORDER BY id FOR NO KEY UPDATE;
PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=(SELECT default_store_id FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id) FOR SHARE;
IF bees_port_trial_1130.can_delegate(p_staff_id,p_permission) IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF;
INSERT INTO bees_port_trial_1130.staff_permission_overrides VALUES(p_staff_id,p_permission,p_enabled) ON CONFLICT(staff_id,permission) DO UPDATE SET enabled=excluded.enabled;
IF p_permission='point.encounter.award' THEN UPDATE bees_port_trial_1130.staff_profiles SET encounter_points_enabled=p_enabled WHERE id=p_staff_id; END IF; IF p_permission='card.issue' THEN IF EXISTS(SELECT 1 FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND role='staff') THEN IF p_enabled THEN INSERT INTO bees_port_trial_1130.card_activation_grants(staff_id,store_id,granted_by) SELECT id,default_store_id,auth.uid() FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id AND EXISTS(SELECT 1 FROM bees_port_trial_1130.stores WHERE id=default_store_id AND active) ON CONFLICT DO NOTHING; IF NOT FOUND AND NOT EXISTS(SELECT 1 FROM bees_port_trial_1130.card_activation_grants g JOIN bees_port_trial_1130.staff_profiles sp ON sp.id=g.staff_id AND sp.default_store_id=g.store_id JOIN bees_port_trial_1130.stores st ON st.id=g.store_id AND st.active WHERE g.staff_id=p_staff_id) THEN RAISE EXCEPTION 'invalid store' USING ERRCODE='42501'; END IF; ELSE DELETE FROM bees_port_trial_1130.card_activation_grants WHERE staff_id=p_staff_id AND store_id=(SELECT default_store_id FROM bees_port_trial_1130.staff_profiles WHERE id=p_staff_id); END IF; ELSIF p_enabled THEN DELETE FROM bees_port_trial_1130.card_activation_admin_denials WHERE staff_id=p_staff_id; ELSE INSERT INTO bees_port_trial_1130.card_activation_admin_denials VALUES(p_staff_id) ON CONFLICT DO NOTHING; END IF; END IF; RETURN true; END $function$
;

CREATE OR REPLACE FUNCTION bees_port_trial_1130.set_store_active(p_store_id uuid, p_active boolean)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$ BEGIN IF p_store_id IS NULL OR p_active IS NULL THEN RAISE EXCEPTION 'invalid input' USING ERRCODE='22023'; END IF; PERFORM 1 FROM bees_port_trial_1130.staff_profiles WHERE id=auth.uid() AND role='super_admin' AND active AND retired_at IS NULL FOR SHARE; IF NOT FOUND OR bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF; PERFORM 1 FROM bees_port_trial_1130.stores WHERE id=p_store_id FOR UPDATE; IF NOT FOUND THEN RAISE EXCEPTION 'unknown store' USING ERRCODE='22023'; END IF; IF bees_port_trial_1130.is_current_staff() IS DISTINCT FROM true THEN RAISE EXCEPTION 'forbidden' USING ERRCODE='42501'; END IF; UPDATE bees_port_trial_1130.stores SET active=p_active WHERE id=p_store_id; RETURN true; END $function$
;
