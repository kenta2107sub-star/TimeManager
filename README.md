# TimeManager

> 「朝の読書を続けたい」「就寝時刻を守りたい」。自分で決めた生活習慣を、時間管理、カレンダー、通知、アプリ利用制限で守るiOSネイティブアプリ。

---

## 目次

- [概要](#概要)
- [機能](#機能)
- [技術スタック](#技術スタック)
- [セットアップ](#セットアップ)
- [使い方](#使い方)
- [ディレクトリ構成](#ディレクトリ構成)
- [設定ファイル・Xcodeプロジェクト設定](#設定ファイルxcodeプロジェクト設定)
- [よくある問題](#よくある問題)

---

## 概要

TimeManagerは、「自分で決めた生活習慣を守れない」という開発者自身の悩みから作ったiOSアプリです。

1日の予定を登録すると、開始前のリマインド、事前通知、未実施時のフォローアップ通知が届きます。日付だけで残すプライベート予定は、ホームの専用カードとカレンダーで確認できます。ロック画面ではLive Activityで残り時間を確認でき、実施の開始と終了も記録できます。遅れた分だけ翌日のアプリ利用時間をScreen Time APIで制限する「アプリロック」も使えます。

現在はPhase 1（MVP）を実装し、個人利用で試している段階です。Gemini APIを使うAI機能は、開発環境の制約により保留しています。サーバーは置かず、iOSアプリからFirebaseへ直接アクセスする構成です。

---

## 機能

以下の機能・使い方は現行ソースに対応します。期間・自由色・時間軸・共通計測パネルの改善は、2026年11月3日にiPhoneの通常製品へ更新済みです。通常起動・新表示・以前の予定保持は、ユーザーの実機操作報告でPASSです。

- **タイムスケジュール管理**：時刻、繰り返し（毎日／曜日指定／単発）、カテゴリを指定した予定の登録・編集・削除。終了が開始より早ければ翌日終了とし、24時間未満の予定を登録できる。同時刻は保存不可
- **プライベート予定**：タイトル、開始日、任意の終了日・色・メモを登録。時刻を持たず、開始日と終了日を含む期間として表示する。旧データは単日・既定の紫として表示し、一括書換えはしない
- **ホーム・カレンダー表示**：ホームは左右矢印と「今日に戻る」で表示日を変更し、その日の私用を全件表示。月間は私用だけを週跨ぎの連続帯で最大3段表示し、超過分は日ごとの「＋N件」で示す。旧4フィルターは廃止し、選択日には私用と時間予定を別カードで表示。日本の祝日名と休日・日曜の赤字表示もあり、祝日データは1955〜2027年分を同梱し、以後はCSVの更新が必要
- **日別の時間軸**：ホーム・カレンダー共通の0〜24時の縦軸に時間予定を重ねて表示。横スクロールは使わず、時刻列の件数から重なる全予定の一覧を開ける。翌日への継続帯も元の予定と開始日に紐づける
- **3段階の通知**：開始時刻のリマインド、「守るべき時刻」の事前通知（分前を複数指定可）、未実施時のフォローアップ通知
- **実施記録（開始・終了の2段階）**：スタート/ストップで実際の開始・終了時刻を記録し、予定との差を自動で計算。ホーム・カレンダー共通の下部固定パネルで複数の計測を独立して扱い、完了表示から確認付きで再計測できる。ホームの実績カードは非表示にし、保存済み記録は保持
- **Live Activity常時表示**：ロック画面とDynamic Islandに残り時間を表示し、その場でスタート/ストップも可能
- **ホーム画面ウィジェット**：当日の予定を表示。iOS 17以降では、ウィジェットからの記録操作にも対応
- **振り返りダッシュボード**：完了率、オンタイム率、連続達成日数（ストリーク）、未実施回数、カテゴリ別・予定別のワーストランキング、平均遅れ時間、未達成理由（言い訳）の傾向を確認
- **未達成時の言い訳記録**：フォローアップ通知をすべて送っても未実施だった予定の理由を記録
- **アプリロック（Screen Time連携）**：最大10件の「枠」ごとに対象アプリと1日の利用許容時間を設定。しきい値に達すると、対象アプリを自動でシールド（利用ブロック）する。「時間制限−遅れ時間」モードでは、前日の遅れ分だけ当日の許容時間を減らす
- **時間帯指定ロック（Screen Time連携）**：指定曜日と開始・終了時刻で最大10件の枠を設定する。利用上限ロックとはOR条件で動作し、日跨ぎと同じ対象の複数枠を許可する
- **カテゴリ管理**：スケジュールに紐づけるカテゴリを色付きで管理
- **Sign in with Apple**：パスワードレスのログインと初回オンボーディング

2026年11月3日現在、今回の改善は次の範囲まで確認しています。Phase 7全体は`LIMITED`です。

> v9の左右スライド、停止・取消・再計測、非選択対象の停止、タブ・日付・入力・秒数更新での保持、明暗・文字拡大・末尾など15項目は、ユーザーの実機操作報告でPASSです。自動UI測定や製品ViewModel経由の本番保存を確認した結果ではありません。以前のfixture内25項目・store15項目のユーザー報告も、今回の再実行とは分けています。
>
> 正式レビューで、重複一覧が編集前の予定を保持するR1を検出し、表示部品・共通計算・回帰テストの3ファイルを修正しました。新規3ケース・35assertは旧動作で13失敗から修正後0失敗、実iOS SDKでのparse・型確認も終了0です。これはFoundationのassertによる確認とSDK部品確認で、XCTestやSwiftUI実操作ではありません。[再レビュー](.codex/eval/results/fr26-final-review-2026-11-02/r1-rereview.md)はソースレベルでR1解消、必須・推奨・任意いずれも0件です。
>
> 修正後の製品本体＋3拡張の署名buildは124.291秒・終了0、4ターゲット・153ファイルの成果物確認がPASSです。隔離fixture v10も保存済み記録では300.714秒・終了0、23項目・138ファイルの成果物確認がPASSです。11月3日の準備では、現行のビルド入力・ソース、v10のApp（138ファイル、SHA-256 `dc98c801852f5cd36637de2b240aac4f37035fa681cb4e3ae48695f331352784`）、旧証拠2808件のhash一致を再確認しました（[準備記録](.codex/eval/results/fr26-overlap-live-rows-device-2026-11-02/usb-attempt-1/staging-manifest.json)・[App照合記録](.codex/eval/results/fr26-overlap-live-rows-device-2026-11-02/usb-attempt-1/app-hash-before.json)、USB呼出・再buildは0回、既存23項目の署名成果物検証の再実行は含みません）。従来のXCTest133件と純粋ロジック9ケース・98assert／86,481位置比較は、未変更部分に限って再利用しています。
>
> Codex Security Pluginの静的な差分監査は11月3日に完了しました。固定したFR-26差分46ファイルと関連経路48項目が対象で、coverage complete・検出0件・deferred 0件です。正規レポートのローカル保存先は`~/.codex/state/plugins/codex-security/scans/TimeManager/1e8cad38ecb0df16c7680fe221283af0e7dc9460_20261102T111948Z_i9pi_ieh/report.md`で、scan `3db0d7a4-6350-45e3-8fb1-f1c7005d8c1e`、snapshot `a1806414f29477d78a2744e231d7e282a982bc811a22777b5aba0b3cdb6bed63`に対応します。全リポジトリの脆弱性ゼロや実機動作の保証は含みません。設計書のApp Check・AI計画も、App Checkの有効化やAIへの実接続の証拠にはしていません。
>
> 別課題として、UIDを持たない`widgetPendingRecords`が残った端末で別ユーザーが認証し、フォアグラウンド同期すると、以前の未同期時刻を現在のUID配下へ書き込める経路があります。これは比較元から変わらない経路で、今回の差分による新規検出には含めていません。複数アカウントでの実機再現は未実施です。
>
> R1は導入済みの隔離fixture v10で、改名時の初回保存失敗後の入力保持、再保存後の最新名と他2件の保持をユーザーが確認しました。続いて、先頭の短時間予定を削除しても残2件を保持し、残2件の削除で一覧が自動的に閉じ、09・10・15・23時の他予定も残ることを確認し、「問題なし。プラン不要」と回答しました。いずれもユーザーの実機操作報告としてPASSです。自動画像測定、未案内の時刻・保護変更、本番CRUDを確認した結果ではありません。
>
> 11月3日17:03:27 JST、通常TimeManagerへのUSB Upgradeが1回・9.629秒・native／wrapper終了0・timeoutなし・進捗100%で完了しました。115入力とApp153ファイル（SHA-256 `1b2c8738c318631734651d15e292ec371c48d2487c7a85b6974990cb1dde7990`）が保存済みビルドと一致し、本体＋3拡張の署名・profile適合と端末側21チェックもPASSです。通常Bundle・版`1/1.0`・Teamの限定読み戻しが一致し、ソース・App・旧26証拠は不変でした。前版と新版は同じ版番号のため、読み戻しだけで端末内バイナリの同一性を証明せず、固定hashのAppとUpgrade完了を合わせて判定しています。証拠：[製品更新結果](.codex/eval/results/fr26-product-delivery-2026-11-03/test_report.md)・[導入結果JSON](.codex/eval/results/fr26-product-delivery-2026-11-03/usb-install-result.json)。自動起動・削除・autoPair・AppData取得・本番DB CRUD・Portal変更・新規build・Runner・Security再実行は行っていません。
>
> 通常製品の起動、ホームの私用と時間軸・前後日の往復、カレンダーの以前の予定名・日付・時刻の保持、末尾の予定と下部メニューへの到達について、ユーザーが「すべて問題なし」と回答しました。合意済みの今回FR-26受入は、ユーザーの実機操作報告を含めてPASSです。次に今回のFR-26変更をローカルコミットへ保存します。XCTestホストはルート画面の抑止より前にFirebaseを構成し、メモリ内サービスの注入だけで全APIの非接続を保証するものでもありません。fixture操作・純粋ロジック・製品保存・OS連携の証拠を区別し、未実施のOS連携・アクセシビリティ・本番CRUDへ受入PASSを広げず、Phase 7全体の`LIMITED`を維持します。

以下は前版（`63cbb00`）までの実装・製品導入と検証の記録です。旧4フィルター、「次の1件」、文字付き追加導線は当時の仕様です。

> 時間帯指定ロックは製品コードまで実装済みです。HKで開始・終了、即時追加、編集・削除の翌日反映、アプリ終了中、日跨ぎ、重複Store、権限取消後の復旧を確認しました。HK上のXCTestは全124件・失敗0件で完走しています。ただし、Xcode 15.2とiOS 26.6の組み合わせは公式対応外のため、検証結果は`LIMITED`です。

> プライベート予定と祝日表示は、Firebase非接続の純粋ロジック15件、隔離Firestore Emulatorでの認可15件、XCTest全133件（`PrivateEventTests` 9件を含む）がPASSしています。実機ではユーザー本人の目視報告で、ホームの当日2件とメモ、登録、意図した初回保存失敗後の入力保持と再保存、名前・メモ・日付編集、時刻欄なし、4フィルター（4/1/1/2）、空カレンダー、編集取消・削除確認取消・削除、当日0件時の近い将来1件、全件削除後の追加CTAと取消、通常予定2件の保持を確認しました。
>
> 2026年10月27日、承認済みの余白調整版を実機画像とユーザー回答「問題ない」で確認しました。日付→祝日2pt、祝日→私用追加8pt、非祝日4pt、上寄せした44pt以上の私用追加領域を維持しています。続く配色修正はライト`#6C496F`／ダーク`#D3A7D8`、淡色面上のアイコンは固定濃紫とし、隔離fixtureのビルド（199.185秒・終了0）と再接続後のUSB更新（11.609秒・終了0）が成功しました。署名・資材・ソースと成果物のhash確認もPASSです。
>
> 新配色は、ホームの私用見出し・追加・アイコン、カレンダーの2026年10月12日の私用追加→入力画面→取消を両テーマで確認する案内に対し、ユーザーが「両テーマ問題なし」と回答しました。これはユーザーの実機操作報告で、新しい実機画像や自動色測定による確認ではありません。合意済みFR-26試験範囲は`PASS`、正式コード再レビューは未解決の必須・推奨・任意いずれも0件、Codex Security PluginのFR-26差分25ファイルと直接の支援経路の監査はcoverage complete・検出0件・deferred 0件です。全リポジトリの監査を意味しません。
>
> 本番Firestoreルールは、ユーザー承認後の10月27日16:31 JSTに本人限定`privateEvents`の許可3行を反映しました。Ruleset作成1回とRelease切替1回はHTTP 200、8.418秒・終了0で完了し、反映後のGETで承認済みルールとの完全一致を確認しました。既存の予定・カテゴリ・記録・例外ルールと認証ファイルは不変、予定データのアクセス・書込みは0件です。実製品経由の本番CRUDは未確認で、設定一致の確認とは分けています。証拠：[本番反映結果](.codex/eval/results/fr26-production-rules-deploy-2026-10-27/result.json)。
>
> 10月28日、製品版TimeManager（`com.hoshikenta.timemanager`）をiOS 27.2のiPhoneへ更新しました。ActivityReport拡張のコンパイル失敗は、固定色2行を同ファイルの既存変換処理へ渡す修復で解消し、配色・表示・API・保存形式・依存は維持しています。署名buildは510.177秒・終了0、本体と3拡張の署名・profile・端末適合、Firebase plist全値・祝日CSVの一致を確認しました。既存ペアリングを使うUSBの`Upgrade`は11.812秒・終了0・進捗100%、製品Bundle・version・Teamの一致を確認しています。証拠：[導入時点の集計](.codex/eval/results/fr26-product-iphone-2026-10-27/attempt-3/verification-summary.json)。
>
> 更新後、通常起動・ホームの私用予定・カレンダーの4フィルター・以前の予定を確認する案内に、ユーザーが「開けた。表示と以前の予定に問題なし」と回答しました。通常起動・当該表示・以前の予定はユーザー操作報告としてPASSです。導入時点の`INSTALLATION_PASS_RUNTIME_LIMITED`は当時の測定として保持し、新画像・自動UI測定・全保存データの照合とは分けています。Containerのメタデータはパスが変わり、GroupContainersは一致しました。パス変化だけでデータ消失とは判断していません。native stderrは存在しましたが未保存で由来は未確定です。
>
> fixtureの右の緑＋は配置と44×44pt以上の領域のみ確認し、通常予定追加は無効にしています。XCTestホストはFirebaseを構成しますが、私用CRUDは注入先を使います。今回の製品更新では追加XCTest・Runner・Simulator・本番CRUDは行っていません。実SDKエラー文の内容、Runner・SDK・署名問題の内部原因、iOS 27.2のScreen Time・Live Activity・Sign in with Apple全経路は未確認です。FR-26実装は`fd42ba2`、本番反映結果は`b81a9a6`、固定色2行修復と製品導入結果は`63cbb00`へローカルコミット済みです。FR-25の`LIMITED`とPhase 7全体の保留は維持します。先行fixture証拠：`.codex/eval/results/fr26-dark-purple-device-2026-10-27/`。

以下は2026年10月15〜26日の検証履歴です。記録内の未完了・BLOCKEDは当時の状態で、現在の状態は上記の11月3日時点の記録を参照してください。

> 別Bundle ID・メモリ内データの隔離fixtureは、製品と同じ画面・ViewModel・サービスを参照します。generic Simulator向け`build-for-testing`は10月15日に665.271秒、テスト続行停止の1行を追加した10月16日の増分ビルドは124.111秒で、いずれも終了0でした。Simulator SDK 17.2向けアプリ・Runner・テストバンドルのx86_64／arm64成果物を確認し、依存13件のlockfileと製品コードの前後一致、Firebase iOS SDK 11.9.0の固定も確認しています。ビルドのPASSはUI操作の成功を意味しません。
>
> 10月24日、Runnerを使わない実機手動検証へ切り替えました。Firebase非接続・別Bundle ID・メモリ内データのfixtureを実機向けに274.021秒でビルドし、署名、arm64、iOS向けバイナリ、埋め込みプロファイルと端末条件の一致を確認しました。Apple Developer Portalの変更、本番Firebaseへの接続、製品コードなど68件の変更はありません。
>
> 同fixtureの導入は10月24日に端末未検出で1回失敗しました。自動起動はしておらず、実機での主要UI操作は未確認です。Runnerの原因は未解決のまま調査を止め、実機手動検証へ切り替えています。
>
> 10月26日、ユーザーによるロック解除後も署名再検証、arm64・iOS向けバイナリ、端末適合はPASSで、導入を1回試行しました。端末へのトンネル接続はでき、端末ロックによる拒否は解消しましたが、開発用イメージのマウントが`Could not support development`で失敗し、内部原因は未確定です。
>
> Wi-Fi接続時の通常usbmux列挙では端末を検出できず、Lockdown・TLS・InstallationProxyの照会や導入は実施できませんでした。その後、USB接続で既存のペアリングを使ってLockdownとInstallationProxyへ接続し、署名済みfixtureを1回・7.914秒・終了0で導入、進捗100%と対象Bundleの導入済みを確認しました。
>
> ユーザーの祝日確認でfixtureにCSVが含まれていないことが分かり、fixtureだけのリソース設定を修正しました。製品コードと祝日CSVは不変のまま、増分ビルド（287.028秒・終了0）とUSBでの再導入（9.662秒・終了0）を確認しています。
>
> 祝日名の画像確認、主要UIの総合PASS、正式レビュー、セキュリティ確認、FR-26コミット、本番反映は未完了です（証拠：`.codex/eval/results/fr26-fixture-holiday-resource-fix-2026-10-26/resource-verification.json`）。
>
> 10月16日の事前確認では端末一覧の取得が30秒でタイムアウトし、UIテストは開始していません。同条件の照会は繰り返していません。10月19日の初回確認も、キャッシュ上はBootedでもRuntimeRootと端末のlaunchdがなく、起動操作をせずBLOCKEDとしました。その後、登録済みのiOS 17.2 runtimeのDMG（約7.35 GB）が残り、自動・読取専用の設定であることを確認しました。最初は未マウントでしたが、helpの読取を挟んで元のRuntimeRootが再出現し、マウントを確認しました。helpが唯一の原因かは未確定で、手動マウント・復元・ダウンロードは行っていません。
>
> 同日、対象Simulatorのbootは3.304秒で終了0、bootstatusは163.952秒で終了0・Finishedとなり、端末のlaunchdとSpringBoard画像を確認しました。画像は親担当も目視し、21:43:53 JSTに端末の準備完了と判定しています。既存TimeManagerデモの`simctl launch`は再実行していません。以前のデモ起動タイムアウトやアクセシビリティ階層取得待ちの原因が解消したとは判定していません。
>
> その後、専用UIケースの`xcodebuild`を対象SimulatorのUUID指定で1回開始しましたが、ログにはmacOSでの起動試行とLaunchServices error -10661が記録されました。Runnerとケースの開始は観測されておらず、対象外の起動試行を受けて外側の実行範囲から当該プロセスにTERM、続いてKILLを送信しました。`test.result.json`ではnative終了値は`-15`、実行時間は499.218秒、終了は21:53:35 JSTです。内部記録の`signals`が空、`stopReason`が`null`であっても、外側の停止記録を否定するものではありません。主要UIの判定はBLOCKEDのままで、実行先が異なった原因は調査中です。
>
> 10月19日の成果物とmanifestの診断では異常を確認できず、`xctestrun`だけの経路でSimulator SDKを明示していないことは候補にとどまっています。根本原因は未確定です。10月21日のプロセス観測は`libproc`でUID 501に限定し、604件を0.310秒で全件取得しました。現在のProを確認し、同じユーザー内では既知の競合を検出しませんでした。全PIDを調べた先行観測では232件がEPERMで、後のUID 501限定観測とは時刻も異なるため、その所有者や全ユーザーの非競合は確定していません。全件`ps`は繰り返さず、10月21日の`ps`停止の原因も未確定です。
>
> 前日のSDK指定dry-runはモデル利用上限により開始できず、結果ディレクトリも作成されませんでした。10月22日に再開し、既存Proをboot 1回（PID 3350・3.516秒・終了0）、`-b`なしのbootstatus 1回（PID 3365・112.827秒・終了0・Finished）で準備しました。起動後のUID 501観測はPID 3630・4.182秒・終了0で504件を全件取得し、対象UUIDを持つlaunchd（PID 3363）とservice（PID 3320）、SpringBoard画像（PID 4072・40.497秒・終了0）を確認しました。親担当も当日の画像を実見し、ready=trueと判定しています。
>
> 準備診断helperはBSD nameの切り詰めによりserviceを見落としていました。初期のBLOCKED証拠を残したまま完全実行pathで識別するよう修正し、保存済みJSONを使う回帰テストは2件FAILから2件PASSへ変わりました。boot、bootstatus、観測は再実行していません。
>
> SDKを明示したdry-runは1回だけ実行し、PID 4531・26.152秒・終了0、stderr 0 bytesでした。stdoutには`SDKROOT=iphonesimulator17.2`と`Skipping test action with -dry-run.`が出力されましたが、実際にProが選ばれた証拠、SDK省略が先のmacOS選択の原因だったという仮説の検証、実UIの成功はいずれも得られていません。このdry-runでの実UIは0回です。fixtureのmanifest hashは不変です。
>
> 実行先を照会する非実行の`showdestinations`は、PID 21721・110.355秒・終了0・シグナルなしで完了し、Available destinationsに既存ProのUUIDとiOS 17.2を列挙しました。先の60秒中断は完了前だったため、同じ短時間照会は繰り返しません。途中4回の観測で親子プロセスのCPU活動とPackage.swiftの処理を確認し、所有queryのsampleも取得しました。
>
> 入力6件のうちXcodeが更新したのは`workspace-state.json`だけです。更新前の内容を保存していないため完全な内容比較はできませんが、13依存のcheckout revisionが固定pinに一致し、9件のartifactの存在を確認しました。既知入力5件（`Package.resolved`、`project.yml`、`project.pbxproj`、scheme、`xctestrun`）はhash不変でした。手動のcache操作はしていません。
>
> 10月22日16:15:28〜16:18:12に、既存compiled fixtureのSDK明示`test-without-building`を、既存ProのUUID指定、並列なし、既存`xctestrun`、選択した1ケースに限って1回実行しました。`xcodebuild`（PID 23314）は164.025秒、native exit 65、シグナルなしで終了しました。`stderr`ではiOS Simulatorの対象UUID・iPhone 15 Pro環境で、Runner bundle `com.hoshikenta.timemanager.fr26fixtures.tests.xctrunner`のinstall/launch準備に失敗し、SBMainWorkspaceのNotFound（Unknown application display identifier）が記録されています。UIケースの開始、UI assertion、主要操作の成功は確認できていません。製品assertionのFAIL、過去のmacOS選択、以前の署名拒否と同一視せず、原因は未確定です。Runner経路の調査は停止し、実機手動検証へ切り替えました。試験起動は1回、UIケース開始は未確認です。
>
> 10月22日の時点では、4フィルターの通常予定に対する絞り込み、登録・編集保存・日付変更・削除・取消・次の1件・カレンダー空状態・保存失敗後の再試行、祝日名の全文確認、正式レビュー、セキュリティ確認を保留していました。その後の前版の主要UI・配色・レビュー・監査・製品導入結果は、上記の10月28日の記録に反映しています。XCTest133件、Firestore認可15件、限定UI、祝日・日曜の赤字画像の既存PASSは再利用しています。

Gemini APIの利用に必要な開発環境が整っていないため、次の機能は保留しています。詳細は[よくある問題](#よくある問題)を参照してください。

- 自然言語でのスケジュール登録
- 言い訳へのAIフィードバック
- 週次弱点分析レポート
- 自分への誓いカード生成

---

## 技術スタック

| カテゴリ | 採用技術 |
|---|---|
| プラットフォーム | iOSネイティブアプリ（サーバーなし。最小対応OSはiOS 16.2以上） |
| UIフレームワーク | SwiftUI |
| アーキテクチャ | MVVM |
| 言語 | Swift |
| 認証 | Sign in with Apple（`AuthenticationServices`）→ Firebase Authentication |
| BaaS / DB | Firebase（Cloud Firestore + Authentication） |
| 依存関係管理 | Swift Package Manager |
| ローカル通知 | `UserNotifications`（`UNUserNotificationCenter`） |
| ロック画面常時表示 | `ActivityKit` + `WidgetKit`（Widget Extension） |
| アプリ利用制限 | `FamilyControls` / `ManagedSettings` / `DeviceActivity`（`DeviceActivityMonitor`・`DeviceActivityReport`の2拡張ターゲット） |
| AI連携（保留中） | Gemini API（Firebase AI Logic経由） |
| プロジェクト管理 | XcodeGen（`project.yml`からXcodeプロジェクトを生成） |

技術選定の理由は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) にまとめています。

---

## セットアップ

### 前提条件

- Xcode最新安定版（`xcodebuild -version`で確認）
- Apple Developer Program登録済みの個人開発者アカウント（年間$99）
- Firebaseプロジェクト（無料のSparkプランで十分）
- Firebase CLI（`firebase --version`で確認。未導入なら`npm install -g firebase-tools`）
- XcodeGen（`brew install xcodegen`）

### インストール

```bash
# 1. リポジトリのクローン
git clone <このリポジトリのURL>
cd TimeManager-worktree

# 2. XcodeGenでXcodeプロジェクトを生成
xcodegen generate

# 3. Firebase Consoleでプロジェクトを作成し、GoogleService-Info.plistを
#    TimeManager/Resources/ に配置する（詳細は下記「外部サービスの設定」参照）

# 4. Firebase CLIでログインし、Firestoreセキュリティルールをデプロイ
firebase login
firebase deploy --only firestore:rules

# 5. Xcodeでプロジェクトを開き、シミュレータまたは実機を選択してビルド・起動
open TimeManager.xcodeproj
# ⌘+R
```

### 外部サービスの設定

1. **Apple Developer Portal**：Bundle IDを使ってApp IDを作成します。Sign In with AppleとTime Sensitive NotificationsのCapabilityを有効にしてください。
2. **Firebase Console**：iOSアプリを追加し、`GoogleService-Info.plist`を取得します。Authentication（Appleプロバイダ）とFirestore Databaseも有効にします。
3. **Xcode Signing & Capabilities**：Sign in with Apple、Time Sensitive Notifications、App Groups、Family Controls（アプリ利用制限機能用）を各ターゲットに追加します。

> ⚠️ アプリ利用制限（Screen Time連携）とLive Activityは、シミュレータでは確認できません。実機でビルドしてください。

> 詳細な手順・確認チェックリストは [`design/TimeManager_setup.md`](design/TimeManager_setup.md) を参照してください。

---

## 使い方

以下は2026年11月3日に通常製品へ反映した改善版の操作です。

### スケジュールを登録する

ホームまたはカレンダーの日別「時間の予定」見出しの「＋」から、タイトル、開始・終了時刻、繰り返し、カテゴリを指定して保存します。追加時の初期日は表示日です。終了時刻が開始より早ければ翌日終了となり、保存前に終了年月日・時刻を確認できます。「守るべき時刻」にすると、Live Activity、事前通知、アプリロックの対象になります。

### プライベート予定を登録する

ホームまたはカレンダーの「プライベートの予定」見出し右の「＋」から、タイトル、開始日、必要に応じて終了日・色・メモを保存します。終了日はその日を含み、単日に戻すと保存済みの終了日を解除します。時刻、通知、実施記録、アプリロックには連動しません。

色はプリセットまたは標準の自由色選択から指定します。自由色の「×」は取消、「確定」または外側タップはフォームへ反映し、親フォームの「保存」までDBへ書き込みません。私用とカテゴリで同じ操作を使います。

ホームの左右矢印で表示日を変え、「今日に戻る」で当日へ戻ります。その日の私用を全件表示し、0件なら「本日の予定はありません」と表示します。カレンダーは月の私用帯から日を選び、下の私用・時間予定それぞれのカードで確認・追加できます。

### 実施を記録する

ホームの今日の時間軸から「スタート」をタップします。下部固定パネルは通常72ptを目安とし、文字拡大時には必要な高さへ広がります。複数件はカード全体を左右にスワイプして切り替えられ、指に追従して1件に収まり、先頭・末尾ではループしません。

ホーム・カレンダーや閲覧日を切り替えても計測は続きます。パネルの「ストップ」「キャンセル」は、選択中の予定と元開始日の記録だけに適用します。完了した帯・重複一覧の「遅れなし」「N分の遅れ」から再計測確認を開けます。「はい」で対象だけを今から計り直し、確認の取消では旧記録を保持します。ホームの今日以外とカレンダー日別には新規開始・再計測を追加していません。

### 振り返りを見る

「振り返り」タブで、完了率、連続達成日数、ワーストランキング、平均遅れ時間の推移を確認できます。

### アプリの利用を制限する

「アプリロック」タブで権限を許可し、対象アプリと1日の許容時間を設定した「枠」を追加します。しきい値に達すると、そのアプリは自動で使えなくなります。前日の予定を守れなかった分だけ、翌日の許容時間を減らすモードも選べます。

---

## ディレクトリ構成

```
TimeManager-worktree/
├── project.yml                      # XcodeGenの設定（ターゲット・依存関係・署名設定）
├── TimeManager.xcodeproj/           # project.ymlから自動生成（Gitにコミットする）
├── TimeManager/                     # メインアプリターゲット
│   ├── Models/                      # Firestoreドキュメントに対応するCodableモデル
│   ├── Views/                       # SwiftUI画面（Login/Onboarding/Home/Schedule/Calendar/
│   │                                 #   Category/Excuse/Garden〔振り返り〕/AppLock/Components）
│   ├── ViewModels/                  # 画面ごとのビジネスロジック（MVVM）
│   ├── Services/                    # Firebase・通知・Live Activity・Screen Time等の外部連携層
│   ├── Utilities/                   # 元開始日を保つ時間区間・配置計算、計測状態・選択計算
│   ├── Extensions/                  # 共通拡張（日付計算・カラー・デザインシステム）
│   └── Resources/                   # デザイントークン・JapaneseHolidays.csv・GoogleService-Info.plist（後者はGit管理外）
├── TimeManagerWidget/                # Widget Extension（Live Activity・ホーム画面ウィジェット）
├── TimeManagerScreenTimeMonitor/     # DeviceActivityMonitor拡張（アプリ利用制限のしきい値監視）
├── TimeManagerActivityReport/        # DeviceActivityReport拡張（残り利用時間のライブ表示）
├── TimeManagerTests/                 # XCTestユニットテスト
├── design/                           # 設計書一式（requirements/architecture/setup/business/
│                                     #   basic_design/detailed_design）
└── firestore.rules                   # Firestoreセキュリティルール
```

各ファイルの役割は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) の「ディレクトリ構成」節にまとめています。

---

## 設定ファイル・Xcodeプロジェクト設定

このプロジェクトはWebアプリではないため、`.env`は使いません。機密情報と権限は、以下の設定ファイルとXcode Capabilityで管理します。

| 項目 | 必須 | 内容 | 取得場所 |
|---|---|---|---|
| `GoogleService-Info.plist` | ✅ | Firebase接続情報。`TimeManager/Resources/`に配置し**Gitにコミットしない** | Firebase Console → プロジェクト設定 → 全般 |
| Bundle Identifier | ✅ | Apple Developer Portal・Firebase Console双方でアプリを一意に識別 | Xcodeプロジェクト設定 |
| Sign in with Apple Capability | ✅ | ログイン機能に必須 | Xcode → Signing & Capabilities |
| Time Sensitive Notifications | ✅ | リマインド・フォローアップ通知に必須 | Xcode → Signing & Capabilities |
| Live Activities対応 | ✅ | Info.plistの`NSSupportsLiveActivities = YES`（project.ymlで管理） | project.ymlの`TimeManager`ターゲット設定 |
| App Groups | ✅ | ウィジェット・Screen Time拡張とのデータ共有（`group.com.hoshikenta.timemanager`） | Xcode → Signing & Capabilities |
| Family Controls | ✅ | アプリ利用制限機能に必須（Development扱いなら申請不要） | Xcode → Signing & Capabilities |
| `firestore.rules` | ✅ | Firestoreセキュリティルール。プライベート予定の`privateEvents`も含む | `firebase deploy --only firestore:rules`でデプロイ |

> Firebase iOS SDKは`11.9.0`に固定しています。範囲指定は使えません。理由は[よくある問題](#よくある問題)を参照してください。

設定項目の一覧は [`design/TimeManager_architecture.md`](design/TimeManager_architecture.md) の「環境変数・Xcodeプロジェクト設定」節を参照してください。手順は [`design/TimeManager_setup.md`](design/TimeManager_setup.md) にあります。

---

## よくある問題

**Firebase SDKのビルドが失敗する**

原因：`firebase-ios-sdk`を範囲指定（Up to Next Major Version等）で追加すると、Swift 5.10限定構文を使う11.10.0以降や、swift-tools-version 6.0を要求する12.x系が選ばれます。Xcode 15.2（Swift 5.9）ではビルドできません。
対処：Swift Package Managerで追加する際は、Dependency Ruleを「Exact Version」にして`11.9.0`を指定してください。

**Gemini API関連の機能が動かない・実装されていない**

原因：固定している11.9.0には`FirebaseAI`パッケージがありません。また、利用中のGemini APIアカウント（Google AI Studio発行）と、ビルド可能な旧SDK（Vertex AI専用）の対象が一致していません。このため、自然言語登録、AIフィードバック、週次レポート、誓いカードは保留しています。
対処：macOSとXcodeを更新するか、Vertex AI用のGCPプロジェクトを用意してから再開します。

**アプリ利用制限（アプリロック）機能がシミュレータで動かない**

原因：`FamilyActivityPicker`と`DeviceActivityReport`は、シミュレータでは実データを扱えません。
対処：実機でビルドして確認してください。

**しきい値に達してもアプリがロックされない**

原因：`DeviceActivityEvent`のしきい値発火（`eventDidReachThreshold`）には、Apple側で報告されている信頼性の問題があります。
対処：アプリでは、監視を再登録する前に必ず一度停止するなどの対策を入れています。ただし、Apple非公開の内部実装に起因するため、完全に解消できる保証はありません。

**プライベート予定を保存できない**

確認：サインイン状態と、`privateEvents`を含むFirestoreルールが反映済みかを確認してください。ネットワークなど一時的な失敗では、入力を残したまま再試行できます。
対処：ルールの本番反映には対象と影響を確認した明示承認が必要です。承認後に`firebase deploy --only firestore:rules`を実行してください。

改善版では、終了日を開始日以降にし、色は不透明な6桁RGBで指定します。期間や色の検証・保存に失敗しても、予定名・開始日・終了日・メモ・色は保持されます。
