# TimeManager Codex Cloudセットアップ

このファイルはCloud environmentへ自動適用される設定ファイルではない。
CodexのEnvironment settingsへ入力する内容と、初回確認手順を記録した説明書である。

## 1. 状態

- 手順作成済み
- GitHubアクセス：確認済み
- environment：既存のTimeManager environmentを使用。設定変更なし
- Cloud task：初回実測は`BLOCKED`、開始点ゲート修正版の再試験は`PASS`
- Cloud検証：2026-08-28に完了

## 2. 対象

| 項目 | 値 |
|---|---|
| リポジトリ | `kenta2107sub-star/TimeManager` |
| 既定ブランチ | `main` |
| クローン時の基準コミット | `183402930a6ed9ade67436702ca7d4ecff8c08e5` |
| Cloudで必要なコミット | `codex-cloud-instruction-guard`上の`e82691e2636615a322dd047a88a3fb8a79bc15af`。Push済み |

CloudはGitHub上のブランチまたはコミットをチェックアウトする。
初回smoke taskでは`bc3f5792f1baa79a26ac5387121e4f3f09ee5228`を選択し、
実際のHEADが同じSHAであることを確認した。

## 3. ランタイム

TimeManagerの製品ビルド環境は次のとおり。

- macOS 13.7.8
- Xcode 15.2 / Swift 5.9系ツールチェーン
- XcodeGen 2.45.4
- iOS deployment target 16.2
- Firebase iOS SDK 11.9.0（`project.yml`と`Package.resolved`で固定）

Codex Cloudの現行公式文書は、`universal`コンテナ、setup script、
PythonやNode.js等のversion pinを説明しているが、TimeManagerに必要な
macOS、Xcode、iOS Simulatorの提供は確認できない。

そのためCloudでは構造確認と差分確認だけを行い、製品ビルド、XCTest、
Screen Time、Live Activity、Sign in with Appleの検証結果には使わない。

## 4. Setup方式

`Manual`を選ぶ。

理由：Swift Package Managerの依存解決とiOSビルドはXcodeを前提とする。
Cloudで製品依存を導入したように見せず、必要ファイルと秘密情報の非混入だけを確認する。

## 5. Setup script

Environment settingsのsetup scriptへ次を貼り付ける。

```bash
set -euo pipefail

test -f AGENTS.md
test -f progress.md
test -f .codex/cloud-setup.md
test -f .codex/cloud-task-template.md
test -f .codex/flow.md
test -f project.yml
test -f TimeManager.xcodeproj/project.pbxproj
test -f TimeManager.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
test ! -e TimeManager/Resources/GoogleService-Info.plist
```

依存導入、`.env`生成、Firebase接続、Firestore migration、デプロイは行わない。

## 6. Maintenance script

なし。

Cloud側で製品依存を導入しないため、キャッシュ再開時に更新する対象がない。
`project.yml`または`Package.resolved`が変わった場合も、製品依存の解決はローカルXcodeで行う。

## 7. 環境変数

Cloud agentへ渡す環境変数はなし。

Bundle Identifier、Team ID、App Group IDはリポジトリの`project.yml`とentitlementsに定義済みで、
Cloudの構造確認に追加の環境変数は不要。

## 8. Secrets

Cloud setup用Secretsはなし。

次はCloudへ登録せず、agentへ渡さない。

- `GoogleService-Info.plist`
- Apple署名証明書、秘密鍵、provisioning profile
- Firebase CLIの認証情報
- App Check Debug Provider token
- Gemini APIまたは本番サービスの認証情報

## 9. Agent internet access

`Off`を推奨する。

構造確認とGit差分確認はネットワーク不要。
依存追加や公式仕様調査が必要な別タスクでは、そのタスクの対象domainだけを都度許可する。

## 10. 初回Cloud task

