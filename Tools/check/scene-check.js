"use strict";
// ホームの絵の見本（scenes.js）を動かし、アプリ側の図形と1つずつ比べる。scene-check.sh から呼ぶ。
//   node scene-check.js cases <絵の番号,...>          比べる条件を JSON で書き出す
//   node scene-check.js compare <条件.json> <図形.txt>  見本と比べる。違いがあれば終了コード1
const fs = require("node:fs"), path = require("node:path"), vm = require("node:vm");
const NAMES = { "朝の運動": "exercise", "読書": "reading", "勉強": "study", "寝る準備": "brushing", "その他": "none" };

function cases(pictures) {
  let seed = 20261231;
  const rand = () => (seed = (seed * 48271) % 2147483647) / 2147483647, pick = list => list[Math.floor(rand() * list.length)];
  const list = [];
  for (const picture of pictures) for (let n = 0; n < 400; n++) {
    const count = pick([0, 1, 1, 2, 3, 4, 4, 5, 7]), t = n % 7 === 0 ? pick([0, 284, 300, 315, 329, 331, 359, 400, 414, 1410, 1439]) : Math.floor(rand() * 14400) / 10;
    let s = Math.floor(rand() * 500);
    const ps = [...Array(count)].map(() => {
      const start = s, l = 5 + Math.floor(rand() * 90), begins = rand() < .75;
      s += l + Math.floor(rand() * 220);
      const a = begins ? start + pick([0, 0, 0, 3, 12, 40, -4]) : null;
      return { s: start, l, n: pick(Object.keys(NAMES)), a, e: a === null || rand() < .1 ? null : a + l + pick([0, 0, 7]) };
    });
    // 待っている長さの3段階と、終えた直後も必ず通す
    const last = ps.at(-1);
    let at = t;
    if (last && n % 5 === 1) { last.a = last.e = null; at = last.s + pick([0, .5, 4, 5, 14.9, 15, 60]); }
    if (last && n % 5 === 2) { ps.forEach(p => { p.a = p.s + (n % 2 ? 0 : 6); p.e = p.a + p.l; }); at = last.e + pick([0, 1, 5, 8.9, 20, 45]); }
    if (last && n % 5 === 3) { last.a = last.s + pick([0, 9]); last.e = last.a + last.l; at = last.a + pick([0, 2, 5.9, 7, 9]); }
    // 同じ時刻の約束と、10件ある日
    if (ps.length > 1 && n % 40 === 0) { ps[1].s = ps[0].s; if (ps[1].a !== null) ps[1].a = ps[1].s; }
    if (ps.length && n % 40 === 5) while (ps.length < 10) { const p = ps.at(-1); ps.push({ ...p, s: p.s + 20, a: p.a === null ? null : p.a + 20, e: p.e === null ? null : p.e + 20 }); }
    list.push({ picture, t: at, ps, days: pick([1, 2, 6, 7, 8, 14, 19, 20, 33, 40, 61]), season: n % 4, found: rand() < .4,
      // 秒は 1/64 きざみ。見本は「いま−押した時刻」で数えるので、割り切れない値だと引き算の誤差で四捨五入がずれる
      seconds: 100 + Math.floor(rand() * 57600) / 64, still: rand() < .2, past: n % 9 === 0, tapAge: rand() < .4 ? Math.floor(rand() * 160) / 64 : 99,
      food: rand() < .4 ? { x: 30 + Math.floor(rand() * 290), y: 26 + Math.floor(rand() * 44), age: Math.floor(rand() * 320) / 64 } : null });
  }
  return list;
}

let now = 0;
const context = { performance: { now: () => now } };
vm.createContext(context);
vm.runInContext(fs.readFileSync(path.join(__dirname, "../../ui-preview/promise-2026-12/scenes.js"), "utf8") + ";globalThis.Scenes = Scenes;", context);

function reference(c) {
  const S = context.Scenes, inf = v => v === null ? Infinity : v;
  now = (c.seconds - c.tapAge) * 1000; S.tap(0, 0);
  now = (c.seconds - (c.food ? c.food.age : 99)) * 1000; S.feed(c.food ? c.food.x : 0, c.food ? c.food.y : 0);
  return canonical(S.draw(c.picture, { t: c.t, ps: c.ps.map(p => ({ ...p, a: inf(p.a), e: inf(p.e) })), days: c.days, season: c.season, found: c.found,
    clockw: c.seconds * 1000, still: c.still, past: c.past }));
}

const color = value => value.length === 4 ? "#" + [...value.slice(1)].map(x => x + x).join("") : value.toLowerCase();
/* 太さ（font-weight）・線の角（stroke-linejoin）・窓の収め方（preserveAspectRatio）は、どの図形も同じ値なので比べない */
const KNOWN = new Set(["cx", "cy", "r", "rx", "ry", "x", "y", "width", "height", "d", "fill", "stroke", "stroke-width", "stroke-linecap", "stroke-linejoin",
  "opacity", "transform", "style", "viewBox", "preserveAspectRatio", "font-size", "font-weight", "text-anchor"]);
