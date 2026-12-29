"use strict";

const $ = selector => document.querySelector(selector);
const screen = $("#screen"), device = $("#device"), overlay = $("#overlay"), modal = $("#modal");

/** 属性と子要素から要素を作る。文字は必ずテキストとして入れる。 */
function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value === undefined || value === false || value === null) continue;
    if (key === "onclick") node.onclick = value;
    else node.setAttribute(key, value === true ? "" : value);
  }
  node.append(...children.flat(3).filter(child => child !== null && child !== undefined && child !== false));
  return node;
}
const div = (cls, ...children) => el("div", { class: cls }, ...children);
const span = (cls, ...children) => el("span", { class: cls }, ...children);
const btn = (cls, label, onclick, props = {}) => el("button", { type: "button", class: cls, onclick, ...props }, label);
const color = hex => `--c:${hex}`;
const play = () => el("i", { class: "tri", "aria-hidden": "true" });

/* 選んだもの。画面を変えても残す */
const pick = { hero: "left", band: "soft", theme: "dark" };
/** 本人が押して決めた項目と、見た画面 */
const decided = new Set(), seen = new Set();
const narrow = matchMedia("(max-width: 820px)");
let lastOpen = false;
let version = "after", sceneIndex = 0, state = {}, timer = null;
const isNew = () => version === "after";
const set = patch => { Object.assign(state, patch); draw(); };
const HEX = { meal: "#FFF350", read: "#EE7572", teeth: "#8BF1FF", wake: "#5FC69A" };

/* 確認の窓 */
let returnTo = null;
function ask(title, text, choices) {
  returnTo = document.activeElement?.textContent;
  $("#modal-title").textContent = title;
  $("#modal-text").textContent = text;
  $("#modal-actions").replaceChildren(...choices.map(([label, run, kind]) => btn(kind ?? "", label, () => { closeAsk(); run?.(); })));
  modal.hidden = false;
  screen.inert = true;
  $("#modal-actions button").focus();
}
function closeAsk() {
  modal.hidden = true;
  screen.inert = false;
  [...screen.querySelectorAll("button")].find(node => node.textContent === returnTo)?.focus();
}
modal.addEventListener("keydown", event => {
  if (event.key === "Escape") return closeAsk();
  if (event.key !== "Tab") return;
  const all = [...modal.querySelectorAll("button")], edge = event.shiftKey ? all[0] : all.at(-1);
  if (document.activeElement === edge) { event.preventDefault(); (event.shiftKey ? all.at(-1) : all[0]).focus(); }
});

/* 知らせ。いま：画面の上に割り込み、全体を押し下げる。直した後：上に重ねる */
let notice = null;
function tell(text, options = {}) {
  clearTimeout(timer);
  notice = { text, ...options };
  draw();
  if (options.bad) return;
  const wait = !isNew() ? 5000 : options.action ? 6000 : 3000;
  timer = setTimeout(() => { notice = null; draw(); }, wait);
}
const hush = () => { clearTimeout(timer); notice = null; draw(); };
function oldNotice() {
  if (!notice || isNew()) return null;
  return el("div", { class: `toast-old ${notice.bad ? "bad" : ""}`, role: "status" }, el("p", {}, notice.bad ? "！ " : "✓ ", notice.text),
    notice.action && btn("", notice.action, () => { const run = notice.run; hush(); run?.(); }), notice.bad && btn("", "閉じる", hush));
}
function newNotice() {
  if (!notice || !isNew()) return [];
  return [el("div", { class: `toast ${notice.bad ? "bad" : ""} ${notice.shown ? "" : "rise"}`, role: "status" }, el("span", { class: "mark", "aria-hidden": "true" }, notice.bad ? "!" : "✓"), el("p", {}, notice.text),
    notice.action && btn("text", notice.action, () => { const run = notice.run; hush(); run?.(); }), notice.bad && btn("close", "×", hush, { "aria-label": "閉じる" }))];
}

/* 時間軸。items は [開始の分, 終わりの分, 名前, 時刻の文字, 色, 列, 右側] */
const PX = 1.5;
function axis(items, { now, open, height = 330, group }) {
  const box = el("div", { class: `axis ${pick.band}`, style: `height:${height}px`, "data-open": Math.max(0, open * PX - 8), tabindex: "0", role: "group", "aria-label": "時間の予定。上下に動かせます" },
    el("div", { class: "axis-in", style: `height:${1500 * PX}px` },
      [...Array(25).keys()].map(hour => el("div", { class: "hour", style: `top:${hour * 60 * PX}px` }, `${String(hour).padStart(2, "0")}:00`)),
      items.map(([from, to, name, range, hex, lane, side, look = ""]) => look === "strip" ? btn("band strip", "", group?.run, { style: `${color(hex)};top:${from * PX}px;height:${Math.max(56, (to - from) * PX)}px;left:${48 + lane * 16}px;z-index:${lane}`, "aria-label": `${name}、${range}。重なる予定の一覧を開く` }) : el("div", { class: `band ${look}`, style: `${color(hex)};top:${from * PX}px;height:${Math.max(56, (to - from) * PX)}px;left:${48 + lane * (isNew() ? 16 : 34)}px;z-index:${lane}` },
        btn("", [span("t", name), span("r num", range, !isNew() && el("span", { class: "lockicon", "aria-hidden": "true" }, " ", side ? "🔒" : "🔓"))], () => tell(`「${name}」の編集を開きます`)), side)),
      group && btn("stack", isNew() ? "重なり4件" : "▣ 4", group.run, { style: `top:${group.at * PX}px`, "aria-label": "重なる予定4件を一覧で見る" }),
      now !== undefined && el("div", { class: "now", style: `top:${now * PX}px` }, el("b", {}, `${Math.floor(now / 60)}:${String(now % 60).padStart(2, "0")}`))));
  return box;
}
const startButton = (name, run) => isNew()
  ? btn("act", [play(), "開始"], run, { "aria-label": `${name}、開始` })
  : btn("oldstart", [play(), "開始"], run, { "aria-label": `${name}、開始` });

