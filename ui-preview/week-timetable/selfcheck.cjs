const assert = require('node:assert/strict');
const fs = require('node:fs');
const {join} = require('node:path');
const vm = require('node:vm');
const {JSDOM, VirtualConsole} = require('jsdom');

const html = fs.readFileSync(join(__dirname,'index.html'),'utf8');
const issues = [];
let passes = 0;
function check(label, test) {
  test();
  passes++;
  console.log('PASS ' + label);
}
function mount(width) {
  const console = new VirtualConsole();
  console.on('jsdomError', error => issues.push(error.message));
  console.on('error', error => issues.push(String(error)));
  const dom = new JSDOM(html,{runScripts:'outside-only',virtualConsole:console});
  const {window} = dom;
  window.addEventListener('error', event => issues.push(event.message));
  window.matchMedia = query => ({matches:query.includes('min-width') ? width >= 790 : width <= 789});
  window.HTMLElement.prototype.scrollIntoView = function () {};
  // jsdom has no dialog top layer or layout engine.
  window.HTMLDialogElement.prototype.showModal = function () {this.open = true};
  window.HTMLDialogElement.prototype.close = function () {
    this.open = false;
    this.dispatchEvent(new window.Event('close'));
  };
  const context = dom.getInternalVMContext();
  vm.runInContext(html.split('<script>')[1].split('</script>')[0],context);
  const {document} = window;
  const find = selector => {
    const element = document.querySelector(selector);
    assert.ok(element,'Missing selector ' + selector);
    return element;
  };
  const click = selector => find(selector).click();
  const set = (selector,value,event = 'input') => {
    const field = find(selector);
    field.value = value;
    field.dispatchEvent(new window.Event(event,{bubbles:true}));
  };
  const text = selector => find(selector).textContent.trim();
  const visible = selector => !find(selector).closest('[hidden], dialog:not([open])');
  const open = picker => {
    if (picker === 'apply' && !visible('#settings')) click('#tab-settings');
    click('#open-' + picker);
  };
  const lab = selector => {
    if (!find('#lab').open) click('#lab summary');
    click(selector);
  };
  const day = key => lab(`[data-day="${key}"]`);
  return {document,find,click,set,text,visible,open,lab,day,close:() => window.close()};
}
const escapeRx = value => value.replace(/[.*+?^${}()|[\]\\]/g,'\\$&');
const has = (value,needle) => assert.match(value,new RegExp(escapeRx(needle)));
const lacks = (value,needle) => assert.doesNotMatch(value,new RegExp(escapeRx(needle)));

function scheduleActions(app) {
  const {document,find,click,text,open,set} = app;
  const days = (...values) => values.forEach(value => click(`[data-weekday="${value}"]`));
  const business = () => click('[name="condition"][value="business"]');
  const chooseTemplate = (title = '通学日') => {
    const candidates = [...document.querySelectorAll('#timetable .candidate')];
    const candidate = candidates.find(button => button.querySelector('strong').textContent === title);
    assert.ok(candidate,`Missing saved schedule ${title}`);
    candidate.click();
  };
  const draft = (row, field) => `#template-items .copy-row:nth-child(${row}) [data-field="${field}"]`;
  const remove = row => click(`#template-items .copy-row:nth-child(${row}) [data-remove-row]`);
  const timeTitles = () => [...document.querySelectorAll('#time-items button strong')].map(item => item.textContent);
  const result = (added, updated, removed, skipped) => {
    assert.equal(app.visible('#apply-result'),true);
    for (const [key,count] of Object.entries({added,updated,removed,skipped})) {
      assert.equal(text(`[data-count="${key}"] dd`),`${count}件`,key);
    }
  };
  const noDateRows = () => {
    assert.equal(find('#sheet-body').querySelector('.date-list, time[datetime], input[type="date"]'),null);
    assert.doesNotMatch(text('#sheet'),/時間割|元の日付|見ている日|適用開始日|\d{1,4}年\d{1,2}月\d{1,2}日|\d{1,2}月\d{1,2}日/);
  };
  const save = title => {
    open('save');
    set('#timetable-name',title);
    click('#sheet-submit');
    assert.equal(text('#toast'),`「${title}」を保存しました`);
  };
  return {days,business,chooseTemplate,draft,remove,timeTitles,result,noDateRows,save};
}

