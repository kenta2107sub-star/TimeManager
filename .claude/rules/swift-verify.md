---
paths:
  - "**/*.swift"
  - "project.yml"
  - "Tools/check/**"
---

# Swift を変えたときの確認の手順（ローカルの Mac）

速いものから順に進める。全件テストは、変更がまとまった時点で1回だけ動かす。

1. **失敗するテストを先に書く**：不具合の修正では、直す前に想定どおりの理由で失敗することを見る。
2. **計算だけのテスト**：`/bin/bash Tools/check/mac-xctest.sh all`（1〜2分）。画面・Firebase・Screen Time に触れない計算は、ここで動く形に切り出す。
3. **型の検査**：`/bin/bash Tools/check/typecheck.sh all`（5分ほど）。本体、拡張3つ、テストのエラーが0件になるまで直す。
4. **`firestore.rules` か書込みの形に関わるとき**：`python3 Tools/check/rules-check.py`（1分以内）。
5. **シミュレータの全件テスト**：時間の制限がない次のコマンドを、本人に Mac の「ターミナル」（VS Code の中ではない）で実行してもらう。組み立てた部品が残るので、2回目からは短く済む。
   `/bin/bash /Users/hoshikenta/Desktop/*/codex/*/TimeManager/Tools/check/full-test.sh`
   本人が離れているときだけ、45分で打ち切られる次を、単独・バックグラウンドで動かす。
   `/bin/bash -p /Users/hoshikenta/.claude/hooks/ios-build.sh test TimeManager`

2〜4の合格は、全件テストの合格の代わりにならない。フォーム、保存処理、`ScreenTimeService`、`ScheduledLockService` のテストは5でだけ動く。

## 全件テストの注意

- 毎回 Firebase を最初から作るので、テストを絞っても40分ほどかかる。45分で打ち切られるため、始める前に `sysctl -n vm.loadavg` の最初の値が10前後まで下がるのを待ち、動いている間は2〜4や別のビルドを重ねない。
- 充電器につなぎ、`pmset -g batt` が80%以上のときに始める。1回で電池を半分ほど使う。時間切れになった回は、どれも電池が少ない時間と重なっていた（2026-12-26。因果は未確認）。
- 「途中で止めました」は、不合格ではなく結果なし。`last.log` でテストまで進んだかを確かめ、単独で動かし直す。
- ほかの Xcode・Swift のビルドが動いていると、終了コード2で始まらずに終わる。始めた直後に `~/Library/Caches/claude-ios-build/TimeManager/last.log` が増えていることを1回確かめる。
- 終わるまで、Swift・`project.yml`・`project.pbxproj`・`LocalPackages` をそのままにする。
- 足したテストが0件のまま合格していないか、件数を前回と比べる。`xcodegen generate` の後でないと、新しいファイルは含まれない。

## Claude のサンドボックスで変わる動き

`Data.write(options: .atomic)`、`FileManager.default.temporaryDirectory`、`#Preview` のマクロは失敗する。
`Tools/check/` は写しの側でこれらを置き換えている。別の方法で動かした結果が合わないときは、先にここを疑う。
