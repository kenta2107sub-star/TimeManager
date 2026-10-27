// Run: node ui-preview/private-calendar/selfcheck.cjs
// Pure preview logic only; no browser, network, Firebase, or persistent writes.
const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');
const path = require('node:path');
const html = fs.readFileSync(path.join(__dirname, 'index.html'), 'utf8');
const scripts = [...html.matchAll(/<script(?: id="core")?>([\s\S]*?)<\/script>/g)];
assert.equal(scripts.length, 2);
scripts.forEach(([, code]) => new vm.Script(code));
const core = vm.createContext({});
vm.runInContext(scripts[0][1], core);
const run = code => vm.runInContext(code, core);
const json = code => JSON.parse(JSON.stringify(run(code)));
const valid = { title: '病院', date: '2026-09-23', memo: '診察券' };
const validate = change => json(`validateEvent(${JSON.stringify({...valid, ...change})})`);
assert.deepEqual(validate({}), {});
assert.ok(validate({title:'  '}).title);
assert.ok(validate({date:''}).date);
assert.ok(validate({date:'2026-02-31'}).date);
const events = [
 {id:'z-first',kind:'private',date:'2026-09-23'},
 {id:'a-second',kind:'private',date:'2026-09-23'},
 {id:'future',kind:'private',date:'2026-09-26'},
 {id:'promise',kind:'promise',date:'2026-09-23',start:'07:00'},
 {id:'other',kind:'other',date:'2026-09-23',start:'16:00'},
];
core.events = events;
assert.deepEqual(json('sortEvents(events).map(e=>e.id)'), ['z-first','a-second','promise','other','future']);
assert.equal(run("filterEvents(events,'all').length"), 5);
assert.equal(run("filterEvents(events,'private').length"), 3);
assert.equal(run("filterEvents(events,'promise')[0].id"), 'promise');
assert.equal(run("filterEvents(events,'other')[0].id"), 'other');
assert.equal(run('nextPrivate(events).id'), 'future');
assert.equal(run('nextPrivate([])'), undefined);
// Evaluate the actual seed and save expression; private records must never store time fields.
const seedCode = html.match(/const seed=(\[[^;]+\]);/)[1];
const seed = json(seedCode);
seed.filter(e=>e.kind==='private').forEach(e=>assert.deepEqual(Object.keys(e).sort(), ['date','id','kind','memo','title']));
assert.equal(seed.find(e=>e.id==='r1').start, '07:00');
assert.equal(seed.find(e=>e.id==='r1').end, '07:30');
const savedCode = html.match(/const saved=(\{[^;]+\});/)[1];
core.value = valid; core.editing = null; core.serial = 0;
const added = json('('+savedCode+')');
assert.deepEqual(added, {id:'new-1',kind:'private',...valid});
core.editing = added.id; core.value = {...valid,date:'2026-09-24'};
const edited = json('('+savedCode+')');
assert.equal(edited.id,added.id); assert.equal(edited.date,'2026-09-24');
assert.deepEqual(Object.keys(edited).sort(), ['date','id','kind','memo','title']);
assert.ok(!/allDay|all-day|type="time"|data-variant|variant-note|syncTime/.test(html));
assert.ok(!html.includes('終日'));
assert.equal(run("dayColor('2026-09-23')"), 'red');
assert.equal(run("dayColor('2026-09-27')"), 'red');
assert.equal(run("dayColor('2026-09-26')"), 'blue');
assert.equal(run("dayColor('2026-09-24')"), '');
run("HOLIDAYS['2026-09-26']='検証用の土曜祝日'");
assert.equal(run("dayColor('2026-09-26')"), 'red');
assert.equal(run('dateKey(2027,0,1)'), '2027-01-01');
assert.ok(html.includes('(new Date(year,month,1).getDay()+6)%7'));
assert.ok(html.includes('[hidden]{display:none!important}'));
assert.ok(html.includes('prefers-reduced-motion:reduce'));
assert.ok(!/\b(?:fetch|XMLHttpRequest|localStorage|sessionStorage)\b|\.innerHTML\s*=|window\.confirm|<script[^>]+src=|<link[^>]+href=/.test(html));
// Compact day header: keep label spacing separate from the 44px hit areas.
assert.ok(html.includes('.date-heading{display:flex;flex-direction:column;gap:2px;font-size:19px!important;line-height:1.2}'));
assert.ok(html.includes('.holiday-label{display:block;color:var(--red);font-size:13px;font-weight:600;line-height:1.2}'));
assert.match(html, /\.day-private-add\{[^}]*align-items:flex-start;[^}]*min-height:44px;min-width:44px;margin-top:4px;padding:0;/);
assert.ok(html.includes('.date-heading:has(.holiday-label)+.day-private-add{margin-top:8px}'));
assert.match(html, /\.day-add\{[^}]*align-items:flex-start;[^}]*min-width:44px;min-height:44px;padding:0;/);
assert.ok(html.includes("$('day-heading').replaceChildren(el('span','day-date-label',prettyDate(selected)));if(HOLIDAYS[selected])$('day-heading').append(el('span','holiday-label',HOLIDAYS[selected]))"));
assert.equal(run("HOLIDAYS['2026-10-12']"), 'スポーツの日');
assert.equal(run("HOLIDAYS['2026-10-13']"), undefined);
assert.ok(html.includes('data-preview-date="2026-10-12"') && html.includes('data-preview-date="2026-10-13"'));
assert.ok(html.includes("new URLSearchParams(location.search).get('date')"));
assert.ok(html.includes("$('calendar-add').addEventListener('click',()=>openEditor(null,selected))"));
assert.ok(html.includes('id="schedule-add" aria-label="通常の予定を追加（プレビュー対象外）"'));
// Run the actual preview theme handler against small DOM stand-ins.
assert.ok(html.includes('<html lang="ja" data-theme="dark">'));
assert.ok(html.includes('--private-on-faint:#6c496f;'));
assert.ok(html.includes('.chip.private{background:var(--private-bg);color:var(--private-on-faint)}'));
const themeButtons = ['light','dark'].map(theme=>({dataset:{previewTheme:theme}, attributes:{}, addEventListener(_name, handler){this.click=handler;},setAttribute(name,value){this.attributes[name]=value;}}));
const themeDocument = {documentElement:{dataset:{theme:'dark'}},querySelectorAll(selector){assert.equal(selector,'[data-preview-theme]');return themeButtons;}};
const themeHandler = scripts[1][1].split('\n').find(line=>line.startsWith("document.querySelectorAll('[data-preview-theme]')"));
assert.ok(themeHandler);
vm.runInNewContext(themeHandler,{document:themeDocument});
for(const target of themeButtons){target.click();assert.equal(themeDocument.documentElement.dataset.theme,target.dataset.previewTheme);for(const control of themeButtons)assert.equal(control.attributes['aria-pressed'],String(control===target));}
const luminance = hex => {
 const rgb = hex.match(/[a-f\d]{2}/gi).map(n=>parseInt(n,16)/255).map(v=>v<=.04045?v/12.92:((v+.055)/1.055)**2.4);
 return rgb[0]*.2126+rgb[1]*.7152+rgb[2]*.0722;
};
const pairs = [['1f2a22','edf3ea'],['55655a','edf3ea'],['206045','ffffff'],['ffffff','206045'],['a6402f','e4f0e5'],['1d6fa3','e4f0e5'],['6c496f','f3eaf2'],['6c496f','edf3ea'],['6c496f','ffffff'],['d3a7d8','121a15'],['d3a7d8','1e2a22'],['ffffff','2f6e4c'],['e6efe5','1e2a22'],['a3b5a6','1e2a22'],['224f6b','e3eef5'],['5b4b20','f8f6e7']];
let minimum=Infinity;
for(const [fg,bg] of pairs){const a=luminance(fg),b=luminance(bg),ratio=(Math.max(a,b)+.05)/(Math.min(a,b)+.05);minimum=Math.min(minimum,ratio);assert.ok(ratio>=4.5,`${fg}/${bg}: ${ratio}`);}
console.log(`PASS: 2 script syntax checks; date-only validation/save shape, insertion order, fixed home card, existing record times, 4 filters, future fallback, holidays, Monday grid, safe rendering; dark-default theme switch and fixed faint-chip purple; compact header holiday 2px/8px and non-holiday 4px spacing, no non-holiday placeholder, top-aligned 44px controls and date-entry links; ${pairs.length} text pairs >= 4.5:1 (minimum ${minimum.toFixed(2)}:1). Browser interaction remains a separate check.`);