`.codex/cloud-task-template.md`を明示的に参照し、次のpromptを使う。
`<PUSH後の40桁SHA>`はtask作成時に実際の設定コミットSHAへ置き換える。

```text
`.codex/cloud-task-template.md`の強制ゲートと最終報告形式に従い、
このリポジトリを変更せずCodex Cloudのsmoke checkだけを実行してください。

タスク種別: read-only
期待する開始ブランチ: codex-cloud-instruction-guard
期待する開始コミットSHA: <PUSH後の40桁SHA>
作業範囲: 指示読込、開始点、Cloudランタイム、必須ファイル、Git差分の読取専用確認
完了条件: 下記の全確認に成功し、Git差分がなく、指定された最終報告を返す

1. AGENTS.md、progress.md、.codex/cloud-setup.md、.codex/cloud-task-template.mdを読む
2. progress.mdの現在フェーズに必要な.codex/flow.mdのセクションだけを読む
3. git rev-parse HEAD、git branch --show-current、期待する開始ブランチのlocal/origin参照を確認する
   - HEADと期待SHAの一致は必須
   - ブランチ参照が存在する場合は、その参照と期待SHAの一致も必須
   - ブランチ参照が存在しない場合は、参照不在を記録して継続
4. uname -aを表示する
5. xcodebuild、swift、xcodegenの有無をcommand -vで確認し、存在するものだけversionを表示する
6. 次のファイルが存在することを確認する
   - project.yml
   - TimeManager.xcodeproj/project.pbxproj
   - TimeManager.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
7. TimeManager/Resources/GoogleService-Info.plistが存在しないことを確認する
8. git diff --check、git status --short --branch、git diff --exit-codeを実行する

ファイル変更、依存導入、Push、PR、外部API、Firebase、Appleサービス、
本番データへの接続、Cloud environmentの変更は禁止です。
iOS製品ビルド、XCTest、Screen Time、HK実機は未検証範囲として報告してください。
```

期待する検証コマンドは次のとおり。

```bash
uname -a
git rev-parse HEAD
git branch --show-current
git show-ref --verify refs/heads/codex-cloud-instruction-guard || true
git show-ref --verify refs/remotes/origin/codex-cloud-instruction-guard || true
command -v xcodebuild || true
command -v swift || true
command -v xcodegen || true
test -f project.yml
test -f TimeManager.xcodeproj/project.pbxproj
test -f TimeManager.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved
test ! -e TimeManager/Resources/GoogleService-Info.plist
git diff --check
git status --short --branch
git diff --exit-code
```

## 11. Cloud UIチェックリスト

1. Codexへサインインする
2. GitHubを接続し、`kenta2107sub-star/TimeManager`だけへアクセスを許可する
3. 対象リポジトリ用environmentを作成する
4. Setup方式をManualにして、上記setup scriptを保存する
5. Maintenance scriptは空欄にする
6. 環境変数とSecretsを登録しない
7. Agent internet accessをOffにする
8. この文書を含むPush済み`codex-cloud-instruction-guard`の設定コミットを選び、
   40桁SHAを初回promptへ記載する
9. 初回Cloud taskを実行する
10. 実測コマンド、全チェック、Git差分なしを確認する
11. 結果を`progress.md`とこの文書へ反映する

