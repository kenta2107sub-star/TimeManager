"use strict";

const $ = selector => document.querySelector(selector);
const screen = $("#screen"), device = $("#device"), sheetLayer = $("#sheet-layer"), dialog = $("#dialog");

/** 属性と子要素から要素を作る。文字は必ずテキストとして入れる。 */
function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value === undefined || value === false) continue;
    if (key === "onclick") node.onclick = value;
    else node.setAttribute(key, value === true ? "" : value);
  }
  node.append(...children.flat().filter(child => child !== null && child !== undefined && child !== false));
  return node;
}
const button = (label, onclick, className, props = {}) => el("button", { type: "button", class: className, onclick, ...props }, label);
const row = (...children) => el("div", { class: "row" }, ...children);
const banner = text => el("div", { class: "notice-area toast" }, el("div", { class: "banner", role: "status" }, el("p", {}, text)));

/** 端末の枠の中で、下から選択肢を出す。choices は [名前, 動き, 補足, 種類] */
let sheetReturn = null;
function choose(title, text, choices) {
  sheetReturn = document.activeElement;
  $("#dialog-title").textContent = title;
  $("#dialog-title").hidden = !title;
  $("#dialog-text").textContent = text ?? "";
  $("#dialog-text").hidden = !text;
  $("#dialog-choices").replaceChildren(...choices.map(([label, run, note, kind]) =>
    el("button", { type: "button", class: kind, onclick: () => { closeSheet(); run?.(); } }, label, note && el("small", {}, note))));
  sheetLayer.hidden = false;
  screen.inert = true;
  dialog.querySelector("button").focus();
}
function closeSheet() {
  sheetLayer.hidden = true;
  screen.inert = false;
  if (sheetReturn?.isConnected) sheetReturn.focus();
}
sheetLayer.addEventListener("click", event => { if (event.target === sheetLayer) closeSheet(); });
sheetLayer.addEventListener("keydown", event => {
  if (event.key === "Escape") return closeSheet();
  if (event.key !== "Tab") return;
  const all = [...dialog.querySelectorAll("button")];
  const edge = event.shiftKey ? all[0] : all.at(-1);
  if (document.activeElement === edge) { event.preventDefault(); (event.shiftKey ? all.at(-1) : all[0]).focus(); }
});

let version = "after", sceneIndex = 0, theme = "light", state = {};
const after = () => version === "after";
const set = patch => { Object.assign(state, patch); draw(); };
const clock = minutes => `${Math.floor(minutes / 60)}:${String(minutes % 60).padStart(2, "0")}`;

