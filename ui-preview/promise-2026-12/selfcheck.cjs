"use strict";
// 使い方：node ui-preview/promise-2026-12/selfcheck.cjs（Playwright と Chromium が必要）
const { chromium } = require("playwright");
const assert = require("node:assert");
const path = require("node:path");
(async () => {
  const browser = await chromium.launch();
  const page = await browser.newPage({ viewport: { width: 390, height: 844 } });
  const errors = [];
  page.on("pageerror", error => errors.push(error.message));
  await page.goto("file://" + path.join(__dirname, "index.html"));
  const scene = name => page.locator("#scenes").getByRole("button", { name, exact: true }).click();
  const press = name => page.locator("#device").getByRole("button", { name, exact: false }).first().click();
  const flip = name => page.getByRole("switch", { name, exact: true }).click();
  const shows = async text => assert((await page.locator("#device").innerText()).includes(text), `表示がない：${text}`);
  const hides = async text => assert(!(await page.locator("#device").innerText()).includes(text), `残っている：${text}`);

  await scene("22:30の流れ");
  await press("22:40"); await shows("まだ始めていません（2回目）");
  await press("開始（カメラを開く）"); await shows("歯磨き粉のバーコード");
  await press("違う物を読む"); await shows("登録した物と違います");
  await press("歯磨き粉を読む"); await shows("22:40に始めました（10分の遅れ）");
  await press("SNSを開いてみる"); await shows("このAppは制限されています");
  await scene("22:30の流れ"); await press("22:30"); await press("開始（カメラを開く）");
  await press("読めないとき"); await press("60秒待って始める"); await shows("バーコードなし");
  await press("22:20"); await press("SNSを開いてみる"); await shows("ロックの時間外");

  await scene("予定の設定");
  assert(await page.locator("#foot button").isEnabled(), "直す画面で保存できる");
  const summary = () => page.locator('.k[role="img"]').getAttribute("aria-label");
  assert((await summary()).includes("バーコードを読むと開始"));
  for (const name of ["知らせる", "バーコード", "アプリ休み"]) await flip(name);
  assert(!/バーコード|使えなく|知らせます/.test(await summary()), "3つとも切ったとき");
  await scene("22:30の流れ"); await press("22:40"); await shows("催促が切ってある");
  await press("開始"); await shows("22:40に始めました");
  await press("SNSを開いてみる"); await shows("ロックの時間外");
  await scene("アプリロック"); await shows("約束と連動するロックはありません");

  await scene("予定の設定"); await flip("アプリ休み"); await press("1時間半"); await press("アプリ休みを細かく決める"); await press("0:00まで"); await press("これでよし");
  await scene("アプリロック"); await shows("22:30 〜 0:00"); await shows("約束と連動");
  await scene("約束の変更"); await press("23:00に遅らせる"); await press("明日から変える"); await shows("23:00開始に変更");
  await press("取り消す"); await hides("23:00開始に変更");
  await scene("設定"); await press("オフを試す"); await shows("オフの間、ロックは効きません");
  await press("終了だけ"); await shows("遅れは0分です");
  await scene("ホーム");
  // 赤い線が枠の一番上に来ること。夜遅くは、下の余白がないと届かない
  const gap = () => page.evaluate(() => document.querySelector(".pin").getBoundingClientRect().top - document.querySelector(".inner").getBoundingClientRect().top);
  const over = () => page.locator('.band[data-over="true"]').count();
  const tool = name => page.locator("#tools").getByRole("button", { name, exact: true }).click();
  for (const [time, ended] of [["14:00", 2], ["20:50", 3], ["22:45", 4], ["23:50", 4]] /* 寝る準備は上で0:00までに変えている */) {
    await tool(time);
    const top = await gap();
    assert(top >= 0 && top <= 20, `${time}の赤い線の位置：${top}`);
    assert.strictEqual(await over(), ended, `${time}の終わった予定`);
  }
  await shows("朝の運動"); // 終わった予定の名前は残す
  // ホームのタブ：画面は一番上へ、時間の予定は赤い線の位置へ
  await tool("20:50");
  const place = (inner, outer) => page.evaluate(([i, o]) => { document.querySelector(".inner").scrollTop = i; document.getElementById("screen").scrollTop = o; }, [inner, outer]);
  const outer = () => page.evaluate(() => document.getElementById("screen").scrollTop);
  const home = async () => { await press("ホームのタブ"); await page.waitForTimeout(900); };
  await place(0, 200); await home();
  assert.strictEqual(await outer(), 0); assert((await gap()) >= 0 && (await gap()) <= 20, "途中から押したとき");
  await place(300, 0); await home();
  assert((await gap()) >= 0 && (await gap()) <= 20, "一番上で押したとき");
  await press("翌日"); await shows("12月31日（木）"); await place(0, 200); await home(); await shows("12月31日（木）");
  await home(); await shows("12月30日（水）"); assert((await gap()) >= 0 && (await gap()) <= 20, "今日へ戻ったとき");
  // 曜日ごとの絵。約束の数が変わっても描け、開始で状態が変わる
  const picture = () => page.locator("#pic").getAttribute("aria-label");
  const names = [];
  for (const day of "月火水木金土日") { await tool(day + "曜日"); names.push(await picture()); }
  assert.strictEqual(new Set(names).size, 7, "7つの絵が違うこと");
  await scene("予定の設定"); await flip("バーコード"); await scene("ホーム"); // 上でオフにしたので戻す
  await tool("月曜日"); await tool("22:45"); await shows("出発待ち 15分");
  await press("開始"); await shows("歯磨き粉のバーコード"); await press("歯磨き粉を読む"); await press("ホームの絵を見る");
  await shows("計測中"); await hides("出発待ち");
  await page.locator("#tools summary").click();
  for (const count of ["1件", "なし", "いつもどおり"]) for (const day of "月火水木金土日") { await tool(count); await tool(day + "曜日"); assert((await page.locator("#pic").innerHTML()).length > 500, count + day); }
  await scene("設定"); await press("いつも同じ"); await press("水そう");
  await scene("ホーム"); for (const day of "月日") { await tool(day + "曜日"); assert.strictEqual(await picture(), "水そうの絵"); }
  // 新しい予定は、絵を1つ押して保存するだけ
  await tool("水曜日"); await tool("14:00"); await press("時間の予定を追加");
  assert(await page.locator("#foot button").isDisabled(), "絵を選ぶ前は保存できない");
  await page.locator(".cats button", { hasText: "運動" }).click(); await press("保存"); await shows("「運動」を作りました"); await shows("21:00〜21:30");
  // 曜日：全部で毎日、なしで1回だけ
  await scene("予定の設定"); for (const d of "土日") await press(d + "曜"); await shows("毎日");
  for (const d of "月火水木金土日") await press(d + "曜"); await shows("12月30日だけ");
  for (const d of "月火水木金") await press(d + "曜"); await shows("平日");
  assert.deepStrictEqual(errors, []);
  console.log("合格");
  await browser.close();
})().catch(error => { console.error(error); process.exit(1); });
