# Codex Cloud task共通テンプレート

この文書はCloud taskの依頼文から明示的に参照する。
Cloudが自動的に読み込むことには依存しない。

## 1. 依頼時に埋める項目

```text
タスク種別: read-only / implementation / fix
期待する開始ブランチ: <GitHub上のブランチ名>
期待する開始コミットSHA: <40桁SHA。implementation / fixでは必須、read-onlyでは任意>
作業範囲: <読取対象または変更を許可する対象>
完了条件: <このtaskの完了条件>
```

`implementation`と`fix`では、開始ブランチと40桁SHAの両方を必ず指定する。
`read-only`ではSHAを省略できる。開始ブランチまたはSHAを指定した場合は、
実測値との一致を必須とする。

## 2. 変更前の強制ゲート

実作業やファイル変更の前に、次の順序で確認する。

1. 次の必須ファイルが存在し、読めることを確認する。
   - `AGENTS.md`
   - `progress.md`
   - `.codex/cloud-setup.md`
   - `.codex/cloud-task-template.md`
   - `.codex/flow.md`
2. `AGENTS.md`、`progress.md`、`.codex/cloud-setup.md`、
   `.codex/cloud-task-template.md`を読む。
3. `progress.md`から現在フェーズを特定し、`.codex/flow.md`は
   現在フェーズに必要なセクションだけを読む。
4. `git rev-parse HEAD`で実際の開始SHAを取得する。
5. `git branch --show-current`でCloud内の作業ブランチを取得する。
6. 期待する開始ブランチのGit参照が取得できることと、
   その参照が期待する開始SHAを含むことを確認する。
   Cloud内部の作業ブランチ名は別名でもよいが、HEADは期待する開始SHAと一致させる。

次のいずれかに該当した場合は、変更コマンドを実行せず`BLOCKED`として停止する。

- 必須ファイルが存在しない、または読めない
- `implementation`または`fix`で開始ブランチか40桁SHAが未指定
- 期待する開始ブランチの参照を検証できない
- 実際のHEAD、期待する開始SHA、期待する開始ブランチの参照が一致しない
- `read-only`で指定された開始ブランチまたはSHAが実測値と一致しない

## 3. Cloudで禁止する操作

- ファイル変更（`read-only`の場合）
- `git push`、PR作成、マージ
- 外部API、Firebase、Appleサービス、本番データへの接続
- 本番デプロイ、本番DBの変更
- Codex Cloud environment、環境変数、Secretsの作成・設定変更
- 依頼範囲外のファイル変更や依存追加

Cloud上のLinuxによる構造確認、静的確認、Git差分確認は、iOS製品のビルド、
XCTest、Screen Time、Live Activity、Sign in with Apple、HK実機確認の代替にしない。

## 4. 最終報告の必須形式

```text
判定: PASS / LIMITED / BLOCKED

読み込んだ指示:
- AGENTS.md
- progress.md
- .codex/cloud-setup.md
- .codex/cloud-task-template.md
- .codex/flow.md: <読んだ現在フェーズのセクション>

開始点:
- 期待する開始ブランチ:
- 期待する開始SHA:
- 実際の開始SHA:
- Cloud内の作業ブランチ:

実行コマンド:
- <実際に実行したコマンド>

結果:
- <各完了条件の結果>
- Git差分: なし / あり

未検証範囲:
- iOS製品ビルド
- XCTest
- Screen Time、Live Activity、Sign in with Apple
- HK実機
```

`read-only`はGit差分がない場合だけ`PASS`にできる。
Cloudで実行できないiOS検証は、未検証範囲として明記する。
