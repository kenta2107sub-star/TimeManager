'use strict';
const fs=require('node:fs');
const path=require('node:path');
const assert=require('node:assert/strict');
const root=__dirname;
const source=name=>fs.readFileSync(path.join(root,name),'utf8');
const scenarios=[];
const scenario=(label,op)=>scenarios.push([label,op]);
function scenarioContext(w){
  const doc=w.document;
  const get=s=>{const el=doc.querySelector(s);assert(el,s);return el;};
  const click=(a,filter='')=>{const el=get(`[data-action="${a}"]${filter}`);assert(!el.disabled,a);el.click();};
  const set=(sel,value)=>{const el=get(sel);el.value=value;for(const type of ['input','change'])el.dispatchEvent(new w.Event(type,{bubbles:true}));};
  const open=(id='study',settings=false)=>{if(settings)click('tab','[data-tab="設定"]');else click('menu');click('choose');click('template',`[data-id="${id}"]`);};
  const mode=id=>get(`input[name="mode"][value="${id}"]`).click();
  const visibleText=()=>get('#sheet-content').textContent;
  return {w,get,click,set,open,mode,visibleText,model:w.ScheduleDemo};
}
scenario('ホーム・指定日・時間重複で2件のみを外し翌週を保持',({open,mode,click,get,model,visibleText})=>{
  open();mode('overlap');click('review');
  assert.match(visibleText(),/外れる予定 · 2件/);assert.match(visibleText(),/通院/);assert.match(visibleText(),/読書/);
  assert.match(visibleText(),/前日から続く予定は残ります/);click('apply');
  assert.match(get('#banner-title').textContent,/2件を外し/);
  assert(model.timeline(model.initialDay).some(r=>r.title==='買い物'));
  assert(model.timeline('2026-12-23').some(r=>r.title==='読書'));
});
scenario('カレンダー指定日・全上書きで3件、キャンセルで変更なし',({get,click,open,mode,model,visibleText})=>{
  click('tab','[data-tab="カレンダー"]');open();mode('all');click('review');
  assert.match(visibleText(),/外れる予定 · 3件/);assert.match(visibleText(),/買い物/);
  click('back');click('cancel');click('discard');assert(get('#overlay').hidden);
  assert(model.timeline(model.initialDay).some(r=>r.title==='通院'));
});
scenario('繰り返し適用では毎週の予定だけ外れ、水曜の通院は残る',({open,set,mode,click,get,model})=>{
  open('study',true);set('#scope','weekly');click('weekday','[data-n="3"]');mode('all');click('review');
  assert.match(get('#sheet-content').textContent,/単発の予定は残ります/);click('apply');
  const rows=model.timeline(model.initialDay);assert(rows.some(r=>r.title==='通院'));assert(!rows.some(r=>r.title==='買い物'));
});
scenario('毎回両方が初期値、完全一致の再適用は変更なし',({open,mode,click,get})=>{
  open();mode('overlap');click('review');click('apply');open();
  assert.equal(get('input[name="mode"]:checked').value,'keep');click('review');click('apply');
  assert.match(get('#banner-title').textContent,/変更はありません/);
});
scenario('今日08時は7時を除き9時だけ、昨日はホームと設定の両方で適用不可',({open,set,click,get,visibleText,model})=>{
  set('#display-day','2026-12-08');click('menu');assert(get('[data-action="choose"]').disabled);click('cancel');
  open('early',true);set('#apply-day','2026-12-08');assert(get('[data-action="review"]').disabled);
  set('#apply-day',model.today);click('review');assert.match(visibleText(),/今日は開始時刻を過ぎた/);
  const before=model.timeline(model.today);click('apply');
  assert.equal(model.timeline(model.today).length,before.length+1);
  assert(!model.timeline(model.today).some(r=>r.title==='読書'&&r.start==='07:00'));
});
scenario('経過した行だけなら全上書きでも確定不可、毎週の翌週には追加',({open,set,click,get,mode,model})=>{
  open('early',true);set('#apply-day',model.today);click('remove','[data-index="1"]');mode('all');
  assert(get('[data-action="review"]').disabled);set('#scope','weekly');click('weekday','[data-n="3"]');click('review');click('apply');
  assert(model.timeline(model.today).some(r=>r.title==='買い物'));
  assert(model.timeline(model.initialDay).some(r=>r.title==='読書'&&r.start==='07:00'));
});
scenario('3画面の平日条件・旧データ・土日の再選択制限',({click,open,set,get,visibleText})=>{
  for(const entry of ['rule-time','rule-private','application']){
    if(entry==='application'){open('study',true);set('#scope','weekly');}else click(entry);
    click('weekday','[data-n="6"]');set('#condition','business');
    assert(get('[data-n="6"]').disabled);assert.match(visibleText(),/土曜を外しました/);
    assert.match(visibleText(),/月曜〜金曜から1日以上/);
    click('weekday','[data-n="2"]');assert.equal(get('[data-n="2"]').getAttribute('aria-pressed'),'true');
    set('#condition','any');assert(!get('[data-n="6"]').disabled);click('cancel');if(entry==='application')click('discard');
  }
  click('legacy');assert.match(visibleText(),/保存済みの設定に土曜/);
});
scenario('編集は今回分のみ・破棄確認を取り消す・追加・空行防止',({open,set,click,get,model})=>{
  open();click('edit');set('#edit-title','個人学習');click('finish-edit');click('reselect');click('back');
  assert.match(get('#sheet-content').textContent,/個人学習/);assert.equal(model.templates[0].rows[0].title,'勉強');
  click('remove');assert(get('[data-action="review"]').disabled);click('add');click('finish-edit');assert.match(get('#sheet-content').textContent,/予定名を入力/);
  set('#edit-title','運動');set('#edit-category','生活');click('finish-edit');assert(!get('[data-action="review"]').disabled);
  click('reselect');click('discard');assert(!get('#sheet-content').textContent.includes('個人学習'));
});
scenario('保存の空欄、失敗、再試行、保存済み候補の表示',({click,set,get,model})=>{
  click('fail');click('menu');click('open-save');click('save');assert.match(get('#sheet-content').textContent,/入力してください/);
  set('#save-name','日課');click('save');assert.equal(get('#save-name').value,'日課');assert(get('[data-action="retry"]'));
  click('retry');assert.match(get('#banner-title').textContent,/日課/);assert.equal(model.templates.length,4);click('menu');click('choose');assert.match(get('#sheet-content').textContent,/日課/);
});
scenario('空の日も適用できる、候補0件、失敗しても条件を保持',({open,click,get,set,model})=>{
  set('#display-day','2026-12-17');click('menu');click('open-save');assert(get('[data-action="save"]').disabled);click('cancel');
  set('#candidate-case','empty');click('menu');click('choose');assert.match(get('#sheet-content').textContent,/ありません/);click('cancel');set('#candidate-case','ready');
  click('fail');open();click('review');click('apply');assert.match(get('#banner-title').textContent,/適用できません/);click('retry');assert(model.timeline('2026-12-17').some(r=>r.title==='勉強'));
});
scenario('削除の取消・確定、即時設定の失敗・再試行',({click,get,model})=>{
  click('delete');click('cancel');assert(model.timeline(model.initialDay).some(r=>r.kind==='private'));
  click('delete');click('confirm-delete');assert.match(get('#banner-title').textContent,/削除しました/);
  click('tab','[data-tab="設定"]');click('fail');click('pref');assert.match(get('[data-action="pref"]').textContent,/オン/);click('retry');assert.match(get('[data-action="pref"]').textContent,/オフ/);
});
scenario('旧曜日は閲覧・取消で保持し、保存時だけ正規化する',({click,model,visibleText})=>{
  click('legacy');click('cancel');assert(model.legacyRule().weekdays.includes(6));
  click('legacy');click('save-rule');assert(!model.legacyRule().weekdays.includes(6));
  click('legacy');assert(!visibleText().includes('保存済みの設定に土曜'));
});
scenario('画面先頭の確認条件からアプリへ戻っても選んだ取得状態を保持する',({click,set,get,visibleText})=>{
  const controls=get('#controls');
  assert.equal(get('body').firstElementChild,get('.preview-tools'));
  get('summary').click();
  assert.equal(controls.open,true);
  set('#candidate-case','error');
  click('return-to-app');
  assert.equal(controls.open,false);
  assert.equal(get('#candidate-case').value,'error');
  click('menu');click('choose');
  assert.match(visibleText(),/読み込めませんでした/);
});
scenario('候補の読込中・確定0件・通常を区別する',({click,set,w,visibleText})=>{
  click('tab','[data-tab="設定"]');
  for(const [status,expected] of [['loading',/読み込み中/],['empty',/保存スケジュールがありません/],['ready',/午前の学習/]]){
    set('#candidate-case',status);click('choose');
    assert.match(visibleText(),expected);
    assert.equal(Boolean(w.document.querySelector('.candidate')),status==='ready');
    assert.equal(Boolean(w.document.querySelector('.candidate-skeleton')),status==='loading');
    click('cancel');
  }
});
scenario('候補読込の失敗は再試行で回復し、閉じれば再表示しない',async ({click,set,get,w,visibleText})=>{
  const waitForRetry=()=>new Promise(resolve=>w.setTimeout(resolve,750));
  set('#candidate-case','error');click('menu');click('choose');
  assert.match(visibleText(),/読み込めませんでした/);
  click('retry-candidates');assert.match(visibleText(),/読み込み中/);click('cancel');
  await waitForRetry();assert(get('#overlay').hidden);
  click('menu');click('choose');click('retry-candidates');
  await waitForRetry();assert.match(visibleText(),/午前の学習/);
  assert.equal(get('#candidate-case').value,'ready');
});
scenario('選択のチェック対象と行追加の演出を更新し、成功バナーを表示する',({open,mode,click,set,get})=>{
  open();mode('overlap');assert.equal(get('.choice:has(:checked) input').value,'overlap');
  get('.choice:has(:checked) .choice-mark');
  click('add');set('#edit-title','演出確認用');set('#edit-category','学習');click('finish-edit');
  assert.match(get('.editor-card.entering').textContent,/演出確認用/);
  click('review');click('apply');
  assert.match(get('#banner-title').textContent,/2件追加/);
  assert.match(get('.schedule-item.entering').textContent,/演出確認用/);
});
scenario('上書き前は通院カテゴリを保護し、上書き後は取消・確定ができる',({open,mode,click,get,model,w})=>{
  const category=(name)=>get(`[data-category="${name}"]`);
  click('tab','[data-tab="設定"]');click('categories');assert(category('通院').disabled);click('cancel');
  click('tab','[data-tab="ホーム"]');open();mode('overlap');click('review');click('apply');
  assert(!model.timeline(model.initialDay).some(r=>r.title==='通院'));
  click('tab','[data-tab="設定"]');click('categories');
  assert.match(category('生活').parentElement.textContent,/残っている時間の予定/);
  assert.match(category('朝の支度').parentElement.textContent,/保存スケジュールで使用中/);
  assert.match(category('運動').parentElement.textContent,/記録・履歴で使用中/);
  for(const name of ['生活','朝の支度','運動'])assert(category(name).disabled);
  click('delete-category','[data-category="通院"]');click('cancel','.secondary');
  assert(!category('通院').disabled);
  click('delete-category','[data-category="通院"]');click('confirm-category');
  assert(!w.document.querySelector('[data-category="通院"]'));
  assert.match(get('#banner-title').textContent,/通院.*削除しました/);
});
scenario('上書きで通院が外れても、保存元が参照していればカテゴリは削除できない',({open,mode,click,model})=>{
  model.save('通院を含む元の予定',model.initialDay);
  open();mode('overlap');click('review');click('apply');
  assert.deepEqual(Array.from(model.categoryReferences('通院')),['保存スケジュール']);
  assert.equal(model.deleteCategory('通院'),false);
});