/* SVG を「種類・数字・塗り・線・濃さ・動かし方」の行にそろえる */
function canonical(svg) {
  const tokens = [...svg.matchAll(/<(\/?)([a-zA-Z]+)([^>]*?)(\/?)>|([^<]+)/g)].map(m => ({ end: !!m[1], tag: m[2], text: m[5], closed: !!m[4],
    at: Object.fromEntries([...(m[3] || "").matchAll(/([\w:-]+)="([^"]*)"/g)].map(a => [a[1], a[2]])) }));
  const paints = {}; let open = null;
  for (const k of tokens) {
    if (/Gradient$/.test(k.tag || "")) { if (k.end) open = null; else paints[k.at.id] = open = { tag: k.tag, y2: k.at.y2, stops: [] }; }
    else if (k.tag === "stop" && open) open.stops.push(color(k.at["stop-color"]));
  }
  const paint = value => {
    if (!value || value === "none") return "none";
    if (!value.startsWith("url(")) return color(value);
    const id = value.slice(5, -1), p = paints[id];
    if (!p) throw new Error("塗りがない: " + id);
    if (p.tag === "linearGradient") { if (p.y2 !== "1") throw new Error("横向きの塗り"); return "v:" + p.stops.join(":"); }
    return { g: "glow", r: "red", j: "jelly" }[id.at(-1)];
  };
  const lines = []; let skip = 0, text = null;
  for (const k of tokens) {
    if (k.tag === "defs") { skip += k.end ? -1 : 1; continue; }
    if (skip) continue;
    if (k.text !== undefined) { if (text) { text.push(k.text); } continue; }
    if (k.end) { if (k.tag === "text") { lines.push(text.join(" ")); text = null; } else if (k.tag === "g" || k.tag === "svg") lines.push("end"); continue; }
    const a = k.at;
    if (a.fill === "transparent") continue;
    const other = Object.keys(a).find(n => !KNOWN.has(n));
    if (other) throw new Error(`比べていない属性: ${other}（${k.tag}）`);
    const moves = [...(a.transform || "").matchAll(/(translate|scale|rotate)\(([^)]*)\)/g)].map(m => {
      const v = m[2].trim().split(/[\s,]+/).map(Number);
      return m[1] === "translate" ? ["move", v[0], v[1] || 0] : m[1] === "scale" ? ["scale", v[0], v[1] ?? v[0]] : ["rotate", v[0], v[1] || 0, v[2] || 0];
    }).flat();
    const tail = ["fill", k.tag === "g" || k.tag === "svg" ? "none" : k.tag === "path" && !a.fill ? "none" : paint(a.fill), "line", a.stroke ? color(a.stroke) : "none",
      a.stroke ? a["stroke-width"] : 0, a["stroke-linecap"] ? "round" : "butt", "op", a.opacity ?? 1, "tf", ...moves];
    const row = (...v) => [k.tag, ...v, ...tail].join(" ");
    if (k.tag === "circle") lines.push(row(a.cx, a.cy, a.r));
    else if (k.tag === "ellipse") lines.push(row(a.cx, a.cy, a.rx, a.ry));
    else if (k.tag === "rect") lines.push(row(a.x, a.y, a.width, a.height, a.rx));
    else if (k.tag === "path") lines.push(row(...a.d.match(/[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?/g)));
    else if (k.tag === "g") lines.push(row(/brightness\(0\)/.test(a.style || "") ? "shadow" : "plain"));
    else if (k.tag === "svg") { const v = a.viewBox.split(" "); lines.push(row(a.x, a.y, a.width, a.height, v[0], v[2], v[3])); }
    else if (k.tag === "text") text = [row(a.x, a.y, a["font-size"], a["text-anchor"] === "middle" ? "center" : "left"), "text"];
    else throw new Error("知らない図形: " + k.tag);
  }
  return lines;
}

/* 数字は 0.001 まで、ほかは同じ文字か。濃さだけは、小数第2位の四捨五入のしかたが違うので 0.01 まで許す */
const same = (x, y) => {
  const a = x.split(" "), b = y.split(" ");
  return a.length === b.length && a.every((v, i) => v === b[i]
    || (v !== "" && b[i] !== "" && Math.abs(Number(v) - Number(b[i])) < (a[i - 1] === "op" ? .0101 : 1e-3)));
};

const [, , mode, first, second] = process.argv;
if (mode === "cases") {
  process.stdout.write(JSON.stringify(cases(first.split(",").map(Number)).map(c => ({ ...c, ps: c.ps.map(p => ({ ...p, mimic: NAMES[p.n] })) }))));
} else {
  const list = JSON.parse(fs.readFileSync(first, "utf8")), blocks = fs.readFileSync(second, "utf8").split("\n==\n").map(b => b.split("\n").filter(Boolean));
  const result = {}; let shown = 0;
  list.forEach((c, i) => {
    const want = reference(c), got = blocks[i] || [], name = context.Scenes.names[c.picture], r = result[name] ||= { cases: 0, shapes: 0, bad: 0 };
    r.cases++; r.shapes += want.length;
    const at = [...Array(Math.max(want.length, got.length)).keys()].find(k => want[k] === undefined || got[k] === undefined || !same(want[k], got[k]));
    if (at === undefined) return;
    r.bad++;
    if (shown++ < 6) console.log(`違い ${name} 条件${i}（t=${c.t} 約束${c.ps.length} 静止${c.still}）${at}番目\n  見本 ${want[at]}\n  写し ${got[at]}`);
  });
  for (const [name, r] of Object.entries(result)) console.log(`${name}: ${r.cases}条件 図形${r.shapes}個 違い${r.bad}条件`);
  process.exit(Object.values(result).some(r => r.bad) || !list.length ? 1 : 0);
}