/* 計測パネル */
function dock({ name = "読書", hex = HEX.read, elapsed = "00:33", left = "あと30分", end = "翌0:31まで", over = false, more, yesterday, stop, cancel, next }) {
  if (!isNew()) {
    const long = elapsed.length > 5 ? elapsed.padStart(8, "0") : `00:${elapsed}`;
    return div("dock-old", div("row", span("b", el("span", { style: "font-size:12px" }, name)), span("grow"), span("xs num", yesterday ? "12月29日" : "12月30日", "　〜", end.replace(/翌|まで/g, "").padStart(5, "0"), "　", more ? "1/2" : "1/1")),
      div("row", span("b num", long), el("span", { class: `b small num ${over ? "late" : ""}`, style: over ? "" : "color:var(--leaf-text)" }, left), span("grow"), btn("stop", "ストップ", stop), btn("x", "取り消す", cancel)));
  }
  const leftFirst = pick.hero === "left";
  return div("dock",
    div("row", el("span", { class: "dot", style: color(hex) }), span("name grow", name), more && btn("text", more, next), btn("more", "…", () => set({ menu: !state.menu }), { "aria-label": "その他の操作", "aria-expanded": String(!!state.menu) })),
    div("row", div("grow", el("div", { class: `hero ${leftFirst && over ? "late" : ""}` }, leftFirst ? left : elapsed),
      el("div", { class: "sub muted num" }, yesterday && "昨日から　", leftFirst ? end : [el("span", { class: `b ${over ? "late" : ""}` }, left), `・${end}`])),
      btn("act big", "ストップ", stop)),
    state.menu && el("div", { class: "menu" }, btn("", "計測を取り消す", cancel)));
}
const cancelAsk = (name, run) => ask("計測を取り消しますか？", `「${name}」の開始の記録は消え、未実施に戻ります。`, [["計測を取り消す", run, "danger"], ["計測を続ける"]]);

const heroChoice = () => ["いちばん大きく見せる数字は、どちらがよいですか", [["あと何分か", () => choose("hero", "left"), pick.hero === "left"], ["計測した時間", () => choose("hero", "elapsed"), pick.hero === "elapsed"]], 2];
const bandChoice = () => ["予定の色は、どちらがよいですか", [["左の線だけ濃く、中はうすい色", () => choose("band", "soft"), pick.band === "soft"], ["全体を濃い色でぬる", () => choose("band", "full"), pick.band === "full"]], 1];
/** 選ぶと、直した後の画面に切り替えて見せる */
function choose(key, value) { pick[key] = value; decided.add(key); version = "after"; draw(); }
const fixed = name => tell(`${name}は、見本では変えられません`);

function home({ day = "today", items, now, open, privateEmpty = true, height = 330, slim, group }) {
  const today = day === "today";
  return div("scroll", slim && div("bar-space"),
    !slim && div("top", div("sky"), div("plate", span("d num", today ? "30" : "31"), div("w", el("span", {}, "12月", isNew() && (today ? "・今日" : "・明日")), el("span", {}, today ? "水曜日" : "木曜日"))),
      btn("step l", el("span", {}, "‹"), () => today ? tell("見本では、今日と明日だけ見られます") : set({ day: "today" }), { "aria-label": "前の日" }), btn("step r", el("span", {}, "›"), () => today ? set({ day: "tomorrow" }) : tell("見本では、今日と明日だけ見られます"), { "aria-label": "次の日" })),
    !slim && isNew() && !today && el("div", { style: "text-align:center;margin-top:4px" }, btn("text", "今日へ戻る", () => set({ day: "today" }))),
    !slim && !isNew() && today && !state.running && el("div", { class: "promise" }, div("grow", el("div", { class: "b", style: "font-size:12px;color:var(--leaf-text)" }, "次の約束"), el("div", { class: "b" }, "23:21 読書"), el("div", { class: "muted", style: "font-size:12px" }, "あと3分で始まります")), btn("act", "開始", () => set({ running: true }))),
    !slim && div("card", isNew() && privateEmpty
      ? el("div", { class: "row" }, el("span", {}, el("b", { style: "white-space:nowrap" }, "プライベート"), " ", el("span", { class: "muted sub empty", style: "white-space:nowrap" }, "予定なし")), btn("icon", "＋", () => tell("プライベートの予定を追加する画面を開きます"), { "aria-label": "プライベートの予定を追加" }))
      : [div("head", "プライベートの予定", btn("icon", "＋", () => tell("プライベートの予定を追加する画面を開きます"), { "aria-label": "プライベートの予定を追加" })), el("p", { class: "muted" }, "本日の予定はありません")]),
    div("card", div("head", "時間の予定", btn("icon", "＋", () => tell("時間の予定を追加する画面を開きます"), { "aria-label": "時間の予定を追加" })), axis(items, { now, open, height, group })));
}

const dayItems = (running, start) => {
  const side = (name, key) => running === key
    ? (isNew() ? el("span", { class: "badge" }, "計測中") : btn("oldstop", "ストップ", () => set({ running: null })))
    : startButton(name, () => start(key));
  return [
    [420, 450, "起床の運動", "07:00〜07:30", HEX.wake, 0, isNew() ? el("span", { class: "badge" }, "遅れなし") : el("span", { class: "badge", style: "border:0;min-width:64px;font-size:11px;min-height:44px;padding:0 6px" }, "遅れなし")],
    [720, 780, "昼ごはん", "12:00〜13:00", HEX.meal, 0],
    [1320, 1400, "ご飯", "22:00〜23:20", HEX.meal, 0],
    [1401, 1461, "読書", "23:21〜翌0:21", HEX.read, 0, side("読書", "read")]
  ];
};

