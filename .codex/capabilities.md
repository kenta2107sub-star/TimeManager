# スキル・Codex機能一覧

## モデルとカスタムエージェント

| エージェント | モデル | 主な担当 |
|---|---|---|
| `mock-builder` / `implementer` / `debugger` / `code-reviewer` / `security-reviewer` | `gpt-6.2-sol`・high | 複雑な生成、実装、原因分析、レビュー |
| `researcher` / `design-writer` / `detailed-designer` | `gpt-6.2-sol`・high | 調査、設計書作成、詳細設計 |
| `consistency-checker` / `tester` / `deployer` | `gpt-6.2-sol`・high | 整合性確認、テスト、承認済みデプロイ |

定義は `.codex/agents/*.toml` に置く。
メインは `gpt-6.2-astra`、既定サブエージェントは `gpt-6.2-sol` を使い、どちらも推論工数は `high` とする。
実際の使用モデルはタスク開始時に確認し、設定値だけで切り替え済みとは判断しない。

## フェーズ別の必須スキル

| スキル | 用途 | 使用時期 |
|---|---|---|
| `requirements-writer` | 要件定義書 | Phase 2 |
| `architecture-writer` | アーキテクチャ設計書 | Phase 2 |
| `setup-writer` | セットアップガイド | Phase 2 |
| `business-writer` | ビジネス・運用文書 | Phase 2 |
| `basic-design-writer` | 基本設計書 | Phase 2 |
| `mock-frontend-design` | UIモック | Phase 3〜4 |
| `detailed-design-writer` | 詳細設計書 | Phase 5 |
| `consistency-checker` | 設計書とモックの整合性 | Phase 6 |
| `implementation-runner` | 本実装 | Phase 7 Step A |
| `testing-runner` | 総合テスト | Phase 7 Step B |
| `debug-runner` | 修正前の原因確認・バグ調査と修正 | Phase 7 Step C |
| `code-reviewer` | コードレビュー | Phase 7 Step D |
| `deployment-runner` | サーバーデプロイ | Phase 8 |
| `readme-writer` → `humanizer-ja` | README 作成・更新 | Phase 8、運用中の更新時 |

## Codex Security

| 機能 | 用途 | 使用時期 |
|---|---|---|
| Codex Security Plugin | 脅威モデル、到達可能な攻撃経路、検証根拠、修正案を含む深いセキュリティレビュー | Phase 7 Step F、運用中のセキュリティトリガー該当時 |

Codex Security は `security-and-hardening` スキルや `code-reviewer` の代替ではない。
通常テストとコードレビューを通過した後の独立したセキュリティゲートとして使用する。
了承済みの環境制約による`LIMITED`でレビューを先行する場合は、`.codex/flow.md`「Phase 7 Step C」に従う。

Plugin はプロジェクトローカルのスキルやカスタムエージェントではない。
Phase 0 と各 Step F で対象への利用可否を確認する。利用できない場合は
`security-reviewer` と `security-and-hardening` を使う強化代替レビューへ切り替える。
検出範囲の違いを記録し、`.codex/flow.md` Step F〜G の条件を満たせば Phase 8 に進める。

## 横断スキル

| スキル | 使用条件 |
|---|---|
| `pre-implementation-check` | 新機能、新アプローチ、外部API、OS制約を扱う前 |
| `refactoring-runner` | 動作を保つ構造改善、コードの複雑さのレビューと簡素化案 |
| `security-and-hardening` | 認証、入力、秘密情報、外部連携を扱うとき |
| `performance-optimization` | 計測でボトルネックを確認した後 |
| `ci-cd-and-automation` | CI/CDを構築・変更するとき |
| `observability-and-instrumentation` | 本番ログ、メトリクス、アラートを整備するとき |
| `ui-ux-pro-max` | UIの全体方針、具体的な見た目・操作・アクセシビリティを判断するとき |
| `swiftui-pro` | SwiftUIの状態管理・画面遷移・アクセシビリティ・API互換性・描画性能等に関わる実装や修正の対象限定確認 |
| `imagegen` | 写真、イラスト、テクスチャ等のビットマップ素材が必要なとき |

### SwiftUIとUI設計の使い分け

- [UI/UX Pro Max](https://github.com/nextlevelbuilder/ui-ux-pro-max-skill)：新規画面や全体の方向決めは `--design-system`、局所的な課題は `--domain`、実装固有の相談は確認済みの `--stack swiftui` 等を使う。小修正で既存方針を作り直さず、構成が不明なら根拠なくWeb系に振らない。検索結果は提案として扱い、製品やプラットフォームとの適合を確かめてから採用する。
- [SwiftUI Pro](https://github.com/twostraws/SwiftUI-Agent-Skill)：利用可能なら正式レビュー前に変更の範囲だけ確認し、必要な参照資料だけ読む。対応OS・XcodeのSDK・プロジェクトのSwiftモードに合う提案を採用し、最低対応OSやSwiftモードを無断で上げない。依頼外の最新化は提案に留める。利用不可ならAppleの資料・既存実装で確認し、スキルを実行したとは扱わない。
- このプロジェクトでは、iOS 16.2を対象に含む間は、iOS 17以降のObservationを既存の状態管理へ無条件に置き換えない。Widget・Live Activity・Screen Time等は変更対象のターゲットで確認する。

## 調査・ドキュメント確認

- 外部サービスの仕様・料金・制限は、Web検索で公式情報を確認する
- OpenAI・Codex の仕様は `openai-docs` を使う
- ライブラリとSDKは公式ドキュメントを優先する
- 技術的実現可能性は `pre-implementation-check` で最小検証する

## Codex Cloud

- Cloud environmentの仕様確認には`openai-docs`を使い、公式文書を毎回確認する
- サインイン済みのCloud設定画面を操作できる場合は、アプリ内ブラウザを使う
- `.codex/cloud-setup.md`へ設定意図と実測結果を記録し、秘密値は保存しない
- UIの設定保存とCloud taskの実行検証を分け、task内の実測値を最終証拠にする

## 実行可能成果物の表示・検証

- ユーザー提示前は `.codex/flow.md` の「ユーザー提示前の事前検証ゲート」を必ず実施する
- Web UIはアプリ内ブラウザで開き、実操作、375pxとデスクトップ幅、スクリーンショットを確認する
- モバイル・ネイティブUIは、現在のPCで利用可能かつ公式対応するプレビュー、
  エミュレータ、シミュレータ、実機の順で最も適切な環境を使う
- API・Webhook・Botは隔離したテスト環境、CLIはクリーンなシェルと一時ディレクトリで確認する
- Build iOS Apps / XcodeBuildMCP はOS・Xcodeの公式要件を満たす場合だけ使い、固定要件にしない
- 静的なコード確認だけで実行確認を代替した場合は `PASS` にせず、理由と未検証範囲を記録する
- 会話内の図解が理解を明確にする場合だけ `visualize` を使う

## スキルの配置

Codex公式のリポジトリローカル配置は `.agents/skills/{スキル名}/SKILL.md`。
ユーザー共通スキルは `$HOME/.agents/skills/{スキル名}/SKILL.md` を基本とする。

この環境では `$CODEX_HOME/skills/{スキル名}/SKILL.md` に導入済みのスキルも読み込まれる。
新規プロジェクト固有のスキルだけを `.agents/skills/` に置き、共通スキルを複製しない。
