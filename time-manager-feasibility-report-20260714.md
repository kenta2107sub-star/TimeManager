---
title: TimeManager（時間管理スマホアプリ） 実現可能性調査レポート
date: 2026-07-14
generated_by: service-feasibility-research skill
caution: 本レポートのコスト・収益予測は概算・推測であり、実際の結果を保証するものではありません。
---

# TimeManager 実現可能性調査レポート

## 1. サービス概要

「朝の読書など、やると決めたことができない」「就寝時刻を決めても守れない」という自分自身の課題を解決するための時間管理スマホアプリ。①1日の時間管理（タイムスケジュール）②決めたことを守るための自分への制限機能③カレンダー機能、の3本柱で構成し、将来的に機能を拡張していく方針。現時点では個人利用が起点だが、将来的な一般公開・収益化の可能性も視野に入れている。

---

## 2. 技術的実現可能性

| 評価軸 | 内容 |
|--------|------|
| 総合評価 | △ 要検討（時間管理・カレンダー機能自体は容易だが、「制限機能」はOSの制約が大きい） |
| 技術成熟度 | 時間管理・カレンダーUIは実用段階。アプリ使用の「制限」機能はOS標準APIが存在するが、審査・権限のハードルが高い |
| 主要技術・API | iOS：FamilyControls / ManagedSettings / DeviceActivity（Screen Time API群）、EventKit（カレンダー）<br>Android：UsageStatsManager、AccessibilityService、CalendarProvider |
| 技術的ボトルネック | 「時間を守るための制限」の実装 |

### 制限機能の実現方法（重要）

- **iOS**：Screen Time API（FamilyControls / ManagedSettings / DeviceActivity）を使うと、指定時間帯に特定アプリの起動をブロックできる。ただし**Appleへの事前承認申請が必須**で、承認まで2週間〜5週間かかった事例が報告されている。個人開発では入手性・審査通過が最大のリスク。
- **Android**：`PACKAGE_USAGE_STATS`権限（ユーザーが設定画面から手動許可）でアプリ使用状況は取得できるが、アプリ起動そのものを強制ブロックするには「アクセシビリティサービス」や「デバイス管理者権限」などより強い権限が必要になりやすく、Google Playの審査でも用途外利用とみなされるリスクがある。
- 上記より、**MVPでは「ハードなブロック」ではなく「通知・リマインド・記録による行動促進（ソフトな制限）」から始め、OS審査状況を見ながら段階的にハード制限を追加する設計**が現実的。

---

## 3. 市場規模（TAM / SAM / SOM）

> ⚠️ 以下の数値はweb検索で取得した公開データをもとにした推計です。

| 指標 | 規模 | 根拠・出典 |
|------|------|-----------|
| TAM（習慣化アプリ世界市場） | 約17億ドル（2025年）→ 52億ドル（2034年予測） | Habit Tracking Apps Market Research（複数の市場調査会社の推計値） |
| SAM（ウェルネス管理アプリ市場） | 約260億ドル（2025年）→ 685億ドル（2034年予測） | Wellness Management Apps Market |
| SOM（個人開発初期の現実的獲得目標） | 数千〜1万ダウンロード規模 | 個人開発アプリの一般的な初期実績を参考にした推計 |

市場は明確な成長トレンド。北米が最大シェア（38.4%）だが、アジア太平洋地域がCAGR16.5%超で最速成長中。生活習慣・デジタルウェルビーイングへの関心の高まりが成長ドライバー。

---

## 4. 競合・既存サービス分析

| サービス名 | 概要 | 料金 | 強み | 弱み |
|------------|------|------|------|------|
| Forest | 木を育てるゲーミフィケーションで集中を促す（アプリを直接ブロックする機能は限定的） | 無料＋買い切り課金 | 高い認知度・楽しいUX | 「時間管理」「制限」の厳密さは弱い |
| Opal | iOS特化。AI分析・Deep Focusモードで強めのブロック | サブスク | 分析機能が豊富 | iOSのみ、Screen Time権限層の抜け道が指摘されている |
| Freedom | iOS/Android/Mac/Windows/Chrome対応、アプリ・サイトブロック | サブスク | クロスプラットフォームで唯一の本格ブロック対応 | UIがシンプルすぎる/学習コスト |
| One Sec | ブロックせず「一呼吸」の遅延を挟む方式 | サブスク | 心理的ハードルが低い | 強制力が弱い |
| Streaks / Habitify / Way of Life | 習慣トラッキング特化 | 無料〜買い切り/サブスク | 習慣記録のUXが洗練 | 時間管理・カレンダー統合・制限機能は弱い |

