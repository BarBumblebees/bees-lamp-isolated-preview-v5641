# P10 isolated live test ledger
- New/legacy sync: card.issue grant/revoke and point.encounter.award grant/revoke: four passes (UI and DB).
- SQL denial checks: 11 categories provisionally rejected; individual authorization not established because current session was missing. Do not count as final passes.
- Authenticated HTTP card.read denial: PASS. Screenshot 1000010828.png shows HTTP 403, SQLSTATE 42501, permission denied: card.read. Probe calls actual trial staff_card_details_v3 with fixed nonexistent token. Earlier internal function EXECUTE denial was a test harness defect, corrected without widening grants.
- Pending: card.read allow and revoke after grant, other authenticated business checks, cleanup, release candidate. No production changes.

- Authenticated card.read grant: PASS, HTTP 200 allowed (1000010831.png), DB override true. Revocation: PASS, HTTP 403/42501 card.read (1000010832.png), DB override false. Same browser login retained. Fixed nonexistent card token; not physical NFC or member retrieval validation. Card.read authorization cycle complete; do not repeat.