async function runWithJsdom(){
  const {JSDOM,VirtualConsole}=require('jsdom');
  for(const [label,op] of scenarios){
    const errors=[],consoleEvents=new VirtualConsole();
    consoleEvents.on('jsdomError',e=>errors.push(e.message));
    const {window:w}=new JSDOM(source('index.html'),{runScripts:'outside-only',virtualConsole:consoleEvents});
    try{
      w.structuredClone=structuredClone;
      w.scrollTo=()=>{};
      for(const name of ['model.js','app.js'])w.eval(source(name));
      await op(scenarioContext(w));
      assert.deepEqual(errors,[]);
      console.log('PASS '+label);
    }finally{w.close();}
  }
  console.log(`${scenarios.length} DOM scenarios passed`);
}

// Generate a self-contained, offline test page when jsdom is unavailable.
function browserReport(){
  const app=source('index.html')
    .replace('<link rel="stylesheet" href="style.css">',()=>'<style>'+source('style.css')+'</style>')
    .replace(/<script defer src="(?:model|app)\.js"><\/script>/g,'')
    .replace('</body>',()=>['model.js','app.js'].map(file=>'<script>'+source(file)+'</script>').join('')+'</body>');
  const literal=value=>JSON.stringify(value).replaceAll('<','\\u003c');
  const tests=scenarios.map(([label,op])=>`[${literal(label)},${op}]`).join(',\n');
  return `<!doctype html><meta charset="utf-8"><title>TimeManager DOM self-check</title><pre id="report"></pre>
<script>
function assert(ok, message='Assertion failed'){if(!ok)throw Error(message);}
assert.equal=(a,b)=>assert(a===b,JSON.stringify({actual:a,expected:b}));
assert.deepEqual=(a,b)=>assert.equal(JSON.stringify(a),JSON.stringify(b));
assert.match=(value,pattern)=>assert(pattern.test(value),value+' does not match '+pattern);
${scenarioContext}
const tests=[${tests}];
const report=document.getElementById('report');
const line=value=>report.textContent+=value+'\\n';
(async ()=>{
  let passed=0;
  for(const [label,op] of tests){
    const frame=document.createElement('iframe');
    frame.hidden=true;
    const errors=[];
    const loaded=new Promise(resolve=>frame.addEventListener('load',resolve,{once:true}));
    frame.srcdoc=${literal(app.replace('<head>','<head><script>window.addEventListener("error",event=>parent.postMessage(event.message,"*"))<\/script>'))};
    const receive=event=>{if(event.source===frame.contentWindow)errors.push(event.data);};
    addEventListener('message',receive);
    document.body.append(frame);
    await loaded;
    try{
      await op(scenarioContext(frame.contentWindow));
      assert.deepEqual(errors,[]);
      passed++;
      line('PASS '+label);
    }catch(error){line('FAIL '+label+' | '+error.message);}
    finally{removeEventListener('message',receive);frame.remove();}
  }
  line(passed+'/'+tests.length+' DOM scenarios passed');
})().catch(error=>line('FAIL '+error.message));
</script>`;
}

if(process.argv.includes('--html'))process.stdout.write(browserReport());
else runWithJsdom().catch(error=>{console.error(error);process.exitCode=1;});
