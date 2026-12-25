"use strict";

const $ = selector => document.querySelector(selector);
const screen = $("#screen");
const dialog = $("#dialog");
const sheetLayer = $("#sheet-layer");
const DAYS = ["月", "火", "水", "木", "金", "土", "日"];

/** 属性と子要素から要素を作る。文字は必ずテキストとして入れる。 */
function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value === undefined || value === false) continue;
    if (key === "onclick" || key === "oninput") node[key] = value;
    else if (value === true) node.setAttribute(key, "");
    else node.setAttribute(key, value);
  }
  node.append(...children.filter(child => child !== null && child !== undefined && child !== false));
  return node;
}

function errorBanner(text, actions) {
  return el("div", { class: "notice-area" },
    el("div", { class: "banner error", role: "alert" },
      el("div", {}, el("p", {}, text)),
      el("div", { class: "banner-actions" }, ...actions.map(([label, run]) => el("button", { type: "button", onclick: run }, label)))));
}
const successBanner = text => el("div", { class: "notice-area" }, el("div", { class: "banner", role: "status" }, el("p", {}, text)));

/** 端末の枠の中で、下から選択肢を出す。開いている間は、枠の中のほかの操作を止める。 */
let sheetReturn = null;
function choose(title, choices) {
  sheetReturn = document.activeElement;
  $("#dialog-title").textContent = title;
  $("#dialog-choices").replaceChildren(...choices.map(([label, run]) =>
    el("button", { type: "button", onclick: () => { closeSheet(); run?.(); } }, label)));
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
  const buttons = [...dialog.querySelectorAll("button")];
  const edge = event.shiftKey ? buttons[0] : buttons.at(-1);
  if (document.activeElement === edge) { event.preventDefault(); (event.shiftKey ? buttons.at(-1) : buttons[0]).focus(); }
});

const initial = {
  reason: () => ({ online: false, selected: null, text: "", failed: false, invalid: false, typing: false, saving: false, closed: null }),
  weekday: (type = "weekly") => ({ type, selected: startDays(type), touched: false, saved: null }),
  lock: (cause = "limit") => ({ cause, solved: false, tried: false, registered: false, claimed: false }),
  late: () => ({ step: "edit" })
};
let version = "after";
let scene = "reason";
let state = initial.reason();

/** 開いたときに選ばれている曜日。「いままで」は、外れた曜日も選ばれているように見える。 */
function startDays(type) {
  const all = type === "daily" ? DAYS : ["月", "火"];
  return new Set(version === "before" ? all : all.filter(day => day !== "月"));
}
const causes = {
  limit: ["監視の登録数が上限です。利用上限枠と時間帯ロック枠の合計を20個以下にしてください", "枠を1つ減らす"],
  auth: ["Screen Timeのアクセス権がないため登録できません。設定アプリでアクセスを許可してください", "設定で許可する"]
};