### 競合ポジショニング

```
高機能（制限の強さ）
  ↑
  |  [Opal]          [TimeManager案]
  |  [Freedom]        （時間管理＋カレンダー＋段階的制限を統合）
  |
  |       [One Sec]
  |
  +——————————————————→ 低価格 → 高価格
  |  [Streaks][Habitify]
  |  [Forest]
  ↓
低機能（習慣記録のみ）
```

既存サービスは「習慣記録」「アプリブロック」のいずれかに特化しており、**1日の時間割（タイムスケジュール）×カレンダー連携×行動制限を1つに統合したアプリは手薄**。ここが差別化余地。ただし競合の認知度・実績は高く、後発としての訴求ポイントの明確化が必須。

---

## 5. 開発コスト概算

> ⚠️ 以下は概算です。実際の費用は要件・開発体制により大きく異なります。

### MVPフェーズ

| 規模 | 概算費用 | 主な内訳 |
|------|----------|---------|
| 個人開発（自分でコーディング） | 実費のみ 約2万円〜 | Apple Developer Program（年間$99≈¥15,000）＋Google Play（一括$25≈¥3,800）＋Firebase無料枠内なら¥0 |
| 小規模チーム（一部外注） | 100万〜300万円 | Flutterエンジニア月額60万〜110万円が目安 |
| 外注・中規模 | 200万〜800万円 | 独自バックエンドAPI構築を含む場合 |

### フルプロダクトフェーズ

| 規模 | 概算費用 | 主な内訳 |
|------|----------|---------|
| 個人開発 | 数万円〜（実費中心） | ストア年会費＋インフラ実費 |
| 小規模チーム | 300万〜600万円 | 機能拡張・デザイン外注含む |
| 外注・中規模 | 800万円〜 | フルスクラッチ開発の場合 |

---

## 6. 運用コスト概算（月次）

> ⚠️ 以下は概算です。ユーザー数・トラフィックにより変動します。

| 項目 | 個人開発 | 小規模 | 中〜大規模 |
|------|----------|--------|-----------|
| サーバー・インフラ（Firebase） | ¥0〜（無料枠内） | ¥1万〜5万円 | ¥5万〜20万円〜 |
| Apple Developer Program | 月割り約¥1,200 | 同左 | 同左 |
| Google Play（初回一括のみ） | ¥0（初年度のみ¥3,800） | 同左 | 同左 |
| ドメイン・その他 | ¥0〜数百円 | 数百円〜 | 数千円〜 |
| **月次合計** | **¥1,200〜** | **¥1万〜5万円** | **¥5万〜20万円〜** |

Firebase Spark（無料）プランはFirestore：1日5万回読取／2万回書込、Authentication：MAU5万人まで無料などの枠があり、個人開発の初期段階では実質無料で運用可能。

---

## 7. 開発期間の目安

| フェーズ | 個人開発 |
|----------|----------|
| MVP完成まで | 約1.5〜3ヶ月（30〜60人日） |
| Screen Time API（iOS）承認待ち | 別途2〜5週間（MVP開発と並行して早期申請が望ましい） |
| フルリリースまで | 3〜6ヶ月程度 |

個人開発（副業・週末開発）の場合、実働時間の制約により上記より長くなる可能性が高い。特にiOSの「制限機能」を含める場合は審査待ち期間をスケジュールに織り込む必要がある。

---

## 8. 推奨技術スタック

