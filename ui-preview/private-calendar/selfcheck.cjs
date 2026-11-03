// node ui-preview/private-calendar/selfcheck.cjs — dummy data, no network or persistence.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const html=fs.readFileSync(__dirname+'/index.html','utf8');
const scripts=[...html.matchAll(/<script(?: id="core")?>([\s\S]*?)<\/script>/g)];
assert.equal(scripts.length,2);scripts.forEach(([,code])=>new vm.Script(code));
const context=vm.createContext({});vm.runInContext(scripts[0][1],context);
const run=code=>vm.runInContext(code,context),json=code=>JSON.parse(JSON.stringify(run(code)));
const set=(key,value)=>{context[key]=value;};
let assertions=0;
function check(label,fn){fn();assertions++;console.log('PASS '+label);}
const value={title:'休暇',date:'2026-12-27',endDate:'2027-01-04',memo:'持ち物',colorHex:'#123456'};
set('value',value);
check('valid local dates, leap day, malformed dates and reversed range',()=>{
 assert.equal(run("validDate('2028-02-29')"),true);assert.equal(run("validDate('2026-02-29')"),false);assert.equal(run("validDate('2026-02-31')"),false);
 assert.deepEqual(json('validateEvent(value)'),{});assert.ok(run("validateEvent({...value,endDate:'2026-12-26'}).endDate"));assert.ok(run("validateEvent({...value,date:''}).date"));
 assert.ok(run("validateEvent({...value,title:' '}).title"));assert.ok(run("validateEvent({...value,title:'a'.repeat(101)}).title"));assert.ok(run("validateEvent({...value,memo:'a'.repeat(1001)}).memo"));
});
check('legacy date and absent color normalize without daily duplication',()=>{
 assert.deepEqual(json("normalizedEvent({id:'old',date:'2026-10-28'})"),{id:'old',date:'2026-10-28',endDate:'2026-10-28',colorHex:'#6C496F'});
 assert.equal(run("includesDate(value,'2026-12-27')"),true);assert.equal(run("includesDate(value,'2027-01-04')"),true);assert.equal(run("includesDate(value,'2027-01-05')"),false);
 assert.equal(run("includesDate(value,'2026-12-26')"),false);
});
check('single-day start follows until end is independently changed',()=>{
 assert.equal(run("changeStart({...value,endDate:value.date,endTouched:false},'2026-12-28').endDate"),'2026-12-28');
 assert.equal(run("changeStart({...value,endTouched:true},'2026-12-28').endDate"),'2027-01-04');
 assert.equal(run("privateRecord({...value,endDate:value.date},'x','created').endDate"),null);
 assert.equal(run("privateRecord(value,'x','created').endDate"),'2027-01-04');
 assert.ok(!('start' in json("privateRecord(value,'x','created')")));
});
const e=(id,date,endDate)=>({id,kind:'private',title:id,date,endDate,createdAt:id});
const ranges=[e('holiday','2026-12-27','2027-01-04'),e('home','2026-12-30','2027-01-02'),e('single','2026-12-29',null)];set('ranges',ranges);
check('weekly segments connect, repeat titles, and clip at week/month/year edges',()=>{
 const week=json("weekLayout(ranges,'2026-12-28')");assert.equal(week.segments.length,3);assert.deepEqual(week.segments.map(s=>[s.event.id,s.from,s.to,s.lane]),[['holiday',0,6,0],['single',1,1,1],['home',2,5,1]]);
 assert.equal(week.segments[0].before,true);assert.equal(week.segments[0].after,true);
 const dec=json('monthWeeks(ranges,2026,11)'),jan=json('monthWeeks(ranges,2027,0)');assert.equal(dec[0].start,'2026-11-30');assert.equal(dec.at(-1).start,'2026-12-28');assert.equal(jan[0].start,'2026-12-28');assert.equal(jan[1].segments[0].event.title,'holiday');
 assert.equal(jan[1].segments[0].from,0);assert.equal(jan[1].segments[0].to,0);
 const leap=json("weekLayout([{id:'l',kind:'private',date:'2028-02-28',endDate:'2028-03-01'}],'2028-02-28')");assert.equal(leap.segments[0].to,2);
});
check('three lanes, day-specific hidden counts, deterministic order and lane reuse',()=>{
 set('over',[e('a','2026-12-28','2027-01-03'),e('b','2026-12-28','2027-01-02'),e('c','2026-12-28','2027-01-01'),e('d','2026-12-29','2026-12-30'),e('e','2026-12-29','2026-12-29')]);
 const w=json("weekLayout(over,'2026-12-28')");assert.equal(w.segments.length,3);assert.deepEqual(w.hidden,[0,2,1,0,0,0,0]);assert.deepEqual(json("weekLayout([...over].reverse(),'2026-12-28')"),w);
 set('reuse',[e('a','2026-12-28','2026-12-28'),e('b','2026-12-29','2026-12-29')]);assert.deepEqual(json("weekLayout(reuse,'2026-12-28').segments.map(s=>s.lane)"),[0,0]);
 const same=[e('b','2026-12-28','2027-01-01'),e('a','2026-12-28','2027-01-01')];same.forEach(item=>item.createdAt='same');set('same',same);assert.deepEqual(json("weekLayout(same,'2026-12-28').segments.map(s=>s.event.id)"),['a','b']);
 assert.equal(run("weekLayout([{id:'long',kind:'private',date:'0001-01-01',endDate:'9999-12-31'}],'2026-12-28').segments[0].to"),6);
});
check('home only returns all inclusive current private events and no future fallback',()=>{
 assert.equal(run("privateOn(ranges,'2026-12-29').length"),2);assert.equal(run("privateOn(ranges,'2027-01-05').length"),0);
 assert.ok(!html.includes('nextPrivate'));assert.ok(!html.includes('次の予定はこちら'));assert.ok(!html.includes('data-filter='));assert.ok(!html.includes('プライベートの予定を追加</button>'));
});
check('six-digit opaque colors, all presets and black/white text contrast',()=>{
 for(const hex of ['#000000','#FFFFFF','#123456','#777777',...json('PRESETS')]){set('color',hex);const l=run('luminance(color)'),ink=run('bandInk(color)'),ratio=ink==='#000000'?(l+.05)/.05:1.05/(l+.05);assert.ok(ratio>=4.5,hex+': '+ratio);}
 assert.ok(run("validateEvent({...value,colorHex:'#11223344'}).colorHex"));assert.ok(run("validateEvent({...value,colorHex:'rgba(1,2,3,.5)'}).colorHex"));assert.equal(run("colorValue('#abcdef')"),'#ABCDEF');assert.equal(run('PRESETS.length'),8);
});
check('failed save retains title/start/end/memo/color and retry persists one record',()=>{
 const fail=json("saveAttempt([],value,null,1,true)");assert.equal(fail.ok,false);assert.equal(fail.failed,true);assert.deepEqual(fail.value,value);
 const success=json('saveAttempt([],value,null,1,false)');assert.equal(success.ok,true);assert.equal(success.items.length,1);assert.equal(success.saved.colorHex,'#123456');assert.equal(success.saved.endDate,'2027-01-04');
 set('savedItems',success.items);const edit=json("saveAttempt(savedItems,{...value,endDate:value.date},'new-1',2,false)");assert.equal(edit.items.length,1);assert.equal(edit.saved.endDate,null);assert.equal(edit.saved.createdAt,success.saved.createdAt);
});
check('category add/edit retains standard editability and cancel leaves original data intact',()=>{
 const initial=[{id:'standard',name:'読書',colorHex:'#FF6B6B',isDefault:true}];set('cats',initial);
 const added=json("saveCategory(cats,{id:'new',name:'  自作  ',colorHex:'#13579b'},null)");assert.equal(added.length,2);assert.equal(added[1].colorHex,'#13579B');assert.equal(added[1].isDefault,false);assert.deepEqual(json('cats'),initial);
 const edited=json("saveCategory(cats,{name:'読書2',colorHex:'#000000'},'standard')");assert.equal(edited[0].isDefault,true);assert.equal(edited[0].name,'読書2');assert.equal(edited[0].colorHex,'#000000');assert.deepEqual(json('cats'),initial);
 assert.equal(run("categoryErrors('','#000000')"),'カテゴリ名を入力してください');assert.ok(run("categoryErrors('a'.repeat(21),'#000000')"));assert.equal(run("categoryErrors('自作','#112233')"),'');
});
check('holiday priority, separate add controls, safe rendering and motion guards',()=>{
 assert.equal(run("dayColor('2026-10-12')"),'red');assert.equal(run("dayColor('2026-10-17')"),'blue');assert.equal(run("dayColor('2027-01-01')"),'red');run("HOLIDAYS['2026-10-17']='test'");assert.equal(run("dayColor('2026-10-17')"),'red');
 for(const text of ['本日の予定はありません','時間の予定はありません','選択日のプライベート予定を追加','選択日の時間予定を追加','prefers-reduced-motion:reduce','textContent','createTextNode','new URLSearchParams(location.search)'])assert.ok(html.includes(text),text);
 assert.ok(!/\b(?:fetch|XMLHttpRequest|localStorage|sessionStorage)\b|\.innerHTML\s*=|window\.confirm|<script[^>]+src=|<link[^>]+href=/.test(html));
 assert.ok(html.includes("n.style.color=bandInk(seg.event.colorHex)"));assert.ok(html.includes("bands.setAttribute('aria-hidden','true')"));assert.ok(html.includes('pointer-events:none'));
});
check('both theme text pairs and sampled arbitrary color contrast',()=>{
 const pairs=[['#1f2a22','#edf3ea'],['#55655a','#edf3ea'],['#206045','#ffffff'],['#ffffff','#206045'],['#a6402f','#e4f0e5'],['#1d6fa3','#e4f0e5'],['#6c496f','#f3eaf2'],['#6c496f','#ffffff'],['#d3a7d8','#121a15'],['#d3a7d8','#1e2a22'],['#ffffff','#2f6e4c'],['#e6efe5','#1e2a22'],['#a3b5a6','#1e2a22'],['#f18570','#23402f'],['#6fb6e8','#23402f'],['#5b4b20','#f8f6e7']];
 for(const pair of pairs){set('pair',pair);const [a,b]=json('pair.map(luminance)'),ratio=(Math.max(a,b)+.05)/(Math.min(a,b)+.05);assert.ok(ratio>=4.5,pair+':'+ratio);}
 for(let rgb=0;rgb<4096;rgb++){const hex='#'+[rgb>>8,(rgb>>4)&15,rgb&15].map(n=>(n*17).toString(16).padStart(2,'0')).join('');set('hex',hex);const l=run('luminance(hex)'),ink=run('bandInk(hex)');assert.ok((ink==='#000000'?(l+.05)/.05:1.05/(l+.05))>=4.5);}
});
check('home date moves independently across month/year, returns today, and preserves records',()=>{
 run("let today='2026-12-31',homeDate=today,selected='2026-10-12',events=[{id:'keep'}],homeRenderCount=0;function renderHome(){homeRenderCount++;}");
 for(const name of ['moveHomeDate','resetHomeDate']){const fn=html.match(new RegExp('function '+name+'\\([^\\n]+'));assert.ok(fn);run(fn[0]);}
 run('moveHomeDate(1)');assert.equal(run('homeDate'),'2027-01-01');assert.equal(run('today'),'2026-12-31');assert.equal(run('selected'),'2026-10-12');assert.deepEqual(json('events'),[{id:'keep'}]);
 run('moveHomeDate(-1);moveHomeDate(-31)');assert.equal(run('homeDate'),'2026-11-30');run('resetHomeDate()');assert.equal(run('homeDate'),'2026-12-31');assert.equal(run('homeRenderCount'),4);
 assert.ok(html.includes("()=>openEditor(null,homeDate)"));assert.ok(html.includes("timeCard(homeDate,'home')"));assert.equal((html.match(/homeDate=today/g)||[]).length,2);assert.ok(html.includes('今日以外の実績は参照のみ'));
});
const time=(id,date,start,end)=>({id,kind:'promise',title:id,date,start,end,categoryId:'work'});
set('night',time('night','2026-12-31','23:00','02:00'));
check('overnight is under 24h, equality and invalid input reject without mutating input',()=>{
 assert.equal(run('timeError(night)'),'');assert.equal(run('timeEndDate(night)'),'2027-01-01');assert.ok(run("timeError({...night,end:'23:00'})"));
 for(const start of ['24:00','00:60','9:00','',null]){set('invalidStart',start);assert.ok(run('timeError({...night,start:invalidStart})'));}
 assert.equal(run("timeError({...night,start:'00:00',end:'23:59'})"),'');assert.equal(run("timeEndDate({...night,start:'00:00',end:'23:59'})"),'2026-12-31');
 const before=json('night');run('timeError({...night,end:night.start})');assert.deepEqual(json('night'),before);
});
check('half-open daily segments retain original ID/date and omit midnight zero-minute band',()=>{
 set('timed',[json('night'),time('midnight','2026-12-31','22:00','00:00')]);
 assert.deepEqual(json("timeOn(timed,'2026-12-31').map(s=>[s.event.id,s.from,s.to,s.before,s.after])"),[['midnight',1320,1440,false,false],['night',1380,1440,false,true]]);
 assert.deepEqual(json("timeOn(timed,'2027-01-01').map(s=>[s.event.id,s.event.date,s.from,s.to,s.before,s.after])"),[['night','2026-12-31',0,120,true,false]]);
 assert.equal(run("timeOn(timed,'2027-01-02').length"),0);assert.equal(run("homeEvents(timed,'2027-01-01').timeItems[0].id"),'night');
 set('leapTime',time('leap','2028-02-29','23:59','00:01'));assert.equal(run('timeEndDate(leapTime)'),'2028-03-01');
 assert.ok(html.includes('openTime(e.id)'));assert.ok(html.includes("$('time-date').value=e?.date||date"));assert.ok(html.includes("events.filter(e=>e.id!==deleteTarget.id)"));
});
check('stacked groups include short visual collisions, keep stable offsets, and retain exact time geometry',()=>{
 set('geometry',[time('half-hour','2026-10-28','07:00','07:30'),time('two-hours','2026-10-28','09:00','11:00')]);
 assert.deepEqual(json("timeLayout(geometry,'2026-10-28').map(s=>[s.top,s.height,s.bottom,s.lanes])"),[[630,45,675,1],[810,180,990,1]]);
 assert.deepEqual(json("timeLayout([night],'2026-12-31').map(s=>[s.top,s.height,s.bottom])"),[[2070,90,2160]]);
 assert.deepEqual(json("timeLayout([night],'2027-01-01').map(s=>[s.top,s.height,s.bottom])"),[[0,180,180]]);
 set('adjacent',[time('first','2026-10-28','07:00','07:30'),time('next','2026-10-28','07:30','08:00')]);
 assert.deepEqual(json("timeLayout(adjacent,'2026-10-28').map(s=>[s.height,s.lane,s.lanes])"),[[45,0,1],[45,0,1]]);
 const samples=[time('a','2026-10-28','09:00','10:00'),time('b','2026-10-28','09:15','09:45'),time('short-a','2026-10-28','11:00','11:05'),time('short-b','2026-10-28','11:05','11:10'),time('late','2026-10-28','23:59','00:01')];set('samples',samples);
 const slots=json("timeLayout(samples,'2026-10-28')");assert.equal(slots.length,5);assert.ok(slots.every(s=>s.height>=44));assert.equal(slots.find(s=>s.event.id==='a').lanes,2);assert.equal(slots.find(s=>s.event.id==='short-a').lanes,2);
 for(const a of slots)for(const b of slots)if(a!==b&&a.lane===b.lane)assert.ok(a.bottom<=b.top||b.bottom<=a.top,'same-lane collision');
 assert.equal(slots.find(s=>s.event.id==='short-a').height,44);assert.equal(slots.find(s=>s.event.id==='short-b').height,44);assert.equal(slots.find(s=>s.event.id==='late').height,44);assert.equal(slots.find(s=>s.event.id==='late').top,1439*1.5);assert.deepEqual(json("timeLayout([...samples].reverse(),'2026-10-28')"),slots);
 assert.ok(html.includes('hour<=24'));assert.ok(!html.includes('canvas.style.minWidth='));assert.ok(html.includes('overflow-x:hidden;overflow-y:auto'));assert.ok(html.includes('scroll.dataset.initialScroll'));assert.ok(html.includes('min-width:44px;min-height:44px'));assert.match(html,/\.time-band\{[^}]*background:var\(--event-color\)/);assert.match(html,/\.time-caption\{[^}]*min-height:44px/);assert.ok(!html.includes('time-duration'));assert.ok(!html.includes('min-height:128px'));
});
check('Home protected bands reserve 56px and all overlapping expanded bands remain selectable',()=>{
 const samples=[time('a','2026-10-28','09:00','09:05'),time('b','2026-10-28','09:10','09:15'),time('c','2026-10-28','09:20','09:25'),time('d','2026-10-28','09:30','09:35'),time('e','2026-10-28','09:40','09:45')];set('stacked',samples);
 const slots=json("timeLayout(stacked,'2026-10-28',true)");assert.equal(slots.length,5);assert.ok(slots.every(s=>s.height===56));assert.deepEqual(slots.map(s=>s.offset),[0,16,32,48,0]);assert.ok(slots.every(s=>s.groupIds.length===5));
 assert.deepEqual(json("timeLayout(stacked,'2026-10-28',false).map(s=>s.height)"),[44,44,44,44,44]);
 set('mixed',[{...samples[0],kind:'other'},samples[1]]);assert.deepEqual(json("timeLayout(mixed,'2026-10-28',true).map(s=>s.height)"),[44,56]);
 assert.ok(!html.includes('lanes*108'));assert.ok(html.includes("b.style.left=`${48+s.offset}px`"));assert.ok(html.includes("slots.filter(n=>s.groupIds.includes(n.event.id))"));
});
check('continuation labels, memory-only unique start, source/date eligibility and independent controls',()=>{
 assert.equal(run("segmentTime(timeOn([night],'2026-12-31')[0])"),'23:00〜翌02:00');assert.equal(run("segmentTime(timeOn([night],'2027-01-01')[0])"),'前日から〜02:00');
 run("today='2027-01-01';let started=new Map()");assert.equal(run("recordTransition(started,night,'2027-01-01','calendar','start',0)"),false);assert.equal(run("recordTransition(started,night,'2027-01-02','home','start',0)"),false);assert.equal(run("recordTransition(started,{...night,kind:'other'},'2027-01-01','home','start',0)"),false);
 assert.equal(run("recordTransition(started,night,'2027-01-01','home','start',0)"),true);assert.equal(run("recordTransition(started,night,'2027-01-01','home','start',0)"),false);assert.deepEqual(json('[...started.keys()]'),['night@2026-12-31']);run('started.clear()');assert.equal(run("recordTransition(started,night,'2027-01-01','home','start',0)"),true);
 assert.ok(html.includes('recordOccurrences.clear()'));assert.ok(html.includes("e.id+'@'+e.date"));assert.ok(html.includes("svg.setAttribute('aria-hidden','true')"));assert.ok(html.includes("caption.setAttribute('aria-label'"));assert.ok(html.includes("b.append(start)"));assert.ok(html.includes("button('','time-caption'"));
});
check('axis markers preserve exact hour/half-hour meaning and avoid all hour labels',()=>{
 assert.equal(run('axisMarkerTop(540)'),820);assert.equal(run('axisMarkerTop(1350)'),2003);
 for(let from=0;from<1440;from++){const top=run(`axisMarkerTop(${from})`);assert.ok(top>=0);for(let hour=0;hour<=24;hour++)assert.ok(top+44<=hour*90-9||top>=hour*90+9,`${from} overlaps ${hour}`);}
 assert.ok(!html.includes("el('div','overlap-controls')"));assert.ok(html.includes("'overlap-open axis-overlap'"));assert.ok(html.includes("open.dataset.from=s.from"));assert.ok(html.includes("b.append(el('span','time-start-label',label))"));assert.ok(html.includes('width:64px;height:28px'));
});
check('shared record control synchronizes visible label, aria and disabled',()=>{
 run("let recordOccurrences=new Map();function el(tag,cls,text){return {tag,className:cls,textContent:text,children:[],attrs:{},dataset:{},append(n){this.children.push(n)},replaceChildren(){this.children=[]},setAttribute(k,v){this.attrs[k]=v}};}function button(text,cls,fn){return el('button',cls,text)}");run(html.match(/function syncStartControl\([^\n]+/)[0]);
 run("let control=el('span'),syncEvent={id:'sync',kind:'promise',date:'2027-01-01',title:'sync',start:'09:00',end:'09:05'};syncStartControl(control,syncEvent,'2027-01-01')");
 assert.equal(run('control.children[0].children[0].textContent'),'スタート');assert.equal(run('control.children[0].disabled'),false);
 run("recordTransition(recordOccurrences,syncEvent,'2027-01-01','home','start',0);syncStartControl(control,syncEvent,'2027-01-01')");assert.equal(run('control.children[0].children[0].textContent'),'ストップ');assert.equal(run('control.children[0].disabled'),false);assert.ok(run("control.children[0].attrs['aria-label'].includes('ストップ')"));
 run("recordTransition(recordOccurrences,syncEvent,'2027-01-01','home','stop',1000);syncStartControl(control,syncEvent,'2027-01-01')");assert.equal(run('control.children[0].tag'),'button');assert.equal(run('control.children[0].textContent'),'遅れなし');assert.equal(run('control.children[0].disabled'),false);assert.ok(run("control.children[0].attrs['aria-label'].includes('再計測')"));
 run("syncStartControl(control,syncEvent,'2026-12-31')");assert.equal(run('control.children[0].disabled'),true);
});
check('record transitions are independent, restart confirmation preserves values, elapsed freezes',()=>{
 run("let records=new Map(),a={id:'a',kind:'promise',date:'2026-12-31',start:'23:00',end:'02:00'},b={...a,id:'b'},begin=scheduledAt(a);today='2027-01-01'");
 for(const id of ['a','b'])assert.equal(run(`recordTransition(records,${id},today,'home','start',begin)`),true);
 assert.equal(run("recordTransition(records,a,today,'home','start',begin)"),false);assert.equal(run("recordTransition(records,a,today,'home','stop',begin-1)"),false);
 run("recordTransition(records,a,today,'home','stop',scheduledAt(a,true)+7200000)");assert.equal(run("delayText(a,records.get(occurrenceKey(a)))"),'120分の遅れ');assert.equal(run('records.size'),2);
 assert.equal(run("elapsedText(records.get(occurrenceKey(a)),begin)"),'05:00:00');assert.equal(run("elapsedText(records.get(occurrenceKey(a)),begin+999999999)"),'05:00:00');
 const before=json('records.get(occurrenceKey(a))');assert.equal(run("recordTransition(records,a,today,'home','restart',begin+99999999,false)"),false);assert.deepEqual(json('records.get(occurrenceKey(a))'),before);
 assert.equal(run("recordTransition(records,a,today,'home','restart',begin+99999999,true)"),true);assert.equal(run("records.get(occurrenceKey(b)).actualStart"),run('begin'));
 assert.equal(run("recordTransition(records,a,today,'home','cancel',begin+99999999)"),true);assert.equal(run('records.size'),1);assert.equal(run("recordTransition(records,a,today,'home','stop',begin)"),false);assert.equal(run("recordTransition(records,b,today,'calendar','cancel',begin)"),false);
 assert.equal(run("occurrenceKey(b)"),'b@2026-12-31');assert.equal(run('simulationNow(1000,20,3020)'),4000);assert.ok(run("actualText(scheduledAt(a)).includes('23:00:00')"));assert.ok(html.includes('setInterval(updateRecordTick,1000)'));assert.ok(!html.match(/function updateRecordTick[^\n]*render/));
});
check('dock today-context stop/cancel act on the original-date key, while daily new starts stay restricted',()=>{
 run("today='2026-10-29'; prior={id:'prior',kind:'promise',date:'2026-10-28',start:'23:00',end:'02:00'}; priorRecords=new Map([[occurrenceKey(prior),{status:'running',actualStart:1000,actualEnd:null}],['other@2026-10-29',{status:'running',actualStart:500,actualEnd:null}]])");
 assert.equal(run("recordTransition(priorRecords,prior,prior.date,'home','stop',2000)"),false);
 assert.equal(run("recordTransition(priorRecords,prior,today,'home','stop',2000)"),true);
 assert.equal(run("priorRecords.get('prior@2026-10-28').status"),'done');assert.equal(run("priorRecords.has('prior@2026-10-29')"),false);
 assert.equal(run("recordTransition(priorRecords,prior,prior.date,'home','restart',3000,true)"),false);
 run("priorRecords.set(occurrenceKey(prior),{status:'running',actualStart:1000,actualEnd:null})");
 assert.equal(run("recordTransition(priorRecords,prior,today,'calendar','cancel',2000)"),false);
 assert.equal(run("recordTransition(priorRecords,prior,today,'home','cancel',2000)"),true);
 assert.equal(run("priorRecords.has('prior@2026-10-28')"),false);assert.equal(run("priorRecords.get('other@2026-10-29').actualStart"),500);
 assert.equal(run("recordTransition(priorRecords,prior,prior.date,'home','start',2000)"),false);
 const dock=html.match(/function syncStopwatch[^\n]*/)[0];assert.ok(dock.includes("actOnRecord(e,today,'stop')"));assert.ok(dock.includes("actOnRecord(e,today,'cancel')"));
});
check('floating selection preserves current, selects new starts, and chooses adjacent after removal',()=>{
 const pick=(previous,current,selected,started=null)=>{set('selectionArgs',{previous,current,selected,started});return run('nextRunningSelection(selectionArgs.previous,selectionArgs.current,selectionArgs.selected,selectionArgs.started)');};
 assert.equal(pick([],['a'],'', 'a'),'a');assert.equal(pick(['a'],['a','b'],'a','b'),'b');
 assert.equal(pick(['a','b','c'],['a','b','c'],'b'),'b');assert.equal(pick(['a','b','c'],['b','c'],'a'),'b');
 assert.equal(pick(['a','b','c'],['a','c'],'b'),'c');assert.equal(pick(['a','b','c'],['a','b'],'c'),'b');
 assert.equal(pick(['a','b','c'],['b','c'],'c'),'c');assert.equal(pick(['a','b','c'],['a','b'],'a'),'a');
 assert.equal(pick(['a'],[],'a'),null);assert.equal(pick(['a','b'],['a','b'],'b','a'),'a');
});
check('pointer drag follows, snaps one page, returns weak drags, clamps ends and suppresses drag clicks',()=>{
 const gesture=vm.createContext({clearTimeout(){},setTimeout(){return 1;},matchMedia(){return {matches:false};}});
 vm.runInContext(`let stopwatchKeys=['a','b','c'],stopwatchSelected='a',stopwatchDrag=null,stopwatchSnapTimer,stopwatchSnapping=false,stopwatchIgnoreClick=false,snapBehavior;
 const handlers={},track={clientWidth:355,scrollLeft:0,captured:false,classList:{add(){},remove(){}},addEventListener(type,fn){handlers[type]=fn;},scrollTo({left}){this.scrollLeft=left;},setPointerCapture(){this.captured=true;},hasPointerCapture(){return this.captured;},releasePointerCapture(){this.captured=false;}};
 function $(id){return track;}function selectStopwatch(id,scroll,behavior){stopwatchSelected=id;snapBehavior=behavior;track.scrollLeft=stopwatchKeys.indexOf(id)*track.clientWidth;}
 function pointer(type,x,y=0){const event={type,isPrimary:true,button:0,pointerId:1,clientX:x,clientY:y,currentTarget:track,preventDefault(){}};if(type==='pointerup'||type==='pointercancel')endStopwatchDrag(event);else handlers[type](event);}
 function clickBlocked(detail=1,inert=false){let blocked=false;handlers.click({detail,target:{closest(){return {inert};}},preventDefault(){blocked=true;},stopImmediatePropagation(){}});return blocked;}`,gesture);
 for(const name of ['snapStopwatch','endStopwatchDrag'])vm.runInContext(html.match(new RegExp('^function '+name+'[^\\n]*','m'))[0],gesture);
 for(const type of ['pointerdown','pointermove','click'])vm.runInContext(html.match(new RegExp("^\\$\\('stopwatch-track'\\)\\.addEventListener\\('"+type+"'[^\\n]*",'m'))[0],gesture);
 const g=code=>vm.runInContext(code,gesture);
 g("pointer('pointerdown',300);pointer('pointermove',100)");assert.equal(g('track.scrollLeft'),200);assert.equal(g('stopwatchSelected'),'a');
 g("pointer('pointerup',100)");assert.equal(g('stopwatchSelected'),'b');assert.equal(g('clickBlocked()'),true);assert.equal(g('snapBehavior'),'smooth');
 g("pointer('pointerdown',200);pointer('pointerup',200)");assert.equal(g('clickBlocked()'),false);
 g("pointer('pointerdown',200);pointer('pointermove',180);pointer('pointerup',180)");assert.equal(g('stopwatchSelected'),'b');assert.equal(g('track.scrollLeft'),355);
 g("pointer('pointerdown',200);pointer('pointermove',900);pointer('pointerup',900)");assert.equal(g('stopwatchSelected'),'a');
 g("pointer('pointerdown',100);pointer('pointermove',300);pointer('pointerup',300)");assert.equal(g('stopwatchSelected'),'a');assert.equal(g('track.scrollLeft'),0);
 g("selectStopwatch('c');pointer('pointerdown',300);pointer('pointermove',0);pointer('pointerup',0)");assert.equal(g('stopwatchSelected'),'c');assert.equal(g('track.scrollLeft'),710);
 g("pointer('pointerdown',300);pointer('pointermove',100);pointer('pointercancel',100)");assert.equal(g('stopwatchSelected'),'c');
 assert.equal(g('stopwatchIgnoreClick'),true);assert.equal(g('clickBlocked(0)'),false,'keyboard activation after pointercancel must pass');assert.equal(g('clickBlocked(1)'),true,'pointer click after drag must remain blocked');
 assert.equal(g('clickBlocked(0,true)'),true,'inert keyboard activation must remain blocked');assert.equal(g('clickBlocked(1,true)'),true,'inert pointer click must remain blocked');
 g("pointer('pointerdown',200);pointer('pointermove',190,60)");assert.equal(g('stopwatchDrag'),null);
 gesture.matchMedia=()=>({matches:true});g('snapStopwatch(1)');assert.equal(g('snapBehavior'),'instant');
});
check('second ticks update text without replacing paging DOM, drag, focus or scroll',()=>{
 const tick=vm.createContext({});vm.runInContext(scripts[0][1],tick);
 vm.runInContext(`const recordOccurrences=new Map([['a',{status:'running',actualStart:1000}]]),clockNode={},elapsedNode={dataset:{elapsedKey:'a'}},track={children:[elapsedNode],scrollLeft:137,replaceChildren(){throw Error('paging DOM replaced');}},input={value:'draft'},document={activeElement:input,querySelectorAll(selector){if(selector!=='[data-elapsed-key]')throw Error('unexpected DOM query');return track.children;}},drag={x:300,index:0},stopwatchDrag=drag;let now=11000;function recordNow(){return now;}function $(id){if(id!=='simulation-clock')throw Error('unexpected DOM access');return clockNode;}`,tick);
 vm.runInContext(html.match(/^function updateRecordTick[^\n]*/m)[0],tick);
 const t=code=>vm.runInContext(code,tick);t('updateRecordTick()');assert.equal(t('elapsedNode.textContent'),'00:00:10');t('now=22000;updateRecordTick()');assert.equal(t('elapsedNode.textContent'),'00:00:21');assert.equal(t('track.children[0]===elapsedNode&&stopwatchDrag===drag&&document.activeElement===input'),true);assert.equal(t('track.scrollLeft'),137);assert.equal(t('input.value'),'draft');
});
console.log(`PASS: ${assertions} focused preview groups; browser interactions are verified separately.`);