const scenes = {
  reason: {
    title: { before: "保存できるまで、何も操作できません", after: "保存できなくても、画面を閉じられます" },
    text: {
      before: "圏外では保存が終わらず、閉じるボタンもありません。ホームも計測も使えなくなります。",
      after: "圏外では端末に保存して閉じます。それでも失敗したときだけ「あとで」を出し、次にアプリへ戻ったときにもう一度聞きます。"
    },
    hint: "理由を選び、「記録する」を押してください",
    actions: () => [
      ["保存に失敗する状態", () => { state = { ...initial.reason(), online: false }; draw(); }, !state.online],
      ["保存できる状態", () => { state = { ...initial.reason(), online: true }; draw(); }, state.online]
    ],
    draw() {
      const before = version === "before";
      if (state.closed) {
        const later = state.closed === "later";
        return [
          !later && successBanner("未達成の理由を記録しました"),
          el("div", { class: "body" }, el("div", { class: "done-screen" },
            el("h2", {}, "ホーム"),
            el("p", { class: "muted" }, later ? "理由は未記録のままです" : "いつもどおり操作できます"),
            el("button", { type: "button", class: "primary-button", onclick: () => { state = { ...initial.reason(), online: state.online }; draw(); } },
              later ? "アプリへ戻ったとき（もう一度聞く）" : "もう一度試す")))
        ];
      }
      const record = () => {
        state.invalid = state.selected === "その他" && !state.text.trim();
        if (state.invalid) return draw();
        state.typing = false;
        if (state.online) state.closed = "saved";
        else if (before) state.saving = true;
        else state.failed = true;
        draw();
      };
      return [
        el("div", { class: "nav" }, el("span"), el("h2", {}, "未達成の記録"), el("span")),
        state.failed && errorBanner("理由を記録できませんでした", [["再試行", record], ["あとで", () => { state.closed = "later"; draw(); }]]),
        el("div", { class: "body" },
          el("p", { class: "question" }, "朝活（12/25）ができなかった理由を教えてください"),
          el("div", { class: "reasons", role: "radiogroup", "aria-label": "理由" },
            ...["忙しかった", "忘れていた", "やる気が出なかった", "その他"].map(reason => el("button", {
              type: "button", role: "radio", "aria-checked": String(state.selected === reason), disabled: state.saving,
              onclick: () => { state.selected = reason; state.typing = reason === "その他"; state.invalid = false; draw(); }
            }, reason))),
          state.selected === "その他" && el("div", { class: "reason-text" },
            el("div", { class: "row" }, el("label", { class: "muted", for: "reason-input" }, "理由（100文字まで）"),
              state.invalid && el("p", { class: "field-error", role: "alert" }, "理由を入力してください")),
            Object.assign(el("textarea", { id: "reason-input", maxlength: "100", "aria-invalid": String(state.invalid), oninput: event => { state.text = event.target.value; } }), { value: state.text })),
          before && el("button", { type: "button", class: "primary-button in-flow", disabled: !state.selected || state.saving, onclick: record }, state.saving ? "記録中…" : "記録する")),
        !before && el("div", { class: "foot" }, el("button", { type: "button", class: "primary-button", disabled: !state.selected, onclick: record }, "記録する")),
        state.typing && el("div", { class: "keyboard", "aria-hidden": "true" }, "キーボード")
      ];
    }
  },
  weekday: {
    title: { before: "月曜は選ばれているのに、出てきません", after: "外れた曜日が分かり、選び直せます" },
    text: {
      before: "保存スケジュールの上書きで外れた月曜が、選ばれたままに見えます。保存し直しても戻りません。",
      after: "外れた曜日を点線の丸で示します。選び直した曜日だけが、保存した日から戻ります。過去の回は変わりません。"
    },
    hint: "月曜を選んで「保存」を押し、下の1週間を見てください",
    actions: () => [
      ["曜日指定の予定", () => { state = initial.weekday("weekly"); draw(); }, state.type === "weekly"],
      ["毎日の予定", () => { state = initial.weekday("daily"); draw(); }, state.type === "daily"]
    ],
    draw() {
      const before = version === "before";
      const daily = state.type === "daily";
      const out = !before && !state.selected.has("月");
      const toggle = day => {
        if (state.selected.has(day)) state.selected.delete(day); else state.selected.add(day);
        state.touched = true;
        state.saved = null;
        draw();
      };
      const save = () => choose("編集の範囲を選択してください", [
        ["今後すべて", () => { state.saved = DAYS.filter(day => state.selected.has(day) && !(before && day === "月")); draw(); }], ["キャンセル"]
      ]);
      const current = state.saved ?? DAYS.filter(day => day !== "月" && startDays(state.type).has(day));
      return [
        el("div", { class: "nav" }, el("button", { type: "button", onclick: () => { state = initial.weekday(state.type); draw(); } }, "元に戻す"), el("h2", {}, "予定を編集"),
          el("button", { type: "button", disabled: !state.selected.size, onclick: save }, "保存")),
        state.saved && successBanner("「朝活」を保存しました。"),
        el("div", { class: "body" },
          el("section", { class: "card" }, el("div", { class: "row" }, el("h3", {}, "朝活"), el("span", { class: "muted" }, "07:00–07:30"))),
          el("section", { class: "card" },
            el("div", { class: "segment", role: "group", "aria-label": "繰り返し" },
              el("button", { type: "button", "aria-pressed": String(daily), disabled: !daily }, "毎日"),
              el("button", { type: "button", "aria-pressed": String(!daily), disabled: daily }, "曜日指定")),
            !daily && el("div", { class: "days", role: "group", "aria-label": "曜日" }, ...DAYS.map(day => el("button", {
              type: "button", "aria-pressed": String(state.selected.has(day)), "data-out": String(!before && day === "月"),
              "aria-label": `${day}曜日${day === "月" && out ? "、上書きで外れています" : ""}`, onclick: () => toggle(day)
            }, el("span", {}, day)))),
            out && el("div", { class: "day-note" },
              el("p", {}, `月曜は、保存スケジュールの上書きで外れています。${daily ? "" : "選ぶと、保存した日から戻ります。"}`),
              daily && el("button", { type: "button", onclick: () => toggle("月") }, "月曜を戻す")),
            !before && !out && !state.saved && el("p", { class: "day-note" }, "月曜は、保存した日から戻ります。")),
          el("section", { class: "card" }, el("h3", {}, state.saved ? "保存した後の1週間" : "いまの1週間"),
            el("ul", { class: "preview-week" }, ...DAYS.map(day => {
              const on = current.includes(day);
              const missing = before && day === "月";
              return el("li", { class: on ? "on" : missing && "missing" }, day, el("br"), on ? "朝活" : missing ? "出ない" : "–");
            }))))
      ];
    }
  },
  lock: {
    title: { before: "ロックされないのに「保存しました」と出ます", after: "ロックできていない枠が分かります" },
    text: {
      before: "OSへの登録に失敗しても、残り時間まで表示されます。60分を過ぎてもアプリは使えます。",
      after: "失敗した枠には残り時間を出さず、理由と直し方を示します。次にアプリへ戻ったときも、自動で登録し直します。"
    },
    hint: "「SNSの枠を追加」を押してください",
    actions: () => [
      ["枠の数が上限", () => { state = initial.lock("limit"); draw(); }, state.cause === "limit"],
      ["アクセス権がない", () => { state = initial.lock("auth"); draw(); }, state.cause === "auth"],
      [causes[state.cause][1], () => { state.solved = true; draw(); }, state.solved ? true : null]
    ],
    draw() {
      const before = version === "before";
      const register = () => {
        state.tried = true;
        state.registered = state.solved;
        state.claimed = before || state.solved;
        draw();
      };
      const failed = state.tried && !state.registered;
      const showsGauge = state.registered || before;
      return [
        el("div", { class: "nav" }, el("span"), el("h2", {}, "アプリロック"), el("span")),
        failed && !before && errorBanner(causes[state.cause][0], [["再試行", register]]),
        state.claimed && successBanner(before || !state.solved ? "アプリの利用制限を保存しました" : "「SNS」のロックを登録しました"),
        el("div", { class: "body" },
          el("section", { class: "card" }, el("div", { class: "row" }, el("h3", {}, "動画"), el("span", { class: "muted" }, "今日の残り 37分／60分")),
            el("div", { class: "gauge" }, el("i"))),
          state.tried ? el("section", { class: failed && !before ? "card failed" : "card" },
            el("div", { class: "row" }, el("h3", {}, "SNS"), el("span", { class: "muted" }, showsGauge ? "今日の残り 60分／60分" : "上限 60分")),
            showsGauge ? el("div", { class: "gauge full" }, el("i")) : el("p", { class: "frame-error" }, "まだロックされません。監視を登録できていません"))
            : el("button", { type: "button", class: "add-frame", onclick: register }, "＋ SNSの枠を追加（60分）"),
          failed && before && el("p", { class: "reality" }, "実際には：60分を過ぎてもロックされません"))
      ];
    }
  },
  late: {
    title: { before: "変更が、何も知らせずに消えます", after: "消えた変更と、戻った内容が分かります" },
    text: {
      before: "圏外で保存した変更は、電波が戻ってから送られます。サーバーに断られると、黙って元に戻ります。",
      after: "断られることはまれですが、起きたときは予定の名前と戻った時刻を示し、「閉じる」を押すまで残します。"
    },
    hint: "左から順に押してください",
    actions: () => [
      ["1. 圏外で12:00に変える", () => { state.step = "queued"; draw(); }, null, state.step !== "edit"],
      ["2. 電波が戻り、断られる", () => { state.step = "rejected"; draw(); }, null, state.step !== "queued"],
      ["最初から", () => { state = initial.late(); draw(); }, null, state.step === "edit"]
    ],
    draw() {
      const queued = state.step === "queued";
      return [
        state.step === "queued" && el("div", { class: "offline" }, "オフラインです。復旧後に同期されます"),
        el("div", { class: "nav" }, el("span"), el("h2", {}, "12月26日（土）"), el("span")),
        queued && successBanner("「朝活」を保存しました。"),
        state.step === "rejected" && version === "after" && errorBanner("「朝活」の変更を保存できず、07:00に戻りました。もう一度変更してください",
          [["閉じる", () => { state.step = "closed"; draw(); }]]),
        el("div", { class: "body" }, el("section", { class: "card" }, el("h3", {}, "時間の予定"),
          el("ul", { class: "event-list" },
            el("li", { class: queued && "moved" }, el("time", {}, queued ? "12:00" : "07:00"), el("strong", {}, "朝活")),
            el("li", {}, el("time", {}, "20:00"), el("strong", {}, "読書")))),
          state.step === "rejected" && version === "before" && el("p", { class: "reality" }, "お知らせは出ません。07:00に戻ったことに気づけません"))
      ];
    }
  }
};

