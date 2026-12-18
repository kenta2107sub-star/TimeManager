'use strict';
const demo = window.ScheduleDemo;
const $ = id => document.getElementById(id);
const esc = value => String(value ?? '').replace(/[&<>"']/g,c=>({'&':'&amp;','<':'&lt;','>':'&gt;','"':'&quot;',"'":'&#39;'}[c]));
const days = ['日','月','火','水','木','金','土'];
function dateText(day) {
  if (!day) return '日付未選択';
  return `${Number(day.slice(5,7))}月${Number(day.slice(8))}日（${days[new Date(day+'T12:00Z').getUTCDay()]}）`;
}
function shift(day,n) {const d=new Date(day+'T12:00Z');d.setUTCDate(d.getUTCDate()+n);return d.toISOString().slice(0,10);}
const sorted=rows=>[...rows].sort((a,b)=>a.start.localeCompare(b.start));
const state={tab:'ホーム',day:demo.initialDay,modal:'',name:'',notice:'',dirty:false,fail:false,pref:true,candidateCase:'ready'};
const candidateCases={ready:'通常',loading:'読み込み中',error:'読み込み失敗',empty:'読み込み完了・0件'};
function btn(action,label,cls='secondary',attrs=''){
  return `<button type="button" data-action="${action}" class="${cls}" ${attrs}>${esc(label)}</button>`;
}
function rowLabel(r,tag=''){
  const time=`${r.carry?'前日 ':''}${r.start}–${r.end<r.start&&!r.carry?'翌日 ':''}${r.end}`;
  return `<span class="row-time">${esc(time)}</span><span class="row-name">${esc(r.title)}</span><small class="row-tag">${esc(tag)}</small>`;
}
function listing(rows){return `<ul class="ruled-list">${sorted(rows).map(r=>`<li class="ruled-item">${rowLabel(r)}</li>`).join('')}</ul>`;}
function note(msg,type=''){return `<p class="note ${type}">${esc(msg)}</p>`;}
function banner(message,failed=false,retry=null){
  state.retry=retry;
  const bar=$('banner'); bar.hidden=false;bar.dataset.tone=failed?'error':'success';
  bar.querySelector('.banner-icon').textContent=failed?'!':'✓';
  $('banner-title').textContent=message;
  $('banner-actions').innerHTML=(retry?btn('retry','再試行','text-button'):'')+btn('dismiss','閉じる','text-button');
  $('announcement').textContent=message;
}
function clearBanner(){state.retry=null;$('banner').hidden=true;$('announcement').textContent='';}
function attempt(action,verb,success){
  if(state.fail){state.fail=false;banner(`${verb}できませんでした。もう一度お試しください。`,true,action);return;}
  clearBanner();success();
}
function sheet(id,title,body,footer=''){
  const changed=state.modal!==id;
  if(!state.modal)state.opener=document.activeElement;
  $('controls').open=false;
  state.modal=id;$('overlay').hidden=false;$('screen').inert=true;$('tabs').inert=true;$('controls').inert=true;
  $('sheet-header').innerHTML=`<h2 id="sheet-title" tabindex="-1">${esc(title)}</h2>${btn('cancel','閉じる','text-button')}`;
  $('sheet-content').innerHTML=body;$('sheet-footer').innerHTML=footer;$('sheet-footer').hidden=!footer;
  if(changed){
    $('sheet-content').scrollTop=0;
    $('sheet-title').focus({preventScroll:true});
    window.scrollTo({top:0,behavior:'instant'});
  }
}
function closeSheet(){
  clearTimeout(state.candidateTimer);
  state.modal='';state.edit=null;$('overlay').hidden=true;$('screen').inert=false;$('tabs').inert=false;$('controls').inert=false;
  if(state.opener?.isConnected)state.opener.focus();else $('page-title')?.focus();
}
function month(day){
  const prefix=day.slice(0,7),first=prefix+'-01',d=new Date(first+'T12:00Z');
  let cells=days.map(v=>`<small>${v}</small>`).join('')+'<span></span>'.repeat(d.getUTCDay());
  d.setUTCMonth(d.getUTCMonth()+1,0);
  for(let n=1;n<=d.getUTCDate();n++){
    const key=prefix+'-'+String(n).padStart(2,'0');
    cells+=btn('pick-day',n,'',`data-day="${key}" aria-label="${dateText(key)}" aria-pressed="${key===day}" ${key>demo.lastDay?'disabled':''}`);
  }
  return `<section class="month"><h2 class="month-title">${prefix.replace('-','年')}月</h2><div class="calendar-grid">${cells}</div></section>`;
}
function homeBody(addedIds){
  const day=state.day,rows=demo.timeline(day);
  function section(title,items,isPrivate){
    const plus=btn(isPrivate?'rule-private':'rule-time','＋','icon-button',`aria-label="${title}を追加"`);
    return `<section><div class="section-head"><h2>${title}</h2><div class="subtools">${isPrivate?'':btn('menu','保存・適用 ⌄','menu-button')}${plus}</div></div>`+
      (items.length?`<ul class="schedule-list">${items.map(r=>`<li class="schedule-item ${isPrivate?'private-item':''} ${!r.carry&&addedIds.includes(r.id)?'entering':''}">${rowLabel(r,state.pref?(r.carry?'前日から継続':r.started?'開始済み':r.moved?'曜日を移した毎週':r.kind==='weekly'?'毎週':isPrivate?'私用':'単発'):'')}${r.id==='private'?btn('delete','削除','text-button danger-text','aria-label="家族と昼食を削除"'):''}</li>`).join('')}</ul>`:note('この日の予定はありません。'))+'</section>';
  }
  return `<div class="date-row">${btn('prev-day','〈','icon-button',`aria-label="前の日" ${day==='2026-12-01'?'disabled':''}`)}<div class="hero"><span class="hero-sun"></span><span class="hero-hill"></span><span class="hero-hill"></span><label class="date-slip"><strong>${dateText(day)}</strong><input id="display-day" type="date" aria-label="表示日" value="${day}" min="2026-12-01" max="${demo.lastDay}"></label></div>${btn('next-day','〉','icon-button',`aria-label="次の日" ${day===demo.lastDay?'disabled':''}`)}</div>`+
    (state.tab==='カレンダー'?month(day):'')+section('時間の予定',rows.filter(r=>r.kind!=='private'),false)+section('プライベートの予定',rows.filter(r=>r.kind==='private'),true);
}
function previewControls(){
  const options=Object.entries(candidateCases).map(([value,label])=>`<option value="${value}" ${value===state.candidateCase?'selected':''}>${label}</option>`).join('');
  $('control-content').innerHTML=`<p class="hint">操作用の日付は12月9日（水）08:00です。再読み込みで予定・カテゴリ・確認条件をすべて初期状態に戻せます。</p>
    <label class="field">保存候補の取得状態<select id="candidate-case">${options}</select></label>
    <p class="hint">状態を選んでからアプリ枠に戻り、保存スケジュールの候補を開いてください。</p>
    ${btn('return-to-app','アプリ枠へ戻る','text-button')}
    ${btn('fail',`次の保存・適用などを失敗させる　${state.fail?'オン':'オフ'}`,'secondary','aria-pressed="'+state.fail+'"')}${btn('legacy','旧「平日のみ」を開く')}`;
}
function screen(addedIds=[]){
  const settings=`<section class="settings-group"><h2>カテゴリ</h2>${btn('categories','カテゴリ管理','setting-row')}</section><section class="settings-group"><h2>スケジュール</h2>${btn('choose','保存スケジュールを適用','setting-row')}</section><section class="settings-group"><h2>表示設定の操作例</h2>${btn('pref',`予定の種類を表示　${state.pref?'オン':'オフ'}`,'setting-row',`aria-pressed="${state.pref}"`)}</section>`;
  $('screen').innerHTML=`<div class="screen-stack"><header class="page-title"><h1 id="page-title" tabindex="-1">${state.tab}</h1></header>${state.tab==='設定'?settings:homeBody(addedIds)}</div>`;
  $('tabs').innerHTML=['ホーム','カレンダー','設定'].map(tab=>btn('tab',tab,'',`data-tab="${tab}" ${state.tab===tab?'aria-current="page"':''}`)).join('');
}
function setDay(day){if(day>='2026-12-01'&&day<=demo.lastDay){state.day=day;clearBanner();screen();}}
// Forms
function openMenu(){
  const past=state.day<demo.today;
  sheet('menu',dateText(state.day)+'のスケジュール',btn('open-save','この日の予定を保存')+btn('choose','この日に適用','primary',past?'disabled':'')+(past?note('昨日以前には適用できません。'):''));
}
function saveForm(){
  const rows=demo.timeline(state.day).filter(r=>!r.carry&&r.kind!=='private');
  sheet('save','この日の予定を保存',`<p>${dateText(state.day)} · ${rows.length}件</p><label class="field">保存スケジュール名<input id="save-name" maxlength="50" value="${esc(state.name)}" placeholder="例：水曜の予定"></label>${state.notice?note(state.notice,'error'):''}${rows.length?listing(rows):note('この日に開始する時間の予定がありません。')}`,btn('save','保存','primary',rows.length?'':'disabled'));
}
function choose(status=state.candidateCase){
  clearBanner();state.dirty=false;state.notice='';
  state.candidateStatus=status;
  let body;
  if(status==='loading'){
    body=`<div class="candidate-state"><p class="loading">保存スケジュールを読み込み中…</p><div class="candidate-skeleton" aria-hidden="true"><span></span><span></span><span></span></div></div>`;
  }else if(status==='error'){
    body=`<div class="candidate-state error-state"><strong>保存スケジュールを読み込めませんでした。</strong><p>再試行して候補を読み込んでください。</p>${btn('retry-candidates','再試行','secondary')}</div>`;
  }else{
    const choices=(status==='empty'?[]:demo.templates).map(t=>`<button class="candidate" data-action="template" data-id="${esc(t.id)}"><span class="candidate-head"><strong>${esc(t.name)}</strong><small>${t.rows.length}件</small></span>${listing(sorted(t.rows).slice(0,2))}${t.rows.length>2?`<small>ほか${t.rows.length-2}件</small>`:''}</button>`).join('');
    body=choices?`<div class="candidate-list">${choices}</div>`:
      `<div class="candidate-state"><strong>保存スケジュールがありません。</strong><p>ホームやカレンダーから、この日の予定を保存できます。</p></div>`;
  }
  sheet('choose','保存スケジュールを選択',body);
  $('announcement').textContent={loading:'保存スケジュールを読み込み中',error:'保存スケジュールを読み込めませんでした。',empty:'保存スケジュールは0件です。',ready:`保存スケジュールは${demo.templates.length}件です。`}[status];
}
function retryCandidates(){
  if(state.modal!=='choose'||state.candidateStatus!=='error')return;
  choose('loading');$('sheet-title').focus();
  state.candidateTimer=setTimeout(()=>{
    state.candidateCase='ready';
    previewControls();
    choose();
  },650);
}
function categoryView(){
  const rows=demo.categories.map(({name,color},index)=>{
    const references=demo.categoryReferences(name);
    const reason=references.length?`<small id="category-reason-${index}">${references.join('・')}で使用中</small>`:'';
    const attrs=`data-category="${esc(name)}" aria-label="${esc(name)}を削除" ${references.length?`disabled aria-describedby="category-reason-${index}"`:''}`;
    return `<li class="category-row"><span class="category-dot" style="--category-color:${color}" aria-hidden="true"></span>
      <div class="category-name"><strong>${esc(name)}</strong>${reason}</div>${btn('delete-category','削除','text-button danger-text',attrs)}</li>`;
  }).join('');
  sheet('categories','カテゴリ管理',`<ul class="category-list">${rows}</ul>`);
}
function confirmCategory(name){
  if(demo.categoryReferences(name).length)return;
  state.category=name;
  sheet('category-confirm',`「${name}」を削除しますか？`,note('カテゴリ一覧から削除します。'),
    btn('cancel','キャンセル')+btn('confirm-category','削除','danger'));
}
function deleteCategory(){
  const name=state.category;
  attempt(deleteCategory,'削除',()=>{
    const deleted=demo.deleteCategory(name);
    categoryView();
    if(deleted)banner(`「${name}」を削除しました。`);
  });
}
function begin(id){
  const t=demo.templates.find(s=>s.id===id);
  state.draft={source:t.name,rows:structuredClone(t.rows),scope:'date',day:state.tab==='設定'&&state.day<demo.today?demo.today:state.day,weekdays:[],business:false,mode:'keep',conditionNote:''};
  state.dirty=false;state.notice='';state.edit=null;draftView();
}
function weekdayFields(f){
  const buttons=[1,2,3,4,5,6,0].map(n=>btn('weekday',days[n],'',`aria-label="${days[n]}曜日" data-n="${n}" aria-pressed="${f.weekdays.includes(n)}" ${f.business&&n%6===0?'disabled':''}`)).join('');
  return `<fieldset><legend>対象曜日</legend><div class="weekdays">${buttons}</div></fieldset><label class="field">曜日条件<select id="condition"><option value="any">祝日も含める</option><option value="business" ${f.business?'selected':''}>平日のみ</option></select></label>${f.business?note('選んだ月曜〜金曜から、日本の祝日・休日を除きます。'):''}${f.conditionNote?note(f.conditionNote,'warning'):''}${!f.weekdays.length?note(f.business?'月曜〜金曜から1日以上選んでください。':'曜日を1つ以上選んでください。'):''}`;
}
function ruleForm(){
  const f=state.form;
  sheet('rule',f.kind==='private'?'プライベートの予定 · 毎週':'時間の予定 · 曜日指定',`<label class="field">予定名<input id="rule-name" maxlength="50" value="${esc(f.title)}"></label><p class="hint">操作例の時刻　18:00–18:30</p>${weekdayFields(f)}`,btn('save-rule','保存','primary',f.weekdays.length?'':'disabled'));
}
function editFields(e){
  const input=(label,key,type)=>`<label class="field">${label}<input id="edit-${key}" type="${type}" ${type==='text'?'maxlength="50"':''} value="${esc(e[key])}"></label>`;
  const category = e.isNew?`<label class="field">カテゴリ<select id="edit-category"><option value="">選択してください</option>${demo.categories.map(({name})=>`<option ${name===e.category?'selected':''}>${esc(name)}</option>`).join('')}</select></label>`:'';
  return `<div class="editor-card">${input('予定名','title','text')}<div class="time-fields">${input('開始','start','time')}${input('終了','end','time')}</div>${category}${e.end<e.start?note('翌日終了'):''}${state.notice?note(state.notice,'error'):''}<div>${btn('finish-edit','編集を反映','primary')}${btn('undo-edit','戻る','text-button')}</div></div>`;
}
function target(f){
  return f.scope==='date'?dateText(f.day)+'だけ':`今後の毎週${[1,2,3,4,5,6,0].filter(d=>f.weekdays.includes(d)).map(d=>days[d]).join('・')}曜`;
}
function draftIssue(f,plan){
  if(!f.rows.length)return '適用する予定を1件以上追加してください。';
  if(f.scope==='date'&&(!f.day||f.day<demo.today||f.day>demo.lastDay))return '指定日は今日から1月15日までの範囲で選んでください。昨日以前には適用できません。';
  if(f.scope==='weekly'&&!f.weekdays.length)return '対象曜日を選んでください。';
  if(f.scope==='date'&&plan.elapsed.length===f.rows.length)return '今日はすべての開始時刻が過ぎています。予定は変更されません。';
  return '';
}
function impact(f,p){
  const affected=p.remove.map(r=>`<li class="ruled-item">${rowLabel(r,f.scope==='weekly'?dateText(r.day)+' など':'')}</li>`).join('');
  const protections=p.protected.some(r=>r.carry)?note('前日から続く予定は残ります。'):'';
  const singles=f.scope==='weekly'?note('単発の予定は残ります。'):'';
  const elapsed=p.elapsed.length?`<section class="impact"><h3>今日は開始時刻を過ぎたため追加しない予定</h3>${listing(p.elapsed)}${f.scope==='weekly'?note('次の該当曜日からは、この時刻の予定も追加します。'):''}</section>`:'';
  return `<div class="day-preview"><section class="impact remove"><h3>外れる予定 · ${p.remove.length}件</h3>${affected?`<ul class="ruled-list">${affected}</ul>`:'外れる予定はありません。'}</section>${elapsed}${protections}${singles}</div>`;
}
function draftView(insertedIndex=-1){
  const f=state.draft,p=demo.preview(f),issue=draftIssue(f,p);
  const scope=state.tab==='設定'?`<label class="field">適用先<select id="scope"><option value="date">指定日</option><option value="weekly" ${f.scope==='weekly'?'selected':''}>毎週</option></select></label>`:'';
  const date=f.scope==='weekly'?weekdayFields(f):state.tab==='設定'?`<label class="field">指定日<input id="apply-day" type="date" min="${demo.today}" max="${demo.lastDay}" value="${esc(f.day)}"></label>`:`<p class="target">${dateText(f.day)}だけに適用</p>`;
  const modes=[['keep','両方を残す','すべて同じ内容の予定は増やしません。'],['overlap','時間が重なる予定だけ上書き','一部でも重なれば、その予定全体が外れます。'],['all',f.scope==='weekly'?'対象曜日の繰り返し予定をすべて上書き':'対象日の時間の予定をすべて上書き','重ならない時間帯も対象です。']];
  const radios=modes.map(([k,v,h])=>`<label class="choice"><input type="radio" name="mode" value="${k}" ${f.mode===k?'checked':''}><span class="choice-mark" aria-hidden="true"></span><span><strong>${v}</strong><small>${h}</small></span></label>`).join('');
  const rows=sorted(f.rows).map(r=>{
    const i=f.rows.indexOf(r);
    if(state.edit?.index===i)return editFields(state.edit);
    const attrs=`data-index="${i}" ${state.edit?'disabled':''}`;
    return `<div class="editor-card${i===insertedIndex?' is-new entering':''}"><div class="ruled-item">${rowLabel(r)}</div><div>${btn('edit','編集','text-button',attrs)}${btn('remove','今回の適用から外す','text-button',attrs)}</div></div>`;
  }).join('');
  const newEditor=state.edit?.index===-1?editFields(state.edit):'';
  sheet('draft','保存スケジュールを適用',`<header class="form-heading"><h3>${esc(f.source)}</h3>${btn('reselect','選び直す','text-button')}</header>${scope}${date}<fieldset class="choice-list"><legend>適用方法</legend>${radios}</fieldset><h3>今回適用する予定</h3><p class="hint">ここでの編集は今回の適用分に反映します。</p>${rows}${newEditor}${btn('add','予定を追加','add-button',state.edit?'disabled':'')}${issue?note(issue,'warning'):''}${impact(f,p)}`,btn('review','適用内容を確認','primary',issue||state.edit?'disabled':''));
}
function review(){
  const f=state.draft,p=demo.preview(f),issue=draftIssue(f,p);
  if(issue){draftView();return;}
  sheet('review','適用内容の確認',`<h3>${target(f)}に適用</h3><p>${f.scope==='weekly'&&f.business?'平日のみ · ':''}${{keep:'両方を残す',overlap:'時間が重なる予定だけ上書き',all:f.scope==='weekly'?'対象曜日の繰り返し予定をすべて上書き':'対象日の時間の予定をすべて上書き'}[f.mode]}</p><div class="impact"><h3>追加する予定 · ${p.add.length}件</h3>${p.add.length?`<ul>${p.add.map(r=>`<li class="ruled-item">${rowLabel(r,f.scope==='weekly'?dateText(r.day)+' など':'')}</li>`).join('')}</ul>`:'追加はありません。'}</div>${impact(f,p)}${p.skipped?note(`同じ内容の予定 ${p.skipped}件はそのまま残します。`):''}`,btn('back','編集に戻る')+btn('apply',target(f)+'に適用',p.remove.length?'danger':'primary'));
}
// Events
function discard(to){
  state.afterDiscard=to;
  sheet('discard',to==='choose'?'今回の編集を破棄して選び直しますか？':'今回の編集を破棄しますか？',note('編集した予定と適用条件が破棄されます。'),btn('back','編集を続ける')+btn('discard',to==='choose'?'破棄して選び直す':'破棄して閉じる','danger'));
}
function commitSave(){
  if(!state.name.trim()){state.notice='保存スケジュール名を入力してください。';saveForm();$('save-name').focus();return;}
  attempt(commitSave,'保存',()=>{const saved=demo.save(state.name,state.day);closeSheet();screen();banner(`「${saved.name}」を保存しました。`);});
}
function applyDraft(){
  if(state.modal!=='review')return;
  const f=state.draft;
  attempt(applyDraft,'適用',()=>{
    const p=demo.apply(f);
    closeSheet();screen(p.add.map(row=>row.id));
    const place=f.scope==='date'?dateText(f.day):target(f);
    banner(p.add.length||p.remove.length?`${place}に${p.add.length}件追加しました。${p.remove.length?`${p.remove.length}件を外しました。`:''}`:'同じ予定があるため変更はありません。');
  });
}
function initRule(kind,legacy=false){
  const old=legacy?demo.legacyRule():null;
  const business=old?.business??false;
  const stored=old?.weekdays??[];
  const ignored=stored.filter(n=>business&&n%6===0);
  state.form={kind,title:old?.title??(kind==='private'?'散歩':'夕方の読書'),weekdays:stored.filter(n=>!ignored.includes(n)),business,
    conditionNote:ignored.length?`保存済みの設定に${ignored.map(n=>days[n]+'曜').join('・')}が含まれています。該当日には予定は入りません。`:'',legacy};
  ruleForm();
}
function commitRule(){
  const f=state.form;
  if(!f.title.trim()){f.conditionNote='予定名を入力してください。';ruleForm();return;}
  attempt(commitRule,'保存',()=>{
    if(f.legacy)demo.saveLegacy(f.title,f.weekdays,f.business);
    else demo.registerRule(f.kind,f.title,f.weekdays,f.business);
    closeSheet();screen();banner(`「${f.title}」の曜日設定を保存しました。`);
  });
}
function changePreference(){attempt(changePreference,'設定を変更',()=>{state.pref=!state.pref;screen();banner('予定の種類の表示設定を変更しました。');});}
function deleteLunch(){attempt(deleteLunch,'削除',()=>{demo.removeLunch();closeSheet();screen();banner('「家族と昼食」を削除しました。');});}
function finishEdit(){
  const e=state.edit;
  const issue=!e.title.trim()?'予定名を入力してください。':!e.start||!e.end||e.start===e.end?'開始・終了には異なる時刻を入力してください。':!e.category?'カテゴリを選択してください。':'';
  if(issue){state.notice=issue;draftView();return;}
  const {index,isNew,...row}=e;row.title=row.title.trim();
  if(index<0)state.draft.rows.push(row);else state.draft.rows[index]=row;
  state.edit=null;state.notice='';state.dirty=true;
  const currentIndex=index<0?state.draft.rows.length-1:index;
  draftView(index<0?currentIndex:-1);
  document.querySelector(`[data-action="edit"][data-index="${currentIndex}"]`)?.focus();
}
function cancel(){
  clearBanner();
  if(state.modal==='category-confirm'){categoryView();return;}
  if(state.modal==='discard'||state.modal==='review'){draftView();return;}
  if(state.modal==='draft'&&(state.dirty||state.edit)){discard('close');return;}
  closeSheet();
}
document.addEventListener('click',event=>{
  const el=event.target.closest('button[data-action]');if(!el||el.disabled)return;
  const a=el.dataset.action;
  if(a==='retry'){const retry=state.retry;if(retry)retry();return;}
  if(a==='dismiss'){clearBanner();return;}
  clearBanner();
  const f=state.draft, index=Number(el.dataset.index);
  switch(a){
    case 'tab':state.tab=el.dataset.tab;screen();break;
    case 'prev-day':setDay(shift(state.day,-1));break;
    case 'next-day':setDay(shift(state.day,1));break;
    case 'pick-day':setDay(el.dataset.day);break;
    case 'menu':openMenu();break;
    case 'open-save':state.name='';state.notice='';saveForm();break;
    case 'save':commitSave();break;
    case 'choose':choose();break;
    case 'retry-candidates':retryCandidates();break;
    case 'categories':categoryView();break;
    case 'delete-category':confirmCategory(el.dataset.category);break;
    case 'confirm-category':deleteCategory();break;
    case 'template':begin(el.dataset.id);break;
    case 'cancel':cancel();break;
    case 'back':draftView();break;
    case 'reselect':if(state.dirty||state.edit)discard('choose');else choose();break;
    case 'discard':if(state.afterDiscard==='choose')choose();else closeSheet();break;
    case 'edit': case 'add':
      state.edit=a==='add'?{index:-1,isNew:true,title:'',start:'07:00',end:'07:30',category:''}:{...f.rows[index],index,isNew:!!f.rows[index].added};
      state.notice='';draftView();$('edit-title').focus();break;
    case 'undo-edit':state.edit=null;state.notice='';draftView();break;
    case 'finish-edit':if(state.edit.index===-1)state.edit.added=true;finishEdit();break;
    case 'remove':f.rows.splice(index,1);state.dirty=true;state.edit=null;draftView();break;
    case 'weekday':{
      const obj=state.modal==='rule'?state.form:f,n=Number(el.dataset.n);
      obj.weekdays=obj.weekdays.includes(n)?obj.weekdays.filter(d=>d!==n):[...obj.weekdays,n];
      obj.conditionNote='';state.dirty=true;
      if(state.modal==='rule')ruleForm();else draftView();
      document.querySelector(`[data-action="weekday"][data-n="${n}"]`)?.focus();
      break;
    }
    case 'review':review();break;
    case 'apply':applyDraft();break;
    case 'rule-private':initRule('private');break;
    case 'rule-time':initRule('weekly');break;
    case 'legacy':initRule('weekly',true);break;
    case 'save-rule':commitRule();break;
    case 'delete':sheet('delete','「家族と昼食」を削除しますか？',note(dateText(state.day)+'のプライベートの予定です。'),btn('cancel','キャンセル')+btn('confirm-delete','削除','danger'));break;
    case 'confirm-delete':deleteLunch();break;
    case 'pref':changePreference();break;
    case 'return-to-app':$('controls').open=false;$('page-title').focus({preventScroll:true});break;
    case 'fail':state.fail=!state.fail;previewControls();$('control-content').querySelector('[data-action="fail"]').focus();break;
  }
});
function capture(el){
  if(el.id==='save-name')state.name=el.value;
  if(el.id==='rule-name')state.form.title=el.value;
  if(el.id.startsWith('edit-')&&state.edit)state.edit[el.id.slice(5)]=el.value;
}
document.addEventListener('input',e=>capture(e.target));
document.addEventListener('change',({target:el})=>{
  capture(el);
  if(el.id==='candidate-case'){state.candidateCase=el.value;return;}
  if(el.id==='display-day'){setDay(el.value);return;}
  const f=state.draft;
  if(el.id==='condition'){
    const obj=state.modal==='rule'?state.form:f;
    obj.business=el.value==='business';
    const removed=obj.business?obj.weekdays.filter(n=>n%6===0):[];
    obj.weekdays=obj.weekdays.filter(n=>!removed.includes(n));
    obj.conditionNote=removed.length?`平日のみのため、${removed.map(n=>days[n]+'曜').join('・')}を外しました。`:'';
    state.dirty=true;if(state.modal==='rule')ruleForm();else draftView();$('condition')?.focus();return;
  }
  if(state.modal!=='draft')return;
  if(el.id==='scope')f.scope=el.value;
  else if(el.id==='apply-day')f.day=el.value;
  else if(el.name==='mode')f.mode=el.value;
  else return;
  state.dirty=true;draftView();
  if(el.id)$(el.id)?.focus();else document.querySelector('input[name="mode"]:checked')?.focus();
});
document.addEventListener('keydown',e=>{
  if(!state.modal)return;
  if(e.key==='Escape'){e.preventDefault();cancel();return;}
  if(e.key!=='Tab')return;
  const nodes=[...document.querySelectorAll('#banner:not([hidden]) button, #sheet button, #sheet input, #sheet select')].filter(n=>!n.disabled);
  if(!nodes.length)return;
  const first=nodes[0],last=nodes[nodes.length-1];
  if(e.shiftKey&&(document.activeElement===first||document.activeElement===$('sheet-title'))){e.preventDefault();last.focus();}
  else if(!e.shiftKey&&document.activeElement===last){e.preventDefault();first.focus();}
});
screen();
previewControls();
