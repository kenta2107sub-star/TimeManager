const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

const html = fs.readFileSync(path.join(__dirname, 'index.html'), 'utf8');
const scripts = [...html.matchAll(/<script(?: id="logic")?>([\s\S]*?)<\/script>/g)];
assert.equal(scripts.length, 2);
const [logic] = scripts.map(([, script]) => new vm.Script(script));
const context = vm.createContext({});
logic.runInContext(context);
const run = expression => vm.runInContext(expression, context);

let passed = 0;
function check(label, test) {
  test();
  passed += 1;
  console.log('PASS ' + label);
}
check('Home retap branches', () => {
  assert.equal(run("homeRetapAction(150,'other','today')"), 'top');
  assert.equal(run("homeRetapAction(150,'today','today')"), 'top');
  assert.equal(run("homeRetapAction(0,'other','today')"), 'today');
  assert.equal(run("homeRetapAction(0,'today','today')"), 'stay');
  assert.ok(!html.includes('今日に戻る'));
});
check('Home date direction and native swipe thresholds', () => {
  assert.equal(run("homeDayDirection('2027-01-31','2027-02-01')"), 1);
  assert.equal(run("homeDayDirection('2027-02-02','2027-02-01')"), -1);
  assert.equal(run("homeDayDirection('2027-02-01','2027-02-01')"), 0);
  assert.equal(run('homeSwipeOffset(-40, 0)'), 1);
  assert.equal(run('homeSwipeOffset(40, 0)'), -1);
  assert.equal(run('homeSwipeOffset(39, 0)'), 0);
  assert.equal(run('homeSwipeOffset(40, 27)'), 0);
});
check('Today-only timeline window follows minute, hour and midnight', () => {
  const windowAt = (day, clock) =>
    run(`JSON.stringify(timelineWindow('${day}', new Date('${clock}'), 7))`);
  assert.equal(windowAt('2027-01-05', '2027-01-05T12:59'), '{"firstHour":11,"nowMinute":779}');
  assert.equal(windowAt('2027-01-05', '2027-01-05T13:00'), '{"firstHour":12,"nowMinute":780}');
  assert.equal(windowAt('2027-01-04', '2027-01-05T12:59'), '{"firstHour":7,"nowMinute":null}');
  assert.equal(windowAt('2027-01-06', '2027-01-05T12:59'), '{"firstHour":7,"nowMinute":null}');
  assert.equal(windowAt('2027-01-05', '2027-01-05T23:59'), '{"firstHour":19,"nowMinute":1439}');
  assert.equal(windowAt('2027-01-06', '2027-01-06T00:00'), '{"firstHour":0,"nowMinute":0}');
});

const start = '2027-01-04T23:50';
const now = run("localTime('2027-01-04T23:49')");
function validate(end, targets = ['YouTube'], begin = start, time = now) {
  context.caseValues = {start:begin, end, targets};
  context.caseNow = time;
  return run('errorsFor(caseValues,caseNow)');
}
check('reject missing app and invalid local date or time', () => {
  assert.ok(validate('2027-01-05T00:05', []).targets);
  assert.ok(validate('').end);
  assert.ok(validate('2027-01-05T00:05', ['YouTube'], '2027-02-31T12:30').start);
  assert.ok(validate('2027-01-05T24:05').end);
});
check('reject past or current start, reversed or equal end', () => {
  assert.ok(validate('2027-01-05T00:05', ['YouTube'], '2027-01-04T23:48').start);
  assert.ok(validate('2027-01-05T00:05', ['YouTube'], '2027-01-04T23:49').start);
  assert.match(validate('2027-01-04T23:49').end, /開始日時より後/);
  assert.match(validate(start).end, /開始日時より後/);
});
check('cross-midnight and 15-minute minimum', () => {
  assert.match(validate('2027-01-05T00:04').end, /15分以上/);
  assert.equal(Object.keys(validate('2027-01-05T00:05')).length, 0);
});
check('seven-day maximum inclusive', () => {
  assert.equal(Object.keys(validate('2027-01-11T23:50')).length, 0);
  assert.match(validate('2027-01-11T23:51').end, /1週間以内/);
});
check('light and dark text palette meets 4.5:1', () => {
  function luminance(hex) {
    const channels = hex.match(/../g).map(pair => parseInt(pair,16)/255)
      .map(value => value <= .04045 ? value/.04045 : ((value+.055)/1.055)**2.4);
    return channels[0]*.2126 + channels[1]*.7152 + channels[2]*.0722;
  }
  const pairs = [['ink','paper'],['ink','card'],['muted','paper'],['muted','card'],['leaf','paper'],
    ['leaf','card'],['leaf','wash'],['red','paper'],['red','card'],['blue','paper'],
    ['violet','violet-wash'],['button-ink','button'],['ink','wash'],['muted','wash'],['red','wash']];
  let minimum = Infinity;
  for (const [index, [, declarations]] of [...html.matchAll(/:root\s*\{([^}]+)\}/g)].entries()) {
    const colors = Object.fromEntries([...declarations.matchAll(/--([a-z-]+):#([\da-f]+)/gi)]
      .map(([, key, hex]) => [key, hex.length === 3 ? [...hex].map(x => x+x).join('') : hex]));
    for (const [foreground, background] of pairs) {
      const values = [luminance(colors[foreground]), luminance(colors[background])].sort((a,b) => b-a);
      const ratio = (values[0]+.05)/(values[1]+.05);
      assert.ok(ratio >= 4.5, `${index}: ${foreground}/${background} = ${ratio.toFixed(2)}`);
      minimum = Math.min(minimum, ratio);
    }
    const whiteOnSky = 1.05/(luminance(colors.sky)+.05);
    assert.ok(whiteOnSky >= 4.5);
    minimum = Math.min(minimum, whiteOnSky);
  }
  console.log('Minimum checked contrast ' + minimum.toFixed(2) + ':1');
});
console.log(passed + ' checks completed');