for (const width of [1280,375]) {
  const app = mount(width);
  const {find,click,set,text,visible,open,lab,day} = app;
  const {days,business,chooseTemplate,draft,timeTitles,result,noDateRows,save} = scheduleActions(app);

  check(width + 'px DOM｜Homeの保存アイコンと設定の適用入口、保存済み0件（確定不可）', () => {
    assert.equal(visible('#home'),true);
    assert.equal(visible('#calendar'),false);
    assert.equal(find('#home-date').dateTime,'2026-12-01');
    assert.deepEqual(timeTitles(),['夜の予定','英語','読書']);
    assert.equal(visible('#open-save'),true);
    assert.equal(find('#open-save').getAttribute('aria-label'),'この日の予定を保存');
    assert.equal(visible('#open-apply'),false);
    assert.equal(app.document.querySelector('#open-menu'),null);
    open('apply');
    assert.equal(visible('#settings'),true);
    assert.equal(visible('#open-save'),false);
    assert.equal(text('#open-apply'),'保存スケジュールを適用');
    has(text('#sheet-body'),'保存スケジュールがありません');
    noDateRows();
    assert.equal(find('#sheet-submit').disabled,true);
    click('#sheet-close');
    click('#tab-home');
  });
  check(width + 'px DOM｜保存対象0件と取消で書込みなし', () => {
    day('2026-12-02');
    open('save');
    has(text('#sheet-body'),'この日に開始する時間の予定がありません');
    noDateRows();
    assert.equal(find('#sheet-submit').disabled,true);
    click('#sheet-close');
    day('2026-12-01');
    open('save');
    assert.equal(text('#sheet-title'),'この日の予定を保存');
    assert.ok(find('#sheet-body').firstElementChild.contains(find('#timetable-name')));
    has(find('#timetable-name').labels[0].textContent,'保存スケジュール名');
    noDateRows();
    assert.equal(find('#save-items').children.length,2);
    lacks(text('#save-items'),'夜の予定');
    lacks(text('#save-items'),'図書館');
    lacks(text('#save-items'),'課題');
    has(text('#save-items'),'英語');
    has(text('#save-items'),'08:00〜08:30');
    has(text('#save-items'),'18:00〜18:30');
    set('#timetable-name','取り消す保存スケジュール');
    click('#sheet-close');
    assert.equal(app.document.activeElement.id,'open-save');
    open('apply');
    has(text('#sheet-body'),'保存スケジュールがありません');
    click('#sheet-close');
    click('#tab-home');
  });
  check(width + 'px DOM｜名前の空欄・保存失敗・入力保持・再試行', () => {
    lab('[data-failure="save"]');
    open('save');
    set('#timetable-name','  ');
    click('#sheet-submit');
    assert.equal(text('#name-error'),'保存スケジュール名を入力してください');
    set('#timetable-name',' 通学日 ');
    click('#sheet-submit');
    has(text('#failure-message'),'スケジュールを保存できませんでした');
    assert.equal(find('#timetable-name').value,' 通学日 ');
    click('#retry');
    assert.equal(visible('#sheet'),false);
    assert.equal(text('#toast'),'「通学日」を保存しました');
    assert.equal(find('#home-date').dateTime,'2026-12-01');
  });
  check(width + 'px DOM｜Calendarから直接保存、設定で選択前に全候補の時刻と予定名を表示', () => {
    click('#tab-calendar');
    assert.equal(visible('#calendar'),true);
    click('[data-calendar-day="2026-12-03"]');
    open('save');
    assert.ok(find('#sheet-body').firstElementChild.contains(find('#timetable-name')));
    noDateRows();
    has(text('#save-items'),'散歩');
    click('#sheet-close');
    save('木曜用');
    click('[data-calendar-day="2026-12-08"]');
    open('apply');
    assert.equal(find('#sheet-submit').disabled,true);
    assert.equal(visible('#selected-template'),false);
    const candidates = [...find('#timetable').querySelectorAll('.candidate')].map(candidate => [
      candidate.querySelector('strong').textContent,
      [...candidate.querySelectorAll('.candidate-line')].map(line => [...line.children].map(cell => cell.textContent))
    ]);
    assert.deepEqual(candidates,[
      ['通学日',[['08:00〜08:30','英語'],['18:00〜18:30','読書']]],
      ['木曜用',[['18:00〜18:30','読書'],['18:00〜18:20','散歩']]]
    ]);
    noDateRows();
    chooseTemplate();
    assert.equal(visible('#template-picker'),false);
    assert.equal(text('#selected-name'),'通学日');
    noDateRows();
    assert.equal(find('[name="condition"][value="all"]').checked,true);
    click('#sheet-close');
  });
  check(width + 'px DOM｜曜日エラー・適用失敗・取消で部分追加なし', () => {
    lab('[data-failure="apply"]');
    open('apply');
    chooseTemplate();
    click('#sheet-submit');
    assert.equal(text('#weekday-error'),'曜日を1つ以上選択してください');
    business();
    days(6);
    click('#sheet-submit');
    assert.equal(text('#weekday-error'),'「平日のみ」では月曜〜金曜から1日以上選択してください');
    days(6,2,4);
    set(draft(1,'title'),'取り消す変更');
    click('#sheet-submit');
    has(text('#failure-message'),'保存スケジュールを適用できませんでした');
    assert.equal(app.document.querySelector('#apply-result'),null);
    assert.equal(find(draft(1,'title')).value,'取り消す変更');
    click('#sheet-close');
    click('#tab-calendar');
    assert.deepEqual(timeTitles(),[]);
    assert.equal(find('#calendar-date').dateTime,'2026-12-08');
  });
  check(width + 'px DOM｜再試行で追加3・重複省略1、再適用で変更なし3・重複省略1', () => {
    lab('[data-failure="apply"]');
    open('apply');
    chooseTemplate();
    assert.equal(find(draft(1,'title')).value,'英語');
    business();
    days(2,4);
    click('#sheet-submit');
    has(text('#failure-message'),'保存スケジュールを適用できませんでした');
    assert.equal(find('[name="condition"][value="business"]').checked,true);
    assert.equal(find('[data-weekday="2"]').getAttribute('aria-pressed'),'true');
    assert.equal(find('[data-weekday="4"]').getAttribute('aria-pressed'),'true');
    assert.equal(text('#selected-name'),'通学日');
    click('#retry');
    result(3,0,0,1);
    noDateRows();
    click('#sheet-close');
    click('#tab-calendar');
    assert.deepEqual(timeTitles(),['英語','読書']);
    open('apply');
    chooseTemplate();
    days(2,4);
    business();
    click('#sheet-submit');
    result(0,0,0,1);
    assert.equal(text('[data-count="unchanged"] dd'),'3件');
    click('#sheet-close');
    click('#tab-calendar');
    assert.deepEqual(timeTitles(),['英語','読書']);
  });
  check(width + 'px DOM｜確定日より前、通常日と同時刻別予定、祝日と対象外', () => {
    day('2026-12-01');
    assert.deepEqual(timeTitles(),['夜の予定','英語','読書']);
    day('2026-12-03');
    assert.deepEqual(timeTitles(),['英語','読書','散歩']);
    click('#time-items .item');
    assert.equal(find('[data-weekday="4"]').getAttribute('aria-pressed'),'true');
    assert.equal(find('[name="condition"][value="business"]').checked,true);
    has(text('#sheet-body'),'事前通知 15分前');
    click('#sheet-close');
    lab('[data-failure="holidays"]');
    assert.equal(visible('#day-notice'),true);
    assert.deepEqual(timeTitles(),['散歩']);
    lab('[data-failure="holidays"]');
    day('2027-02-23');
    assert.equal(text('#calendar-holiday'),'天皇誕生日');
    assert.deepEqual(timeTitles(),[]);
    has(text('#private-items'),'図書館');
    day('2028-01-04');
    has(text('#day-notice'),'祝日を判定できないため');
    assert.deepEqual(timeTitles(),[]);
    has(text('#private-items'),'図書館');
    open('apply');
    chooseTemplate();
    days(2,4);
    click('#sheet-submit');
    result(1,3,0,0);
    click('#sheet-close');
    click('#tab-calendar');
    assert.deepEqual(timeTitles(),['英語','読書']);
    day('2027-02-23');
    assert.deepEqual(timeTitles(),['英語','読書']);
  });
  check(width + 'px DOM｜SCR-04 曜日条件の既存値、種別切替、取消と確定', () => {
    click('#tab-home');
    day('2026-12-04');
    click('#time-items .item');
    assert.equal(visible('[data-weekly]'),true);
    assert.equal(find('[name="condition"][value="all"]').checked,true);
    click('#sheet-close');
    click('#add-schedule');
    set('#edit-name','個別曜日の予定');
    assert.equal(visible('[data-weekly]'),false);
    click('#repeats');
    assert.equal(visible('[data-weekly]'),false);
    click('[data-frequency="weekly"]');
    assert.equal(visible('[data-weekly]'),true);
    assert.equal(find('[name="condition"][value="all"]').checked,true);
    business();
    days(0);
    click('#sheet-submit');
    has(text('#weekday-error'),'月曜〜金曜から1日以上');
    click('#sheet-close');
    lacks(text('#time-items'),'個別曜日の予定');

    click('#add-schedule');
    set('#edit-name','個別曜日の予定');
    click('#repeats');
    click('[data-frequency="weekly"]');
    days(1,4,6);
    business();
    click('#sheet-submit');
    day('2027-03-22');
    lacks(text('#time-items'),'個別曜日の予定');
    day('2027-03-27');
    lacks(text('#time-items'),'個別曜日の予定');
    click('#prev-day');
    click('#prev-day');
    has(text('#time-items'),'個別曜日の予定');
  });
  check(width + 'px DOM｜プライベートの毎週・休日判定・今回だけの移動と保持', () => {
    day('2026-12-01');
    click('#private-items .private-row');
    assert.equal(find('[name="condition"][value="all"]').checked,true);
    click('#sheet-close');
    click('#add-private');
    set('#edit-name','勉強会');
    assert.equal(visible('[data-weekly]'),false);
    set('#private-mode','weekly','change');
    assert.equal(visible('[data-weekly]'),true);
    assert.equal(find('[name="condition"][value="all"]').checked,true);
    click('#sheet-submit');
    has(text('#weekday-error'),'曜日を1つ以上');
    business();
    days(6);
    click('#sheet-submit');
    has(text('#weekday-error'),'月曜〜金曜から1日以上');
    days(1,2,4);
    click('#sheet-submit');

    day('2027-02-23');
    lacks(text('#private-items'),'勉強会');
    day('2027-03-22');
    lacks(text('#private-items'),'勉強会');
    day('2027-03-27');
    lacks(text('#private-items'),'勉強会');
    day('2026-12-03');
    const study = [...app.document.querySelectorAll('#private-items .private-row')]
      .find(button => button.textContent === '勉強会');
    assert.ok(study);
    study.click();
    set('#private-start','2027-02-23','change');
    click('#sheet-submit');
    click('#close-scope');
    assert.equal(find('#private-start').value,'2027-02-23');
    click('#sheet-submit');
    click('[data-scope="single"]');
    lacks(text('#private-items'),'勉強会');
    day('2027-02-23');
    has(text('#private-items'),'勉強会');
    day('2026-12-08');
    const followUp = [...app.document.querySelectorAll('#private-items .private-row')]
      .find(button => button.textContent === '勉強会');
    assert.ok(followUp);
    followUp.click();
    set('#edit-name','勉強会・改名');
    click('#sheet-submit');
    click('[data-scope="all"]');
    day('2027-02-23');
    has(text('#private-items'),'勉強会・改名');
  });
  app.close();
}

