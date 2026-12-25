# Grill: Cloud指示ゲート用ブランチの命名例外
Date: 2026-08-27

## Intent
既存の`codex`ブランチを保護したまま、Codex CloudのAGENTS.md遵守ゲート設定を専用ブランチで継続する。

## Constraints
- Gitのref競合により、既存の`codex`ブランチと`codex/cloud-instruction-guard`は同時に作成できない。
- 既存のローカル`codex`ブランチとリモート`origin/codex`ブランチは、名前変更も削除もしない。
- mainへのPush、PR作成、マージは行わない。

## Key decisions
- Decision: 専用ブランチ名を`codex-cloud-instruction-guard`へ変更する。Reason: 既存の`codex` refを維持したままGitのref競合を回避するため。Alternative considered: `codex`の名前変更または削除、`codex/cloud-instruction-guard`の強行は不採用。
- Decision: この命名は一回限りの例外とし、既存の`codex/*`運用ルール自体は変更しない。Reason: 今回の既存ref構成だけに起因する例外だから。Alternative considered: 全プロジェクトのブランチ命名規則変更は不採用。
- Decision: 既に承認された今回限りのPush許可を、`codex-cloud-instruction-guard`への1回だけのPush許可として移す。Reason: Cloud読取専用taskから設定コミットを参照可能にするため。Alternative considered: 継続Push許可、`codex`またはmainへのPushは不採用。

## Surfaced assumptions
- 命名例外とPush許可は`progress.md`へ記録する。
- Cloud実測後に結果コミットが必要でも、追加Pushは行わない。再Pushが必要なら新たな承認を得る。

## Out of scope
- 既存ブランチの整理、削除、改名。
- 共通の`codex/*`命名規則の変更。
- mainへの反映とPR作成。
