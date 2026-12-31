"use strict";
// ホームの絵（曜日ごとに7つ）。描き方は、約束の状態と時刻だけで決まる。
// 約束は { s: 予定の開始, l: 長さ, n: 名前, a: 始めた時刻, e: 終えた時刻 }（分）。始めていなければ a と e は Infinity
// 決まり：文字は11以上。日付の札が載る x110〜240・y36まで に大事なものを置かない。待たせた長さで3段階に変える
const Scenes = (() => {
let t = 0, days = 1, season = 0, found = false, clockw = 0, PS = [], still = false, past = false, tap = null, food = null, ID = "s", N = 0;

// ---- 状態 ----
const state = p => t >= p.a ? (t < p.e ? "doing" : "done") : t < p.s ? "yet" : "wait";
const isIn = p => ["doing", "done"].includes(state(p));
/* 休むのもお祝いも、飛ばした約束がなく、全部終えたとき（2026-12-31に本人が選択）。約束がない日は23:30に休む */
const allDone = () => PS.length > 0 && PS.every(p => state(p) === "done");
const rest = () => PS.length ? allDone() : t >= 1410;
const waiting = () => PS.find(p => state(p) === "wait");
const mins = p => Math.floor(t - p.s), level = p => mins(p) < 5 ? 0 : mins(p) < 15 ? 1 : 2;
const doneAge = () => PS.length ? t - Math.max(...PS.map(p => p.e)) : 99;
const perfect = () => allDone() && PS.every(p => p.late === 0);
const tapAge = () => tap ? clockw / 1000 - tap.w : 99;
const poke = len => tapAge() < len ? 1 - tapAge() / len : 0;

// ---- 色 ----
const hx = c => { c = c.length === 4 ? "#" + [...c.slice(1)].map(x => x + x).join("") : c; return [1, 3, 5].map(i => parseInt(c.slice(i, i + 2), 16)); };
const css = a => "#" + a.map(v => Math.max(0, Math.min(255, Math.round(v))).toString(16).padStart(2, "0")).join("");
const mix = (a, b, k) => { const p = hx(a), q = hx(b); return css(p.map((v, i) => v * (1 - k) + q[i] * k)); };
/* 夜は青い光を掛け合わせる。灰色を混ぜるより色が残る */
const nt = (c, k = 1) => { const p = hx(c), q = hx(mix("#ffffff", "#6473c4", Math.min(1, N * k))); return css(p.map((v, i) => v * q[i] / 255)); };
const KEY = [[285, "#0f1636", "#2b3873", 1], [330, "#5b3f86", "#ee8a6b", .55], [360,"#f7a8a0", "#ffe3b0", .12], [425, "#fbcfae", "#fff0c9", .03], [470, "#8fd0f0", "#e9f7ef", 0], [1000, "#79c3ee", "#e2f4f6", 0], [1040, "#f3b184", "#ffe3ae", .05], [1080, "#e9744f", "#ffc685", .2], [1125, "#5b3f86", "#ee8a6b", .55], [1200, "#19224f", "#4b4f92", .85], [1435, "#0f1636", "#2b3873", 1]];
function sky() { let i = 0; while (i < KEY.length - 2 && t > KEY[i + 1][0]) i++; const a = KEY[i], b = KEY[i + 1], k = Math.min(1, Math.max(0, (t - a[0]) / (b[0] - a[0]))); return { top: mix(a[1], b[1], k), low: mix(a[2], b[2], k), n: a[3] + (b[3] - a[3]) * k }; }

// ---- 図形 ----
const wave = (sp, ph = 0) => still ? 0 : Math.sin(clockw / 1000 * sp + ph);
const sec = () => still ? 0 : clockw / 1000;
const f1 = v => Math.round(v * 10) / 10;
const cir = (x, y, r, f, o = "") => `<circle cx="${f1(x)}" cy="${f1(y)}" r="${f1(r)}" fill="${f}" ${o}/>`;
const ell = (x, y, a, b, f, o = "") => `<ellipse cx="${f1(x)}" cy="${f1(y)}" rx="${f1(a)}" ry="${f1(b)}" fill="${f}" ${o}/>`;
const rec = (x, y, w, h, f, r = 0, o = "") => `<rect x="${f1(x)}" y="${f1(y)}" width="${f1(w)}" height="${f1(h)}" rx="${r}" fill="${f}" ${o}/>`;
const pa = (d, f, o = "") => `<path d="${d}" fill="${f}" ${o}/>`;
const ln = (d, c, w, o = "") => `<path d="${d}" fill="none" stroke="${c}" stroke-width="${w}" stroke-linecap="round" stroke-linejoin="round" ${o}/>`;
const g = (tr, ...k) => `<g transform="${tr}">${k.join("")}</g>`;
const op = v => `opacity="${Math.max(0, Math.min(1, v)).toFixed(2)}"`;
const txt = (x, y, s, f = "#1f2a22", o = "", z = 11) => `<text x="${f1(x)}" y="${f1(y)}" fill="${f}" font-size="${z}" font-weight="700" ${o}>${s}</text>`;
const grad = (id, a, b, v = true) => `<linearGradient id="${ID}${id}" x2="${v ? 0 : 1}" y2="${v ? 1 : 0}"><stop stop-color="${a}"/><stop offset="1" stop-color="${b}"/></linearGradient>`;
const url = id => `url(#${ID}${id})`;
const DEFS = () => `<defs><radialGradient id="${ID}g"><stop stop-color="#ffe9a8" stop-opacity=".95"/><stop offset=".45" stop-color="#ffd97a" stop-opacity=".35"/><stop offset="1" stop-color="#ffd97a" stop-opacity="0"/></radialGradient><radialGradient id="${ID}r"><stop stop-color="#ff7a66" stop-opacity=".9"/><stop offset="1" stop-color="#ff5d4d" stop-opacity="0"/></radialGradient>${grad("sh", "#ffffff", "#000000")}</defs>`;
const glow = (x, y, r, o = 1, red = false) => cir(x, y, r, url(red ? "r" : "g"), op(o));
const star5 = (x, y, r, f, o = "") => pa("M" + [...Array(10)].map((_, i) => { const a = i * Math.PI / 5 - Math.PI / 2, q = i % 2 ? r * .45 : r; return `${f1(x + Math.cos(a) * q)} ${f1(y + Math.sin(a) * q)}`; }).join("L") + "Z", f, o);
/* 札。文字は11。端からはみ出さない */
function label(x, y, s, c = "#a6402f", tail = 0) { const w = [...s].reduce((a, ch) => a + (/[ -~]/.test(ch) ? 6.6 : 11.2), 14), q = Math.max(w / 2 + 4, Math.min(346 - w / 2, x)); return rec(q - w / 2, y, w, 19, "#fff", 9.5) + (tail ? pa(`M${f1(x - 4)} ${y + 18}h8l${tail} 6z`, "#fff") : "") + txt(q, y + 13.6, s, c, 'text-anchor="middle"'); }
const zzz = (x, y) => [0, 1, 2].map(i => txt(x + i * 8, y - i * 10 + wave(1.5, i) * 1.5, "z", "#fff", op(.95 - i * .22), 11 + i * 1.5)).join("");
const heart = (x, y, k, o) => g(`translate(${f1(x)} ${f1(y)}) scale(${k})`, pa("M0 3C-6 -2 -4 -7 0 -4C4 -7 6 -2 0 3Z", "#ff6f91", op(o)));
/* 守れた直後だけのごほうび。約束どおりなら星も流れる */
function party(x, y) { const k = doneAge() / 9; let o = ""; if (allDone() && k >= 0 && k < 1) for (let i = 0; i < 26; i++) { const a = i * 2.4, r = (18 + i % 5 * 9) * Math.min(1, k * 2.4); o += rec(x + Math.cos(a) * r - 1.5, y + Math.sin(a) * r * .75 + k * k * 34, 3, 4.6, ["#ffd23f", "#ff7a6b", "#59d98c", "#6fb6e8", "#fff"][i % 5], 1, `transform="rotate(${i * 40 + k * 300} ${f1(x + Math.cos(a) * r)} ${f1(y + Math.sin(a) * r * .75 + k * k * 34)})" ${op(1 - k)}`); } return o; }
function shooting() { if (!perfect() || still) return ""; const k = (sec() * .22) % 1; if (k > .3) return ""; const q = k / .3, x = 330 - q * 90, y = 8 + q * 34; return ln(`M${f1(x)} ${f1(y)}l22 -8.5`, "#fff6d0", 1.8, op(1 - q)) + star5(x, y, 3.4, "#fff6d0", op(1 - q * .5)); }

// ---- 空 ----
const STAR = [...Array(34)].map((_, i) => [(i * 61 + 17) % 346, (i * 37 + 9) % 66 + 3, .5 + (i % 4) * .32]);
function heaven() {
  const s = sky(), d = (t - 360) / 780, m = ((t < 330 ? t + 1440 : t) - 1080) / 355; let o = `<defs>${grad("k", s.top, s.low)}</defs>` + rec(0, 0, 350, 130, url("k"));
  if (N > .35) o += STAR.map(([x, y, r], i) => cir(x, y, r, "#fff8dc", op((N - .35) * 1.6 * (.6 + .4 * wave(1.5, i))))).join("");
  if (d > -.06 && d < 1.03) { const x = 24 + d * 302, y = 88 - Math.sin(Math.max(0, d) * Math.PI) * 62; o += glow(x, y, 46, .75) + cir(x, y, 12.5, d > .88 || d < .06 ? "#ff9f5a" : "#ffd84f"); }
  if (m > .05) { const x = 258 + m * 34, y = 58 - m * 22; o += glow(x, y, 32, .4) + cir(x, y, 11.5, "#fbf0c4") + cir(x - 3, y - 2, 2, "#eadba0") + cir(x + 4, y + 3, 1.5, "#eadba0") + cir(x + 2, y - 5, 1.1, "#eadba0"); }
  return o;
}
const cloud = (x, y, k, o) => g(`translate(${f1(x)} ${y}) scale(${k})`, `<g ${op(o)}>`, cir(1, 2, 7.5, nt("#d9e6ee", .9)), cir(21, 2.5, 7.5, nt("#d9e6ee", .9)), rec(-5, 1, 32, 9, nt("#d9e6ee", .9), 4.5), cir(0, 0, 7.5, nt("#fff", .8)), cir(10, -4, 10, nt("#fff", .8)), cir(21, 0, 8, nt("#fff", .8)), rec(-4, -1, 31, 8, nt("#fff", .8), 4), "</g>");
const clouds = () => [[62, 48, .95], [286, 26, .8], [178, 52, .62]].map(([x, y, k], i) => cloud((x + sec() * (1.2 + i * .5)) % 410 - 34, y, k, .95 - N * .5)).join("");
const bird = (x, y, k = 1) => ln(`M${f1(x - 5 * k)} ${f1(y - 2 * k - wave(8) * 1.5)}Q${f1(x - 2 * k)} ${f1(y - 3 * k)} ${f1(x)} ${f1(y)}Q${f1(x + 2 * k)} ${f1(y - 3 * k)} ${f1(x + 5 * k)} ${f1(y - 2 * k - wave(8) * 1.5)}`, nt("#3b4a58"), 1.3);

// ==== 月：列車 ====
/* 1つの駅が1つの約束。守ると動物が1匹乗る。始めるまで発車しない */
const FACE = [["#c98b5a", "bear"], ["#ffffff", "rabbit"], ["#9aa5ad", "cat"], ["#f0a23c", "fox"]];
function rider(x, y, i) { const [c, k] = FACE[i % 4], q = nt(c, .35); return (k === "rabbit" ? rec(x - 2.8, y - 8.5, 2, 6, q, 1) + rec(x + .8, y - 8.5, 2, 6, q, 1) : k === "bear" ? cir(x - 2.6, y - 3, 1.6, q) + cir(x + 2.6, y - 3, 1.6, q) : pa(`M${x - 3.6} ${y - 1}l.4 -4.6l3 2zM${x + 3.6} ${y - 1}l-.4 -4.6l-3 2z`, q)) + cir(x, y, 3.7, q) + cir(x - 1.3, y - .4, .65, "#1f2a22") + cir(x + 1.3, y - .4, .65, "#1f2a22"); }
function rail() {
  let x = 24, at = null, prevE = 330, px = 24, over = !PS.length;
  if (over) x = t < 1410 ? 24 + Math.max(0, t - 360) / 1050 * 290 : 360;
  else { over = true; for (const p of PS) { const st = state(p); if (st === "yet") { x = px + (p.x - px) * Math.max(0, Math.min(1, (t - prevE) / (p.s - prevE))); over = false; break; } if (st !== "done") { x = p.x; at = p; over = false; break; } prevE = p.e; px = p.x; } if (over) x = px + (t - prevE) / 6 * 58; }
  const home = over && x >= 346, run = !at && !home, w = waiting(), lv = w ? level(w) : 0, shake = w && lv === 2 ? wave(26) * .7 : 0, hot = poke(1.4);
  let o = heaven() + clouds() + shooting();
  o += pa("M0 84L38 58L74 80L112 52L160 84L214 60L262 84L306 56L350 82V130H0Z", mix(nt("#a9c4d6"), sky().low, .45)) + pa("M0 94Q46 66 104 86T222 80T350 86V130H0Z", nt("#93c587"));
  o += [[20, 84], [66, 80], [146, 84], [236, 80], [292, 83]].map(([a, b], i) => rec(a, b - 5, 7, 6, nt("#f4e6cf"), .5) + pa(`M${a - 1.5} ${b - 4.5}l5 -4.5l5 4.5z`, nt(["#d8574a", "#3f86c4", "#c98a3b"][i % 3])) + (N > .3 && !home ? rec(a + 2.3, b - 3.4, 2.4, 2.4, "#ffe08a") + glow(a + 3.5, b - 2.2, 8, .7) : "")).join("");
  o += pa("M0 102Q76 82 168 97T350 92V130H0Z", nt("#6fae70"));
  o += [8, 88, 172, 254, 322].map((a, i) => g(`translate(${a} 100) scale(${1 + i % 2 * .18})`, rec(-1.6, -9, 3.2, 10, nt("#7b5b3e")), cir(0, -15, 8.5, nt("#3c8552")), cir(-2.5, -17.5, 4.5, nt("#58a567")))).join("");
  o += rec(0, 104, 350, 26, nt("#bda27a")) + rec(0, 104, 350, 3, nt("#d6bd94")) + [...Array(30)].map((_, i) => rec(i * 12 + 1, 109.5, 6, 7.5, nt("#7a5c40"), 1)).join("") + rec(0, 108.6, 350, 2.2, nt("#8c949b", .7)) + rec(0, 115, 350, 2.2, nt("#8c949b", .7));
  PS.forEach((p, i) => {
    const st = state(p), into = isIn(p), late = p.late > 0, c = nt(["#d8574a", "#3f86c4", "#d98a2b", "#7a62c9"][i % 4], .7);
    if (N > .3 && !home) o += glow(p.x, 92, 30, .85);
    o += rec(p.x - 22, 100, 44, 7, nt("#efe6d2"), 1.5) + rec(p.x - 22, 104, 44, 3, nt("#c9b48f")) + rec(p.x - 17, 82, 3, 19, nt("#6b4f3a")) + rec(p.x + 14, 82, 3, 19, nt("#6b4f3a")) + pa(`M${p.x - 25} 83L${p.x - 16} 73H${p.x + 16}L${p.x + 25} 83Z`, c) + rec(p.x - 25, 82, 50, 2.6, nt("#fff", .6), 1);
    const fx = p.x + 21, fl = wave(3, i) * 2; o += rec(fx, 60, 1.8, 41, nt("#5b6570"));
    o += st === "wait" ? glow(fx + 1, 62, 15, .7 + .3 * wave(6), true) + cir(fx + 1, 62, 4, "#ff4b3a") : into ? pa(`M${fx + 1.8} 60q8 ${-2 + fl} 18 1v12q-10 ${-2 - fl} -18 1z`, late ? "#f5a83a" : "#35b56c") + (late ? cir(fx + 11, 67, 2.4, "#fff") : star5(fx + 11, 67, 4.2, "#fff")) : cir(fx + 1, 62, 3, nt("#dfe6e0"));
  });
  o += rec(314, 84, 32, 23, nt("#f6e9d2"), 1) + pa("M308 86L330 67L352 86Z", nt("#b5432f", .7)) + rec(336, 68, 5, 11, nt("#8b6a55")) + rec(320, 91, 9, 9, home ? nt("#33406e") : N > .3 ? "#ffe08a" : nt("#a9d4e8"), 1) + rec(333, 93, 8, 14, nt("#7b5b3e"), 1) + (N > .3 && !home ? glow(325, 95, 24, .8) : "");
  if (!home) {
    const lit = N > .3 ? "#ffe9a6" : "#dff2fa", roll = run ? sec() * 300 % 360 : hot * 90;
    const wh = (a, b, r) => g(`translate(${a} ${b})`, cir(0, 0, r, "#20262b"), cir(0, 0, r * .62, "#cf4a34"), `<path d="M${-r} 0H${r}M0 ${-r}V${r}" stroke="#f3d9c8" stroke-width=".9" transform="rotate(${f1(roll)})"/>`);
    let k = "";
    for (let c = 0; c < 2; c++) { const a = -46 - c * 32; k += rec(a, -21, 29, 17, nt(c ? "#e0a63a" : "#2f8f5b", .45), 3) + rec(a, -9.5, 29, 3, nt("#fff", .4)) + rec(a - 1, -23.5, 31, 4, nt(c ? "#b97f1f" : "#1b5f3b", .45), 2) + [4, 16].map((b, j) => rec(a + b, -18, 9, 8, lit, 1.5) + ((c * 2 + (1 - j)) < PS.filter(isIn).length ? rider(a + b + 4.5, -12.4, c * 2 + (1 - j)) : "")).join("") + wh(a + 6, -2.6, 3.4) + wh(a + 23, -2.6, 3.4) + rec(a + 29, -6, 3.4, 2, "#20262b"); }
    k += rec(-14, -26, 14, 21, nt("#cf3f2c", .4), 2) + rec(-16.5, -29, 19, 4, nt("#7d2619", .4), 2) + rec(-11, -22.5, 8, 7.5, lit, 1.2) + rec(-2, -19.5, 23, 14, nt("#cf3f2c", .4), 7) + rec(-1, -18, 21, 3, "#fff", 1.5, op(.28)) + rec(5, -20, 1.8, 15, nt("#f0c040", .4)) + rec(12, -20, 1.8, 15, nt("#f0c040", .4)) + pa("M12 -20l-1.2 -10h8l-1.2 10z", nt("#33383d", .4)) + rec(9.6, -32, 10.6, 3, nt("#f0c040", .4), 1.5) + cir(4, -21, 3, nt("#f0c040", .4)) + pa("M20 -7h7l-3 6h-6z", nt("#7d2619", .4)) + cir(21.4, -13, 2.8, N > .2 ? "#fff6cf" : "#f7dd8a") + wh(-8, -3.8, 4.6) + wh(3, -3.8, 4.6) + wh(14, -3.8, 4.6) + ln(`M-8 ${f1(-3.8 + Math.sin(roll * Math.PI / 180) * 2)}H14`, "#dfe5e8", 1.5);
    if (N > .2) k = pa("M22 -15L74 -27V6L22 -10Z", "#fff3b0", op(.1 + N * .2)) + k;
    o += g(`translate(${f1(x + shake)} ${f1(113 + (run ? wave(13) * .5 : 0) - hot * Math.abs(Math.sin(tapAge() * 12)) * 5)})`, k);
    const puffs = run ? 6 : w ? 2 + lv * 2 : 4;
    for (let i = 0; i < puffs; i++) { const q = (sec() * (run ? .55 : .28 + lv * .12) + i / puffs) % 1; o += cir(x + 15 - q * (run ? 44 : 6) + wave(1, i) * 2, 79 - q * 26, 2.4 + q * 7, nt("#fff", .55), op((1 - q) * .75)); }
    if (hot) o += label(x + 16, 42, "ポッポー", "#206045");
  }
  if (w && !past) o += label(w.x - 6, 38, mins(w) < 1 ? "発車の時刻です" : `出発待ち ${mins(w)}分`, "#a6402f", 3);
  o += [...Array(24)].map((_, i) => ln(`M${i * 15 + 3} 130q${f1(1 + wave(1.2, i))} -6 ${f1(3 + wave(1.2, i))} -8`, nt("#4f8f56"), 1.8)).join("");
  return o + (home ? zzz(328, 58) : "") + party(318, 60);
}

// ==== 火：窓辺の猫 ====
/* いまの約束と同じことを、先に始めて待っている。壁の時計は本物の時刻 */
function cat() {
  const cur = PS.find(p => ["wait", "doing"].includes(state(p))), w = waiting(), lv = w ? level(w) : 0, asleep = rest() || (t < 415 && !w && !PS.some(isIn)), night = N, pet = poke(2.2);
  const dark = rest() ? 1 : asleep ? night : night * .32, q = (c, k = 1) => { const p = hx(c), z = hx(mix("#ffffff", "#5a5fa8", Math.min(1, dark * k))); return css(p.map((v, i) => v * z[i] / 255)); }, lamp = night > .35 && !asleep;
  let o = `<defs>${grad("w", q("#fbe9cd"), q("#f1d3ab"))}</defs>` + rec(0, 0, 350, 130, url("w")) + [...Array(12)].map((_, i) => rec(i * 32 + 8, 0, 2, 100, q("#f6dcb6"))).join("");
  o += rec(17, 8, 104, 84, q("#8a5d3b"), 2) + `<svg x="21" y="12" width="96" height="76" viewBox="${night > .4 ? 205 : 60} 0 164 130" preserveAspectRatio="xMidYMid slice">${heaven() + clouds() + shooting() + pa("M0 104Q90 74 180 100T350 94V130H0Z", nt("#6da26b")) + [80, 120, 170, 240, 290, 330].map(a => rec(a, 92, 12, 14, nt("#c9d3dc")) + (N > .3 ? rec(a + 3, 95, 4, 4, "#ffe08a") : "")).join("")}</svg>` + rec(67.4, 12, 3.2, 76, q("#8a5d3b")) + rec(21, 47, 96, 3.2, q("#8a5d3b"));
  if (night > .6) o += pa("M21 88L117 88L176 130H52Z", "#cfd8ff", op(asleep ? .16 : .06));
  o += pa(`M8 2H38Q${f1(30 + wave(.8) * 2)} 54 22 96H8Z`, q("#d8574a")) + pa(`M130 2H100Q${f1(108 - wave(.8) * 2)} 54 116 96H130Z`, q("#d8574a")) + ln(`M18 4Q${f1(16 + wave(.8))} 50 14 94M27 4Q${f1(24 + wave(.8))} 50 18 94M120 4Q122 50 124 94M111 4Q115 50 120 94`, q("#b23f35"), 1.4) + rec(4, 0, 130, 4, q("#6b4a35"), 2);
  const hr = (t / 60 % 12) * 30, mn = t % 60 * 6; o += cir(160, 60, 15.5, q("#8a5d3b")) + cir(160, 60, 13, q("#fffaf0")) + [0, 90, 180, 270].map(a => rec(159.3, 49, 1.4, 3, q("#8a5d3b"), 0, `transform="rotate(${a} 160 60)"`)).join("") + ln("M160 60V52.5", q("#33383d"), 2.2, `transform="rotate(${f1(hr)} 160 60)"`) + ln("M160 60V49.5", q("#33383d"), 1.5, `transform="rotate(${f1(mn)} 160 60)"`) + cir(160, 60, 1.6, "#d8574a");
  o += rec(0, 96, 350, 7, q("#a9764a")) + rec(0, 103, 350, 27, q("#d9b081")) + [0, 1, 2, 3, 4].map(i => ln(`M${i * 84 - 20} 130L${i * 84 + 4} 103`, q("#c79a69"), 1.2)).join("") + rec(186, 80, 5, 16, q("#d8574a"), 1) + rec(191.5, 77, 6, 19, q("#3f86c4"), 1) + rec(198, 82, 4, 14, q("#e0a63a"), 1) + rec(138, 87, 11, 9, q("#c96a3f"), 1.5) + [[-6, 9], [-1, 14], [5, 10]].map(([a, b]) => ln(`M143.5 87q${a / 2} ${-b / 2} ${a + wave(1, a)} ${-b}`, q("#4f9a5e"), 3)).join("");
  o += rec(325, 60, 3, 36, q("#6b4a35")) + rec(317, 93, 19, 3.4, q("#6b4a35"), 1.5) + (lamp ? glow(326, 58, 66, .9) : "") + pa("M311 61L318 40H335L342 61Z", lamp ? "#ffdf8a" : q("#e8b04b")) + (lamp ? pa("M311 61L292 96H350V64L342 61Z", "#ffe9a6", op(.22)) : "");
  const C = q("#ee9a46", .75), D = q("#c26c2b", .75), W = q("#fff4e2", .75), E = "#2b1a10", br = wave(1.6) * .9;
  if (asleep) {
    o += g("translate(246 98)", ell(0, -2, 50, 7, q("#5f4bb0")), ell(0, -5, 46, 7, q("#8a75d8")), pa(`M-33 -6C-38 ${f1(-30 - br)} -8 ${f1(-40 - br)} 10 ${f1(-36 - br)}C33 ${f1(-32 - br)} 38 -16 33 -6Z`, C), ln("M2 -35l3 6M10 -35l2 6M18 -32l1 6", D, 2.6), pa(`M-2 -7C2 ${f1(-26 - br)} 20 ${f1(-30 - br)} 36 -8Z`, q("#5fa8d8")), ln(`M2 -10Q14 ${f1(-24 - br)} 33 -10`, q("#e6f4ff"), 2), ln("M31 -8C40 -3 14 0 -10 -5", D, 7), cir(-20, -16, 13.5, C), pa("M-31 -22L-30 -36L-19 -29Z", C), pa("M-17 -28L-8 -35L-8 -21Z", C), ell(-22, -11, 7, 5, W), ln("M-28 -16q3 3 6 0M-18 -16q3 3 6 0", E, 1.6), pa("M-22.6 -12.6h3.4l-1.7 2.2z", "#d8606a"), cir(-29, -11, 2.4, "#ff9f8a", op(.5)));
    return o + zzz(232, 58) + (pet ? [0, 1, 2].map(i => heart(224 + i * 11, 60 - (1 - pet) * 22 - i * 4, 1.3, pet)).join("") : "") + party(246, 62);
  }
  const pose = cur ? cur.n : "idle", hop = pose === "朝の運動" && !w ? -Math.abs(wave(5)) * 13 : 0, sw = wave([2, 4, 7][lv]) * [5, 8, 11][lv], tilt = w && lv >= 1 ? wave(1.1) * 7 : 0, yawn = w && lv === 2 && Math.sin(sec() * .9) > .55, shut = yawn || pet > .1 || (!still && clockw % 3700 < 140), look = !w && pose !== "idle" ? 1.6 : 0;
  let k = ell(0, 0, 27, 4, "#000", op(.13)) + ln(`M18 -6C38 -4 ${f1(44 + sw)} -22 ${f1(34 + sw)} -38`, C, 7.5) + ln(`M${f1(38 + sw * .9)} -30L${f1(34 + sw)} -38`, D, 7.5);
  k += pa(`M-22 0C-25 -29 -14 ${f1(-46 - br)} 0 ${f1(-46 - br)}C14 ${f1(-46 - br)} 25 -29 22 0Z`, C) + pa("M10 -40C22 -30 24 -14 22 0H12C16 -14 16 -28 10 -40Z", D, op(.28)) + pa("M-10 0C-12 -18 -7 -28 0 -28C7 -28 12 -18 10 0Z", W) + ln("M-18 -26l7 2M-19 -19l7 1M18 -26l-7 2M19 -19l-7 1", D, 2.6) + rec(-16, -6, 13, 6.5, W, 3.2) + rec(3, -6, 13, 6.5, W, 3.2) + ln("M-12 -2v2M-8 -2v2M7 -2v2M11 -2v2", D, .9);
  let h = pa("M-19 -56L-18 -78L-3 -67Z", C) + pa("M19 -56L18 -78L3 -67Z", C) + pa("M-15.5 -62L-15 -72L-7 -66Z", "#ffb7a5") + pa("M15.5 -62L15 -72L7 -66Z", "#ffb7a5") + ell(0, -52, 21, 17.5, C) + ell(0, -45.5, 11, 8, W) + ln("M-4 -69v6M0 -70v7M4 -69v6", D, 2.2) + ln("M-20 -52l-5 -1M20 -52l5 -1", D, 2.2);
  h += shut ? ln("M-13 -53q3.5 -3.4 7 0M6 -53q3.5 -3.4 7 0", E, 1.9) : [-9, 9].map(a => cir(a, -53 + look, w ? 4.6 : 3.8, E) + cir(a + 1.3, -54.6 + look, 1.5, "#fff")).join("");
  h += cir(-14.5, -46, 3, "#ff9f8a", op(.55)) + cir(14.5, -46, 3, "#ff9f8a", op(.55)) + pa("M-2.3 -49h4.6L0 -46Z", "#d8606a") + (yawn ? ell(0, -41, 4, 5, "#8a2f3a") + ell(0, -38.6, 2.6, 2, "#ff9aa5") : ln("M-3.6 -43.6q1.8 1.8 3.6 0q1.8 1.8 3.6 0", E, 1.3)) + ln("M-13 -46l-12 -1.6M-13 -43.4l-11 2M13 -46l12 -1.6M13 -43.4l11 2", W, .9);
  k += `<g transform="translate(0 ${f1(-br)}) rotate(${f1(tilt)} 0 -42)">${h}</g>`;
  if (pose === "読書" || pose === "勉強") { const B = pose === "読書" ? "#3f86c4" : "#2e8b84"; k += pa("M-21 -25L0 -20L21 -25V-8L0 -3L-21 -8Z", q(B, .6)) + pa("M-18 -24.4L0 -20V-5L-18 -9.4Z", q("#fff", .6)) + pa("M18 -24.4L0 -20V-5L18 -9.4Z", q("#eef2f0", .6)) + ln("M-14 -19l10 2.4M-14 -15.4l10 2.4M14 -19l-10 2.4M14 -15.4l-10 2.4", "#9fb0a8", 1.2); }
  if (pose === "寝る準備") k += rec(-7, -26, 14, 14, q("#8fd0f0", .5), 3) + rec(-7, -22, 14, 3, "#fff", 0, op(.6)) + `<g transform="rotate(${f1(wave(9) * (w ? 1.5 : 10))} 0 -28)">${ln("M3 -22L12 -44", "#fff", 3.2) + rec(8.5, -50, 8.5, 6, "#45a7dd", 1.5)}</g>` + (!w ? [0, 1, 2, 3].map(i => cir(-5 + i * 4 + wave(2, i), -40 - ((sec() * 9 + i * 7) % 22), 1.6 + i % 2, "#fff", op(.75))).join("") : "") + pa("M-29 -33q5 -3 11 0v19q-6 -3 -11 0z", "#ff9fb0");
  o += g(`translate(258 ${f1(98 + hop)})`, k);
  if (pose === "朝の運動") o += g(`translate(214 ${f1(91 - Math.abs(wave(5, 1)) * 11)})`, cir(0, 0, 7.5, q("#e0533f")), ln("M-7 -1.5Q0 3 7 -1.5M0 -7.5Q3 0 0 7.5", "#fff", 1.2));
  if (pet) o += [0, 1, 2].map(i => heart(240 + i * 16, 34 - (1 - pet) * 14 + i % 2 * 6, 1.5, pet)).join("");
  if (w && !past) o += label(182, 77, mins(w) < 1 ? "いっしょにやろう" : lv === 2 ? `ねむい… ${mins(w)}分` : `待ってるよ ${mins(w)}分`);
  return o;
}

// ==== 水：ふぐの水そう ====
function tank() {
  const w = waiting(), off = rest(), T = sec(), deep = off ? 1 : N * .8, q = (c, k = 1) => { const p = hx(c), z = hx(mix("#ffffff", "#4660b8", Math.min(1, deep * k))); return css(p.map((v, i) => v * z[i] / 255)); };
  let o = `<defs>${grad("t", mix("#8fe3ee", "#17397a", deep), mix("#2384bd", "#0a1c4a", deep))}</defs>` + rec(0, 0, 350, 130, url("t"));
  o += pa(`M0 0H350V5${[...Array(12)].map((_, i) => `Q${350 - i * 30 - 15} ${f1(5 + (i % 2 ? 4 : -2) + wave(1.4, i) * 1.5)} ${350 - i * 30 - 30} 5`).join("")}Z`, "#fff", op(.35 - deep * .2));
  if (deep < .7) o += [24, 96, 250, 312].map((x, i) => pa(`M${f1(x + wave(.4, i) * 9)} 0h30l-40 130h-46z`, "#fff", op(.13 * (1 - deep)))).join("");
  o += [[70, 40], [84, 46], [97, 38], [110, 47], [122, 41]].map(([x, y], i) => { const a = (x + T * 7) % 400 - 25, b = y + 28 + wave(1.2, i) * 3; return g(`translate(${f1(a)} ${f1(b)})`, ell(0, 0, 4, 1.8, q("#bfe9f5")), pa("M-3 0l-4 -2.4v4.8z", q("#bfe9f5"))); }).join("");
  o += pa("M0 104Q80 92 160 102T350 98V130H0Z", q("#4a9aa8"), op(.5)) + pa("M0 115Q60 105 130 113T260 110T350 115V130H0Z", q("#f3dfaa")) + ln("M20 122q14 -4 28 0M90 120q14 -4 28 0M176 123q14 -4 28 0M232 119q10 -3 20 0", q("#dcc284"), 1.6);
  o += pa("M256 117Q250 82 282 78Q296 60 320 74Q350 82 346 117Z", q("#8d93a8")) + pa("M262 117Q258 88 284 82Q296 68 312 74Q288 84 284 117Z", q("#a8aebf")) + pa("M286 117Q283 94 302 93Q320 94 318 117Z", q("#3a4158")) + [[268, 84], [334, 88], [322, 78]].map(([a, b], i) => ln(`M${a} ${b}v-9M${a} ${b - 4}l-5 -5M${a} ${b - 4}l5 -6`, q(["#ff8a7a", "#ffb347", "#ff8a7a"][i]), 3.2)).join("");
  [[14, 60, "#2f9e5f"], [26, 42, "#46b974"], [38, 28, "#2f9e5f"], [206, 34, "#e2607a"], [218, 24, "#f0859a"], [246, 30, "#46b974"]].forEach(([x, h, c], i) => { const v = wave(1.1, i) * 7; o += ln(`M${x} 119Q${f1(x - 8 + v / 2)} ${119 - h * .55} ${f1(x + v)} ${119 - h}`, q(c), 6.5) + ln(`M${x} 119Q${f1(x - 8 + v / 2)} ${119 - h * .55} ${f1(x + v)} ${119 - h}`, "#fff", 1.2, op(.22)); });
  const all = PS.length > 0 && PS.every(isIn), lid = all ? Math.min(1, (t - PS.at(-1).a) / 8) : 0; // 全部始めると宝箱が開く
  o += (lid ? glow(158, 104, 30 * lid, lid) : "") + rec(145, 107, 26, 13, q("#9a5f33"), 1.5) + rec(145, 111, 26, 2.4, q("#e0b13c")) + rec(155.5, 109, 5, 6, q("#e0b13c"), 1) + (lid ? [148, 154, 160, 166].map(a => cir(a, 106, 3, "#ffd84f")).join("") : "") + `<g transform="rotate(${f1(-62 * lid)} 145 107)">${pa("M145 107Q145 98 158 98Q171 98 171 107Z", q("#b5733f")) + rec(155.5, 98.5, 5, 8.5, q("#e0b13c"))}</g>`;
  o += star5(76, 119, 6, q("#ff9f5a"));
  for (let i = 0; i < 12; i++) { const k = (T * .13 + i / 12) % 1; o += cir([120, 292, 60][i % 3] + wave(2, i) * 4, 116 - k * 112, 1.2 + i % 3 * 1.1, "none", `stroke="#fff" stroke-width=".9" ${op(.7 * (1 - k * .4))}`); }
  const pull = food && T - food.w < 4.5 ? Math.min(1, (4.5 - (T - food.w)) * .8, (T - food.w) * 1.5) : 0;
  if (pull > 0) for (let i = 0; i < 8; i++) o += cir(food.x + (i - 3.5) * 6, food.y + (T - food.w) * 8 + i % 3 * 4, 1.9, "#ffcf6b", op(pull));
  const KIND = [["#ff7a3d", "#ffb27a"], ["#ffd23f", "#fff0a8"], ["#4f7ff0", "#9cc0ff"], ["#c66fe0", "#f0b8ff"]], fly = [];
  PS.forEach((p, i) => {
    if (!isIn(p)) return; const j = i % 4, k = Math.min(1, (t - p.a) / 10), sp = .2 + i * .045; let x = 138 + Math.sin(T * sp + i * 1.9) * 104, y = [58, 84, 46, 70][j] + Math.sin(T * .7 + i) * 8, dir = Math.cos(T * sp + i * 1.9) >= 0 ? 1 : -1;
    if (off) { x = [54, 104, 190, 232][j]; y = [106, 109, 108, 103][j] + wave(.8, i); dir = 1; } x = 302 + (x - 302) * k; y = 106 + (y - 106) * k;
    if (pull > 0 && !off) { const to = food.x + (i - 1.5) * 18; dir = to > x ? 1 : -1; x += (to - x) * pull * .8; y += (food.y + 14 + i * 4 - y) * pull * .8; } fly.push([x, y, dir, i, k]);
  });
  fly.forEach(([x, y, dir, i, k]) => {
    const [c, l] = KIND[i % 4], j = i % 4, f = wave(off ? 1 : 8, i) * 4; o += g(`translate(${f1(x)} ${f1(y)}) scale(${dir * 1.35} 1.35)`, pa(`M-9 0Q-13 -3 -18 ${f1(-7 + f)}Q-15 0 -18 ${f1(7 + f)}Q-13 3 -9 0Z`, q(l, .22)), pa(j === 1 ? "M-5 -6Q0 -16 7 -6Z" : "M-5 -6Q-1 -12 5 -6Z", q(l, .22)), ell(0, 0, 11.5, 7.6, q(c, .22)), ell(1, 3, 8.5, 3.6, q(l, .22), op(.65)), j === 0 ? pa("M1 -7.6Q4 0 1 7.6H-2.4Q.6 0 -2.4 -7.6Z", "#fff") + pa("M-6 -6.2Q-4.4 0 -6 6.2L-8.4 5Q-7.4 0 -8.4 -5Z", "#fff") : j === 2 ? pa("M-9 -1.6Q0 -4 9 -1.4Q0 1 -9 -1.6Z", "#ffe08a") : j === 3 ? cir(-3, -2, 1.3, "#fff", op(.8)) + cir(0, 2, 1.1, "#fff", op(.8)) + cir(-6, 1, 1, "#fff", op(.8)) : "", pa(`M-1 2Q-6 ${f1(5 + f * .5)} -4 ${f1(8 + f * .5)}Q1 7 2 3Z`, q(l, .22)), off ? ln("M4.6 -1.6q2 1.8 4 0", "#16324f", 1.4) : cir(6.4, -1.6, 2.5, "#fff") + cir(7, -1.6, 1.5, "#16324f") + cir(7.5, -2.2, .5, "#fff"));
    if (k < 1) o += glow(x, y, 22, 1 - k);
  });
  // ふぐ。待つほどふくらみ、始めると泡を出してしぼむ
  const just = PS.find(p => state(p) === "doing" && t - p.a < 6 && p.late > 0), big = w ? Math.min(1, .1 + mins(w) / 20) : just ? Math.min(1, just.late / 20) * (1 - (t - just.a) / 6) : 0, R = 10 + big * 21, py = poke(.8), fx = w || just ? 196 : off ? 276 : 190 + wave(.35) * 30, fy = w || just ? 74 + wave(1.4) * 3 : off ? 58 : 66 + wave(.9) * 8;
  if (just) for (let i = 0; i < 9; i++) o += cir(fx + 20 + i * 6 * (t - just.a) / 3, fy + wave(5, i) * 8, 2 + i % 3, "#fff", op(.7));
  let u = ""; if (big > .08) u += [...Array(18)].map((_, i) => { const a = i / 18 * 6.283; return pa(`M${f1(Math.cos(a - .07) * R)} ${f1(Math.sin(a - .07) * R)}L${f1(Math.cos(a) * (R + 3 + big * 4))} ${f1(Math.sin(a) * (R + 3 + big * 4))}L${f1(Math.cos(a + .07) * R)} ${f1(Math.sin(a + .07) * R)}Z`, "#c2872a"); }).join("");
  u += pa(`M${f1(R - 2)} 0q7 ${f1(-8 + wave(6) * 2)} 13 -6q-3 6 0 12q-6 2 -13 -6z`, "#eab544") + pa(`M${f1(R * .2)} ${f1(R * .1)}q${f1(6 + wave(9) * 3)} -5 ${f1(9 + wave(9) * 3)} 3q-5 6 -9 1z`, "#eab544") + cir(0, 0, R, "#f7ca57") + `<path d="M${f1(-R * .95)} ${f1(R * .3)}A${f1(R)} ${f1(R)} 0 0 0 ${f1(R * .95)} ${f1(R * .3)}Q0 ${f1(R * .02)} ${f1(-R * .95)} ${f1(R * .3)}Z" fill="#fff8e6"/>` + [[-.05, -.66], [.36, -.52], [.62, -.18], [.28, -.2]].map(([a, b]) => ell(a * R, b * R, R * .12, R * .09, "#c98f2e")).join("") + ell(-R * .35, -R * .62, R * .26, R * .12, "#fff", op(.55));
  u += off ? ln(`M${f1(-R * .72)} -1q2 2 4 0M${f1(-R * .15)} -1q2 2 4 0`, "#2b1a10", 1.5) : [-.56, .02].map(a => cir(a * R, -R * .08, 3 + big * 3.4, "#fff") + cir(a * R - .5, -R * .08, 1.8 + big * 2, "#2b1a10") + cir(a * R + .4, -R * .08 - 1, .8 + big * .6, "#fff")).join("") + (w && level(w) ? ln(`M${f1(-R * .84)} ${f1(-R * .42)}l${f1(R * .34)} ${f1(R * .13)}M${f1(R * .28)} ${f1(-R * .42)}l${f1(-R * .34)} ${f1(R * .13)}`, "#2b1a10", 2.2) : "");
  u += cir(-R * .82, R * .16, 1.6 + big * 2, "#ff9f8a", op(.75)) + cir(R * .3, R * .16, 1.6 + big * 2, "#ff9f8a", op(.75)) + ell(-R * .28, R * .26, 1.8 + big * 1.6, 1.4 + big * 2, "#b9444f");
  o += `<g transform="translate(${f1(fx)} ${f1(fy)}) scale(${f1((1 + py * .12) * 10) / 10} ${f1((1 - py * .1) * 10) / 10})">${u}</g>`;
  if (off) o += [[60, 50], [112, 66], [168, 54], [226, 74]].map(([a, b], i) => { const y = b + wave(.7, i) * 7; return cir(a, y, 24, url("j"), op(.8)) + pa(`M${a - 11} ${f1(y)}Q${a - 11} ${f1(y - 14)} ${a} ${f1(y - 14)}Q${a + 11} ${f1(y - 14)} ${a + 11} ${f1(y)}Q${a + 5} ${f1(y + 3)} ${a} ${f1(y)}Q${a - 5} ${f1(y + 3)} ${a - 11} ${f1(y)}Z`, "#e4f6ff", op(.85)) + [-7, -2.5, 2.5, 7].map(q0 => ln(`M${a + q0} ${f1(y + 1)}q${f1(wave(1.4, q0) * 4)} 8 0 15`, "#e4f6ff", 1.3, op(.7))).join(""); }).join("") + `<defs><radialGradient id="${ID}j"><stop stop-color="#a8e6ff" stop-opacity=".6"/><stop offset="1" stop-color="#a8e6ff" stop-opacity="0"/></radialGradient></defs>`;
  if (w && !past) o += label(118, 40, mins(w) < 1 ? "そろそろかな" : `${["ぷく", "ぷくー", "ぷっくー！"][level(w)]} ${mins(w)}分`);
  return o + pa("M0 130V96Q8 104 10 130ZM340 130Q344 104 350 92V130Z", q("#1f6f4a"), op(.75)) + party(158, 70) + `<rect data-food="1" width="350" height="130" fill="transparent" style="cursor:pointer"/>`;
}

// ==== 木：玉ころがし ====
const lerp = (A, B, m = 12) => [...Array(m + 1)].map((_, i) => [A[0] + (B[0] - A[0]) * i / m, A[1] + (B[1] - A[1]) * i / m]);
const arc = (A, B, h, m = 12) => [...Array(m + 1)].map((_, i) => { const k = i / m; return [A[0] + (B[0] - A[0]) * k, A[1] + (B[1] - A[1]) * k - h * 4 * k * (1 - k)]; });
const RUN = [lerp([24, 52], [74, 62]), [...arc([74, 62], [100, 82], 12), ...arc([100, 82], [128, 82], 24), ...arc([128, 82], [158, 74], 20)], [...lerp([158, 74], [206, 90]), ...[...Array(25)].map((_, i) => { const a = i / 24 * 6.283; return [206 + Math.sin(a) * 17, 73 + Math.cos(a) * 17]; }), ...lerp([206, 90], [242, 84])], [...arc([242, 84], [258, 92], 8), ...arc([258, 92], [274, 100], 8), ...arc([274, 100], [290, 108], 8), ...lerp([290, 108], [322, 112])]];
function roll() {
  const off = rest(), w = waiting(), lv = w ? level(w) : 0, dark = off ? 1 : N * .28, hot = poke(1.6), q = (c, k = 1) => { const p = hx(c), z = hx(mix("#ffffff", "#535cae", Math.min(1, dark * k))); return css(p.map((v, i) => v * z[i] / 255)); };
  let o = `<defs>${grad("b", q("#fff4dc"), q("#f3dcb4"))}</defs>` + rec(0, 0, 350, 130, url("b"));
  for (let i = 0; i < 18; i++) for (let j = 0; j < 6; j++) o += cir(i * 20 + 8, j * 20 + 8, 1.1, q("#e3c698"));
  if (!off) o += glow(300, 62, 90, .25 + N * .7);
  let pos = [24, 52], moving = false, L0 = null, k0 = 0; const cut = i => Math.round(4 * i / PS.length), part = i => RUN.slice(cut(i), cut(i + 1)).flat(), on = (L, k) => { const a = Math.max(0, Math.min(1, k)) * (L.length - 1), j = Math.floor(a), u = a - j, A = L[j], B = L[Math.min(L.length - 1, j + 1)]; return [A[0] + (B[0] - A[0]) * u, A[1] + (B[1] - A[1]) * u]; };
  PS.forEach((p, i) => { if (!isIn(p)) return; const k = Math.min(1, (t - p.a) / 14), L = part(i); if (!L.length) return; pos = on(L, k); moving = k < 1; L0 = L; k0 = k; });
  const spin = moving || hot ? sec() * 60 : 12, poly = L => "M" + L.map(a => a.map(f1).join(" ")).join("L"), dn = 'transform="translate(0 8)"';
  const gear = (x, y, r, c, v) => g(`translate(${x} ${y}) rotate(${f1(spin * v % 360)})`, [...Array(8)].map((_, i) => rec(-2.3, -r - 3, 4.6, 6, c, 1.2, `transform="rotate(${i * 45})"`)).join(""), cir(0, 0, r, c), cir(0, 0, r * .66, "#000", op(.1)), cir(0, 0, r * .28, q("#fff4dc")));
  const machine = () => [[20, 58, 64], [78, 68, 54], [158, 82, 40], [242, 90, 32], [304, 118, 5]].map(([x, y, h]) => rec(x - 2.5, y, 5, h, q("#b07d4c"), 1)).join("") + gear(48, 98, 13, q("#e0b13c"), 1) + gear(72, 106, 8.5, q("#4fa3a0"), -1.5) + gear(190, 109, 9.5, q("#e0785a"), -1.3)
    + ln("M17 50L76 62", q("#e0533f"), 5.5, dn) + ln("M17 48.6L76 60.6", "#fff", 1.2, `${dn} ${op(.35)}`)
    + [100, 128].map((x, i) => { const d = moving && Math.abs(pos[0] - x) < 5 ? 4 : 0; return rec(x - 12, 91 + d, 24, 5, q("#3f86c4"), 2.5) + ln(`M${x - 7} ${97 + d}l4 5l-4 5l4 5l-4 4M${x + 7} ${97 + d}l-4 5l4 5l-4 5l4 4`, q("#8fa3b0"), 2) + rec(x - 11, 115, 22, 6, q("#b07d4c"), 1.5); }).join("")
    + ln(poly(RUN[2]), q("#ee9a34"), 5.5, dn) + ln(poly(RUN[2]), "#fff", 1.1, `transform="translate(0 6.6)" ${op(.35)}`)
    + [[242, 84, "#9b86e0"], [258, 92, "#8570d2"], [274, 100, "#705bc0"]].map(([x, y, c]) => rec(x - 1, y + 8, 17, 113 - y, q(c), 1.5) + rec(x - 1, y + 8, 17, 2.4, "#fff", 1, op(.35))).join("") + ln("M291 108L328 113", q("#2f9e93"), 5.5, dn) + rec(336, 58, 3.6, 62, q("#b07d4c"), 1);
  o += `<g transform="translate(5 5)" ${op(.13)} style="filter:brightness(0)">${machine()}</g>` + machine() + rec(0, 120, 350, 10, q("#c98f56")) + rec(0, 120, 350, 2.4, q("#e6b27a"));
  const GATE = [[24, 52], [74, 62], [158, 74], [242, 84]];
  PS.forEach((p, i) => { const [x, y] = GATE[Math.min(3, cut(i))], open = isIn(p), st = state(p), c = open ? (p.late ? "#f5a83a" : "#35b56c") : st === "wait" ? "#ff4b3a" : "#aeb9b0"; o += (st === "wait" ? glow(x + 11, y - 15, 17, .7 + .3 * wave(6), true) : "") + g(`translate(${x + 11} ${y - 13}) rotate(${open ? -78 : 0})`, rec(-1.8, 0, 3.6, 20, q(c, .4), 1.8)) + cir(x + 11, y - 15, 5, q(c, .3)) + (open ? (p.late ? cir(x + 11, y - 15, 1.8, "#fff") : star5(x + 11, y - 15, 3.4, "#fff")) : ""); });
  const age = doneAge(), ring = off && age < 30 ? wave(12) * 18 * (1 - age / 30) : hot * wave(16) * 10;
  o += g(`translate(337.8 66) rotate(${f1(ring)})`, pa("M-11 20Q-11 0 0 0Q11 0 11 20Z", q("#f5c542", .7)), pa("M-7 17Q-7 4 -1 3", "none", `stroke="#fff" stroke-width="1.6" ${op(.6)}`), rec(-12.5, 18, 25, 3.6, q("#d99f22", .7), 1.8), cir(0, 23.6, 3, q("#a9764a"))) + (Math.abs(ring) > 5 ? ln("M319 66q-4 9 0 18M312 62q-6 13 0 26", q("#d99f22"), 1.8) : "");
  o += rec(299, 38, 2, 8, q("#7b5b3e")) + pa("M286 60L293 45H307L314 60Z", off ? q("#5a6078") : "#ffd45a") + rec(285, 59, 30, 2.6, off ? q("#444a62") : "#f0b52e", 1.3) + (off ? "" : cir(300, 62, 3.6, "#fff6cf") + pa("M286 62L262 120H338L314 62Z", "#ffe9a6", op(.08 + N * .16)));
  if (moving && L0) for (let i = 1; i < 7; i++) { const [a, b] = on(L0, k0 - i * .022); o += cir(a, b, 7 - i * .8, "#ff8a73", op(.32 - i * .045)); }
  const jit = w ? wave(24) * [.5, 1, 1.7][lv] : 0, jmp = w && lv === 2 ? -Math.abs(wave(7)) * 7 : -hot * Math.abs(Math.sin(tapAge() * 11)) * 10, [bx, by] = pos;
  o += ell(bx + 1, by + 7, 6, 1.8, "#000", op(.16)) + g(`translate(${f1(bx + jit)} ${f1(by - .5 + jmp)}) rotate(${moving ? f1(bx * 8 % 360) : 0})`, cir(0, 0, 8, "#e8412f"), pa("M-8 0A8 8 0 0 0 8 0Z", "#c22f22"), off ? ln("M-4.4 -.5q1.6 1.6 3.2 0M1.2 -.5q1.6 1.6 3.2 0", "#3a0f0a", 1.2) : cir(-2.8, -1, 1.7, "#fff") + cir(2.8, -1, 1.7, "#fff") + cir(-2.4, -.8, .9, "#2b0f0a") + cir(3.2, -.8, .9, "#2b0f0a"), ell(-2.6, -5, 2.6, 1.4, "#fff", op(.7)));
  if (w && !past) o += label(bx - 40, by - 44, mins(w) < 1 ? "いつでもどうぞ" : `${["そわそわ", "うずうず", "もう待てない"][lv]} ${mins(w)}分`);
  return o + (off ? zzz(312, 98) : "") + party(316, 62);
}

// ==== 金：毎日1階ずつ建つ塔 ====
const GOAL = [[7, "街を見下ろす"], [20, "雲の上"], [40, "星に届く"]];
function tower() {
  const off = rest(), w = waiting(), lv = w ? level(w) : 0, high = days >= 20, mid = days >= 7, hot = poke(2); let o = heaven() + shooting();
  if (high) o += clouds() + g(`translate(${f1(sec() * 11 % 430 - 40)} 54)`, pa("M0 2q14 -5 28 0q5 2 7 4H4z", nt("#fff", .6)), pa("M11 3l-6 9h5l10 -9z", nt("#c9d5dd", .7)), pa("M2 2l-4 -7h5l5 7z", nt("#e0533f", .6)), ln("M-4 4h-26", "#fff", 2, op(.5))) + [[10, 118, 2.4], [84, 122, 2.2], [168, 120, 2.3], [330, 116, 2.4]].map(([x, y, k], i) => cloud(x + wave(.25, i) * 5 - 18, y, k, 1)).join("");
  else { o += clouds(); const d = mid ? 34 : 0; o += [[0, 62, 24], [20, 80, 22], [40, 54, 20], [58, 72, 26], [152, 68, 22], [172, 82, 22], [318, 62, 34]].map(([x, y, a], i) => rec(x, y + d, a, 90, mix(nt("#a9bdd0"), sky().low, .35)) + rec(x, y + d, a * .3, 90, "#fff", 0, op(.14)) + (N > .3 ? [0, 1, 2, 3, 4, 5].map(z => (z * 5 + i * 3) % 7 < 4 ? rec(x + 4 + z % 2 * 9, y + d + 7 + (z >> 1) * 11, 4.5, 5.5, "#ffdf8a", .6, op(.9)) : "").join("") : "")).join(""); if (!mid) o += pa("M0 112Q90 104 180 111T350 108V130H0Z", nt("#8fbf82")) + [[104, 112], [138, 114], [336, 112]].map(([x, y]) => rec(x - 1.4, y - 7, 2.8, 8, nt("#7b5b3e")) + cir(x, y - 11, 7, nt("#4f9a5e"))).join(""); }
  const X = 232, W = 74, F = 25, below = Math.min(2, days - 1), base = mid || high ? 131 : 117, top = base - F * (below + 1), lit = N > .3 && !off;
  let parts = 0, act = null; PS.forEach((p, i) => { if (isIn(p)) { const n = Math.max(1, Math.round(4 * (i + 1) / PS.length)); if (t - p.a > 8) parts = n; else act = [p, n]; } });
  const WALL = ["#f7e3c4", "#f4d3cb", "#d9e8dc"], floor = (y, f, k, folk) => { let s = ""; if (k >= 1) s += rec(X, y + 3, W, F - 3, nt(WALL[f % 3])) + rec(X + W - 13, y + 3, 13, F - 3, "#000", 0, op(.1)) + rec(X - 4, y + F - 3.4, W + 8, 3.8, nt("#b07d4c"), 1); if (k >= 2) s += [7, 30, 53].map((d, j) => (lit ? glow(X + d + 7, y + 12, 15, .55) : "") + rec(X + d - 1, y + 6, 16, 12.5, nt("#fff", .6), 1.5) + rec(X + d, y + 7, 14, 10.5, lit ? "#ffd970" : off ? nt("#54648f", .3) : nt("#8fcbe6"), 1) + (folk && !off && (f + j) % 3 ? cir(X + d + 7 + wave(.9, f + j) * 2.4, y + 13, 2.6, nt("#7a5236", .4)) + rec(X + d + 4 + wave(.9, f + j) * 2.4, y + 15, 6, 3, nt(["#d8574a", "#3f86c4", "#7a62c9"][(f + j) % 3], .4), 1) : "") + rec(X + d + 6.4, y + 7, 1.2, 10.5, nt("#fff", .6))).join(""); if (k >= 3) s += [7, 30, 53].map(d => rec(X + d - 2, y + 18.4, 18, 3.6, nt("#8a5d3b"), 1) + ["#f0708a", "#59b86c", "#ffd04a", "#59b86c", "#f0708a"].map((c, j) => cir(X + d + j * 3.5, y + 17.6 - j % 2, 2.2, nt(c))).join("")).join(""); if (k >= 4) s += pa(`M${X - 9} ${y + 4}L${X + 5} ${y - 8}H${X + W - 5}L${X + W + 9} ${y + 4}Z`, nt("#3f86c4")) + pa(`M${X + W - 22} ${y - 8}H${X + W - 5}L${X + W + 9} ${y + 4}H${X + W - 10}Z`, "#000", op(.12)) + rec(X - 9, y + 2.4, W + 18, 2.4, nt("#2b6699"), 1); return s; };
  for (let f = 0; f < below; f++) o += floor(base - F * (f + 1), f + days, 3, true); o += floor(top, below + days, parts, false);
  // クレーン
  const Y = nt("#f2b632", .6), YD = nt("#b9831a", .6); o += rec(112, 48, 7, 90, Y, 1) + [...Array(6)].map((_, i) => ln(`M113 ${54 + i * 13}l5 13M118 ${54 + i * 13}l-5 13`, YD, 1.2)).join("") + rec(76, 46, 236, 5, Y, 1) + [...Array(12)].map((_, i) => ln(`M${124 + i * 15} 51l7.5 -5l7.5 5`, YD, 1.1)).join("") + ln("M115.5 37L80 47M115.5 37L262 47", YD, 1.2) + rec(113, 36, 5, 12, Y, 1) + rec(77, 51, 18, 10, nt("#6b7684", .6), 1.5) + rec(119, 52, 14, 14, nt("#e0533f", .6), 2) + rec(122, 54.5, 8, 6.5, lit ? "#ffe08a" : nt("#dff2fa"), 1);
  const load = w || (act && act[0]), nx = PS.find(p => state(p) === "yet"), piece = Math.min(3, parts);
  if (load || nx) { const k = act ? Math.min(1, (t - act[0].a) / 8) : 0, e = k * k * (3 - 2 * k), sway = (w ? wave(2.2) * [6, 9, 12][lv] : wave(.8) * 2.5) * (1 - k), cx = 144 + (X + W / 2 - 144) * e, cy = 72 + (top + 6 - 72) * k * k; o += rec(cx - 5, 50, 10, 4, nt("#6b7684", .6), 1.5) + ln(`M${f1(cx)} 53L${f1(cx + sway)} ${f1(cy - 8)}`, nt("#5b6570", .5), 1.4) + g(`translate(${f1(cx + sway)} ${f1(cy)}) rotate(${f1(-sway * .7)})`, ln("M-15 0L0 -8L15 0", nt("#5b6570", .5), 1.4), [rec(-19, 0, 38, 14, nt(WALL[(below + days) % 3]), 1.5) + rec(-19, 11, 38, 3, nt("#b07d4c")), [-17, 1].map(d => rec(d, 0, 16, 13, nt("#fff", .6), 1.5) + rec(d + 1.5, 1.5, 13, 10, nt("#8fcbe6"), 1)).join(""), rec(-18, 5, 36, 6, nt("#8a5d3b"), 1.5) + ["#f0708a", "#59b86c", "#ffd04a", "#59b86c", "#f0708a", "#59b86c", "#ffd04a"].map((c, j) => cir(-14 + j * 4.7, 4 - j % 2 * 1.4, 3.2, nt(c))).join(""), pa("M-24 12L-13 0H13L24 12Z", nt("#3f86c4"))][piece]); }
  if (!off) { const gy = mid || high ? 122 : base - 5; if (mid || high) o += rec(172, 122, 60, 4, nt("#b07d4c"), 1) + ln("M178 126l-6 10M226 126l6 10", nt("#8a5d3b"), 2); const yv = w && lv === 2, bob = w ? 0 : Math.abs(wave(4)) * 2; o += g(`translate(208 ${f1(gy - bob)}) scale(1.35)`, ell(0, .2, 6, 1.4, "#000", op(.16)), rec(-4.4, -9, 8.8, 9, nt("#ee8a34", .5), 3), rec(-4.4, -6, 8.8, 1.8, "#fff36b", 0, op(.9)), cir(0, -13, 5, nt("#f6d0a8", .4)), pa("M-6 -13.6a6 6 0 0 1 12 0h2v1.8h-14.6v-1.8z", nt("#ffd23f", .3)), yv ? ln("M-3 -11.6q1.2 1 2.4 0M1 -11.6q1.2 1 2.4 0", "#2b1a10", .9) : cir(-1.8, -11.8, .9, "#2b1a10") + cir(2, -11.8, .9, "#2b1a10"), w ? rec(4.4, -8, 4.6, 4.4, "#fff", 1) + ln(`M6.7 -9.4q1.6 -2 0 -4`, "#fff", 1, op(.8)) : ln(`M4 -7l5 ${f1(-5 + wave(hot ? 14 : 4) * 3)}M-4 -7l-4 ${f1(3 - hot * 9)}`, nt("#ee8a34", .5), 2.6)); if (yv) o += txt(220, 98 + wave(2), "z", "#fff"); }
  const goal = GOAL.find(([d]) => d > days), s = goal ? `${days}階　${goal[1]}まで あと${goal[0] - days}階` : `${days}階　星に届きました`; o += label(0, 108, s, "#206045");
  if (w && !past) o += label(194, 70, mins(w) < 1 ? "合図をどうぞ" : `${["合図まち", "お茶で一服", "うとうと"][lv]} ${mins(w)}分`);
  if (off && doneAge() < 40 && perfect()) o += [[70, 60, "#ffd23f", 0], [150, 74, "#ff8fa8", 1.1], [330, 56, "#7fe0ff", 2]].map(([x, y, c, ph]) => { const k = still ? .5 : (sec() * .55 + ph) % 1; return [...Array(12)].map((_, i) => { const a = i * Math.PI / 6; return cir(x + Math.cos(a) * 20 * k, y + Math.sin(a) * 20 * k + k * k * 6, 1.8, c, op(1 - k)); }).join(""); }).join("");
  return o + (off ? zzz(X + W - 6, top - 12) : "") + party(X + W / 2, top);
}

// ==== 土：気球で日本一周 ====
const PLACE = [["東京", 1], ["富士山", 4], ["京都", 9], ["鳥取砂丘", 14], ["宮島", 20], ["沖縄", 30]];
function land(i) {
  let o = "";
  if (i === 0) { o += [[0, 70, 26], [24, 82, 22], [128, 62, 22], [148, 76, 28], [178, 66, 22], [202, 54, 24], [226, 74, 30], [258, 60, 24], [284, 78, 28], [312, 66, 38]].map(([x, y, w], j) => rec(x, y, w, 70, nt(["#b3c6d6", "#c8d6e0", "#a3b8ca"][j % 3])) + rec(x + w * .72, y, w * .28, 70, "#000", 0, op(.08)) + [0, 1, 2, 3, 4, 5].map(z => (z * 5 + j * 3) % 7 < 4 ? rec(x + 4 + z % 2 * 10, y + 7 + (z >> 1) * 11, 5, 6, N > .3 ? "#ffdf8a" : nt("#e6f2f8"), .6) : "").join("")).join(""); const R = nt("#ef5a34", .35); o += (N > .3 ? glow(82, 78, 46, .8) : "") + pa("M64 116Q78 84 81 40H84Q87 84 101 116H94Q86 100 82.5 100T71 116Z", R) + ln("M71 104L93 92M94 104L72 92M75 90L90 78M90 90L75 78M78 74L87 64M87 74L78 64", nt("#fff", .3), 1.2) + rec(72, 88, 21, 5, nt("#fff", .3), 1) + rec(77, 64, 11, 4, nt("#fff", .3), 1) + ln("M82.5 41V28", R, 2) + pa("M0 113Q100 106 200 112T350 109V130H0Z", nt("#7fae7c")) + [20, 50, 116, 170, 240, 300].map(x => cir(x, 113, 7, nt("#5a9a62"))).join(""); }
  if (i === 1) o += pa("M-20 106L62 38Q76 30 92 38L186 106Z", nt("#6b8fb8")) + pa("M92 38L186 106H120Q104 70 80 34Q87 34 92 38Z", "#000", op(.1)) + pa("M36 60L62 38Q76 30 92 38L121 60L108 57L98 67L87 57L77 69L66 57L53 66Z", nt("#fff", .55)) + pa("M0 98Q80 86 170 97T350 92V130H0Z", nt("#6fae70")) + ell(206, 113, 118, 10, nt("#8fd0ee")) + ln("M120 112h40M176 116h54M250 111h36", nt("#d6f1fb"), 1.6) + [12, 32, 300, 322, 342].map((x, j) => pa(`M${x - 9} 108L${x} ${80 - j % 2 * 6}L${x + 9} 108Z`, nt(j % 2 ? "#3f8a57" : "#2f7548"))).join("");
  if (i === 2) { o += pa("M0 90Q90 62 190 82T350 74V130H0Z", nt("#86a873")) + rec(0, 108, 350, 22, nt("#d8c7a0")) + (N > .3 ? glow(76, 84, 50, .75) : ""); for (let j = 0; j < 5; j++) { const y = 108 - j * 14.4, w = 27 - j * 3; o += rec(76 - w * .62, y - 10, w * 1.24, 10, nt("#c04c36", .7)) + rec(76 - w * .4, y - 8, w * .8, 5.6, N > .3 ? "#ffe08a" : nt("#fbeed6")) + pa(`M${f1(76 - w * 1.35)} ${f1(y - 8.6)}Q${76 - w} ${f1(y - 12)} ${f1(76 - w * .7)} ${f1(y - 15.4)}H${f1(76 + w * .7)}Q${76 + w} ${f1(y - 12)} ${f1(76 + w * 1.35)} ${f1(y - 8.6)}Z`, nt("#4d5561", .6)); } o += ln("M76 37V25", nt("#e0b13c"), 2.4) + [[14, 100], [36, 104], [134, 102], [186, 99], [240, 103], [286, 98], [330, 102]].map(([x, y], j) => rec(x - 1.8, y, 3.6, 13, nt("#6b4a35")) + cir(x - 7, y - 3, 9, nt(j % 2 ? "#e0533f" : "#f08a3a")) + cir(x + 7, y - 3, 9, nt(j % 2 ? "#f08a3a" : "#cc3f30")) + cir(x, y - 10, 9.5, nt("#ea6a34"))).join("") + [0, 1, 2, 3, 4].map(j => { const v = (sec() * 7 + j * 26) % 110; return ell((j * 71 + v * .6) % 350, 24 + v, 2.6, 1.5, nt("#f08a3a"), `transform="rotate(${f1(v * 5)} ${f1((j * 71 + v * .6) % 350)} ${f1(24 + v)})"`); }).join(""); }
  if (i === 3) o += rec(0, 80, 350, 20, nt("#3f9fd0")) + ln("M20 88h30M96 91h26M230 86h34M300 90h26", nt("#a9dcf2"), 1.5) + pa("M0 104Q70 58 164 96T350 80V130H0Z", nt("#eec67c")) + pa("M74 78Q122 80 164 96Q120 100 86 120Q94 94 74 78Z", nt("#d29f52")) + pa("M0 119Q120 98 230 112T350 104V130H0Z", nt("#f8dba0")) + ln("M20 124q30 -8 60 -2M130 118q30 -4 60 2M240 120q30 -6 70 -2", nt("#e6c07c"), 1.5) + [[196, 106, 1.25], [232, 108, 1]].map(([x, y, k]) => g(`translate(${x} ${y}) scale(${k})`, ell(0, 9, 18, 2, "#000", op(.12)), pa("M-16 0Q-16 -9 -10 -10Q-7 -18 -3 -10Q1 -18 5 -10Q12 -9 12 0Z", nt("#b8814f")), pa("M-9 -11Q-3 -14 5 -11L4 -4H-8Z", nt("#e0533f")), ln("M11 -4Q18 -5 18 -14", nt("#b8814f"), 4.4), pa("M15 -17h10v5.4h-8z", nt("#b8814f")), cir(20, -15, .9, "#2b1a10"), ln("M-12 -1V9M-6 -1V9M5 -1V9M10 -1V9", nt("#96653c"), 2.6))).join("");
  if (i === 4) { const R = nt("#ee4d33", .4); o += pa("M0 90Q60 56 130 80T260 68T350 84V104H0Z", nt("#5f9a6c")) + rec(0, 94, 350, 36, nt("#46a3cc")) + (N > .3 ? glow(76, 78, 50, .65) : "") + [0, 1, 2, 3, 4, 5, 6, 7].map(j => ln(`M${f1((j * 53 + sec() * 5) % 380 - 24)} ${100 + j % 4 * 7}h24`, nt("#b6e4f2"), 1.6)).join("") + rec(48, 52, 8, 60, R, 1.5) + rec(96, 52, 8, 60, R, 1.5) + rec(38, 62, 76, 6, R, 1) + pa("M26 50Q76 43 126 50L122 41Q76 36 30 41Z", R) + pa("M27 41Q76 34 125 41L124 37Q76 30 28 37Z", nt("#3b4450", .5)) + rec(40, 86, 4.4, 26, R) + rec(108, 86, 4.4, 26, R) + rec(71.5, 50, 9, 13, nt("#3b4450", .5), 1) + rec(73, 51.5, 6, 10, nt("#e0b13c")) + [48, 96].map(x => rec(x, 114, 8, 8, R, 0, op(.3))).join("") + g("translate(292 112)", pa("M-14 0h28l-5 7h-18z", nt("#a9764a")), rec(-1, -18, 2, 18, nt("#6b4a35")), pa("M2 -17Q13 -10 2 -3z", nt("#fff", .6))); }
  if (i === 5) o += rec(0, 78, 350, 52, nt("#2fc6c9")) + rec(0, 78, 350, 8, nt("#1c82b4")) + pa("M250 80Q276 66 306 72T350 74V82H250Z", nt("#5fa86a")) + [0, 1, 2, 3, 4].map(j => ln(`M${f1((j * 83 + sec() * 6) % 390 - 24)} ${90 + j % 3 * 6}h28`, nt("#cbf7f2"), 1.8)).join("") + pa("M0 110Q120 95 210 108T350 100V130H0Z", nt("#fff2cf")) + pa("M0 110Q120 95 210 108T350 100V103Q240 112 210 111T0 113Z", nt("#fff", .6)) + [[62, 114, 1.15], [306, 110, 1.05]].map(([x, y, k]) => ln(`M${x} ${y}Q${f1(x + 7 * k)} ${f1(y - 26 * k)} ${f1(x + 3 * k)} ${f1(y - 50 * k)}`, nt("#b07d4c"), 5 * k) + [-150, -112, -68, -30, 14, 194].map(d => { const a = d * Math.PI / 180; return ln(`M${f1(x + 3 * k)} ${f1(y - 50 * k)}q${f1(Math.cos(a) * 12 * k)} ${f1(Math.sin(a) * 11 * k - 6 * k)} ${f1(Math.cos(a) * 25 * k)} ${f1(Math.sin(a) * 14 * k + 5 * k + wave(1.2, d) * 1.5)}`, nt(d % 4 ? "#2f9e5f" : "#46b974"), 5 * k); }).join("")).join("") + g("translate(152 116)", pa("M-15 0Q0 -22 15 0Z", nt("#e0533f")), pa("M-6 0Q0 -22 6 0Z", nt("#fff", .6)), rec(-1, -2, 2, 12, nt("#8a5d3b")), rec(8, 5, 18, 3.4, nt("#3f86c4"), 1.5));
  return o;
}
function trip() {
  const off = rest(), w = waiting(), lv = w ? level(w) : 0, hot = poke(1.8); let pi = 0; PLACE.forEach(([, d], i) => { if (days >= d) pi = i; });
  let o = heaven() + clouds() + shooting() + land(pi); if (N < .5) { const x = f1(sec() * 9 % 420 - 30); o += bird(+x, 58) + bird(+x - 14, 64, .8) + bird(+x - 12, 53, .7); }
  const prog = PS.length ? PS.reduce((a, p) => a + (state(p) === "done" ? 1 : state(p) === "doing" ? .4 : 0), 0) / PS.length : Math.min(1, Math.max(0, t - 360) / 1050); let x = 34 + prog * 262, y = 68 + wave(.7) * 3, fl = 1;
  if (w) { y = Math.min(93, 68 + mins(w) * 1.5) + wave(.7); fl = lv === 2 ? 0 : .3; } if (t < 400) y = 92; let camp = false; if (off) { const k = Math.min(1, (PS.length ? doneAge() : 20) / 8); y = 68 + k * 26; fl = 0; x = 296; camp = k >= 1; }
  y -= hot * 12; const nx = PLACE[pi + 1], sign = label(0, 108, nx ? `${PLACE[pi][0]}　${nx[0]}まで あと${nx[1] - days}日` : `${PLACE[pi][0]}　日本一周！`, "#206045");
  if (camp) return o + glow(262, 112, 26, .5 + .12 * wave(5)) + pa("M286 118L308 88L330 118Z", nt("#f08a3a", .55)) + pa("M308 88L330 118H318Z", "#000", op(.14)) + pa("M301 118L308 98L315 118Z", nt("#7a3d1a", .6)) + ln("M308 88v-5", nt("#6b4a35"), 1.6) + ln("M256 118l12 -4M268 118l-12 -4", nt("#7b5b3e", .5), 2.6) + pa(`M258 114Q256 ${f1(106 + wave(6))} 262 ${f1(102 - wave(7) * 1.4)}Q268 ${f1(106 - wave(6))} 266 114Z`, "#ff9a3d") + pa("M260 114Q260 109 262 107Q264 109 264 114Z", "#ffe08a") + pa("M326 120Q322 111 334 113Q350 107 350 120Z", nt("#ef5a34", .6)) + zzz(318, 82) + party(290, 60) + sign;
  o += ell(x, 117, 13 - (93 - y) * .12, 2.6, "#000", op(.2 - (93 - y) * .003)); const c = ["#ef5a34", "#fff3d6", "#2f9e93", "#fff3d6", "#ef5a34"];
  let b = (N > .3 && fl ? glow(0, -8, 42, .9) : "") + c.map((q, i) => pa(`M0 -30Q${f1((i - 2.5) * 13.6)} -28 ${f1((i - 2.5) * 9)} -5Q${f1((i - 2.5) * 5)} 8 ${f1((i - 2.5) * 2.8)} 13.6H${f1((i - 1.5) * 2.8)}Q${f1((i - 1.5) * 5)} 8 ${f1((i - 1.5) * 9)} -5Q${f1((i - 1.5) * 13.6)} -28 0 -30Z`, nt(q, fl ? .22 : .6))).join("") + pa("M4 -29Q30 -24 22 -5Q13 8 7 13.6H4Q12 0 14 -10Q14 -24 4 -29Z", "#000", op(.12)) + ell(-10, -17, 3.4, 7, "#fff", `${op(.35)} transform="rotate(18 -10 -17)"`) + rec(-7.4, 12.6, 14.8, 2.4, nt("#b5432f", .5), 1.2) + ln("M-6 15L-5 23M6 15L5 23M0 15V23", nt("#6b4a35"), 1.1) + rec(-7.4, 23, 14.8, 10.4, nt("#b8814f", .6), 2.4) + ln("M-7 26.5h14M-7 29.6h14", nt("#96653c", .6), 1) + cir(-2.4, 20.6, 3.6, nt("#f6d0a8", .35)) + pa("M-6.4 19.6a4 4 0 0 1 8 0z", nt("#3f86c4", .4)) + cir(-3.4, 20.8, .6, "#2b1a10") + cir(-1.2, 20.8, .6, "#2b1a10") + ln(hot ? `M1 22l5 ${f1(-6 + wave(14) * 2)}` : "M1 23l4 2", nt("#3f86c4", .4), 2);
  if (fl || hot) b += pa(`M-3 17Q0 ${f1(15 - (9 * fl + hot * 8) - wave(13) * 1.6)} 3 17Z`, "#ffb52e") + pa(`M-1.4 17Q0 ${f1(16 - 5 * fl)} 1.4 17Z`, "#fff3b0");
  o += `<g transform="translate(${f1(x)} ${f1(y)}) rotate(${f1(wave(.6) * 2.4)}) scale(1.02)">${b}</g>`;
  if (w && !past) o += label(x > 200 ? x - 78 : x + 78, 60, mins(w) < 1 ? "出発の時刻です" : `${["ふわふわ", "下がってきた", "着いちゃう"][lv]} ${mins(w)}分`);
  return o + sign + party(x, y - 10);
}

// ==== 日：季節の見つけもの ====
const SEA = [["冬", "#f5fafc", "#dbe9f0", "#bfd3df", "きつね"], ["春", "#b5dc92", "#8fc878", "#64a85c", "うさぎ"], ["夏", "#74c878", "#43a562", "#2b8450", "かめ"], ["秋", "#e6bf62", "#d6963f", "#b0702c", "たぬき"]];
function beast(i, up) {
  const E = "#2b1a10", eye = a => up ? cir(a, 3, 2, E) + cir(a + .7, 2.3, .7, "#fff") : cir(a, 3, 1.7, E), ch = a => cir(a, 7, 1.9, "#ff9f8a", op(.6)), q = c => nt(c, .5);
  if (i === 0) return pa("M10 14Q26 14 25 -2Q31 12 17 22Z", q("#ee9a46")) + pa("M25 -2Q31 6 25 13Q23 6 25 -2Z", "#fff") + pa("M-11 24Q-13 2 0 2Q13 2 11 24Z", q("#ee9a46")) + pa("M-13 1L-12 -14L-2 -5Z", q("#ee9a46")) + pa("M13 1L12 -14L2 -5Z", q("#ee9a46")) + pa("M-10.4 -4L-10 -10L-5.6 -6Z", q("#5b3524")) + pa("M10.4 -4L10 -10L5.6 -6Z", q("#5b3524")) + ell(0, 3, 13, 10, q("#ee9a46")) + pa("M-12 4Q-6 2 0 7Q6 2 12 4Q8 14 0 14Q-8 14 -12 4Z", "#fff") + eye(-5.4) + eye(5.4) + cir(0, 8.4, 1.7, E) + ch(-9) + ch(9);
  if (i === 1) return pa("M-9 24Q-12 8 0 8Q12 8 9 24Z", q("#fff")) + rec(-8.4, -18, 6, 20, q("#fff"), 3) + rec(2.4, -18, 6, 20, q("#fff"), 3) + rec(-6.8, -15, 2.8, 14, "#ffc0c8", 1.4) + rec(4, -15, 2.8, 14, "#ffc0c8", 1.4) + ell(0, 4, 12, 9.6, q("#fff")) + eye(-5) + eye(5) + pa("M-1.6 6.6h3.2l-1.6 2z", "#e8808c") + ch(-8.6) + ch(8.6);
  if (i === 2) return cir(18, 12, 6.4, q("#d3ec9a")) + eye(19) + ln("M17 15.4q2.4 1.6 4.6 0", E, 1.1) + ell(-11, 21, 4.6, 3, q("#d3ec9a")) + ell(10, 21, 4.6, 3, q("#d3ec9a")) + pa("M-16 20Q-16 -2 0 -2Q16 -2 16 20Z", q("#b98a4a")) + ln("M-7 19L-4 6H5L8 19M-4 6L-8 1M5 6L8 1M-15 13H-6M7 13H15", q("#84602f"), 1.8);
  return pa("M11 14Q27 14 25 1Q31 14 18 23Z", q("#9a7356")) + ln("M22 6l5 3M20 11l6 4", q("#5a4030"), 2.6) + pa("M-11 24Q-13 4 0 4Q13 4 11 24Z", q("#9a7356")) + ell(0, 18, 7, 7, q("#e3cba8")) + cir(-9, -5, 4, q("#6d4e3a")) + cir(9, -5, 4, q("#6d4e3a")) + ell(0, 3, 13, 10, q("#9a7356")) + ell(-5.6, 3.4, 4.8, 3.8, q("#4a3325")) + ell(5.6, 3.4, 4.8, 3.8, q("#4a3325")) + cir(-5, 3, 2, "#fff") + cir(5, 3, 2, "#fff") + cir(-4.8, 3.2, 1.2, E) + cir(4.8, 3.2, 1.2, E) + ell(0, 8.4, 4.4, 3.2, q("#e3cba8")) + cir(0, 7.2, 1.6, E);
}
function year() {
  const [, a, b, c, name] = SEA[season], S = season, off = rest(); let o = heaven() + clouds() + shooting();
  o += pa("M-10 92L48 46Q58 40 70 46L132 92Z", nt(S === 0 ? "#9fb9cc" : "#7fa0bd")) + pa("M32 59L48 46Q58 40 70 46L87 59L77 57L69 65L60 57L51 66L42 57Z", nt("#fff", .5)) + pa("M0 92Q70 68 150 88T350 78V130H0Z", nt(c)) + pa("M0 104Q90 84 200 101T350 95V130H0Z", nt(b));
  const wood = S === 0 ? "#8a5d3b" : "#a9764a"; o += (N > .3 && !off ? glow(196, 92, 34, .9) : "") + rec(180, 82, 32, 22, nt(wood), 1) + ln("M180 88h32M180 94h32", nt("#6b4a35"), 1) + pa("M174 84L196 66L218 84Z", nt(S === 0 ? "#fff" : "#b5432f", .7)) + rec(204, 66, 5, 10, nt("#7b5b3e")) + rec(185, 89, 8, 8, off ? nt("#33406e") : N > .3 ? "#ffe08a" : nt("#a9d4e8"), 1) + rec(200, 90, 8, 14, nt("#6b4a35"), 1) + (off ? "" : [0, 1, 2].map(i => { const k = (sec() * .22 + i / 3) % 1; return cir(206 + k * 9, 64 - k * 20, 2 + k * 4, nt("#fff", .5), op((1 - k) * .6)); }).join(""));
  o += pa("M0 113Q90 97 200 110T350 105V130H0Z", nt(a)); if (S === 0) o += ln("M20 119q40 -8 90 -4M150 120q40 -2 80 2", nt("#dbe9f0"), 2);
  const tree = (x, y, k) => g(`translate(${x} ${y}) scale(${k})`, ell(0, 1, 11, 2.4, "#000", op(.12)), rec(-2.2, -14, 4.4, 15, nt("#7b5b3e")), S === 0 ? [0, 1, 2].map(i => pa(`M${-15 + i * 3.4} ${-9 - i * 10}L0 ${-28 - i * 10}L${15 - i * 3.4} ${-9 - i * 10}Z`, nt("#3a7d5c")) + pa(`M${-7 + i * 1.5} ${-19 - i * 10}L0 ${-28 - i * 10}L${7 - i * 1.5} ${-19 - i * 10}L2 ${-17 - i * 10}Z`, nt("#fff", .6))).join("") : [[-9, -20, 10, 0], [9, -20, 10, 1], [0, -30, 12, 2], [-3, -33, 5, 3]].map(([p, r, d, j]) => cir(p, r, d, nt([null, ["#f7b6cd", "#f3a3c0", "#fbcfde", "#fff0f5"], ["#3f9a56", "#35894b", "#52b368", "#7ccf87"], ["#e06a34", "#cc4a30", "#f0903a", "#ffc05a"]][S][j]))).join(""));
  o += tree(24, 112, 1.1) + tree(328, 110, 1.25) + (S ? tree(150, 106, .7) : tree(142, 106, .72));
  const fx = [272, 270, 96, 278][S], age = tapAge(), pop = found ? Math.min(1, age / .35) : 0, peek = !found && !still ? Math.max(0, Math.sin(sec() * 1.1) - .3) * .35 : .12, up = found ? .55 + pop * .45 : .16 + peek, jump = found && age < 1.4 ? Math.abs(Math.sin(age * 7)) * 9 * (1 - age / 1.4) : 0, rust = !found ? wave(9) * peek * 3 : 0;
  o += g(`translate(${fx} ${f1(118 - up * 26 - jump)}) scale(1.05)`, beast(S, found));
  o += S === 0 ? [[-14, 122, 12], [2, 120, 14], [18, 123, 11]].map(([d, y, r]) => cir(fx + d + rust, y, r, nt("#fff", .8))).join("") + rec(fx - 28, 124, 62, 8, nt("#f5fafc")) : [[-17, 122, 9], [-6, 119, 10], [7, 119, 10], [18, 122, 9]].map(([d, y, r], i) => cir(fx + d + rust, y, r, nt(i % 2 ? c : b)) + (S === 1 ? cir(fx + d, y - 3, 1.8, nt("#fff")) : S === 3 ? cir(fx + d, y - 3, 1.7, nt("#cc3f30")) : "")).join("");
  if (S === 0) { const wv = wave(2.4) * 14; o += g("translate(96 119)", ell(0, 1, 15, 2.6, "#000", op(.1)), cir(0, -9, 12, nt("#fff", .7)), cir(0, -28, 9, nt("#fff", .7)), ln("M-11 -13l-10 -7M-19 -21l-5 1M-19 -21l1 -5", nt("#7b5b3e"), 2), `<g transform="rotate(${f1(wv)} 11 -13)">${ln("M11 -13l10 -8M19 -22l5 0M19 -22l-1 -5", nt("#7b5b3e"), 2)}</g>`, rec(-9, -22.6, 18, 4.6, nt("#e0533f"), 2.2), rec(3, -21, 4.6, 10, nt("#e0533f"), 1.6), cir(-3, -30, 1.4, "#1f2a22"), cir(3, -30, 1.4, "#1f2a22"), pa("M0 -28.6l9 1.8l-9 1.6z", "#f08a3a"), rec(-9, -37, 18, 3.2, nt("#3b4a68"), 1.4), rec(-6, -47, 12, 11, nt("#3b4a68"), 1.4), rec(-6, -39.4, 12, 2.4, nt("#e0533f"))) + [[232, 24], [240, 34], [248, 26]].map(([x, h]) => rec(x - 3.6, 119 - h, 7.2, h, nt("#59a86a"), 1) + ell(x, 119 - h, 3.6, 1.6, nt("#a5d68e"))).join("") + rec(226, 109, 28, 12, nt("#d8b67e"), 2.4) + ln("M226 113h28M226 117h28", nt("#b08a52"), 1.4) + cir(240, 109, 3.4, nt("#e0533f")); }
  if (S === 1) o += [40, 62, 118, 230, 306].map((x, i) => g(`translate(${x} ${119 + i % 2 * 4})`, ln("M0 0v-9", nt("#4f9a5e"), 1.8), pa("M-4.4 -9Q-4.4 -17 -2 -14Q0 -19 2 -14Q4.4 -17 4.4 -9Q0 -6 -4.4 -9Z", nt(["#f0566c", "#ffd04a", "#f08ab8"][i % 3])))).join("") + [0, 1].map(i => { const x = 70 + i * 120 + wave(.6, i) * 30, y = 74 + wave(1.1, i) * 12, f = Math.abs(wave(9, i)) * 5; return ell(x - 3, y, 1 + f * .7, 4.4, nt("#ffd04a")) + ell(x + 3, y, 1 + f * .7, 4.4, nt("#ffe08a")) + rec(x - .6, y - 3.4, 1.2, 7, "#5b3524", .6); }).join("");
  if (S === 2) o += [[214, 34], [234, 42], [256, 32]].map(([x, h], i) => ln(`M${x} 122V${122 - h}`, nt("#3f8a4c"), 2.8) + ell(x + 6, 122 - h * .45, 6, 2.8, nt("#59b86c"), `transform="rotate(-24 ${x + 6} ${122 - h * .45})"`) + g(`translate(${x} ${120 - h}) rotate(${f1(wave(.9, i) * 5)})`, [...Array(12)].map((_, j) => ell(0, -9, 3, 5.6, nt("#ffcf3a"), `transform="rotate(${j * 30})"`)).join(""), cir(0, 0, 6, nt("#7b4a22")), cir(-1.4, -1.4, 2, nt("#9a6232")))).join("") + (N > .4 ? [...Array(9)].map((_, i) => glow(40 + i * 34 + wave(.5, i) * 14, 84 + wave(.8, i * 2) * 14, 7, .5 + .5 * wave(2, i))).join("") : "");
  if (S === 3) o += [[52, 122], [66, 125], [140, 122], [236, 124], [312, 122]].map(([x, y], i) => i % 2 ? pa(`M${x - 6} ${y}q0 -9 6 -9q6 0 6 9z`, nt("#cc4a30")) + rec(x - 1.8, y, 3.6, 5, nt("#fbeed6"), 1) + cir(x - 2, y - 5, 1.1, "#fff") + cir(x + 2, y - 3, 1.1, "#fff") : ell(x, y, 5, 3.6, nt("#8a5a34")) + pa(`M${x - 5} ${y - 1}q5 -6 10 0z`, nt("#6b4226"))).join("");
  if (S !== 2) for (let i = 0; i < (S === 0 ? 34 : 18); i++) { const v = still ? i * 13 : sec() * (S === 0 ? 9 + i % 3 * 4 : 9) + i * 31, y = (v + i * 17) % 138 - 4, x = (i * 53 + wave(.9, i) * 9 + v * .35) % 356, r = 1 + i % 3 * .8; o += S === 0 ? cir(x, y, r, "#fff", op(.95 - i % 3 * .15)) : ell(x, y, 3.2, 1.9, nt(S === 1 ? "#ffd3e0" : ["#f0903a", "#e0533f", "#ffc05a"][i % 3], .6), `transform="rotate(${f1(v * 8 % 360)} ${f1(x)} ${f1(y)})"`); }
  if (found) { o += label(fx, 46, `${name}を見つけた！`, "#206045", 1); if (age < 1.2) o += [...Array(10)].map((_, i) => { const r = i * .628; return star5(fx + Math.cos(r) * age * 34, 92 + Math.sin(r) * age * 26, 3.6, "#ffd23f", op(1 - age / 1.2)); }).join(""); }
  return o + `<rect data-find="1" x="${fx - 36}" y="78" width="72" height="52" fill="transparent" style="cursor:pointer"/>` + (off ? zzz(212, 58) : "") + party(196, 60);
}

const LIST = [["列車", rail], ["猫", cat], ["水そう", tank], ["玉ころがし", roll], ["塔", tower], ["気球", trip], ["季節", year]];
return {
  names: LIST.map(x => x[0]),
  draw(i, env) {
    ({ t, days, season, found, clockw, still, past = false } = env); // past：前の日。もう始められないので、待たせた分数の札を出さない
ID = (env.id || "s") + i; N = sky().n;
    PS = env.ps.map((p, k, all) => ({ ...p, i: k, x: all.length > 1 ? 58 + 226 * k / (all.length - 1) : 170, late: p.a === Infinity ? 0 : Math.max(0, p.a - p.s) }));
    return DEFS() + LIST[i][1]();
  },
  /* 絵を押したとき。どの絵も何か返す */
  tap(x, y) { tap = { x, y, w: performance.now() / 1000 }; },
  feed(x, y) { food = { x: Math.max(30, Math.min(320, x)), y: Math.min(70, Math.max(26, y)), w: performance.now() / 1000 }; }
};
})();