check('再適用は同じ保存元の選択曜日・当日以降のみ更新し、別の保存元・手動・過去を保護', () => {
  const app = mount(375);
  const {open,click,set,day,lab,find,text} = app;
  const {save,chooseTemplate,days,business,draft,remove,result,timeTitles} = scheduleActions(app);
  const submit = () => click('#sheet-submit');
  const close = () => click('#sheet-close');
  const select = (title,...weekdays) => {
    open('apply');
    chooseTemplate(title);
    days(...weekdays);
    business();
  };
  save('通学日');
  save('別の保存元');
  select('通学日',2,4);
  submit();
  close();
  select('別の保存元',2);
  submit();
  close();
  click('#tab-home');
  day('2026-12-08');
  const past = text('#time-items');
  for (let i = 0; i < 7; i++) click('#next-day');
  lab('#set-today');
  select('通学日',2);
  set(draft(1,'title'),'英会話');
  set(draft(1,'start'),'09:00');
  set(draft(1,'end'),'09:30');
  remove(2);
  click('#add-row');
  set(draft(2,'category'),'運動','change');
  set(draft(2,'title'),'体操');
  submit();
  result(1,1,1,0);
  close();
  click('#tab-home');
  assert.deepEqual(timeTitles().sort(),['英語','読書','英会話','体操'].sort());
  has(text('#time-items'),'09:00〜09:30');
  click('#next-day');
  click('#next-day');
  assert.ok(timeTitles().includes('英語') && timeTitles().includes('読書'));
  assert.ok(!timeTitles().includes('英会話'));
  day('2026-12-08');
  assert.equal(text('#time-items'),past);
  select('通学日',2);
  assert.equal(find(draft(1,'start')).value,'08:00');
  assert.equal(find(draft(2,'title')).value,'読書');
  app.close();
});

