@AGENTS.md

# Claude Code での読み替えと差分

共通の決まりは AGENTS.md が正。ここには、Claude Code で変わる点だけを書く。

## AGENTS.md の読み替え

| AGENTS.md の記述 | Claude Code では |
|---|---|
| Codex Cloud taskの強制ゲート | 適用しない。開始コミットの SHA が依頼文に無くても始める。クラウドでは下の「クラウドで始めるとき」に従う |
| `xcodebuild` を直接使う標準確認 | `.claude/rules/swift-verify.md` の手順に置き換える |
| `.codex/agents/` への委譲 | メインが自分で行う。コードレビューとセキュリティレビューだけは、該当する toml の指示を渡した別のエージェントに頼む |
| `debug-runner` | `debugging-approach` スキル |
| そのほかのスキル | 同じ名前のものがあれば使う。無ければ `.codex/flow.md` の該当節の手順で進め、使えなかったスキルを報告する |
| `.codex/config.toml` のモデル設定 | Codex だけのもの |

## progress.md

50万字を超えるので、先頭の80行だけを読み、古い記録は `grep` で探す。
新しい項目は「## 現在のフェーズ」の直後に足し、過去の記録はそのまま残す。

## ローカルとクラウドでできること

環境変数 `CLAUDE_CODE_REMOTE` が `true` ならクラウド（Linux）、無ければローカル（Mac）。

| 確認 | ローカル | クラウド |
|---|---|---|
| 計算だけのテスト、型の検査（`Tools/check/`） | できる | できない |
| シミュレータの全件テスト（`ios-build.sh`） | できる | できない |
| Firestore ルールの検査（`Tools/check/rules-check.py`） | できる | Java とエミュレータを用意できたときだけ。未確認 |
| 実機（Screen Time、Live Activity、ウィジェット、通知） | 本人が操作する | できない |

Swift を変えるときの確認の手順は `.claude/rules/swift-verify.md` にある。

### クラウドで始めるとき

1. `git log -3` と `progress.md` の先頭の日付を見る。依頼の内容より古ければ、開始の枝が違うおそれがあるので、変更する前に本人へ伝える。
2. `LocalPackages/`・`DerivedData/`・`GoogleService-Info.plist`・`.codex/eval/results/` は Git に無い。無いままで進める。
3. Swift を変えたら、`progress.md` に「未検証。ローカルで swift-verify の手順が必要」と書く。
4. push していないコミットはセッションの終わりに失われる。作業の区切りで、作業の枝へ push してよいかを本人に聞く。

## 本人に頼む操作

- **`xcodegen generate`**：ファイルを足す・消す・`project.yml` を変えたとき。ローカルの Claude は一時フォルダに書けず失敗する。次をそのまま渡し、終わったら `git diff --stat` と、足したファイル名が `project.pbxproj` の Sources に入ったことを確かめる。
  `cd /Users/hoshikenta/Desktop/*/codex/*/TimeManager && xcodegen generate`
- **Firebase と Apple の管理画面、本番のルールの反映、実機の操作**

## コミット

`.claude/hooks/commit-check.py` が、`progress.md` と README の更新漏れを止める。
`git add` を先に単独で打ち、その後 `git commit -m '…'` だけを打つ。本文は、シングルクォートの中でそのまま改行する。

## DerivedData

Xcode の生成物のほかに、署名済みの候補、検査の証拠、エミュレータ、型の検査が使う部品が入っている。
自分がこのセッションで作ったもの以外を消すときは、中身を示して本人に聞く。
