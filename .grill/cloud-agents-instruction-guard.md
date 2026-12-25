# Grill: Codex CloudのAGENTS.md遵守ルール
Date: 2026-08-27

## Intent
Codex CloudでもTimeManagerのプロジェクト指示を確実に読み込み、指示不足や開始点の不一致がある状態で作業を進めない運用を作る。TimeManagerで実測確認した後、同じ仕組みを共通テンプレートへ反映する。

## Constraints
- 最初の適用対象はTimeManagerとし、共通テンプレートへ同時反映しない。
- ルート`AGENTS.md`にはCloudの成否に直結する規則だけを追加し、表示形式やVaultなどのローカル向け規則は増やさない。
- Cloud上のLinux確認をiOS製品検証の完了扱いにしない。iOS build、XCTest、Screen Time、HK実機確認はローカルMacを正とする。
- mainへ直接反映しない。

## Key decisions
- Decision: Cloud taskは`AGENTS.md`、`progress.md`、`.codex/cloud-setup.md`、現在フェーズに必要な`.codex/flow.md`を実作業前に読む。Reason: Cloudでもプロジェクトの現在地と停止条件を共有するため。Alternative considered: 依頼文だけへ毎回ルールを記載する方法は、記載漏れが起きるため不採用。
- Decision: 必須ファイルを読めない場合は警告継続せず、変更前に即停止する。Reason: 誤ったフェーズや制約での変更を防ぐため。Alternative considered: 警告後の継続は不採用。
- Decision: 開始ブランチまたは指定コミットが依頼内容と一致しない場合も、変更前に即停止する。Reason: ローカルとCloudのコード・設計差分を防ぐため。Alternative considered: 選択ブランチの最新状態を無条件で使う方法は不採用。
- Decision: 実装・修正taskでは開始コミットSHAを必須とし、読取専用調査では任意とする。Reason: 変更作業の再現性を確保しつつ、調査依頼を過度に重くしないため。Alternative considered: 全taskでSHA必須、全taskでSHA任意の両方を不採用。
- Decision: 設定後の最初のCloud確認は、ファイル変更を禁止した読取専用taskとする。Reason: 指示読込、開始SHA、Cloud環境を製品変更なしで検証するため。Alternative considered: 実装taskを兼ねた確認は不採用。
- Decision: 今回は`codex/cloud-instruction-guard`ブランチへの一回限りのPushを許可する。Reason: Cloud taskが設定を読み込める状態を作るため。Alternative considered: mainへのPushと継続的なPush許可は不採用。
- Decision: 共通テンプレートへの反映は、TimeManagerの読取専用Cloud taskがPASSした場合だけ行う。Reason: 未検証の運用ルールを他プロジェクトへ拡散しないため。Alternative considered: TimeManagerと共通テンプレートへの同時反映は不採用。

## Surfaced assumptions
- `.codex/cloud-task-template.md`は自動読込ファイルではないため、ルート`AGENTS.md`と各Cloud依頼文から明示的に参照する。
- Cloud taskの最終報告には、読み込んだ指示ファイル、開始SHA、Cloud作業ブランチ、実行コマンド、結果、未検証範囲を記載させる。
- TimeManagerでPASSした後に反映する共通テンプレートの具体的な対象パスは、実装前のPlan Modeで既存構成から特定する。

## Out of scope
- FR-25の製品実装。
- mainへのPush、PR作成、マージ。
- Codex Cloud environment、Secrets、外部サービス設定の変更。
- ローカルの`~/.codex/AGENTS.md`、hooks、Vault運用の変更。