const scenes = [
  {
    name: "重なる予定",
    title: "「開始」が、ひと目でボタンと分かる",
    hint: "「開始」と、予定の名前を押してみてください",
    notes: [["記号と文字がはなれて、枠にぶつかるのを直す", ".rows .act, .band .act", ".broken, .oldstart"], ["左の矢印と、開いた鍵の絵をなくす", null, ".oldlist .chev"], ["予定の色のつけ方を、2つから選べるようにする（「決めること 1/2」でえらぶ）", ".rows li", ".oldlist li"], ["「開始」を押すと一覧が閉じ、計測のパネルが見える", ".dock, .rows .act", ".dock-old, .broken"]],
    initial: () => ({ open: true, running: null }),
    clock: "23:18",
    controls: () => state.open ? [bandChoice()] : [bandChoice(), ["", [["一覧をもう一度開く", () => { hush(); set({ open: true, running: null }); }]]]],
    draw() {
      const plans = [["ご飯", "22:00〜23:30", HEX.meal, false], ["読書", "23:21〜翌0:21", HEX.read, true], ["歯磨き", "23:30〜翌0:00", HEX.teeth, true], ["起床", "23:31〜翌0:31", HEX.wake, true]];
      const items = plans.map(([name, range, hex, promise], i) => [[1320, 1401, 1410, 1411][i], [1410, 1461, 1440, 1471][i], name, range, hex, i, null]);
      if (isNew()) {
        // いま計測中の予定（なければ、いちばん早い約束）を手前に出す。隠れる予定は色の線だけにする
        const front = state.running ?? "読書";
        const rest = items.filter(item => item[2] !== front && item[2] !== "ご飯");
        rest.forEach((item, i) => { item[5] = i + 1; item[7] = "strip"; });
        items.forEach(item => {
          if (item[2] === "ご飯") item[7] = "topline";
          if (item[2] === front) { item[5] = 3; item[6] = state.running ? el("span", { class: "badge" }, "計測中") : startButton(front, () => set({ running: front })); }
        });
      } else items.forEach((item, i) => { if (plans[i][3] && state.running !== item[2]) item[6] = startButton(item[2], () => set({ running: item[2] })); });
      const behind = home({ items, now: 1398, open: 1330, slim: true, height: 480, group: { at: 1330, run: () => set({ open: true }) } });
      behind.inert = state.open;
      const stop = () => { const name = state.running; set({ running: null }); tell(`「${name}」：遅れなしで終わりました`); };
      const running = plans.find(([name]) => name === state.running);
      const start = name => isNew() ? set({ running: name, open: false }) : set({ running: name });
      const edit = name => tell(`「${name}」の編集を開きます`);
      const list = isNew()
        ? el("ul", { class: `rows ${pick.band}` }, plans.map(([name, range, hex, promise]) => el("li", { style: color(hex) }, btn("grow", [el("div", { class: "b" }, name), el("div", { class: "sub muted num" }, range)], () => edit(name), { "aria-label": `${name}、${range}を編集` }), promise && (state.running === name ? el("span", { class: "badge" }, "計測中") : startButton(name, () => start(name))))))
        : el("ul", { class: "oldlist" }, plans.map(([name, range, hex, promise]) => el("li", { style: color(hex) }, btn("grow", [el("div", { class: "b sub" }, name), el("div", { class: "xs num" }, range, el("span", { "aria-hidden": "true" }, promise ? " 🔒" : " 🔓"))], () => edit(name)), el("span", { class: "chev", "aria-hidden": "true" }, "›"),
            promise && (state.running === name ? btn("oldstop", "ストップ", () => set({ running: null })) : btn("broken", [play(), "開始"], () => start(name), { "aria-label": `${name}、開始` })))));
      return [oldNotice(), behind, running && dock({ name: running[0], hex: running[2], left: `あと${{ "読書": 63, "歯磨き": 42, "起床": 73 }[running[0]]}分`, end: running[1].split("〜")[1] + "まで", stop, cancel: () => cancelAsk(running[0], () => set({ running: null, menu: false })) }),
        state.open && div("dim"), state.open && el("section", { class: `sheet ${isNew() ? "fresh" : "old"} ${lastOpen ? "" : "rise"}`, "aria-label": "重なる予定" }, isNew() && div("grab"),
          div("nav", btn("", "閉じる", () => set({ open: false })), el("span", {}, "重なる予定 4件"), el("span")), list)];
    }
  },
  {
    name: "計測中のパネル",
    title: "いつ止めればいいかが、すぐ分かる",
    hint: "「…」と「ストップ」を押してみてください",
    notes: [["背景から浮かせて、数字を1つだけ大きくする", ".dock .hero", ".dock-old"], ["日付と「1/1」は、いるときだけ出す", ".dock .name", ".dock-old .xs"], ["「ストップ」を大きくする", ".dock .act", ".dock-old .stop"], ["「取り消す」は「…」の中に入れ、押しまちがいを防ぐ", ".dock .more", ".dock-old .x"]],
    initial: () => ({ mode: "normal", running: true, second: false, stopped: [] }),
    clock: () => ({ normal: "14:01", over: "14:39", two: "14:01", past: "0:10" })[state.mode],
    controls: () => [heroChoice(), ["ためす場面", [["ふつう", "normal"], ["8分すぎた", "over"], ["2つ計測中", "two"], ["昨日から", "past"]].map(([label, mode]) => [label, () => { hush(); set({ mode, running: true, menu: false, second: false, stopped: [] }); }, state.mode === mode])]],
    draw() {
      const over = state.mode === "over", two = state.mode === "two" && !state.stopped.length, past = state.mode === "past";
      const name = state.mode === "two" && (state.second || state.stopped.includes("読書")) ? "歯磨き" : "読書";
      /** 止めた1件だけを消し、もう1件があれば残す */
      const finish = () => set(two ? { stopped: [name], second: false, menu: false } : { running: false, menu: false });
      const stop = () => { finish(); tell(over ? `「${name}」：8分の遅れで終わりました` : `「${name}」：遅れなしで終わりました`); };
      return [oldNotice(), home({ items: [[past ? 0 : 840, past ? 31 : 871, "読書", past ? "昨日から〜0:31" : "14:00〜14:31", HEX.read, 0, state.running && !state.stopped.includes("読書") && isNew() ? el("span", { class: "badge" }, "計測中") : null], [1080, 1140, "ジム", "18:00〜19:00", HEX.wake, 0, startButton("ジム", () => tell("見本では「読書」だけを計測できます"))]], now: past ? 10 : over ? 879 : 841, open: past ? 0 : narrow.matches ? 832 : 772, slim: true, height: narrow.matches ? 170 : 430 }),
        state.running && dock({ name, hex: name === "読書" ? HEX.read : HEX.teeth, elapsed: over ? "38:12" : past ? "1:05:12" : "00:33", left: over ? (isNew() ? "8分すぎた" : "8分超過") : past ? "あと21分" : name === "歯磨き" ? "あと12分" : "あと30分", over, end: past ? "0:31まで" : name === "歯磨き" ? "14:13まで" : "14:31まで",
          more: two && "ほか1件", yesterday: past, next: () => set({ second: !state.second, menu: false }), stop, cancel: () => cancelAsk(name, finish) })];
    }
  },
  {
    name: "結果の知らせ",
    title: "画面が動かず、次に押す所が分かる",
    hint: "画面の中の4つのボタンを、順に押してみてください",
    notes: [["画面を押し下げず、上に重ねて出す", ".target:nth-child(1) .act", ".target:nth-child(1) .act"], ["文字は黒か白、押せる所は右はしに置く", ".target:nth-child(2) .act", ".target:nth-child(2) .act"], ["見れば分かる操作（保存など）では出さない", ".target:nth-child(3) .act", ".target:nth-child(3) .act"], ["失敗の知らせは、閉じるまで残す", ".target:nth-child(4) .act", ".target:nth-child(4) .act"]],
    initial: () => ({ saved: false }),
    clock: "23:18",
    controls: () => [],
    draw() {
      const line = (label, note, name, run) => el("div", { class: "line target" }, div("grow", el("div", { class: "b" }, label), el("div", { class: "small muted" }, note)), btn("act", name, run));
      return [oldNotice(), div("nav", el("span"), el("span", {}, "知らせをためす"), el("span")), div("scroll", div("card",
        line("計測を止める", "結果を短く知らせます", "ストップ", () => tell("「読書」：遅れなしで終わりました")),
        line("できなかった理由", "あとから選び直せます", "記録する", () => tell(isNew() ? "理由を記録しました" : "できなかった理由を記録しました", { action: "選び直す", run: () => tell("理由を選ぶ画面を開きます") })),
        line("予定を保存する", isNew() ? "一覧で分かるので、出しません" : "一覧に増え、知らせも出ます", "保存", () => { set({ saved: true }); if (!isNew()) tell("「散歩」を保存しました。"); }),
        line("電波がなく失敗した", "閉じるまで残ります", "ためす", () => tell("「散歩」を保存できませんでした。もう一度お試しください", { bad: true }))),
        div("card", div("head", "時間の予定"), el("div", { class: "line" }, el("span", { class: "dot", style: color(HEX.read) }), span("grow", "読書"), span("sub muted num", "23:21")),
          state.saved && el("div", { class: "line fresh-row", style: "padding:0 8px" }, el("span", { class: "dot", style: color(HEX.wake) }), span("grow b", "散歩"), span("sub num", "明日 7:00"))))];
    }
  },
  {
    name: "ホーム",
    title: "開いたら、いまの時刻が見えている",
    hint: "右上の「›」で明日を見てから、今日へ戻ってください",
    notes: [["「次の約束」のわくをなくす", null, ".promise"], ["予定の表を、いまの時刻で開く（いまのアプリは朝の予定で開く）", ".axis", ".axis"], ["「今日」「明日」を書き、「今日へ戻る」を出す", ".plate", ".plate"], ["空の絵の上の矢印を、読める色にする", ".step", ".step"]],
    initial: () => ({ day: "today", running: null }),
    clock: "23:18",
    controls: () => [bandChoice()],
    draw() {
      const today = state.day === "today";
      const items = today ? dayItems(state.running, key => set({ running: key })) : dayItems(null, () => {}).map(item => { const copy = [...item]; if (isNew()) copy[6] = null; else if (copy[6]) copy[6] = el("button", { type: "button", class: "oldstart", disabled: true, style: "opacity:.5" }, play(), "開始"); return copy; });
      const stop = () => { set({ running: null, menu: false }); tell("「読書」：遅れなしで終わりました"); };
      return [oldNotice(), home({ day: state.day, items, now: today ? 1398 : undefined, open: isNew() && today ? 1338 : 360 }),
        state.running && today && dock({ left: "あと63分", end: "翌0:21まで", stop, cancel: () => cancelAsk("読書", () => set({ running: null, menu: false })) })];
    }
  },
  {
    name: "アプリロック",
    title: "今日あと何分使えるかが、1か所で分かる",
    hint: "「計算のしかた」と、上の「時間帯ロック」を押してみてください",
    notes: [["同じアプリが上と下に2回出るのをなくす", ".card .apps", ".card .apps"], ["あと何分かの数字を、いちばん大きくする", ".ring", ".ring"], ["曜日の丸7つを「毎日」の文字にする", ".card > .row > .sub", ".week"], ["引き算の式は「計算のしかた」にしまう", ".card .text:first-child", ".box"]],
    initial: () => ({ tab: "limit" }),
    clock: "20:10",
    controls: () => [],
    draw() {
      const apps = () => el("div", { class: "apps", role: "img", "aria-label": "SNSのアプリ3つ" }, ["#5b8def", "#e85d9e", "#8a8f98"].map(hex => el("i", { style: color(hex) })));
      const ring = () => el("div", { class: "ring", style: "--p:45%" }, el("span", { class: "muted small" }, "残り"), el("b", { class: "num" }, "18分"));
      const detail = () => ask("今日の上限は40分", "きめた60分から、きのうの遅れ20分を引きました。朝の運動：20分の遅れ。勉強：遅れなし。", [["閉じる"]]);
      return [oldNotice(), div("nav", el("span"), el("span", {}, "アプリロック"), el("span")), div("tabs", [["limit", isNew() ? "使える時間" : "利用上限"], ["hours", "時間帯ロック"]].map(([key, name]) => btn("", name, () => set({ tab: key }), { "aria-pressed": String(state.tab === key) }))),
        state.tab === "hours" ? div("scroll", div("card", div("row", div("grow", el("div", { class: "b" }, "ゲーム"), el("div", { class: "sub muted num" }, "毎日 22:00〜翌7:00は使えません")), btn("text", "編集", () => tell("時間帯ロックの編集を開きます")))), el("div", { style: "text-align:center;margin-top:10px" }, btn("text", "＋ 時間帯ロックを追加", () => tell("時間帯ロックを追加する画面を開きます")))) :
        isNew() ? div("scroll",
          div("card", div("row", el("span", { style: "display:flex;align-items:center;gap:10px" }, apps(), el("b", {}, "アプリ3つ")), span("sub muted", "毎日")),
            el("div", { class: "row", style: "margin-top:14px;justify-content:flex-start;gap:20px" }, el("div", { class: "ring", style: "--p:45%" }, el("span", { class: "muted small" }, "あと"), el("b", { class: "num rest" }, "18", el("small", {}, "分"))), div("grow", el("div", { class: "b num" }, "今日の上限 40分"), el("div", { class: "sub muted", style: "margin-top:4px" }, "きのうの遅れで、20分へっています"))),
            el("div", { class: "row", style: "margin:6px 0 -8px" }, btn("text", "計算のしかた", detail), btn("text", "編集", () => tell("ロックの編集を開きます")))),
          btn("text", "このあと 22:00から、ゲームが使えなくなります ›", () => set({ tab: "hours" }), { style: "width:100%;margin-top:10px;font-weight:600" }),
          el("div", { style: "text-align:center;margin-top:10px" }, btn("text", "＋ 使える時間を決めるアプリを追加", () => tell("アプリを追加する画面を開きます"))))
        : div("scroll", el("p", { class: "cap" }, "いまのロック"),
          div("card", apps(), el("p", { class: "sub", style: "margin:4px 0 12px" }, "今日は40分まで使えます"), el("div", { class: "apps" }, el("i", { style: color("#7a5cd6") })), el("p", { class: "sub", style: "margin-top:4px" }, "22:00〜翌7:00にロックします")),
          el("p", { class: "cap" }, "今日の状態"),
          div("card", div("row", div("grow", el("div", { class: "b", style: "margin-bottom:8px" }, "遅れた分を引く"), apps()), div("", el("div", { class: "xs muted" }, "対象曜日"), el("div", { class: "week" }, [..."月火水木金土日"].map(day => el("i", {}, day))))),
            el("div", { style: "margin-top:10px" }, ring()),
            div("box", el("div", {}, "今日の上限 ", el("b", { style: "font-size:17px" }, "40分")), el("div", { class: "muted" }, "60分 − 前日の遅れ 20分"), div("row", "朝の運動", span("late", "遅れ 20分")), div("row", "勉強", span("muted", "遅れなし")))),
          el("p", { class: "xs muted", style: "margin:8px 4px" }, "本日の実使用時間を反映した残り時間です。60秒ごとに自動更新されます"))];
    }
  },
  {
    name: "振り返り",
    title: "大事な数字を、はじめにまとめて見る",
    hint: "「次の回を直す」と「くわしく見る」を押してみてください",
    notes: [["できた割合を1番上に大きく出す", ".ring", ".ring"], ["続けて守れた日数・できなかった回数・遅れを横にならべる", ".stats", ".scroll > .card:nth-of-type(2)"], ["次に、直したほうがいい予定を出す", ".card > .line", ".card > .line.sub"], ["細かい順位は「くわしく見る」にしまう", ".fold", ".scroll > .card:last-child"]],
    initial: () => ({ more: false, span: "week" }),
    clock: "21:05",
    controls: () => [],
    draw() {
      const rate = (name, value, hex) => [div("row sub", el("span", {}, name), el("b", { class: `num ${value < 50 ? "late" : ""}` }, `${value}%`)), el("div", { class: "bar" }, el("i", { style: `width:${value}%;${color(hex)}` }))];
      const data = state.span === "week"
        ? { days: "12月27日（日）〜30日（水）", rate: 75, done: "12回のうち9回", old: "12回中3回", stats: ["2日", "3回", "8分"], rates: [100, 100, 40], missed: [["ジム", 2], ["朝の運動", 1]] }
        : { days: "12月1日（火）〜30日（水）", rate: 80, done: "90回のうち72回", old: "90回中18回", stats: ["2日", "18回", "6分"], rates: [93, 90, 57], missed: [["ジム", 8], ["朝の運動", 5], ["読書", 2]] };
      const rates = () => [rate("読書", data.rates[0], "#6fb6e8"), rate("勉強", data.rates[1], "#4fb3aa"), rate("運動", data.rates[2], data.rates[2] < 50 ? "var(--dusk)" : "#c79102")];
      const seg = () => div("seg", [["week", isNew() ? "今週" : "週次"], ["month", isNew() ? "今月" : "月次"]].map(([key, name]) => btn("", name, () => set({ span: key }), { "aria-pressed": String(state.span === key) })));
      const next = name => btn("text", "次の回を直す", () => tell(`「${name}」の次の回を編集します`));
      const worst = () => [div("line sub", "朝の運動", span("late b", "平均 12分")), div("line sub", "読書", span("late b", "平均 4分")), div("line sub", "いちばん多い理由", el("b", {}, "忙しかった 2回"))];
      if (isNew()) return [div("nav", el("span"), el("span", {}, "振り返り"), el("span")), div("scroll", seg(), el("p", { class: "small muted" }, data.days),
        div("card", el("div", { class: "row", style: "justify-content:flex-start;gap:20px" }, el("div", { class: "ring", style: `--p:${data.rate}%` }, el("b", { class: "num", style: "font-size:30px" }, `${data.rate}%`)), div("grow", el("div", { class: "b" }, "できた割合"), el("div", { class: "sub muted" }, data.done))),
          div("stats", div("", el("b", { class: "num" }, data.stats[0]), el("span", {}, "続けて守れた")), div("", el("b", { class: "num" }, data.stats[1]), el("span", {}, "できなかった")), div("", el("b", { class: "num" }, data.stats[2]), el("span", {}, "平均の遅れ")))),
        div("card", div("head", "直したほうがいい予定"), data.missed.map(([name, count]) => div("line", el("span", {}, name, el("span", { class: "small late", style: "display:block" }, `${count}回できなかった`)), next(name)))),
        div("card", div("head", "カテゴリごと"), rates()),
        div("card", btn("fold", div("row", el("b", {}, state.more ? "とじる" : "くわしく見る"), el("span", { class: "muted small" }, "遅れの順位・理由")), () => set({ more: !state.more }), { "aria-expanded": String(state.more), style: "min-height:44px;text-align:left" }), state.more && worst()))];
      const section = (cap, ...body) => [el("p", { class: "cap" }, cap), div("card", ...body)];
      return [div("nav", el("span"), el("span", {}, "振り返り"), el("span")), div("scroll", div("card", seg(), el("p", { class: "small muted" }, data.days)),
        section("連続達成", el("span", { class: "sub muted" }, "連続達成 ", el("b", { style: "color:var(--leaf-text)" }, "2日"), "（自己ベスト12日）")),
        section("実施率", el("div", { class: "row", style: "justify-content:flex-start;gap:20px;margin-bottom:12px" }, el("div", { class: "ring", style: `--p:${data.rate}%` }, el("b", { class: "num" }, `${data.rate}%`)), div("grow", el("div", { class: "b" }, "全体実施率"), el("div", { class: "muted", style: "font-size:12px" }, "この週、決めたことを守れた割合（完了率）"))), rates()),
        section("未実施", el("b", { style: "font-size:22px" }, data.old), data.missed.map(([name, count]) => div("line sub", el("span", {}, `${name} `, el("b", { class: "late" }, `${count}回`)), next(name)))),
        section("ワースト（平均遅れ時間が多い順）", worst().slice(0, 2)), section("平均遅れ時間", el("b", { style: "font-size:22px" }, data.stats[2])), section("できなかった理由", worst()[2]))];
    }
  },
  {
    name: "入力の画面",
    title: "どの入力画面も、同じ形で使える",
    hint: "曜日を全部はずして、「保存」を押してみてください",
    notes: [["灰色の画面を、ほかと同じ緑の紙の色にする", ".group", ".group"], ["曜日を、どの画面でも丸いボタンにする", ".days", ".days"], ["「保存」は、いつも下の大きなボタンにする", ".foot .wide", ".nav > .b"], ["「削除」は、いつも1番下に置く", ".del", ".del"], ["まちがいは、直す所のすぐ下に出す", ".wrong-text, .days", ".days"]],
    initial: () => ({ days: ["火", "金"], wrong: false }),
    clock: "19:42",
    controls: () => [],
    draw() {
      const days = div(`days ${state.wrong ? "wrong" : ""}`, [..."月火水木金土日"].map(day => btn("", el("span", {}, day), () => set({ days: state.days.includes(day) ? state.days.filter(other => other !== day) : [...state.days, day], wrong: false }), { "aria-pressed": String(state.days.includes(day)), "aria-label": `${day}曜日` })));
      const save = () => state.days.length ? tell(isNew() ? "保存しました（見本なので、画面は閉じません）" : "「ジム」を保存しました。") : (isNew() ? set({ wrong: true }) : tell("曜日を1つ以上選んでください", { bad: true }));
      const remove = () => ask("この予定を削除しますか？", "「ジム」を消します。もとには戻せません。", [["削除", () => tell("削除しました（見本）"), "danger"], ["やめる"]]);
      const fields = [el("p", { class: "cap" }, "予定名"), div("group", btn("line", "ジム", () => fixed("予定名"))), el("p", { class: "cap" }, "期間"), div("group", btn("line", ["開始日", span("num", "2026/12/29")], () => fixed("開始日")), btn("line", ["終了日", span("num", "2027/3/26")], () => fixed("終了日"))),
        el("p", { class: "cap" }, "繰り返し"), div("group", btn("line", ["くり返し方", span("muted", "毎週")], () => fixed("くり返し方")), days, isNew() && state.wrong && el("p", { class: "wrong-text", role: "alert" }, "曜日を1つ以上えらんでください"), !isNew() && el("p", { class: "small muted", style: "padding:8px 0" }, "存在しない月31日・年2/29の回は作成せず、末日へ丸めません。")),
        el("p", { class: "cap" }, "メモ（なくてもよい）"), div("group", btn("line", el("span", { class: "muted" }, "例：タオルを持っていく"), () => fixed("メモ")))];
      return isNew()
        ? [div("nav", btn("", "キャンセル", () => tell("入力をやめて、前の画面へ戻ります")), el("span", {}, "予定の編集"), el("span")), div("scroll", fields, el("div", { style: "text-align:center;margin-top:12px" }, btn("del", "この予定を削除", remove, { style: "min-height:44px;color:var(--red)" }))), div("foot", btn("wide", "保存", save))]
        : [oldNotice(), el("div", { class: "nav", style: "background:var(--sys)" }, btn("", "キャンセル", () => tell("前の画面へ戻ります")), el("span", { style: "font-size:15px" }, "プライベートの予定を編集"), btn("b", "保存", save)), div("sysform", fields, div("group", btn("del", "この予定を削除", remove, { style: "min-height:46px;color:var(--old-red);margin-top:14px" })))];
    }
  },
  {
    name: "ロック画面",
    title: "ロック画面も、アプリと同じ見え方にする",
    hint: "「いまのアプリ」と切り替えて、数字と色をくらべてください",
    notes: [["「ストップ」を緑にする（赤は、遅れたときだけの色）", ".live .act, .w-row .act", ".sysbtn"], ["いちばん大きい数字を、アプリのパネルとそろえる", ".livenum", ".livenum"], ["小さすぎる残り時間の文字を大きくし、言葉を「あと」にそろえる", ".live .grow", ".live .ring"], ["終わりの時刻をすぎた後の見え方は、iPhone で確かめてから決める", ".live", ".live"]],
    initial: () => ({ running: true }),
    clock: () => state.running ? "14:01" : "14:12",
    controls: () => [heroChoice()],
    draw() {
      const leftFirst = pick.hero === "left";
      const stop = () => { set({ running: false }); }, again = () => set({ running: true });
      const done = el("div", { class: "live" }, div("grow", el("div", {}, "読書"), el("div", { class: "b num", style: "font-size:22px" }, "14:01 → 14:12")), btn("text", "もう一度", again));
      const live = !state.running ? done : isNew()
        ? el("div", { class: "live" }, div("grow", el("div", { class: "b" }, "読書"), el("div", { class: "row", style: "justify-content:flex-start;align-items:baseline;gap:8px" }, leftFirst && el("span", { class: "sub muted" }, "あと"), el("span", { class: "livenum num", style: "font-size:34px" }, leftFirst ? "29:27" : "00:33")), el("div", { class: "sub muted num" }, leftFirst ? "14:31まで" : "あと 29:27")), btn("act big", "ストップ", stop))
        : el("div", { class: "live" }, el("div", { class: "ring", style: "--p:96%;--p-c:var(--dusk)" }, el("span", { class: "muted" }, "残り"), el("b", { class: "num" }, "29:27")), div("grow", el("div", {}, "読書"), el("div", { class: "livenum num late" }, "00:33")), btn("sysbtn", "ストップ", stop, { style: "--k:var(--dusk)" }));
      const row = (time, name, side, hot) => el("div", { class: "w-row" }, span("num sub", time), el("span", { class: `grow ${hot ? "b" : ""}`, style: hot && !isNew() ? "color:var(--dusk)" : "" }, name), side);
      return [div("lock", el("p", { class: "clock num" }, state.running ? "14:01" : "14:12"), live, div("homepart", el("h4", {}, "ここからは、ホーム画面に置ける「今日の予定」の小さな表示（ウィジェット）"),
        div("wid", el("div", { class: "b sub" }, "今日の予定 3件"),
          row("14:00", "読書", state.running ? (isNew() ? btn("act", "ストップ", stop) : el("span", { class: "row", style: "gap:6px" }, span("xs num late", "00:33"), btn("sysbtn", "ストップ", stop, { style: "--k:var(--dusk);min-height:28px" }))) : span("small muted num", "14:01–14:12"), state.running),
          row("18:00", "ジム", state.gym ? span("small muted", "開始しました") : isNew() ? btn("act", "開始", () => set({ gym: true })) : btn("sysbtn", "開始", () => set({ gym: true }), { style: "--k:var(--leaf);min-height:28px" })), row("19:30", "夕ごはん"))))];
    }
  }
];