check('自己完結、外部読み込みを禁止するCSP、未使用の外部URLなし', () => {
  assert.match(html,/default-src 'none'/);
  assert.match(html,/form-action 'none'/);
  assert.doesNotMatch(html,/\b(?:fetch|XMLHttpRequest|WebSocket|localStorage|sessionStorage)\b/);
  assert.doesNotMatch(html,/(?:src|href)\s*=\s*['"](?:https?:|\/\/)/);
});

check('ライト・ダークの主要テキスト色コントラスト 4.5:1以上', () => {
  function luminance(color) {
    return [1,3,5].map(offset => parseInt(color.slice(offset,offset+2),16) / 255)
      .map(value => value <= 0.04045 ? value / 12.92 : ((value + 0.055) / 1.055) ** 2.4)
      .reduce((total,value,index) => total + value * [0.2126,0.7152,0.0722][index],0);
  }
  const pairs = [
    ['ink','paper'],['ink','card'],['muted','paper'],['muted','card'],['muted','wash'],['leaf','paper'],
    ['leaf','card'],['leaf','wash'],['button-ink','button'],['red','paper'],['red','card'],['red','error-wash'],
    ['purple','purple-wash'],['dawn','dawn-wash'],['day','day-wash'],['day','paper'],
    ['dusk','dusk-wash'],['night','night-wash'],
    ['#ffffff','#213f4a'],['#ffffff','#274652'],['#b4dfec','#274652']
  ];
  for (const [theme,source] of [...html.matchAll(/:root\s*\{([^}]+)}/g)].entries()) {
    const colors = Object.fromEntries([...source[1].matchAll(/--([\w-]+):\s*#([\da-f]{3,6})/gi)]
      .map(([,name,hex]) => [name,'#' + (hex.length === 3 ? [...hex].map(value => value + value).join('') : hex)]));
    for (const [foreground,background] of pairs) {
      const values = [foreground,background].map(value => luminance(colors[value] ?? value));
      const ratio = (Math.max(...values) + 0.05) / (Math.min(...values) + 0.05);
      assert.ok(ratio >= 4.5,`${theme}/${foreground}/${background}: ${ratio.toFixed(2)}`);
    }
  }
});
check('フォーカス可視、44px指定、Reduce Motionのスタイルを確認', () => {
  assert.match(html,/:focus-visible\s*\{outline:2px/);
  assert.match(html,/min-width:44px; min-height:44px/);
  assert.match(html,/prefers-reduced-motion:reduce/);
});
check('未捕捉例外、console.error、DOMパースエラーが0件', () => {
  assert.deepEqual(issues,[]);
});
console.log(`Total ${passes} PASS (Node ${process.version}, jsdom ${require('jsdom/package.json').version}; no visual rendering)`);
