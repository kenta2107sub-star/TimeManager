# TimeManagerのCodex運用ファイル

このディレクトリは、既存のTimeManagerをCodexで継続開発するためのプロジェクト設定です。

- `config.toml`：モデルとカスタムエージェントの設定
- `agents/`：工程別カスタムエージェント
- `hooks.json` / `hooks/`：`progress.md`とREADMEの更新漏れ防止
- `flow.md`：Phase 0〜8と運用フェーズの手順
- `capabilities.md`：利用するスキルとCodex機能
- `quality-rules.md`：品質・セキュリティ規則
- `cloud-setup.md`：TimeManager用のCodex Cloud手順

## 作業の再開

1. リポジトリ直下の`progress.md`を読む
2. 現在のフェーズ、未回答事項、次のアクションを確認する
3. `.codex/flow.md`は必要なフェーズだけ読む
4. `git status --short --branch`で既存変更を保護する

`/start`は既存の進捗から再開するためのキーワードです。
Phase 0や未着手状態へリセットしません。

このリポジトリはGitHubの`origin`へ接続済みです。
`main`へのPushは、ユーザーの明示承認後にだけ実行します。

## TimeManagerの検証境界

TimeManagerはSwiftUI製のiOSアプリです。
製品ビルドとXCTestはmacOS、Xcode、iOS Simulatorを使ってローカルで確認します。
Screen Time、Live Activity、Sign in with Appleの最終確認には実機が必要です。

Codex Cloudでは、`AGENTS.md`と`progress.md`の読取、構造確認、差分確認を行います。
CloudだけでiOS製品のビルド・XCTest・実機機能を検証済みとは扱いません。

## Git管理

`AGENTS.md`、`progress.md`、`.codex/`はGit管理します。
`GoogleService-Info.plist`、`.env`、認証情報、秘密鍵、一時レポート、
`.codex/eval/results/`はGitへ含めません。

README更新トリガーとコミット時の品質ゲートは、
`.codex/flow.md`と`.codex/hooks/readme-drift-check.py`に従います。

## Codex Cloud

対象リポジトリ固有の設定意図は`.codex/cloud-setup.md`を正とします。
この文書を追加しただけでは、GitHubアクセス、Cloud environment、Secrets、
smoke taskは設定されません。

Cloud environmentを保存する操作はユーザー承認後に行います。
設定画面の値とCloud task内の実測値は分けて記録します。