| レイヤー | 推奨技術 | 選定理由 | 代替候補 |
|----------|----------|---------|---------|
| フロントエンド | Flutter | 個人開発でiOS/Android同時対応でき、市場動向でもFlutterがやや優位との情報あり | React Native |
| バックエンド | Firebase（Firestore + Authentication） | 無料枠が大きく個人開発向き、インフラ管理不要 | Supabase |
| カレンダー連携 | iOS：EventKit／Android：CalendarProvider（端末カレンダー連携） | OS標準カレンダーとの同期が可能 | Google Calendar API（将来の共有機能拡張時） |
| 制限機能 | iOS：FamilyControls/ManagedSettings/DeviceActivity／Android：UsageStatsManager＋通知ベースのソフト制限 | ハード制限はiOSがAPI提供、Androidは制約が強いためソフト制限中心で設計 | — |
| 通知 | ローカル通知＋Firebase Cloud Messaging | リマインド・制限通知の基盤 | — |

【技術調査メモ】：本レポートは検索ベースの調査であり、Flutter/Firebase/Screen Time APIの正確なバージョン・仕様はPhase 2（設計）でarchitecture-writerスキル使用時にcontext7プラグイン等で改めて公式ドキュメントを確認する。

---

## 9. リスク評価マトリクス

| 分類 | リスク内容 | 深刻度 | 発生確率 | 優先度 | 対策 |
|------|-----------|--------|---------|--------|------|
| 技術 | iOS Screen Time API（Family Controls）の事前承認が下りない・大幅に遅延する | 高 | 中 | 🔴 | MVPでは通知ベースのソフト制限から開始し、承認と並行して段階導入する |
| 技術 | Androidの強制ブロック実装がGoogle Play審査でリジェクトされる（権限の目的外使用と判断） | 高 | 中 | 🔴 | ソフト制限中心の設計にし、強制ブロックは慎重に検討 |
| 市場・競合 | Forest / Opal / Freedom等、認知度の高い競合との差別化が伝わりにくい | 中 | 高 | 🟡 | 「時間管理×カレンダー×制限」の統合という訴求を明確化する |
| 運用・財務 | 個人開発でサブスクを継続運用する負荷（機能追加を継続しないと解約されやすい） | 中 | 高 | 🟡 | 最初は個人利用中心・無料運用とし、収益化は利用実績が出てから検討 |
| 法律・規制 | 生活習慣・利用状況データを扱うためプライバシーポリシー整備が必要 | 中 | 中 | 🟡 | 一般公開前にプライバシーポリシーを整備し、データ利用目的を明示する |

---

## 10. 収益予測（3シナリオ）

> ⚠️ この項目は推測に基づく試算です。実際の収益を保証するものではありません。

### 収益化モデルの選択肢

| モデル | 概要 | 向いているケース |
|--------|------|----------------|
| フリーミアム＋サブスク | 基本無料＋高度な制限機能等を有料化 | 習慣化アプリで最も一般的な形態 |
| 買い切り課金 | 一度の購入で機能開放 | 継続開発の負荷を抑えたい場合 |
| 広告収益 | 無料提供＋広告 | 大量ユーザー獲得後向き。今回はUXを損ねやすく非推奨 |

### シナリオ別収益試算（月次・月額280円想定）

| シナリオ | 個人開発 | 前提条件 |
|----------|----------|---------|
| 悲観 | 〜¥1万円 | 有料転換ユーザー数十人 |
| 現実 | ¥5万〜20万円 | 有料ユーザー200〜700人程度 |
| 楽観 | ¥50万円〜 | 有料ユーザー1,800人以上（新規サブスクアプリの上位17.3%が到達する月15万円ラインを超える水準） |

### 収益化確率の推定

新規サブスクアプリのうち2年以内に月1,000ドル（約15万円）に到達するのは17.3%というデータがあり、収益化には相応の期間・継続開発が必要。個人開発の場合、損益分岐点（実費数万円）自体は低いため「赤字リスク」は小さいが、「本格的な収益化」には時間がかかる前提で臨むのが妥当。

---

## 11. 総評・Go / No-Go 判断

### 総合スコア

| 評価軸 | スコア（5点満点） | コメント |
|--------|----------------|---------|
| 技術的実現可能性 | 3/5 | 時間管理・カレンダーは容易。制限機能はOS制約でハードルあり |
| 市場の魅力度 | 4/5 | 市場は成長中、ニーズも本人の実体験に基づき明確 |
| 競合優位性 | 3/5 | 「統合型」の差別化余地はあるが後発 |
| 収益性 | 2/5 | 個人開発の実費は低いが本格収益化には時間がかかる |
| 参入障壁の低さ | 4/5 | 個人利用スタートなら実費数万円で開始可能 |
| **総合** | **16/25** | |

