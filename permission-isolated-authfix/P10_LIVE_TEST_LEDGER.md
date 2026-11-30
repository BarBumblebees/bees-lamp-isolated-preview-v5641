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

## 2026-11-30 Work 引継ぎ実行 — 管理対象店舗表示と保存制御
- 基準: branch `nfc-dedicated-v5-isolated-preview`, head `e25ba7759f1737d2bc9f440a02b894ea9fa06b93`。最新台帳・主要7ファイルと照合。既済8権限の認可試験は再実行していない。
- **検証済み**: 管理対象店舗欄を初期非表示とし、ログイン中 actor.role=super_admin かつ target.role=store_admin の場合だけ表示。役職取得失敗時・再取得中は消去・非表示。既存 PermissionClient の取得結果をUIのcontext経由で共有し、追加の役職RPCは発行しない。
- **検証済み**: 店舗一覧取得・保存中は対象スタッフ、再読込、権限チェック、店舗一覧ボタンをロック。二重保存を抑止。保存成功後に一覧再取得。保存結果不明時は元チェックに戻し、チェックを無効のまま再取得を案内。取得失敗時は編集可能な一覧を残さない。
- **検証済み（RPCモックによるDOM結合）**: `tests/p10-store-scope.cjs` 16件成功。4 actor状態×3 target役職、役職取得失敗、一覧チェック初期状態、保存中の対象変更・二重送信防止・再取得、通信失敗時のチェック復元と再送防止。実認証・実DB更新の合格とは区別する。
- **検証済み（定義読取のみ）**: 隔離DB `sjwitcwhjtznextxswbm` の一覧/更新RPCは双方のprofileを照合し、操作主super_admin、対象store_admin、有効・非退職を要求。更新は自己対象拒否。can_manage_store_scope_v1 はstaff所属店舗とstore_admin明示grantを分離し、双方の役職・所属の一致と在籍状態を要求。store_management_grantsはRLS有効、anon/authenticatedのテーブル直接DML権限なし。直接RPC拒否の実認証試験は未実施。
- **未着手**: 降格/無効化で古いgrantを削除する対策。現定義は降格/無効中は利用拒否するが、後日の再昇格/再有効化で以前のgrantが復活し得る。新仕様の合格にしない。
- **未着手**: 複数店舗の権限委譲。public.bees_permission_staff_list_v1 / bees_permission_set_v1 と旧staff_work_permission_scopeにはdefault_store_idによる単一店舗条件が残存。staff情報管理もsuper_admin条件が残存。変更対象として確定、既存合格扱い不可。
- **阻害中（実認証試験）**: 実行環境に試験アカウントのパスワード/利用可能な実認証セッションを確認できていない。認証偽装・パスワード変更・既存アカウント上書きはしていない。管理対象店舗の実DB取得・付与・解除・複数店舗保存・直接RPC拒否は未検証。
- DB処理実行結果: 関数定義とACLのSELECT取得成功。DB変更なし、試験データ作成なし、後処理対象なし。本番プロジェクトへの接続・変更なし。
- 復旧: この変更直前のcommit `e25ba7759f1737d2bc9f440a02b894ea9fa06b93` の対象4ファイルを復元。営業ランプ変更なし。
- 次手順: 隔離試験ページで最高管理責任者としてログインし、対象store_adminが一覧にあるかを確認。実認証が確保でき次第、未検証項目だけを実施。委譲・残存権限対策完了前の本番反映候補作成/承認依頼は保留。
- 保存: 本変更と本台帳を同じgit commitに記録（commit IDはgit履歴参照）。ZIPは未作成。未検証を本番候補として配布しない。
