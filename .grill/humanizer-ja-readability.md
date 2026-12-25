# Grill: humanizer-ja readability rules

Date: 2026-08-22

## Intent

README、手順書、FAQ、仕様書などの構造化Markdownを編集するとき、太字と全角コロンによる既存の視認性を失わせない。

## Constraints

- 緩和対象は太字と構造ラベルの全角コロンに限定する。
- 既存のMarkdown構造は保持し、新しい太字やコロンは追加しない。
- em dashと不自然な半角ハイフンの整理は維持する。

## Key decisions

- Decision: 構造化Markdownだけを保持寄りに扱う。Reason: READMEやFAQで情報を探しやすくするため。Alternative considered: 全ジャンルで保持寄りにする案は採用しない。
- Decision: 項目名、FAQ見出し、設定値、注意点の太字を残す。Reason: 視認性が上がるため。Alternative considered: 項目名だけに限定する案は採用しない。
- Decision: 全角コロンは同じブロック内だけ統一する。Reason: 既存の表記を尊重しながら混在を防ぐため。Alternative considered: 全文を全角へ統一する案は採用しない。
- Decision: ラベル構造は内容が抽象的でも残し、文言だけ中立化できる。Reason: 構造と内容の改善を分けるため。Alternative considered: 誇張的なラベルを本文へ統合する案は採用しない。

## Surfaced assumptions

- Markdownの構造化されたラベルは、太字や全角コロンを含んでもAI生成の証拠ではない。
- 太字とコロンを残すことと、本文の装飾的な強調や不自然な記号を整理することは両立できる。

## Out of scope

- em dashや不自然な半角ハイフンの緩和
- 既存READMEの再編集