function draw() {
  const scene = scenes[sceneIndex], active = document.activeElement;
  const inside = active?.closest?.("#screen, #controls, #theme"), label = inside && (active.getAttribute("aria-label") ?? active.textContent), area = inside?.id;
  const keep = {};
  if (screen.dataset.key === `${sceneIndex}${version}${state.day ?? ""}`) for (const name of [".scroll", ".axis", ".sysform"]) keep[name] = screen.querySelector(name)?.scrollTop;
  device.className = `device ${pick.theme} ${isNew() ? "new" : "old"} ${sceneIndex === 7 ? "white" : ""} ${sceneIndex === 1 ? "short" : ""}`;
  screen.replaceChildren(...scene.draw().flat(3).filter(Boolean));
  overlay.replaceChildren(...newNotice());
  lastOpen = !!state.open;
  if (notice) notice.shown = true;
  screen.querySelectorAll(".axis").forEach(node => { node.scrollTop = node.dataset.open; });
  for (const [name, top] of Object.entries(keep)) { const node = screen.querySelector(name); if (node && top !== undefined) node.scrollTop = top; }
  screen.dataset.key = `${sceneIndex}${version}${state.day ?? ""}`;
  $("#clock").textContent = typeof scene.clock === "function" ? scene.clock() : scene.clock;
  document.querySelectorAll("[data-version]").forEach(node => node.setAttribute("aria-pressed", String(node.dataset.version === version)));
  seen.add(sceneIndex);
  $("#scenes").querySelectorAll("button").forEach((node, index) => { node.setAttribute("aria-pressed", String(index === sceneIndex)); node.classList.toggle("seen", seen.has(index) && index !== sceneIndex); });
  $("#note-title").textContent = scene.title;
  $("#note-hint").textContent = `やってみよう：${scene.hint}`;
  $("#note-list").replaceChildren(...scene.notes.map(([note, now, before]) => el("li", {}, btn("", note, () => point(note, isNew() ? now : before)))));
  const theme = ["画面の明るさ", [["暗い", () => { pick.theme = "dark"; draw(); }, pick.theme === "dark"], ["明るい", () => { pick.theme = "light"; draw(); }, pick.theme === "light"]]];
  const sets = list => list.map(([title, items, choice]) => div(choice ? "set decide" : "set", title && el("h3", {}, choice && el("b", {}, `決めること ${choice}/2`), title), choice && el("p", {}, decided.has(choice === 1 ? "band" : "hero") ? "あとから変えてもかまいません" : isNew() ? "どちらかを押すと決まります" : "押すと、直した後の画面で見られます"),
    div("", items.map(([name, run, pressed], i) => {
    const done = choice && decided.has(choice === 1 ? "band" : "hero");
    const note = pressed && done ? "✓ これに決めた" : `${pressed && isNew() ? "いま表示中・" : ""}${i === 0 ? "おすすめ" : "いまに近い形"}`;
    return btn(!choice || !pressed ? "" : done ? "chosen" : isNew() ? "showing" : "", choice ? [name, el("small", {}, note)] : name, run, pressed === undefined ? {} : { "aria-pressed": String(pressed) }); }))));
  const all = scene.controls(), below = narrow.matches ? all.filter(item => !item[2]) : [];
  $("#controls").replaceChildren(...sets(all.filter(item => !below.includes(item))));
  $("#theme").replaceChildren(...sets([...below, theme]));
  const names = { left: "あと何分か", elapsed: "計測した時間", soft: "左の線だけ濃く、中はうすい色", full: "全体を濃い色でぬる" };
  const reply = `この形でよい。予定の色は「${names[pick.band]}」、大きい数字は「${names[pick.hero]}」`;
  const answer = (key, index) => decided.has(key) ? names[pick[key]] : btn("todo", `まだ決めていません（${index + 1}番でえらぶ）`, () => { open(index); scrollTo({ top: 0, behavior: "smooth" }); });
  const copy = async event => {
    const button = event.currentTarget;
    try { await navigator.clipboard.writeText(reply); button.textContent = "コピーしました"; }
    catch { getSelection().selectAllChildren($("#next output")); button.textContent = "上の文を長押ししてコピーしてください"; }
  };
  $("#next").replaceChildren(sceneIndex < scenes.length - 1
    ? btn("go", `次へ：${sceneIndex + 2} ${scenes[sceneIndex + 1].name}`, () => { open(sceneIndex + 1); scrollTo({ top: 0, behavior: "smooth" }); })
    : el("div", { class: "answer" }, el("h3", {}, "さいごに、答えを送ってください"), el("dl", {}, el("dt", {}, "予定の色"), el("dd", {}, answer("band", 0)), el("dt", {}, "大きい数字"), el("dd", {}, answer("hero", 1))),
      decided.size === 2 && [el("p", {}, "よければ、下の文を Claude に送ってください。"), el("output", {}, reply), btn("go", "答えの文をコピー", copy, { style: "margin-top:0" })],
      el("p", {}, "直してほしい所があれば、画面の番号と、どうしたいかを送ってください。")));
  place();
  if (label) [...document.querySelectorAll(`#${area} button`)].find(node => (node.getAttribute("aria-label") ?? node.textContent) === label)?.focus({ preventScroll: true });
}
/** 狭い画面では、選ぶ所を iPhone のすぐ上に置く。押した結果がすぐ見えるようにする */
function place() {
  const home = narrow.matches ? $("#top-controls") : $(".note");
  if ($("#controls").parentElement !== home) narrow.matches ? home.append($("#controls")) : home.insertBefore($("#controls"), $("#theme"));
}
narrow.addEventListener("change", () => draw());
/** 文が指している場所を、iPhone の中で2秒光らせる */
let spotTimer = null;
function point(note, selector) {
  clearTimeout(spotTimer);
  document.querySelectorAll(".spot, #note-list .on").forEach(node => node.classList.remove("spot", "on"));
  const find = () => selector ? [...screen.querySelectorAll(selector)].filter(node => !node.closest("[inert]")) : [];
  if (selector && !find().length) reset();   // 操作で消えていたら、場面を最初に戻してから光らせる
  if (!selector) tell("なくしたので、ここにはありません。「いまのアプリ」に切り替えると見られます");
  const found = find();
  [...$("#note-list").querySelectorAll("button")].find(node => node.textContent === note)?.classList.add("on");
  found.forEach(node => node.classList.add("spot"));
  if (narrow.matches) device.scrollIntoView({ block: "start", behavior: "smooth" });
  found[0]?.scrollIntoView({ block: "nearest" });
  spotTimer = setTimeout(() => document.querySelectorAll(".spot, #note-list .on").forEach(node => node.classList.remove("spot", "on")), 2200);
}
function reset() {
  clearTimeout(timer);
  notice = null;
  modal.hidden = true;
  screen.inert = false;
  delete screen.dataset.key;
  lastOpen = false;
  state = scenes[sceneIndex].initial();
  draw();
}

function open(index) {
  sceneIndex = index;
  reset();
  $("#scenes").children[index].scrollIntoView({ block: "nearest", inline: "center" });
}

$("#scenes").replaceChildren(...scenes.map((scene, index) => btn("", `${index + 1}　${scene.name}`, () => open(index))));
document.querySelectorAll("[data-version]").forEach(node => { node.onclick = () => { version = node.dataset.version; clearTimeout(timer); notice = null; modal.hidden = true; screen.inert = false; state.menu = false; draw(); }; });
reset();
