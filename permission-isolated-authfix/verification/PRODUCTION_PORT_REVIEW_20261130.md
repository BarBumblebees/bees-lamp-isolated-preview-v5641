# Production port review — 2026-11-30

Status: review completed for the selected RPC signatures and table columns; production port implementation and validation remain incomplete. No production mutations.

## Retrieved evidence
- Production project cuoruflxfyubjpboqprb: SELECT on pg_proc/pg_namespace/pg_class/information_schema only. No business RPC invocation, migration, data write, or paid operation.
- Isolated project sjwitcwhjtznextxswbm: selected RPC signatures and columns retrieved.
- Exact definitions of eight selected production functions captured in PRODUCTION_FUNCTIONS_READONLY_20261130.sql. Capture commit ea1a6a952c5841c52cfae154c2659fefa55b9438. This is not a complete rollback package: ACL, owner, triggers, policies, and dependencies still need capture.

## Confirmed mapping
| Area | Isolated implementation | Production |
| --- | --- | --- |
| Staff security | public + trial profiles, consistency checks | public.staff_profiles with names and encounter flag in the same row |
| Store base | trial.stores | public.stores |
| Store metadata | trial.store_profiles | private.store_profiles |
| Store links | trial.store_links | private.store_links |
| Events | trial.store_upcoming_events | private.store_upcoming_events |
| Store scope grants | trial.store_management_grants | no relation named store_management_grants found |
| New feature overrides | private.bees_staff_permission_overrides | no relation with this name found |
| New UI RPC | bees_permission_* and bees_p10_trial_* | none matched the inventory |
| Existing staff access | trial implementation | public.admin_update_staff_access and v2 / retire_staff_v1 wrappers |

The preview adapter pins the isolated origin and publishable key and remaps staff list/set to trial synchronization RPC. Replacing the URL alone cannot produce a working production candidate.

## Confirmed policy differences
- Production private.staff_work_permission_scope returns one default_store_id for store_admin. It does not implement the tested explicit multi-store grant design.
- Production private.set_staff_work_permission_v1 accepts card_registration / encounter_points and calls legacy permissions. Preserve synchronization with these existing fields and APIs.
- Production public.admin_save_store_profile and admin_save_store_upcoming_event still call can_manage_store_directory and report super-admin-only access. Revised store.manage permission needs production-specific authorization.
- Production event saving validates poster existence in actual storage.objects. Isolated storage_objects fixtures are not production storage authorization evidence.
- Existing business-day session guard checks a genuine auth.sessions row, auth.uid and JWT session_id against the Asia/Tokyo 08:00 boundary. Preserve this behavior.
- Production staff_profiles has NOT NULL display_name and encounter_points_enabled; isolated public profile lacks these columns and trial profile keeps them. Do not copy the dual-profile writer into production verbatim.

## Required implementation and verification
1. Capture production helper definitions, grants, policies, triggers, constraints, and storage paths for only the changed permission flows.
2. Prepare a production-shaped isolated schema using structural definitions without copying customer or staff data. Implement single-profile authorization and private store-table mapping there.
3. Preserve public RPC compatibility. Add bounded multi-store delegation and lifecycle invalidation across legacy entry points, retaining session guard and storage checks.
4. Test only these new port differences with dedicated synthetic fixtures and genuine authentication; do not repeat the already completed isolated 155 assertions as if they validated this different port.
5. Build candidate/recovery files after the port verification. Keep production changes disabled pending explicit approval.

## Current blocker
Shell/artifact runtime unavailable: exec_command pwd returned "No usable execution environment is available". Connectors remain usable; the inventories and this capture were performed through them. ZIP generation/integrity checks were not performed. No candidate ZIP filename has been assigned and no production approval is being requested.