const scenes = [
  {
    name: "ホームと計測",
    title: "いつ止めればいいかが、見て分かる",
    notes: [
      "計測中のパネルに「あと12分」「8分超過」を出す",
      "「キャンセル」を「取り消す」に変え、確認を1回はさむ",
      "遅れのバッジと、空の上の日付を読める濃さにする",
      "「いま／次の約束」を1行出し、探さずに開始できる"
    ],
    hint: "「取り消す」と「開始」を押してみてください",
    initial: () => ({ running: true, over: false, next: false, message: "" }),
    actions: () => [
      ["終わる12分前", () => set({ over: false, running: true, message: "" }), !state.over],
      ["8分過ぎたとき", () => set({ over: true, running: true, message: "" }), state.over]
    ],
    draw() {
      const isNew = after(), over = state.over;
      const stop = () => set({ running: false, message: isNew ? (over ? "8分の遅れで終わりました" : "遅れなしで終わりました") : "" });
      const cancel = () => isNew
        ? choose("計測を取り消しますか？", "9:00の開始の記録は消え、未実施に戻ります。", [
            ["計測を取り消す", () => set({ running: false, message: "計測を取り消しました" }), null, "danger"], ["計測を続ける"]])
        : set({ running: false });
      const startNext = () => set({ next: true, message: "「仕事の資料」を開始しました" });
      const band = (time, title, range, color, side) => el("div", { class: "axis" }, el("time", {}, time),
        el("div", { class: "band", style: `background:${color}` }, el("div", { class: "stack" }, el("strong", {}, title), el("small", {}, range)), side));
      return [
        el("div", { class: "body" },
          el("div", { class: "sky" }, el("div", { class: "date-plate" }, el("b", {}, "26"), el("i"), el("span", {}, "12月", el("span", {}, "土")))),
          isNew && el("div", { class: "next" },
            el("div", { class: "stack grow" }, el("small", {}, state.next ? "いま" : "次の約束"), el("strong", {}, "10:30 仕事の資料"),
              el("span", { class: "muted" }, state.next ? "11:30まで" : over ? "あと22分で始まります" : "あと42分で始まります")),
            !state.next && button("開始", startNext, "act")),
          el("div", { class: "section-title" }, "時間の予定", button("＋", () => {}, "link", { "aria-label": "時間の予定を追加" })),
          band("07:00", "朝の運動", "07:00〜07:30", "#51CF66", el("div", { class: "badge slow" }, "8分の遅れ")),
          band("08:00", "勉強", "08:00〜08:45", "#F4A261", el("div", { class: "badge clean" }, "遅れなし")),
          band("09:00", "朝の読書", "09:00〜10:00", "#FF6B6B", !state.running && el("div", { class: over ? "badge slow" : "badge clean" }, state.message.includes("取り消") || !isNew ? "未実施" : over ? "8分の遅れ" : "遅れなし")),
          band("10:30", "仕事の資料", "10:30〜11:30", "#4DABF7", !state.next && button("▶ 開始", startNext, "act"))),
        state.message && !state.running && isNew && el("div", { class: "notice-area", style: "padding:0 12px 6px" }, el("div", { class: "banner", role: "status" }, el("p", {}, state.message))),
        state.running && el("div", { class: "dock" },
          row(el("span", { class: "top" }, "朝の読書"), el("span", { class: "muted" }, isNew ? "〜10:00" : "12月26日　1/1")),
          row(el("span", { class: "elapsed tabular" }, over ? "01:08:12" : "00:48:12"),
            isNew && el("span", { class: `left ${over ? "late" : ""}` }, over ? "8分超過" : "あと12分"),
            el("span", { class: "grow" }),
            button("ストップ", stop, "act"), button(isNew ? "取り消す" : "キャンセル", cancel, "quiet", { "aria-label": isNew ? "計測を取り消す" : "キャンセル" })))
      ];
    }
  },
  {
    name: "予定の変更",
    title: "時刻をずらしても、長さが変わらない",
    notes: [
      "60分の予定は、開始を動かしても60分のまま",
      "曜日と「×」の押せる範囲を44ptに広げる（斜線の所。実際のアプリでは見えません）",
      "保存の範囲に、どの日が変わるかを書く",
      "途中で閉じるときは、入力を捨ててよいか確かめる"
    ],
    hint: "「30分遅く」を押してから、「保存」と「キャンセル」を試してください",
    initial: () => ({ start: 1140, end: 1200, days: new Set(["火", "金"]), chips: ["10分前", "5分前"], changed: false, message: "" }),
    actions: () => [],
    draw() {
      const isNew = after();
      const move = by => { const start = state.start + by; set({ start, end: isNew ? start + 60 : start + 30, changed: true, message: "" }); };
      const reset = message => { state = this.initial(); state.message = message; draw(); };
      const save = () => choose(isNew ? "どの回を変えますか？" : "", null, isNew
        ? [["この回だけ", () => reset("12月29日の回だけ変えました"), "12月29日（火）だけが変わります"],
           ["今後すべて", () => reset("今後の予定を変えました"), "今日以降の回が変わります。過去の回と成績は残ります。今日の回が始まっていれば、明日からです"], ["やめる"]]
        : [["この回のみ", () => reset("")], ["今後すべて", () => reset("")], ["キャンセル"]]);
      const close = () => isNew && state.changed
        ? choose("変更を捨てますか？", "まだ保存していません。", [["変更を捨てる", () => reset(""), null, "danger"], ["編集を続ける"]]) : reset("");
      return [
        el("div", { class: "nav" }, button("キャンセル", close), el("h2", {}, isNew ? "予定の編集" : "スケジュール編集"), el("span")),
        el("div", { class: "body" },
          el("div", { class: "field" }, el("h3", {}, isNew ? "予定名" : "タイトル"), el("div", { class: "box" }, "ジム")),
          el("div", { class: "field" }, el("h3", {}, "実施時刻"),
            el("div", { class: "box" }, el("span", { class: "time-pill" }, clock(state.start)), "→", el("span", { class: "time-pill" }, clock(state.end)),
              el("span", { class: `muted ${state.end - state.start === 60 ? "" : "late"}` }, `${state.end - state.start}分`)),
            el("div", { class: "steps" }, button("30分早く", () => move(-30)), button("30分遅く", () => move(30)))),
          el("div", { class: "field" }, el("h3", {}, "曜日"),
            el("div", { class: "weekdays" }, [..."月火水木金土日"].map(day => el("button", {
              type: "button", "aria-pressed": String(state.days.has(day)), "aria-label": `${day}曜`,
              onclick: () => { state.days.has(day) ? state.days.delete(day) : state.days.add(day); set({ changed: true }); }
            }, el("span", {}, day))))),
          el("div", { class: "field" }, el("h3", {}, "事前の通知"),
            el("div", { class: "steps" }, state.chips.map(chip => el("div", { class: "chip" }, el("span", {}, chip),
              button("⊗", () => set({ chips: state.chips.filter(other => other !== chip), changed: true }), undefined, { "aria-label": `${chip}の通知を消す` })))),
            !state.chips.length && el("p", { class: "muted" }, "通知はありません"))),
        state.message && el("div", { class: "notice-area", style: "padding:0 15px 6px" }, el("div", { class: "banner", role: "status" }, el("p", {}, state.message))),
        el("div", { class: "foot" }, button("保存", save, "primary-button"))
      ];
    }
  },
  {
    name: "通知から始める",
    title: "通知を長押しして、そのまま始められる",
    notes: [
      "通知の題を「TimeManager」から予定名に変える",
      "通知を長押しすると「開始」「ストップ」が出る",
      "ウィジェットに、長引いている計測中の予定を必ず残す",
      "ウィジェットの「スタート」を「開始」にそろえる"
    ],
    hint: "通知を押してください（iPhone では長押し）",
    initial: () => ({ open: false, ended: false, result: "" }),
    actions: () => [
      ["開始の通知", () => set({ ended: false, open: false, result: "" }), !state.ended],
      ["終わりの通知", () => set({ ended: true, open: false, result: "" }), state.ended]
    ],
    draw() {
      const isNew = after(), title = state.ended ? "朝の読書" : "仕事の資料";
      const body = state.ended
        ? (isNew ? "まだストップしていません（1回目）" : "朝の読書はまだ完了していません（1回目のお知らせ）")
        : (isNew ? "開始の時間です" : "仕事の資料の時間です");
      const act = () => set({ open: false, result: state.ended ? "ストップを記録しました" : "開始を記録しました" });
      const line = (name, side) => el("li", {}, el("span", {}, name), side);
      return [el("div", { class: "lockscreen" },
        el("p", { class: "big tabular" }, state.ended ? "10:15" : "10:30"),
        el("button", { type: "button", class: "push", "aria-expanded": String(state.open),
          onclick: () => isNew ? set({ open: !state.open, result: "" }) : set({ result: "ホームが開くだけです。開始は、時間軸の中を探して押します" }) },
          row(el("span", {}, isNew ? "TimeManager" : ""), el("span", {}, "今")),
          el("strong", {}, isNew ? title : "TimeManager"), el("p", {}, body)),
        state.open && el("div", { class: "push-actions" }, button(state.ended ? "ストップ" : "開始", act), button("アプリを開く", () => set({ open: false, result: "今日のホームを開きます" }))),
        state.result && el("p", { class: "muted", role: "status" }, state.result),
        el("section", { class: "widget" }, el("h3", {}, "ウィジェット（10:15）"),
          el("ul", {}, isNew && line("朝の読書　15分超過", button("ストップ", () => set({ result: "ストップを記録しました" }))),
            line("10:30 仕事の資料", button(isNew ? "開始" : "スタート", () => set({ result: "開始を記録しました" }))), line("13:00 買い物の準備"), !isNew && line("19:00 ジム"))),
        !isNew && el("p", { class: "muted" }, "計測中の「朝の読書」は、終了時刻を過ぎると消えます"))];
    }
  },
  {
    name: "できなかった理由",
    title: "あと何件かが分かり、1回で記録できる",
    notes: [
      "「あと2件」と、残りの件数を出す",
      "理由を押した時点で記録する（いまは選んでから「記録する」）",
      "押し間違いは、1つ前だけ選び直せる",
      "必ず答える点は変えない"
    ],
    hint: "理由を押してください",
    initial: () => ({ index: 0, selected: null, answers: [] }),
    actions: () => [["最初から", () => { state = scenes[3].initial(); draw(); }]],
    draw() {
      const isNew = after(), items = [["朝の運動", "12月25日"], ["勉強", "12月25日"], ["ジム", "12月24日"]];
      const target = items[state.index];
      if (!target) return [el("div", { class: "body" }, el("div", { class: "done-screen" }, el("h2", {}, "ホーム"), el("p", { class: "muted" }, "3件の理由を記録しました"),
        isNew && button("1つ前を選び直す", () => set({ index: 2, answers: state.answers.slice(0, 2) }), "link")))];
      const record = reason => set({ index: state.index + 1, selected: null, answers: [...state.answers, reason] });
      const tap = reason => {
        if (!isNew || reason === "その他") return set({ selected: reason });
        record(reason);
      };
      const needsButton = !isNew || state.selected === "その他";
      return [
        el("div", { class: "nav" }, el("span"), el("h2", {}, isNew ? "できなかった理由" : "未達成の記録"), el("span")),
        el("div", { class: "body" },
          isNew && row(el("strong", { class: "late" }, state.index === 2 ? "これで最後です" : `あと${items.length - state.index}件`),
            state.index > 0 ? button("1つ前を選び直す", () => set({ index: state.index - 1, selected: null, answers: state.answers.slice(0, -1) }), "link") : el("span", { style: "min-height:44px" })),
          el("p", { class: "question" }, `${target[0]}（${target[1]}）ができなかった理由を教えてください`),
          el("div", { class: "reasons" }, ["忙しかった", "忘れていた", "やる気が出なかった", "その他"].map(reason =>
            button(reason, () => tap(reason), undefined, { role: "radio", "aria-checked": String(state.selected === reason) }))),
          state.selected === "その他" && el("label", { class: "reason-text" }, "くわしい理由", el("textarea", { "aria-label": "くわしい理由" }, "電車が止まっていた"))),
        needsButton && el("div", { class: "foot" }, button("記録する", () => record(state.selected), "primary-button", { disabled: !state.selected }))
      ];
    }
  },
  {
    name: "カレンダー",
    title: "月の文字が読め、今日がすぐ分かる",
    notes: [
      "祝日名・予定名・件数を11ptにし、長い祝日名は短くする",
      "前後の月の日付を、読める濃さにする",
      "今日に丸印を付ける（いまは薄い緑だけ）",
      "文字を大きくする設定では、日付と件数だけの表示に切り替える"
    ],
    hint: "下の「大きい文字」と、日付を押してみてください",
    initial: () => ({ selected: 12, large: false }),
    actions: () => [["標準の文字", () => set({ large: false }), !state.large], ["大きい文字", () => set({ large: true }), state.large]],
    draw() {
      const isNew = after();
      // 2026年11月1日は日曜。11月の最初の3週と、最後の週（12月にかかる）を見せる
      const days = [...Array(14).keys()].map(i => ({ label: i + 1, column: i % 7 })).concat([...Array(7).keys()].map(i => ({ label: i < 2 ? 29 + i : i - 1, column: i, outside: i >= 2, id: 40 + i })));
      const holidays = { 3: ["文化の日", "文化の日"] };
      const privates = { 4: "母の誕生日", 7: "引っ越しの下見", 12: "健康診断" }, counts = { 7: 2 };
      return [el("div", { class: "body" },
        el("div", { class: "month-nav" }, button("‹", () => {}, undefined, { "aria-label": isNew ? "前の月" : undefined }),
          el("p", {}, el("small", {}, "2026"), el("b", {}, "11"), "月"), button("›", () => {}, undefined, { "aria-label": isNew ? "次の月" : undefined })),
        el("div", { class: "month" }, days.map(day => {
          const id = day.id ?? day.label, holiday = !day.outside && !day.id && holidays[day.label];
          const color = day.outside ? "outside" : day.column === 0 || holiday ? "hol" : day.column === 6 ? "sat" : "";
          const total = (privates[id] ? 1 : 0) + (counts[id] ?? 0);
          return el("button", { type: "button", class: `${color} ${id === 10 ? "today" : ""}`, "aria-pressed": String(state.selected === id),
            "aria-label": isNew ? `${day.outside ? 12 : 11}月${day.label}日 ${"日月火水木金土"[day.column]}曜${id === 10 ? "、今日" : ""}${holiday ? `、${holiday[0]}` : ""}、プライベートの予定${total}件` : undefined,
            onclick: () => set({ selected: id }) },
            el("b", {}, String(day.label)), holiday && el("em", {}, holiday[isNew ? 1 : 0]), privates[id] && el("i", {}, privates[id]),
            isNew && state.large ? total > 0 && el("u", {}, `${total}件`) : counts[id] && el("u", {}, `＋${counts[id]}件`));
        })),
        el("p", { class: "muted", style: "margin-top:10px" }, "今日は11月10日。最後の週は、12月にかかる週です"))];
    }
  },
  {
    name: "アプリロック",
    title: "なぜ使えないか、今日あと何分かが分かる",
    notes: [
      "「いまのロック」を一番上にまとめる",
      "今日の上限を、計算ごと見せる",
      "上限が0分の日は「使い切りました」と言わない",
      "未実施の減点は、設定の分数と、その日の一番大きい遅れの大きいほう",
      "時間帯ロックの枠を消す前に、確かめる"
    ],
    hint: "下の3つの日と、「この枠を削除」を試してください",
    initial: () => ({ day: "normal", removed: false }),
    actions: () => [["ふつうの日", () => set({ day: "normal" }), state.day === "normal"], ["上限0分の日", () => set({ day: "zero" }), state.day === "zero"], ["大きく遅れた日", () => set({ day: "gap" }), state.day === "gap"]],
    draw() {
      const isNew = after(), base = 120;
      const rows = { normal: [["朝の運動", 20], ["勉強", 0]], zero: [["ジム", null], ["勉強", 60]], gap: [["朝の読書", 90], ["ジム", null]] }[state.day];
      const worst = Math.max(...rows.map(([, minutes]) => minutes ?? 0));
      const missed = isNew ? Math.max(60, worst) : 60;
      const total = rows.reduce((sum, [, minutes]) => sum + (minutes ?? missed), 0);
      const limit = Math.max(0, base - total), used = Math.min(limit, 72), left = limit - used;
      const remove = () => isNew
        ? choose("「就寝前」の枠を削除しますか？", "明日、アプリを最初に開いたときに消えます。それまではロックが続きます。", [["枠を削除", () => set({ removed: true }), null, "danger"], ["やめる"]])
        : set({ removed: true });
      return [
        el("div", { class: "nav" }, el("span"), el("h2", {}, "アプリロック"), el("span")),
        el("div", { class: "body" },
          isNew && el("section", { class: "now-lock" }, el("h3", {}, "いまのロック"), el("ul", {},
            limit === 0 ? el("li", {}, el("strong", {}, "SNS"), " は、前日の遅れにより今日は使えません")
              : left === 0 ? el("li", {}, el("strong", {}, "SNS"), ` は、今日の${limit}分を使い切りました`)
              : el("li", {}, el("strong", {}, "SNS"), ` は、あと${left}分使えます`),
            el("li", {}, el("strong", {}, "ゲーム"), " は、22:00〜翌7:00にロック"))),
          el("section", { class: "card" }, row(el("h3", {}, "SNS"), el("span", { class: "muted" }, isNew ? "遅れた分を引く" : "時間制限−遅れ時間")),
            el("div", { class: "ring-row" },
              el("div", { class: "ring", style: `--fill:${limit ? Math.round(left / limit * 100) : 0}%` }, el("span", { class: "muted" }, "残り"), el("b", {}, `${left}分`)),
              !isNew && el("div", { class: "stack" }, el("span", { class: "muted" }, "前日の遅れ"), el("strong", { class: total ? "late" : "" }, `合計${total}分 ›`))),
            left === 0 && el("p", { class: "locked-text" }, isNew && limit === 0 ? "前日の遅れにより、今日は使えません" : isNew ? `今日の${limit}分を使い切りました` : "🔒本日の利用時間を使い切りました"),
            isNew && el("div", { class: "formula" }, "今日の上限 ", el("b", {}, `${limit}分`), el("div", { class: "muted" }, `${base}分 − 前日の遅れ ${total}分`),
              el("ul", {}, rows.map(([name, minutes]) => el("li", {}, el("span", {}, name), el("span", { class: minutes === 0 ? "" : "late" }, minutes === null ? `未実施 ${missed}分` : minutes ? `遅れ ${minutes}分` : "遅れなし")))),
              state.day === "gap" && el("p", { class: "muted" }, "未実施は、この日の一番大きい遅れ（90分）に合わせています"))),
          el("section", { class: "card" }, row(el("h3", {}, "就寝前"), state.removed && el("span", { class: "flag" }, isNew ? "明日 削除予定" : "翌日削除予定")),
            el("p", { class: "muted" }, "毎日 22:00〜翌7:00　ゲーム"),
            state.removed ? isNew && button("削除をやめる", () => set({ removed: false }), "link") : button("この枠を削除", remove, "link late")))
      ];
    }
  },
  {
    name: "許可が外れたとき",
    title: "ロックを外したことが、見えるようになる",
    notes: [
      "許可が切れていたら、開いた画面の一番上に出す",
      "戻し方と、外せなくする方法をその場で示す",
      "外した日は、約束を1つ未実施にしたのと同じだけ、戻した翌日の上限から引く",
      "外した日を、振り返りに残す"
    ],
    hint: "「許可を戻す」を押してください",
    initial: () => ({ fixed: false }),
    actions: () => [["許可が外れた状態", () => set({ fixed: false }), !state.fixed], ["戻した後", () => set({ fixed: true }), state.fixed]],
    draw() {
      const isNew = after();
      return [
        el("div", { class: "nav" }, el("span"), el("h2", {}, "ホーム"), el("span")),
        el("div", { class: "body" },
          isNew && !state.fixed && el("section", { class: "alarm", role: "alert" }, el("h3", {}, "アプリロックが外れています"),
            el("p", {}, "スクリーンタイムの許可がオフです。戻すまで、すべてのロックが効きません。"), button("許可を戻す", () => set({ fixed: true }), "act")),
          isNew && state.fixed && el("div", { class: "banner", role: "status" }, el("p", {}, "ロックを戻しました。明日の上限から60分を引きます")),
          isNew && state.fixed && el("section", { class: "card" }, el("h3", {}, "次は外せないようにする"),
            el("p", { class: "muted", style: "margin-top:4px" }, "iPhone のスクリーンタイムに専用の暗証番号をかけ、信頼できる人に預けると、自分では外せなくなります。"), button("設定のしかたを見る", () => {}, "link")),
          el("div", { class: "section-title" }, "時間の予定"),
          el("div", { class: "axis" }, el("time", {}, "10:30"), el("div", { class: "band", style: "background:#4DABF7" }, el("div", { class: "stack" }, el("strong", {}, "仕事の資料"), el("small", {}, "10:30〜11:30")), button("▶ 開始", () => {}, "act"))),
          isNew ? el("section", { class: "card" }, row(el("h3", {}, "振り返り：ロックを外した日"), el("strong", { class: "late" }, "今週2日")), el("p", { class: "muted" }, "12月22日（火）、12月26日（土）"))
            : el("p", { class: "reality" }, "ホームには何も出ません。「アプリロック」のタブを開いたときだけ、許可がないことが分かります"))
      ];
    }
  },
  {
    name: "振り返り",
    title: "悪い数字と、直す予定が分かる",
    notes: [
      "50%未満は警告の色と「要注意」で示す（いまは良い色の緑）",
      "集計した期間の日付を出す",
      "未実施を「12回中3回」と出し、どの予定かを並べる",
      "そこから次の回の編集へ進める"
    ],
    hint: "「次の回を直す」を押してください",
    initial: () => ({ message: "" }),
    actions: () => [],
    draw() {
      const isNew = after();
      const rate = (name, value, color) => {
        const low = value < 50;
        return el("div", { class: "rate" }, row(el("span", {}, name, " ", isNew && low && el("span", { class: "flag" }, "要注意")), el("strong", { class: isNew && low ? "late tabular" : "tabular" }, `${value}%`)),
          el("div", { class: "bar" }, el("i", { style: `width:${value}%;background:${low ? (isNew ? "var(--dusk)" : "var(--leaf-fill)") : color}` })));
      };
      return [
        el("div", { class: "nav" }, el("span"), el("h2", {}, "振り返り"), el("span")),
        el("div", { class: "body" },
          isNew && el("p", { class: "muted" }, "今週　12月20日（日）〜26日（土）"),
          el("section", { class: "card" }, row(el("h3", {}, "実施率"), el("strong", { class: "tabular" }, "75%")), rate("読書", 100, "#3e8fc4"), rate("勉強", 80, "#2e8b84"), rate("運動", 33, "#c79102")),
          el("section", { class: "card" }, row(el("h3", {}, "未実施"), el("strong", {}, isNew ? "12回中3回" : "3回")),
            isNew && el("ul", { class: "missed" }, [["ジム", 2], ["朝の運動", 1]].map(([name, count]) =>
              el("li", {}, el("span", {}, `${name}　`, el("span", { class: "late" }, `${count}回`)), button("次の回を直す", () => set({ message: `「${name}」の次の回の編集を開きます` }), "link"))))),
          el("section", { class: "card" }, row(el("h3", {}, isNew ? "できなかった理由" : "言い訳の傾向"), el("span", { class: "muted" }, "忙しかった 2回")))),
        state.message && banner(state.message)
      ];
    }
  }
];

