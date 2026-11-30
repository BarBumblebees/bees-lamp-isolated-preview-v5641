# PORT1130 再開点 — 2026-11-30
最優先: 新しいAndroid画面の実機結果を確認する。旧P10の155件や8サイクル、今回の完了した実HTTP試験は繰り返さない。

## 現在の状態
- 検証済み（対象限定）: 本番構造の単一profileに対する発行26 / 管理40 / Storage後半7 / 業務49 / ポスター11の番号付き実HTTP判定。準備・再取得を含み、133種類の独立機能という意味ではない。別途、Storage実upload5判定、会計同時実行、解除先行のロック待ち観測、永続データ不変条件、UI transport/syntax検証を保存。
- 検証済み: 新HTML5件/JS8件は公開HTTP200・保存内容一致。PORT1130_PUBLISHED_UI_20261130.json。
- 実行済み・未検証（Android）: 新管理画面、上部選択欄の幅、移植先の管理店舗一覧・チェック保存を実機で確認する。旧画面の表示合格を新transport全体の合格へ流用しない。
- 未着手/未確認: 現行本番スタッフ画面の元コード照合と最終結合、一般画面の業務ボタン/メモ非表示の統合、全SQL適用順/復旧SQLの統合と復旧実行試験、正式本番候補ZIP/復旧ZIP。Zipは未作成。
- 阻害中（シェル）: 実行環境unavailable。GitHub/Supabaseは使えたため実実装・HTTP検証・保存を完了した。環境不在を理由に同じ調査だけへ戻らない。

## Android操作
URL: https://barbumblebees.github.io/bees-lamp-isolated-preview-v5641/permission-isolated-authfix/permission-port1130.html
既存の隔離用アカウント permission-admin-test@example.com と従来のパスワードを使う。既存Auth/パスワード/public profileは変更していない。
1. PORT1130 表示確認・店舗管理者を選択。
2. 店舗一覧を取得し、PORT1130 表示確認店Aへチェック。
3. 保存後の一覧と上部選択欄の画像を確認。
一般スタッフ/店舗管理者の旧P10表示切替全体を最初から再試験しない。

## 保持した表示データ
PORT1130_ANDROID_DISPLAY_FIXTURE_20261130.json が正本。
- 新Authアカウント0。表示専用profile2件にはAuthユーザーなし。
- 既存隔離最高管理責任者のID69fa6111-a079-456b-8e99-0bbf146610c6を新port schemaの合成profileへ紐付けた。元Auth/public profileを削除・変更しない。
- 表示店舗2件、初期管理grant0。これらの行は実機確認まで保持。
- 表示終了後はPORT1130_ANDROID_DISPLAY_CLEANUP_AFTER_ACCEPTANCE.sqlを確認する。Authユーザー削除を含めない。

## 後処理完了
今回新設した実認証5アカウント、セッション、会員・カード・取引・店舗3件・Storage画像3件を限定削除。新ユーザー/セッション/公開profile/試験キー行0を取得。既存36テーブル件数・全行fingerprintは表示データ追加前に開始時と全件一致。PORT1130_WORK_CLEANUP_RESULTS_20261130.json。
その後に表示データを別途追加したため、現在の全件数を表示追加前の0件と同一と報告しない。
一時Edge port-fixture-e35895e1e9は410のみ・verify_jwt=true。リソース自体は残る。今回のwork probe9関数はanon/authenticated/service_roleのEXECUTE全false、ownerのみ。http拡張0。以前削除したa36cddedの再探索/再削除は禁止。

## 正本と注意
- 最新構造: PORT1130_LATEST_SCHEMA_FUNCTIONS_20261130.json（201関数/19表/8trigger。旧prototype trigger2件も残る）。本番向けtriggerの役職/無効化枝の独立証明と混同しない。既済の単体試験を無条件で反復しない。
- 最新本番構造復旧metadata: PRODUCTION_TARGET_STRUCTURE_PRIVILEGES_20261130.json。各旧関数定義・owner/ACLはPRODUCTION_*_RECOVERY_20261130.json群。まだ統合した実行可能な完全復旧SQLではない。
- 実行した管理SQLはport1130-management-functions-ISOLATED.sql。旧port1130-management-ISOLATED.sqlは確認期限切れの未適用案で、そのまま再適用しない。
- 業務SQLはPORT1130_BUSINESS_INSTALL_MODULES_20261130.jsonの12モジュールを全実行済み。DB run=port1130-work-business-installのマーカーで確認できる。再適用不要。
- port1130-rpc-map.jsは隔離origin/RPCと表示fixtureを固定する試験専用。これを本番へそのまま移すことは禁止。本番画面結合時に正式transportを別途作り、既存ログイン維持/受付ID保護/営業ランプを保持する。
- 本番の直接process_checkoutはauthenticated/anon EXECUTEなし。旧サービス用1pt/100円経路を一般画面へ開放しない。
- 会計の完了済みID再送/本人結果取得は権限解除後も保持、新規会計は拒否という実測済み仕様。これを不用意に先頭の権限拒否へ変えて二重会計復旧を壊さない。
- 本番変更・追加課金なし。本番承認を求める段階ではない。
