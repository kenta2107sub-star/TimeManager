// node ui-preview/private-calendar/selfcheck.cjs — dummy data, no network or persistence.
const assert=require('node:assert/strict'),fs=require('node:fs'),vm=require('node:vm');
const html=fs.readFileSync(__dirname+'/index.html','utf8');
const scripts=[...html.matchAll(/<script(?: id="core")?>([\s\S]*?)<\/script>/g)];
assert.equal(scripts.length,2);scripts.forEach(([,code])=>new vm.Script(code));
const context=vm.createContext({});vm.runInContext(scripts[0][1],context);vm.runInContext('function cancelReturn(){}',context);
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
 assert.ok(html.includes("()=>openEditor(null,homeDate)"));assert.ok(html.includes("timeCard(homeDate,'home')"));assert.equal((html.match(/homeDate=today/g)||[]).length,3);assert.ok(html.includes('今日以外の実績は参照のみ'));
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
check('half-open overlaps use real time; adjacent user examples share a lane and keep a 2px gap',()=>{
 set('adjacent',[time('歯磨き','2026-11-04','22:30','23:00'),time('お風呂','2026-11-04','23:00','23:59')]);
 for(const controls of [false,true]){const slots=json(`timeLayout(adjacent,'2026-11-04',${controls})`);assert.ok(slots.every(s=>s.lanes===1&&s.groupIds.length===1&&s.lane===0));assert.equal(slots[1].top-slots[0].bottom,2);}
 set('trueOver',[time('a','2026-11-04','09:00','10:00'),time('b','2026-11-04','09:15','09:45'),time('c','2026-11-04','09:20','09:25')]);
 const slots=json("timeLayout(trueOver,'2026-11-04',true)");assert.deepEqual(slots.map(s=>s.offset),[0,16,32]);assert.ok(slots.every(s=>s.groupIds.length===3));assert.deepEqual(json("timeLayout([...trueOver].reverse(),'2026-11-04',true)"),slots);
 assert.ok(html.includes('slots.filter(n=>s.groupIds.includes(n.event.id))'));assert.ok(html.includes("b.style.left=`${48+s.offset}px`"));
});
check('five-minute boundaries expand minimally and all bands, hours and midnight segments share the axis',()=>{
 set('shorts',Array.from({length:12},(_,i)=>({...time('s'+i,'2026-11-04','11:'+String(i*5).padStart(2,'0'),i===11?'12:00':'11:'+String((i+1)*5).padStart(2,'0')),kind:i%2?'promise':'other'})));
 for(const controls of [false,true]){const slots=json(`timeLayout(shorts,'2026-11-04',${controls})`),axis=json(`[...timeAxis(timeOn(shorts,'2026-11-04'),${controls})]`),map=new Map(axis);assert.equal(map.get(660),990);for(let i=0;i<slots.length;i++){const item=slots[i],minimum=controls&&item.event.kind==='promise'?56:44;assert.equal(item.height,minimum);assert.equal(item.lanes,1);assert.equal(item.top,map.get(item.from));assert.equal(item.bottom+2,map.get(item.to));if(i)assert.equal(item.top-slots[i-1].bottom,2);}for(let i=1;i<axis.length;i++){const [t,y]=axis[i],[previous,py]=axis[i-1],ending=slots.filter(s=>s.to===t);assert.equal(y,Math.max(py+(t-previous)*1.5,...ending.map(s=>map.get(s.from)+(controls&&s.event.kind==='promise'?56:44)+2)));}}
 const nightSlots=json("timeLayout([night],'2027-01-01',true)");assert.equal(nightSlots[0].top,0);assert.equal(nightSlots[0].from,0);assert.equal(nightSlots[0].to,120);
 assert.ok(html.includes('line.style.top=`${axis.get(hour*60)}px`'));assert.ok(html.includes('axis.get(1440)+30'));assert.ok(!html.includes("el('p','timeline-hint'"));assert.ok(!html.includes('短い予定も操作'));
});
check('continuation labels, memory-only unique start, source/date eligibility and independent controls',()=>{
 assert.equal(run("segmentTime(timeOn([night],'2026-12-31')[0])"),'23:00〜翌02:00');assert.equal(run("segmentTime(timeOn([night],'2027-01-01')[0])"),'前日から〜02:00');
 run("today='2027-01-01';let started=new Map()");assert.equal(run("recordTransition(started,night,'2027-01-01','calendar','start',0)"),false);assert.equal(run("recordTransition(started,night,'2027-01-02','home','start',0)"),false);assert.equal(run("recordTransition(started,{...night,kind:'other'},'2027-01-01','home','start',0)"),false);
 assert.equal(run("recordTransition(started,night,'2027-01-01','home','start',0)"),true);assert.equal(run("recordTransition(started,night,'2027-01-01','home','start',0)"),false);assert.deepEqual(json('[...started.keys()]'),['night@2026-12-31']);run('started.clear()');assert.equal(run("recordTransition(started,night,'2027-01-01','home','start',0)"),true);
 assert.ok(html.includes('recordOccurrences.clear()'));assert.ok(html.includes("e.id+'@'+e.date"));assert.ok(html.includes("svg.setAttribute('aria-hidden','true')"));assert.ok(html.includes("caption.setAttribute('aria-label'"));assert.ok(html.includes("b.append(start)"));assert.ok(html.includes("button('','time-caption'"));
});
check('small overlap marker uses the shared expanded axis and clears hour labels and other markers',()=>{
 assert.equal(run('axisMarkerTop(540)'),820);assert.equal(run('axisMarkerTop(1350)'),2003);
 for(const controls of [false,true]){run(`var markerAxis=timeAxis(timeOn(shorts,'2026-11-04'),${controls});var occupied=[]`);for(let from=0;from<1440;from++){set('from',from);const top=run('axisMarkerTop(from,markerAxis)');assert.ok(Number.isFinite(top));for(let hour=0;hour<=24;hour++){const y=run(`markerAxis.get(${hour*60})`);assert.ok(top+44<=y-9||top>=y+9,`${from} overlaps hour ${hour}`);}}for(const from of [540,545,550,555,560]){set('from',from);const top=run('axisMarkerTop(from,markerAxis,occupied)');assert.ok(json('occupied').every(y=>Math.abs(y-top)>=46));run(`occupied.push(${top})`);}}
 assert.ok(html.includes('axisMarkerTop(s.from,axis,markerTops)'));assert.ok(html.includes('width:64px;height:28px'));assert.ok(html.includes('width:44px;height:44px;min-height:44px'));assert.ok(html.includes("'overlap-open axis-overlap'"));
});
check('shared record control synchronizes visible label, aria and disabled',()=>{
 run("let recordOccurrences=new Map();function el(tag,cls,text){return {tag,className:cls,textContent:text,children:[],attrs:{},dataset:{},append(n){this.children.push(n)},replaceChildren(){this.children=[]},setAttribute(k,v){this.attrs[k]=v}};}function button(text,cls,fn){return el('button',cls,text)}");run(html.match(/function syncStartControl\([^\n]+/)[0]);
 run("let control=el('span'),syncEvent={id:'sync',kind:'promise',date:'2027-01-01',title:'sync',start:'09:00',end:'09:05'};syncStartControl(control,syncEvent,'2027-01-01')");
 assert.equal(run('control.children[0].children[0].textContent'),'▶ 開始');assert.equal(run('control.children[0].disabled'),false);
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
check('private dates stay short and the shared row is title, date, memo',()=>{
 run(html.match(/^function rangeText[^\n]*/m)[0]);
 for(const [date,end,expected] of [['2026-11-01',null,'11/1'],['2026-11-01','2026-11-02','11/1~11/2'],['2026-12-31','2027-01-02','2026/12/31~2027/1/2']]){set('dateEvent',{date,endDate:end});assert.equal(run('rangeText(dateEvent)'),expected);}
 const row=html.match(/^function row[^\n]*/m)[0];assert.ok(row.indexOf('body.append(title)')<row.indexOf('rangeText(e)'));assert.ok(row.indexOf('rangeText(e)')<row.indexOf("e.memo)"));assert.ok(!row.includes('private-mark'));
 assert.ok(html.includes('.section-head h2,.private-sheet .section-head h2{'));assert.ok(html.includes('.private-sheet .add-small{color:var(--leaf)}'));assert.ok(html.includes("title==='時間の予定'"));
});
check('500ms day hold adds once; tap, movement, scroll, pointercancel and keyboard stay distinct',()=>{
 const hold=vm.createContext({});vm.runInContext(`let dayHold=null,dayIgnoreClick=null,now=0,next=0;const timers=new Map(),opened=[],listeners={},window={addEventListener(type,fn){listeners[type]=fn}},document={addEventListener(type,fn){listeners[type]=fn}};function setTimeout(fn,delay){timers.set(++next,{fn,at:now+delay});return next;}function clearTimeout(id){timers.delete(id);}function advance(ms){now+=ms;for(const [id,t] of [...timers])if(t.at<=now){timers.delete(id);t.fn();}}function openEditor(id,date){opened.push([id,date]);}function makeButton(){return {handlers:{},addEventListener(type,fn){this.handlers[type]=fn}};}const b=makeButton();function pointer(type,x=0,y=0){const event={type,isPrimary:true,button:0,pointerId:1,clientX:x,clientY:y};if(type==='pointerdown')b.handlers[type](event);else listeners[type](event);}function click(detail=1){let blocked=false;b.handlers.click({detail,preventDefault(){blocked=true},stopImmediatePropagation(){}});return blocked;}`,hold);
 for(const name of ['cancelDayHold','bindDayHold'])vm.runInContext(html.match(new RegExp('^function '+name+'[^\n]*','m'))[0],hold);
 for(const line of html.split('\n').filter(l=>l.startsWith("window.addEventListener('pointermove',event=>{if(dayHold")||l.startsWith("['pointerup','pointercancel','blur']")||l.startsWith("document.addEventListener('scroll',cancelDayHold")))vm.runInContext(line,hold);
 const h=code=>vm.runInContext(code,hold);h("bindDayHold(b,'2026-11-04');pointer('pointerdown');advance(499)");assert.equal(h('opened.length'),0);h("pointer('pointerup');advance(1)");assert.equal(h('opened.length'),0);assert.equal(h('click()'),false);
 h("pointer('pointerdown');advance(500);advance(500);pointer('pointerup')");assert.equal(h('opened.length'),1);assert.equal(JSON.stringify(h('opened[0]')),JSON.stringify([null,'2026-11-04']));assert.equal(h('click()'),true);
 for(const cancel of ["pointer('pointermove',9)","pointer('pointercancel')","listeners.scroll({type:'scroll'})","listeners.blur({type:'blur'})"]){h(`pointer('pointerdown');${cancel};advance(600)`);assert.equal(h('opened.length'),1);assert.equal(h('click()'),true);}
 h("pointer('pointerdown');pointer('pointerup')");assert.equal(h('click()'),false);assert.equal(h('click(0)'),false);
 const editor=html.match(/^function openEditor[^\n]*/m)[0];assert.ok(editor.includes("$('date').value=e?.date||date"));assert.ok(editor.includes("$('endDate').value=e?eventEnd(e):date"));assert.ok(html.includes("b.dataset.date=key;bindDayHold(b,key)"));
});
check('month navigation clamps the selected day and swipe thresholds keep the exact direction',()=>{
 for(const [key,offset,expected] of [['2026-01-31',1,'2026-02-28'],['2028-01-31',1,'2028-02-29'],['2026-03-31',-1,'2026-02-28'],['2026-12-31',1,'2027-01-31'],['2027-01-15',-1,'2026-12-15'],['2026-11-04',1,'2026-12-04']]){set('monthArgs',{key,offset});assert.equal(run('shiftMonth(monthArgs.key,monthArgs.offset)'),expected);}
 for(const [dx,dy,expected] of [[-40,0,1],[40,0,-1],[-39,0,0],[40,26,-1],[40,27,0],[-90,-60,1],[90,61,0],[0,80,0]]){set('swipeArgs',{dx,dy});assert.equal(run('swipeOffset(swipeArgs.dx,swipeArgs.dy)'),expected);}
 assert.ok(!html.includes('id="home-go-today"'));assert.ok(!html.includes('id="go-today"'));assert.ok(!html.includes('今日に戻る'));assert.ok(html.includes("()=>moveCalendarMonth(-1)"));assert.ok(html.includes("()=>moveCalendarMonth(1)"));assert.ok(html.includes("'navigation-20261104'"));
});
check('Home swipe restores body and timeline positions, including an intervening empty day',()=>{
 const c=vm.createContext({});vm.runInContext(scripts[0][1],c);vm.runInContext(`function cancelReturn(){};let homeDate='2026-11-04',homeTimelineTop=0,empty=false;const frames=[],records=new Map([['keep',{status:'running'}]]),content={scrollTop:137,clientHeight:600};let timeline={scrollTop:345,dataset:{}};const home={style:{},offsetHeight:820,querySelector(){return timeline;}};function $(id){return id==='home'?home:content;}function requestAnimationFrame(fn){frames.push(fn);}function renderHome(){timeline=empty?null:{scrollTop:0,clientHeight:390,dataset:{initialScroll:'0'},canvas:{style:{}},querySelector(){return this.canvas;}};if(timeline){const next=timeline;requestAnimationFrame(()=>next.scrollTop=Number(next.dataset.initialScroll));}}`,c);
 vm.runInContext(html.match(/^function moveHomeDate[^\n]*/m)[0],c);const f=code=>vm.runInContext(code,c);
 f('moveHomeDate(1,true);frames.splice(0).forEach(fn=>fn())');assert.equal(f('homeDate'),'2026-11-05');assert.equal(f('content.scrollTop'),137);assert.equal(f('timeline.scrollTop'),345);assert.equal(f('timeline.canvas.style.minHeight'),'735px');assert.equal(f('home.style.minHeight'),'820px');
 f('empty=true;moveHomeDate(1,true);frames.splice(0).forEach(fn=>fn())');assert.equal(f('timeline'),null);assert.equal(f('content.scrollTop'),137);f('empty=false;moveHomeDate(-1,true);frames.splice(0).forEach(fn=>fn())');assert.equal(f('timeline.scrollTop'),345);assert.equal(f('records.get("keep").status'),'running');
});
check('date swipes cancel month long-press, suppress button drag clicks, and exclude dock/forms',()=>{
 const c=vm.createContext({});vm.runInContext(scripts[0][1],c);vm.runInContext(`let dayHold=null,dayIgnoreClick=null,navigationDrag=null,navigationIgnoreClick=false,now=0,nextTimer=0,dialogOpen=false,taps=0;const timers=new Map(),actions=[],opened=[],win={},doc={},records=new Map([['keep',{status:'running'}]]);function listen(map,type,fn){(map[type]??=[]).push(fn);}const window={addEventListener(type,fn){listen(win,type,fn)}},document={addEventListener(type,fn){listen(doc,type,fn)},querySelector(selector){return selector==='dialog[open]'?(dialogOpen?{}:null):calendar;}};function node(area='content'){return {area,handlers:{},closest(){return this.input?{}:null},addEventListener(type,fn){listen(this.handlers,type,fn)}};}const home=node(),calendar=node(),day=node(),start=node(),dock=node('dock'),input=node();input.input=true;const content={contains(target){return target.area==='content';}};function $(id){return id==='home'?home:content;}function setTimeout(fn,delay){timers.set(++nextTimer,{fn,at:now+delay});return nextTimer;}function clearTimeout(id){timers.delete(id);}function advance(ms){now+=ms;for(const [id,t] of [...timers])if(t.at<=now){timers.delete(id);t.fn();}}function openEditor(id,key){opened.push([id,key]);dialogOpen=true;}function moveHomeDate(offset,preserve){actions.push(['home',offset,preserve]);}function moveCalendarMonth(offset){actions.push(['month',offset]);}function event(type,x=100,y=100,target=day){return {type,isPrimary:true,button:0,pointerId:1,clientX:x,clientY:y,target,detail:1,cancelable:true,preventDefault(){this.prevented=true},stopImmediatePropagation(){this.stopped=true}};}function fire(list,e){for(const fn of list||[]){fn(e);if(e.stopped)break;}}function down(scope,target=day){const e=event('pointerdown',100,100,target);fire(target.handlers.pointerdown,e);if(scope!=='dock')fire((scope==='home'?home:calendar).handlers.pointerdown,e);}function pointer(type,x=100,y=100){fire(win[type],event(type,x,y));}function click(target=day,detail=1){const e=event('click',100,100,target);e.detail=detail;fire(doc.click,e);if(!e.stopped)fire(target.handlers.click,e);if(!e.stopped)taps++;return !!e.stopped;}`,c);
 for(const name of ['cancelDayHold','bindDayHold','bindDateSwipe'])vm.runInContext(html.match(new RegExp('^function '+name+'[^\n]*','m'))[0],c);
 for(const line of html.split('\n').filter(l=>l.startsWith('window.addEventListener(')||l.startsWith("['pointerup','pointercancel','blur']")||l.startsWith("['pointercancel','blur']")||l.startsWith("document.addEventListener('scroll'")||l.startsWith("document.addEventListener('click'")))vm.runInContext(line,c);
 const f=code=>vm.runInContext(code,c);f("bindDayHold(day,'2026-11-04');bindDateSwipe(home,'home');bindDateSwipe(calendar,'month')");
 f("down('home',start);pointer('pointermove',30,102);pointer('pointermove',20,102);pointer('pointerup',20,102)");assert.equal(JSON.stringify(f('actions')),JSON.stringify([['home',1,true]]));assert.equal(f('click(start)'),true);assert.equal(f('taps'),0);f("down('home',start);pointer('pointerup')");assert.equal(f('click(start)'),false);assert.equal(f('taps'),1);
 f("down('month');advance(200);pointer('pointermove',30,100);advance(600);pointer('pointerup',30,100)");assert.equal(f('opened.length'),0);assert.equal(JSON.stringify(f('actions.at(-1)')),JSON.stringify(['month',1]));assert.equal(f('click()'),true);
 const count=f('actions.length');f("down('month');pointer('pointermove',100,170);fire(doc.scroll,{type:'scroll'});advance(600);pointer('pointerup',30,170)");assert.equal(f('opened.length'),0);assert.equal(f('actions.length'),count);assert.equal(f('click()'),true);
 f("down('month');pointer('pointermove',170,100);pointer('pointercancel',170,100);advance(600)");assert.equal(f('opened.length'),0);assert.equal(f('actions.length'),count);
 f("down('month');advance(500);pointer('pointerup')");assert.equal(f('opened.length'),1);assert.equal(f('click()'),true);assert.equal(f('actions.length'),count);f("dialogOpen=false;down('month');pointer('pointerup')");assert.equal(f('click()'),false);
 for(const target of ['dock','input']){f(`down('${target==='dock'?'dock':'home'}',${target});pointer('pointermove',20,100);pointer('pointerup',20,100)`);assert.equal(f('actions.length'),count);}
 f("dialogOpen=true;down('home',start);pointer('pointermove',20,100);pointer('pointerup',20,100)");assert.equal(f('actions.length'),count);assert.equal(f('records.get("keep").status'),'running');assert.equal(f('click(start,0)'),false);
});
check('shared private rows use decorative date/memo icons, omit empty memo, and keep long text in a wrapping span',()=>{
 const c=vm.createContext({});vm.runInContext(scripts[0][1],c);vm.runInContext(`function el(tag,className='',textContent=''){return {tag,className,textContent,children:[],attrs:{},append(...nodes){this.children.push(...nodes)},setAttribute(k,v){this.attrs[k]=v}};}function button(text,cls){return el('button',cls,text);}function dot(){return el('span','color-dot');}const document={createElementNS(ns,tag){return el(tag)},createTextNode(text){return el('text','',text)}};let item={id:'private',kind:'private',title:'持ち物の確認',date:'2026-11-04',endDate:null,colorHex:'#267D70',memo:'長いメモ'.repeat(80)};`,c);
 for(const name of ['rangeText','privateMeta','row'])vm.runInContext(html.match(new RegExp('^function '+name+'[^\n]*','m'))[0],c);
 const f=code=>vm.runInContext(code,c);f('var rendered=row(item),body=rendered.children[1]');assert.equal(f('rendered.children[0].className'),'color-dot');assert.equal(f('body.children.length'),3);assert.equal(f('body.children[0].className'),'event-title');assert.equal(f('body.children[1].children[1].textContent'),'11/4');assert.equal(f('body.children[2].children[1].textContent'),f('item.memo'));
 for(const index of [1,2]){assert.equal(f(`body.children[${index}].children[0].tag`),'svg');assert.equal(f(`body.children[${index}].children[0].attrs['aria-hidden']`),'true');assert.equal(f(`body.children[${index}].children[0].children[0].attrs.stroke`),'currentColor');assert.equal(f(`body.children[${index}].children[1].className`),'event-meta-copy');}
 assert.notEqual(f('body.children[1].children[0].children[0].attrs.d'),f('body.children[2].children[0].children[0].attrs.d'));
 for(const memo of ['',undefined]){c.memo=memo;f('item.memo=memo;rendered=row(item);body=rendered.children[1]');assert.equal(f('body.children.length'),2);assert.equal(f('body.children[1].children[0].tag'),'svg');}
 assert.match(html,/\.event-meta\.with-icon\{[^}]*align-items:flex-start;gap:4px/);assert.match(html,/\.event-meta-copy\{[^}]*min-width:0;overflow-wrap:anywhere/);assert.ok(!html.match(/^function renderCalendar[^\n]*/m)[0].includes('privateMeta'));
});
check('preview shell stays within short windows while retaining 100px month weeks',()=>{
 assert.match(html,/\.app\{position:sticky;top:24px;max-height:calc\(100vh - 48px\);max-height:calc\(100dvh - 48px\)\}/);
 assert.match(html,/--month-week-height:100px/);
 const c=vm.createContext({});vm.runInContext(`let innerHeight=720;const content={scrollTop:0,getBoundingClientRect(){return {top:72,bottom:620}}},dock={hidden:true},row={getBoundingClientRect(){return {top:326,height:100}}};function $(id){return id==='content'?content:dock;}`,c);vm.runInContext(html.match(/^function calendarTarget[^\n]*/m)[0],c);
 const target=Math.max(0,vm.runInContext('calendarTarget(row,true)',c));assert.equal(target,30);assert.ok(326-target>=72);assert.ok(426-target<=620);
 for(const height of [720,1100])assert.ok(Math.min(920,height-48)+24<=height-24);
});
async function motionChecks(){
 const c=vm.createContext({});vm.runInContext(`let returnVersion=0,returnCleanup=()=>{},returnHome=null,reduce=false,nextFrame=0;const frames=new Map(),content={scrollTop:800,scrollHeight:2000,clientHeight:600};const matchMedia=()=>({matches:reduce});function $(id){return content;}function requestAnimationFrame(fn){frames.set(++nextFrame,fn);return nextFrame;}function cancelAnimationFrame(id){frames.delete(id);}function step(now){const batch=[...frames.values()];frames.clear();batch.forEach(fn=>fn(now));}`,c);
 for(const name of ['cancelReturn','returnScroll'])vm.runInContext(html.match(new RegExp('^function '+name+'[^\\n]*','m'))[0],c);
 vm.runInContext(html.match(/^const reducedMotion[^\n]*/m)[0],c);const f=code=>vm.runInContext(code,c);
 const smooth=f('returnScroll(0,returnVersion)');f('step(0);step(100)');assert.ok(f('content.scrollTop')>0&&f('content.scrollTop')<800);f('step(300)');assert.equal(await smooth,true);assert.equal(f('content.scrollTop'),0);assertions++;
 const interrupted=f('content.scrollTop=800;returnScroll(0,returnVersion)');f('step(0);step(100);cancelReturn()');const stopped=f('content.scrollTop');f('step(300)');assert.equal(await interrupted,false);assert.equal(f('content.scrollTop'),stopped);assert.equal(f('frames.size'),0);assertions++;
 f("returnHome={style:{minHeight:'1200px'}};var interruptedHome=returnHome;cancelReturn()");assert.equal(f('interruptedHome.style.minHeight'),'');assert.equal(f('returnHome'),null);assertions++;
 f('reduce=true;content.scrollTop=800');assert.equal(await f('returnScroll(0,returnVersion)'),true);assert.equal(f('content.scrollTop'),0);assert.equal(f('frames.size'),0);assertions++;
 assert.match(html,/async function navigateTab/);assert.match(html,/cell.closest\('\.week-row'\),true/);assert.match(html,/duration:320/);assert.match(html,/await Promise.all\(\[out.finished,incoming.finished\]\)/);assert.match(html,/if\(interrupt\)cancelReturn\(\)/);assert.match(html,/calendar-home-return-20261106/);assert.match(html,/addEventListener\('wheel',cancelReturn/);
 const nav=vm.createContext({});vm.runInContext(`let returnVersion=0,returnCleanup=()=>{},returnHome=null,today='2026-11-06',navigationDrag={},activePage='calendar-page';const pending=[],scrolls=[],home={style:{},offsetHeight:900},content={scrollTop:400,clientHeight:600};function $(id){return id==='home'?home:content;}function cancelDayHold(){}function resetHomeDate(){}function showPage(id){cancelReturn();activePage=id;}function returnMonth(){return new Promise(resolve=>pending.push(resolve));}function returnScroll(top){scrolls.push(top);return Promise.resolve(true);}function calendarTarget(){return 123;}const document={querySelector(){return {closest(){return {};}}}};`,nav);
 for(const pattern of [/^function cancelReturn[^\n]*/m,/^async function navigateTab[^\n]*/m])vm.runInContext(html.match(pattern)[0],nav);
 const n=code=>vm.runInContext(code,nav),obsolete=n("navigateTab('calendar-page')"),newHome=n("navigateTab('home')");await newHome;n('pending.shift()(true)');await obsolete;assert.deepEqual(JSON.parse(n('JSON.stringify(scrolls)')),[0]);assert.equal(n('activePage'),'home');
 const first=n("navigateTab('calendar-page')"),latest=n("navigateTab('calendar-page')");n('pending.shift()(true)');await first;assert.equal(n('scrolls.length'),1);n('pending.shift()(true)');await latest;assert.deepEqual(JSON.parse(n('JSON.stringify(scrolls)')),[0,123]);assertions++;
 const rm=vm.createContext({});vm.runInContext(`let today='2026-11-06',year=2024,month=0,returnVersion=1,activePage='calendar-page',selected='2024-01-06';function reducedMotion(){return true;}function selectDate(key,interrupt){if(interrupt!==false)throw Error('internal restore must not cancel itself');selected=key;}const document={querySelector(){return {cloneNode(){throw Error('reduced motion must not create a moving snapshot')}}}};`,rm);vm.runInContext(html.match(/^async function returnMonth[^\n]*/m)[0],rm);assert.equal(await vm.runInContext('returnMonth(1)',rm),true);assert.equal(vm.runInContext('selected',rm),'2026-11-06');assertions++;
 const geo=vm.createContext({});vm.runInContext(`let innerHeight=812;const content={scrollTop:0,getBoundingClientRect(){return {top:100,bottom:700}}},dock={hidden:false,getBoundingClientRect(){return {top:600}}},row={getBoundingClientRect(){return {top:600,height:100}}};function $(id){return id==='content'?content:dock;}`,geo);vm.runInContext(html.match(/^function calendarTarget[^\n]*/m)[0],geo);assert.equal(vm.runInContext('calendarTarget(row,true)',geo),304);vm.runInContext('dock.hidden=true',geo);assert.equal(vm.runInContext('calendarTarget(row,true)',geo),250);assertions++;
 console.log('PASS stale async generation, latest return, reduced-month final state and real dock bounds');
 console.log('PASS smooth scroll intermediate frame, cancellation, reduced motion and motion wiring');
 console.log(`PASS: ${assertions} focused preview groups; browser interactions are verified separately.`);
}
motionChecks().catch(error=>{console.error(error);process.exitCode=1;});