function draw() {
  const scene = scenes[sceneIndex], focused = document.activeElement?.closest?.("#screen, #scene-actions") && document.activeElement.textContent;
  device.className = `device ${theme} ${after() ? "new" : "old"} ${sceneIndex === 4 && state.large ? "big-text" : ""}`;
  const body = screen.querySelector(".body"), top = body?.scrollTop ?? 0, same = screen.dataset.scene === String(sceneIndex);
  screen.replaceChildren(...scene.draw().filter(Boolean));
  screen.dataset.scene = sceneIndex;
  if (same && screen.querySelector(".body")) screen.querySelector(".body").scrollTop = top;
  document.querySelectorAll("[data-version]").forEach(node => node.setAttribute("aria-pressed", String(node.dataset.version === version)));
  $("#scenes").querySelectorAll("button").forEach((node, index) => node.setAttribute("aria-pressed", String(index === sceneIndex)));
  $("#clock").textContent = sceneIndex === 2 ? (state.ended ? "10:15" : "10:30") : sceneIndex === 0 && state.over ? "10:08" : "9:48";
  $("#note-title").textContent = scene.title;
  $("#note-list").replaceChildren(...scene.notes.map(note => el("li", {}, note)));
  $("#note-hint").textContent = scene.hint;
  $("#scene-actions").replaceChildren(
    ...scene.actions().map(([label, run, pressed]) => button(label, run, undefined, pressed === undefined ? {} : { "aria-pressed": String(pressed) })),
    button("暗い表示", () => { theme = theme === "dark" ? "light" : "dark"; draw(); }, undefined, { "aria-pressed": String(theme === "dark") }));
  if (focused) [...document.querySelectorAll("#screen button, #scene-actions button")].find(node => node.textContent === focused)?.focus({ preventScroll: true });
}
const reset = () => { sheetLayer.hidden = true; screen.inert = false; state = scenes[sceneIndex].initial(); draw(); };

$("#scenes").replaceChildren(...scenes.map((scene, index) => el("button", { type: "button", onclick: () => { sceneIndex = index; reset(); } }, el("span", {}, String(index + 1)), scene.name)));
document.querySelectorAll("[data-version]").forEach(node => { node.onclick = () => { version = node.dataset.version; reset(); }; });
reset();
