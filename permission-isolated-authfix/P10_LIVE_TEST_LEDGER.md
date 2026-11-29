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


## 2026-11-30 作業停止・未実行報告の再発防止（必須運用）
- 観測された直接原因：継続指示後に必要なツール呼び出しを行わず回答を終了する事象が反復。DB/GitHub障害を示す証拠なし。システム内部の根本原因は未特定。
- 継続指示時は台帳の最初の未完工程を選び、対象・隔離環境を確認して実行する。計画のみで終了しない。
- 工程状態は未着手／実行済・未検証／検証済／阻害中に区別。ツール結果、対象、検証結果、必要ならコミットIDを記録する。実行証拠なしの完了禁止。
- 失敗時はエラー原文を取得し、接続・取得・変更・保存・検証を分離。原因に対応する変更後に再試行。同一条件の無意味な反復禁止。必要なら別手段を選択する。
- ツール未呼び出しはDB障害と扱わない。実行可能ならその場で呼び出す。真の阻害時のみ不足条件とユーザーに必要な操作を明記する。
- 本番変更・追加課金・完了済み試験の反復は禁止。ユーザー操作不要の途中報告は省略する。
- 次の再開点：複数店舗チェックボックスを隔離試験画面へ組み込む。部品 store-management-ui.js 保存済 (80947c20187cb3f376cfedcee4dbea49089fd162)、RPC許可リスト修正済 (5ab606cca1b530508452dd82d54fbe5d8fcb5de8)。画面組み込み・動作試験・管理系権限の残工程は未完了。
- 本ルールは運用上の再発防止策であり、モデル内部の挙動を強制する技術的修正ではない。次回以降の実行証拠で有効性を評価する。

## 再発防止改訂2 — 実行漏れの再発調査
- 旧ルール登録後にもツール未呼び出しで終了する事象が再発。旧対策は有効性未達。
- 今回のGitHub取得4件成功。接続・取得権限は今回正常。過去の未呼び出しの内部原因はログ・実行制御へのアクセスがないため未特定。
- 台帳の再開点が実装済み状態と不一致だった。組み込み保存済み: 接続JS commit 2f416b0b8c707e1359b6169a3ad2418e9ce5f526、HTML commit 2415db1bc4a647dce82ec982a85a03cb750a25a1。実機試験未実施。
- 継続指示は説明より実行を先行。各ターンで実行結果を確認し、変更と台帳更新を同じ作業単位で扱う。結果なしの報告は作業進捗と数えない。
- 次の未完工程：管理対象店舗UIの表示条件（最高管理責任者・対象店舗管理者）、保存中の対象切替、RPC結果の契約を検証し必要な修正を行う。その後隔離認証試験。既済8権限試験は反復禁止。
- 強制的な回答終了ゲートやモデル内部修正は未実装・権限なし。運用改善の効果は以後の実行記録で評価し、再発時は具体的な実行漏れとして記録する。