### 判断

⚠️ **Conditional Go**：以下の条件を満たせば開発を進めることを推奨する。

- MVPのスコープを「1日の時間管理（タイムスケジュール）＋カレンダー機能＋通知ベースのソフトな制限」に絞り、OSレベルのハードブロック（Screen Time API等）は承認状況を見ながら段階的に追加する
- 一般公開・収益化は「まず個人利用で効果を検証してから」判断する（現時点で収益化を前提にした過剰投資はしない）

### 推奨アクション（次の3ステップ）

1. MVPスコープを上記の条件で確定し、Phase 2（設計フェーズ）でrequirements.mdを作成する
2. 対象プラットフォームを決定する（個人利用のみなら自分の端末のOSに合わせてiOS/Androidいずれかから着手し、将来の一般公開に備えるならFlutterでのクロスプラットフォーム開発を検討する）
3. iOSでハード制限機能を将来的に含める場合は、早期にFamily Controls配布用資格の申請を行い、審査状況を見ながら実装可否を判断する

---

## 情報源

- [【2026年】習慣化アプリおすすめ8選 - アプリブ](https://app-liv.jp/lifestyle/all/3811/)
- [Opal, Forest, Freedom: 5 Screen Time Apps Ranked (2026) | Unstar](https://unstar.app/blog/opal-forest-freedom-one-sec-jomo-screen-time-apps-ranked-2026)
- [The 7 Best App Blockers in 2026 — Blok](https://www.blok.so/resources/best-app-blockers-2026)
- [Habit Tracking Apps Market Research Report 2034](https://dataintelo.com/report/habit-tracking-apps-market)
- [Wellness Management Apps Market Size to Hit USD 80.85 Billion by 2035](https://www.precedenceresearch.com/wellness-management-apps-market)
- [【SwiftUI】ScreenTimeAPIを使って他アプリの使用を制限する方法](https://zenn.dev/flutteruniv_dev/articles/e7d61e5e922631)
- [【iOS】Screen Time APIを使ったアプリを申請するときの落とし穴 - Qiita](https://qiita.com/toshi586014/items/806881afceb9c30d2a12)
- [Configuring Family Controls | Apple Developer Documentation](https://developer.apple.com/documentation/xcode/configuring-family-controls)
- [Android UsageStatsManager - Tracking App Usage with Ease](https://ciit-training.com/en/2024/09/16/android-usagestatsmanager-tracking-app-usage-with-ease/)
- [Request runtime permissions | Privacy | Android Developers](https://developer.android.com/training/permissions/requesting)
- [Flutterアプリ開発費用の相場｜メリットと選び方 | 株式会社LASSIC](https://lassic.co.jp/media/column/flutter-app-cost/)
- [Screen Time APIを用いたiOSアプリをストアにリリースするまで - Qiita](https://qiita.com/segawanko/items/22ee9e7766eb1450bad1)
- [【まず月1万円】個人開発の収益手段「広告・サブスク・買い切り」の違いと最適な選び方 | micro exits](https://micro-exits.dev/blog/0194bc38-ff83-74c8-bd6d-7374a67793f6)
- [Firebase pricing plans | Firebase Documentation](https://firebase.google.com/docs/projects/billing/firebase-pricing-plans)
- [【保存版】MVP開発 工数目安ガイド｜機能別・フェーズ別に徹底解説](https://nocoderi.co.jp/2025/05/02/%E3%80%90%E4%BF%9D%E5%AD%98%E7%89%88%E3%80%91mvp%E9%96%8B%E7%99%BA-%E5%B7%A5%E6%95%B0%E7%9B%AE%E5%AE%89%E3%82%AC%E3%82%A4%E3%83%89%EF%BD%9C%E6%A9%9F%E8%83%BD%E5%88%A5%E3%83%BB%E3%83%95%E3%82%A7/)
- [アプリ公開費用｜iOS年$99・Google一律$25と配信手順【2026年版】](https://www.tekural.com/blog/app-release-cost-comparison)
- [第三者が作成したプラットフォームやアプリを活用する場合の留意事項｜個人情報保護委員会](https://www.ppc.go.jp/news/careful_information/use_AP_provided_by_3rdparty/)
