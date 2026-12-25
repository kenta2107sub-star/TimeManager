# Grill: UI変更前のプレビュー確認
Date: 2026-09-26

## Intent

製品実装後に実機で初めてUIを確認することで生じる手戻りを減らす。
新規UIと既存UIの変更を、製品実装に入る前に見て操作し、方向性を承認できるようにする。

## Constraints

- 事前プレビューは実装後の実機確認や品質ゲートを代替しない。
- 今回の設定変更は計画承認後に行う。現時点で許可されている変更はこの対話記録のみ。
- TimeManagerの既存未コミット変更と過去の検証・承認記録を保護する。

## Key decisions

- Decision: TimeManagerと今後の個人開発に適用し、確定した方針をDevelop Folderへ反映する。Reason: 今後の開発でも同じ手戻りを避けたい。Alternative considered: TimeManagerだけで運用する。Acceptance criterion: 両方の運用文書から同じ事前確認条件へ到達でき、テンプレートの未着手状態は維持される。
- Decision: クリックできる軽量HTMLを基本に、見た目・画面遷移・入力時の表示を確認する。画像は配色や雰囲気の比較用とし、ネイティブ固有の操作は必要に応じて専用プレビューで補う。Reason: 静止画だけでは操作の認識違いを確認できない。Alternative considered: 画像のみ、製品実装後の実機確認のみ。Acceptance criterion: 対象UIの操作を事前に試せ、再現できない範囲が明示される。
- Decision: 新しい画面・レイアウト変更・操作追加では、事前プレビューとユーザー承認を必須にする。Reason: 外観や操作の判断を製品実装前に行う。Alternative considered: 開発開始時だけのモック確認。Acceptance criterion: 開発途中のUI変更も、対象プレビューの承認前には製品実装へ進まない。
- Decision: 誤字修正と承認済みデザインへ戻す不具合修正は事前プレビューを省略できる。Reason: 新しいUI判断を伴わない修正で確認負担を増やさない。Alternative considered: 全変更で必須にする。Acceptance criterion: 省略理由が記録され、新しいレイアウトや操作変更を例外に含めない。

## Surfaced assumptions

- HTMLはiOS実機の表示・操作を完全には再現しない。事前承認はUI方針の承認であり、OS機能や製品動作の検証完了ではない。
- 既存のPhase 3〜4を利用し、途中のUI変更でも対象部分へ戻れる入口を追加する。毎回全画面のモックを作り直す必要はない。

## Out of scope

- 今回の対話中の製品UI変更、サンプル画面の制作、実機テスト。
- 今回指定されていない既存プロジェクトやグローバル設定の一括書き換え。