function draw() {
  const focused = document.activeElement?.closest?.("#screen, #scene-actions") && document.activeElement;
  const key = focused && [focused.tagName, focused.textContent, focused.getAttribute("aria-label")].join("|");
  const scrollTop = screen.querySelector(".body")?.scrollTop ?? 0;
  const current = scenes[scene];
  $("#note-title").textContent = current.title[version];
  $("#note-text").textContent = current.text[version];
  $("#note-hint").textContent = current.hint;
  // pressed が null の操作は、状態ではなく1回きりの操作
  $("#scene-actions").replaceChildren(...current.actions().map(([label, run, pressed, disabled]) =>
    el("button", { type: "button", "aria-pressed": typeof pressed === "boolean" && String(pressed), disabled, onclick: run }, label)));
  for (const button of document.querySelectorAll("[data-version]")) {
    button.setAttribute("aria-pressed", String(button.dataset.version === version));
  }
  screen.replaceChildren(...current.draw().filter(Boolean));
  const body = screen.querySelector(".body");
  if (body) body.scrollTop = scrollTop;
  if (state.typing) {
    const input = $("#reason-input");
    input.focus({ preventScroll: true });
    screen.querySelector(".reason-text").scrollIntoView({ block: "nearest" });
  } else if (key) {
    // 押したボタンが消えた場合は、画面の見出しへ移して読み上げの位置を保つ
    const same = [...document.querySelectorAll("#screen button, #scene-actions button")]
      .find(node => [node.tagName, node.textContent, node.getAttribute("aria-label")].join("|") === key);
    const target = same ?? screen.querySelector("h2");
    if (target && !same) target.tabIndex = -1;
    target?.focus({ preventScroll: true });
  }
}

for (const button of document.querySelectorAll("[data-scene]")) {
  button.addEventListener("click", () => show(button.dataset.scene));
}
for (const button of document.querySelectorAll("[data-version]")) {
  button.addEventListener("click", () => { version = button.dataset.version; show(scene); });
}
function show(name) {
  screen.replaceChildren();
  if (!sheetLayer.hidden) closeSheet();
  scene = name;
  state = initial[name]();
  for (const button of document.querySelectorAll("[data-scene]")) {
    button.setAttribute("aria-pressed", String(button.dataset.scene === name));
  }
  draw();
}
const requested = location.hash.slice(1);
show(requested in scenes ? requested : "reason");
