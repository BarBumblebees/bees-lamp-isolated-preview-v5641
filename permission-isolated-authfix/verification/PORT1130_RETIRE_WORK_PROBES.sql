-- Retire only work probes created in this run. Owner retains reproducibility; ordinary API roles cannot execute.
REVOKE ALL ON FUNCTION public.bees_port_1130_work_business_state() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_cleanup() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_evidence() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_gate_state() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_hold_profile(uuid,integer) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_profiles() FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_seed_balance(uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_set_card_store(uuid,uuid) FROM PUBLIC,anon,authenticated,service_role;
REVOKE ALL ON FUNCTION public.bees_port_1130_work_set_permission(uuid,text,boolean) FROM PUBLIC,anon,authenticated,service_role;