Cloudの基本手順は[OpenAI公式のCodex cloud](https://learn.chatgpt.com/docs/cloud)、
environmentの実行順序とSecretsの扱いは
[OpenAI公式のCloud environments](https://learn.chatgpt.com/docs/environments/cloud-environment)を参照する。

## 12. Cloud task実測結果

### 12.1 初回task

2026-08-28に既存TimeManager environmentを変更せず、読取専用taskを実行した。

- task：[`task_e_6a90466638bc832d9692844929b0abb1`](https://chatgpt.com/codex/cloud/tasks/task_e_6a90466638bc832d9692844929b0abb1)
- UIで選択した開始ブランチ：`codex-cloud-instruction-guard`
- 期待SHA・実際のHEAD：`bc3f5792f1baa79a26ac5387121e4f3f09ee5228`で一致
- Cloud内の作業ブランチ：`work`
- Git参照：`refs/heads/work`だけが存在
- 判定：`BLOCKED`

必須5文書の読込、現在フェーズの特定、Phase 6だけの参照、HEADと期待SHAの一致は成功した。
一方、Cloud checkoutには`refs/remotes/origin/codex-cloud-instruction-guard`と
`refs/heads/codex-cloud-instruction-guard`が存在しなかった。

現行テンプレートは期待ブランチのGit参照が取得できない場合も停止条件としているため、
taskはその条件に従い、ランタイム、構造、最終Git差分の確認前に停止した。
ファイル変更、コミット、Push、PR、外部接続、environment変更は行われていない。

根本原因は、Cloudが元ブランチのGit参照をtask内へ保持する前提を
開始点ゲートへ組み込んだことにある。実測では正確な開始コミットをHEADへ配置したうえで、
Cloud用の`work`ブランチだけを作成していた。

再試験では次の判定へ修正する。

1. 実装・修正taskは期待ブランチと40桁SHAを引き続き必須とする
2. 実際のHEADと期待SHAが不一致なら即停止する
3. 期待ブランチのGit参照が存在する場合は、期待SHAとの一致も検証する
4. Git参照が存在せず、HEADと期待SHAが一致する場合は、参照不在を記録して継続する
5. 読取専用taskでSHAを省略し、期待ブランチの参照も検証できない場合は停止する

ユーザーは2026-08-28に同ブランチへの追加Pushを1回承認した。
修正版をコミット・Pushし、同じ既存environmentで再試験する。

### 12.2 修正版の再試験

2026-08-28に既存TimeManager environmentを変更せず、
修正版コミットを指定した読取専用taskを実行した。

- task：[`task_e_6a90e8986ff8832dbce6542d351f596b`](https://chatgpt.com/codex/cloud/tasks/task_e_6a90e8986ff8832dbce6542d351f596b)
- UIで選択した開始ブランチ：`codex-cloud-instruction-guard`
- 期待SHA・実際のHEAD：`e82691e2636615a322dd047a88a3fb8a79bc15af`で一致
- Cloud内の作業ブランチ：`work`
- 期待ブランチ参照：local / originともに参照不在
- ランタイム：Linux 6.18.35、x86_64
- ツール：Swift 6.1.3は存在、`xcodebuild`と`xcodegen`は不在
- 判定：`PASS`

必須5文書の読込、Phase 6だけの参照、開始SHA照合、
プロジェクト3ファイルの存在、`GoogleService-Info.plist`の不在を確認した。
`git diff --check`と`git diff --exit-code`は成功し、
`git status --short --branch`は`## work`だけでGit差分はなかった。

ファイル変更、依存導入、コミット、Push、PR、外部接続、
environment変更は行われていない。
Cloud上のLinux確認は、iOS製品ビルド、XCTest、Screen Time、
Live Activity、Sign in with Apple、HK実機の検証には含めない。

## 13. 未確認事項と失敗時の切り分け

- environmentの設定内容は変更・再保存していない
- Cloud上の実測OSとツールバージョンは未確認
- `xcodebuild`、iOS Simulator、XCTestはCloud未確認
- Swiftが存在しても、ローカルXcodeのSwiftツールチェーンと同一とは扱わない
- Setup script失敗時は、選択コミットにCodex運用ファイルがPush済みか確認する
- `GoogleService-Info.plist`が存在した場合は、taskを止めてGit追跡と履歴への混入を調査する
- Git差分が出た場合はCloud検証済みにせず、変更元を特定する

Cloud検証が成功しても、判定範囲は運用文書の読取、構造確認、差分なしまで。
iOS製品の検証状態はローカルmacOS/Xcodeの結果を別に記録する。
