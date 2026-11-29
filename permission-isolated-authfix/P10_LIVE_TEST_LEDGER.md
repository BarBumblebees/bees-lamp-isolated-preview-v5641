# P10 isolated live test ledger
- New/legacy sync: card.issue grant/revoke and point.encounter.award grant/revoke: four passes (UI and DB).
- SQL denial checks: 11 categories provisionally rejected; individual authorization not established because current session was missing. Do not count as final passes.
- Authenticated HTTP card.read denial: PASS. Screenshot 1000010828.png shows HTTP 403, SQLSTATE 42501, permission denied: card.read. Probe calls actual trial staff_card_details_v3 with fixed nonexistent token. Earlier internal function EXECUTE denial was a test harness defect, corrected without widening grants.
- Pending: card.read allow and revoke after grant, other authenticated business checks, cleanup, release candidate. No production changes.

- Authenticated card.read grant: PASS, HTTP 200 allowed (1000010831.png), DB override true. Revocation: PASS, HTTP 403/42501 card.read (1000010832.png), DB override false. Same browser login retained. Fixed nonexistent card token; not physical NFC or member retrieval validation. Card.read authorization cycle complete; do not repeat.

- Batch page display verified (1000010833.png). Authenticated batch HTTP 200, nine actual RPC denials SQLSTATE 42501 verified (1000010834.png, 1000010835.png): visit, encounter, checkout, issue, manage, memo write, store manage, staff manage, upward delegation. Upward delegation denial is not independent proof of grant permission. Memo HTTP 403 because card.read prerequisite absent; memo-specific test pending. Grant/revoke tests pending. Synthetic memo fixture IDs a1000000-0000-4000-8000-000000000001 (member), a1000000-0000-4000-8000-000000000002 (card); cleanup pending. No production changes.

- Memo-specific denial PASS (1000010838.png): authenticated HTTP 200, fixture_found=true, memo_present=false, memo_matches=false with card.read enabled. Memo grant and revoke pending.

- Memo grant PASS (1000010842.png): HTTP 200, fixture_found=true, memo_present=true, memo_matches=true. UI label is カードメモ照会. Memo revocation pending.

- Memo revoke PASS (1000010843.png): HTTP 200, fixture_found=true, memo_present=false, memo_matches=false. Memo permission denial/grant/revoke cycle complete; do not repeat. Other grant/revoke checks and fixture cleanup remain pending. No production changes.

- Six business permission grant gate checks PASS (1000010845.png, 1000010846.png), batch HTTP 200: issue P0001 invalid NFC; manage 42501 target missing; memo write 42501 target missing; checkout P0001 invalid data; visit P0001 invalid store point settings; encounter 22023 invalid card. These are authorization gate passes, not successful business mutations. Revocation pending. Management permissions remain denied. No production changes.

- Six business permission revocation checks PASS (1000010847.png, 1000010848.png): batch HTTP 200, all six returned their permission-denial SQLSTATE 42501 messages. Eight permission categories (including card.read and card.memo.read) have completed authenticated denial/grant/revoke gate cycles; do not repeat. Remaining: management three categories, role constraints, cleanup and release integration. Gate checks do not establish successful business mutations. No production changes.

- Management role restriction PASS (1000010849.png, 1000010850.png): batch HTTP 200; staff.manage and store.manage passed individual gates but rejected with super-admin role requirement (42501); upward delegation remained denied (42501). Independent delegation grant/revoke for store_admin to subordinate remains pending; management override cleanup pending. No production changes.

- User-approved requirement revision: business and management feature permissions configurable for both store_admin and staff; general staff must never grant/revoke permissions for others, including indirect privilege escalation through staff management. Store_admin delegation remains explicitly permission-controlled, subordinate-only and bounded by own permissions. Existing super-admin-only gates for store/staff management are now revision targets, not acceptance passes for revised requirements. Preserve eight completed gate cycles; test changed paths only. Proposed assigned-store scope retained pending detailed implementation review. No production changes.
