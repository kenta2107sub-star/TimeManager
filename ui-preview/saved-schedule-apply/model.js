// Browser-only review data. Reloading restores the examples.
window.ScheduleDemo = (() => {
  const today = '2026-12-09';
  const initialDay = '2026-12-16';
  const lastDay = '2027-01-15';
  const holidays = new Set(['2027-01-01', '2027-01-11']);
  const dayOfWeek = day => new Date(day + 'T12:00:00Z').getUTCDay();
  const shift = (day, amount) => {
    const date = new Date(day + 'T12:00:00Z');
    date.setUTCDate(date.getUTCDate() + amount);
    return date.toISOString().slice(0, 10);
  };
  const templates = [];
  const operations = [];
  const customRules = [];
  const categoryFixtures = [
    {name:'通院', color:'#bd5369'},
    {name:'学習', color:'#5aa678'},
    {name:'仕事', color:'#6279bd'},
    {name:'生活', color:'#b98439'},
    {name:'朝の支度', color:'#52958f'},
    {name:'運動', color:'#8c6fbb'}
  ];
  const categories = [];
  const history = [{title:'ジョギング', category:'運動'}];
  let lunchRemoved = false;
  let savedSequence = 0;
  const content = (title, start, end, category) => ({ title, start, end, category });
  const study = content('勉強', '09:00', '10:00', '学習');
  const read = content('読書', '09:30', '10:00', '学習');
  const rule = (id, kind, weekdays, item) => ({ id, kind, weekdays, ...item });
  const base = [
    rule('night', 'weekly', [2], content('夜の作業', '23:30', '00:30', '仕事')),
    rule('reading', 'weekly', [3], read),
    rule('shopping', 'weekly', [3], content('買い物', '15:00', '16:00', '生活')),
    rule('clinic', 'single', [], content('通院', '09:00', '09:30', '通院')),
    rule('private', 'private', [], content('家族と昼食', '12:00', '13:00', '私用')),
    rule('morning', 'single', [], content('朝の片付け', '07:00', '07:30', '生活'))
  ];
  function reset() {
    categories.splice(0, categories.length, ...categoryFixtures);
    savedSequence = 0;
    operations.length = 0;
    customRules.length = 0;
    customRules.push({...rule('legacy','weekly',[2,6],content('夕方の読書','18:00','18:30','生活')),business:true,from:today,after:0});
    lunchRemoved = false;
    templates.splice(0, templates.length,
      {id:'study', name:'午前の学習', rows:[{...study}]},
      {id:'work', name:'在宅勤務', rows:[
        content('朝の準備', '08:00', '08:30', '朝の支度'),
        content('集中作業', '09:00', '11:00', '仕事'),
        content('振り返り', '16:30', '17:00', '仕事')
      ]},
      {id:'early', name:'朝の読書と学習', rows:[
        content('読書', '07:00', '07:30', '学習'), {...study}
      ]});
  }
  function startsOn(row, day) {
    if (row.id === 'private' && lunchRemoved) return false;
    if (row.from) {
      return day >= row.from && row.weekdays.includes(dayOfWeek(day)) &&
        (!row.business || (dayOfWeek(day) % 6 !== 0 && !holidays.has(day)));
    }
    if (row.kind === 'weekly') return row.weekdays.includes(dayOfWeek(day));
    return day === (row.id === 'morning' ? today : initialDay);
  }
  function appliesOn(spec, day) {
    if (day < today || day > lastDay) return false;
    if (spec.scope === 'date') return day === spec.day;
    const weekday = dayOfWeek(day);
    return spec.weekdays.includes(weekday) &&
      (!spec.business || (weekday !== 0 && weekday !== 6 && !holidays.has(day)));
  }
  function exact(a, b) {
    const minutes = list => [...new Set(list ?? [])].sort((x,y) => x-y).join(',');
    return a.title === b.title && a.start === b.start && a.end === b.end && a.category === b.category &&
      Boolean(a.isProtectedTime) === Boolean(b.isProtectedTime) &&
      minutes(a.preNotifyMinutesList) === minutes(b.preNotifyMinutesList) &&
      minutes(a.followUpMinutesList) === minutes(b.followUpMinutesList);
  }
  function overlaps(a, b) {
    const end = row => row.end < row.start ? '24:00' : row.end;
    return a.start < end(b) && b.start < end(a);
  }
  function classify(rows, spec, day, operationID) {
    const matched = new Set();
    const add = [], eligible = [], elapsed = [];
    const skippedIndices = [];
    for (const [index, item] of spec.rows.entries()) {
      if (day === today && item.start < '08:00') {
        elapsed.push(item);
        continue;
      }
      eligible.push(item);
      const match = rows.find(row => !matched.has(row.id) && row.kind !== 'private' && exact(row, item));
      if (match) {
        matched.add(match.id);
        skippedIndices.push(index);
      } else {
        add.push({...item, day, id:'applied-' + operationID + '-' + index,
          kind: spec.scope === 'weekly' ? 'weekly' : 'single'});
      }
    }
    const remove = [], kept = [], protectedRows = [];
    for (const row of rows) {
      const protectedRow = row.kind === 'private' || row.started || (spec.scope === 'weekly' && row.kind !== 'weekly');
      const replace = eligible.length > 0 && (spec.mode === 'all' || (spec.mode === 'overlap' && eligible.some(item => overlaps(item, row))));
      if (!matched.has(row.id) && !protectedRow && replace) remove.push(row);
      else {
        kept.push(row);
        if (protectedRow) protectedRows.push(row);
      }
    }
    return {remove, kept, add, skippedIndices, elapsed, protected:protectedRows};
  }
  function occurrences(day) {
    let rows = base.filter(row => startsOn(row, day)).map(row => ({
      ...row, day, moved:row.id === 'reading', started:day === today && row.start <= '08:00'
    }));
    for (let index=0; index<=operations.length; index++) {
      rows.push(...customRules.filter(row => row.after === index && startsOn(row, day)).map(row => ({...row,day})));
      if (index===operations.length) break;
      const spec=operations[index];
      if (!appliesOn(spec, day)) continue;
      const {kept, add} = classify(rows, spec, day, index);
      rows = kept.concat(add.map(row => ({...row, started: day === today && row.start <= '08:00'})));
    }
    return rows;
  }
  function carried(day) {
    return occurrences(shift(day, -1)).filter(row => row.end < row.start && row.end !== '00:00')
      .map(row => ({...row, carry:true}));
  }
  function timeline(day) {
    const sorted = occurrences(day).sort((a,b) => a.start.localeCompare(b.start) || a.title.localeCompare(b.title,'ja'));
    return [...carried(day), ...sorted];
  }
  function categoryReferences(name) {
    const references = [];
    const usesCategory = row => row.category === name && row.kind !== 'private';
    // The replay dates bound single occurrences. Weekly sources can continue beyond those dates.
    const weeklySources = [...base, ...customRules].filter(row => row.kind === 'weekly');
    const hasWeekly = weeklySources.some(usesCategory) ||
      operations.some(op => op.scope === 'weekly' && op.rows.some(usesCategory));
    let hasSchedule = hasWeekly;
    for (let day = today; !hasSchedule && day <= lastDay; day = shift(day, 1)) {
      hasSchedule = occurrences(day).some(usesCategory);
    }
    if (hasSchedule) references.push('残っている時間の予定');
    if (templates.some(template => template.rows.some(usesCategory))) references.push('保存スケジュール');
    if (history.some(usesCategory)) references.push('記録・履歴');
    return references;
  }
  function deleteCategory(name) {
    const index = categories.findIndex(category => category.name === name);
    if (index < 0 || categoryReferences(name).length) return false;
    categories.splice(index, 1);
    return true;
  }
  function preview(spec) {
    const result = {remove:[], add:[], kept:[], protected:[], elapsed:[], skipped:0, exampleDays:[]};
    if (!spec.rows.length) return result;
    const seen = new Set();
    const uniqueKeys = new Set();
    for (let day = today; day <= lastDay; day = shift(day, 1)) {
      if (!appliesOn(spec, day)) continue;
      const part = classify(occurrences(day), spec, day, operations.length);
      result.elapsed.push(...part.elapsed);
      const carry = carried(day);
      part.kept.push(...carry);
      part.protected.push(...carry);
      const weekday = dayOfWeek(day);
      const signature = [weekday, ...['remove','add','kept'].map(key => part[key].map(row => row.id).join(',')),part.skippedIndices].join('|');
      if (seen.has(signature)) continue;
      seen.add(signature);
      result.exampleDays.push(day);
      for (const key of ['remove','add','kept','protected']) {
        for (const row of part[key]) {
          const id = key + ':' + weekday + ':' + row.id + ':' + !!row.carry;
          if (uniqueKeys.has(id)) continue;
          uniqueKeys.add(id);
          result[key].push({...row, day});
        }
      }
      for (const index of part.skippedIndices) {
        const key = 'skipped:' + weekday + ':' + index;
        if (!uniqueKeys.has(key)) {
          result.skipped++;
          uniqueKeys.add(key);
        }
      }
    }
    return result;
  }
  function apply(spec) {
    const plan = preview(spec);
    if (plan.remove.length || plan.add.length) operations.push(structuredClone(spec));
    return plan;
  }
  function save(name, day) {
    const rows = timeline(day).filter(row => row.kind !== 'private' && !row.carry)
      .map(row => ({
        ...content(row.title,row.start,row.end,row.category), isProtectedTime:Boolean(row.isProtectedTime),
        preNotifyMinutesList:[...(row.preNotifyMinutesList ?? [])],
        followUpMinutesList:[...(row.followUpMinutesList ?? [])]
      }));
    if (!name.trim() || !rows.length) throw Error('保存名と予定が必要です');
    const template = {id:'saved-' + ++savedSequence, name:name.trim(), rows};
    templates.push(template);
    return template;
  }
  function registerRule(kind, title, weekdays, business) {
    customRules.push({...rule('rule-' + customRules.length,kind,[...weekdays],content(title,'18:00','18:30','生活')),business,from:today,after:operations.length});
  }
  function removeLunch() { lunchRemoved = true; }
  function legacyRule() { return structuredClone(customRules.find(row => row.id === 'legacy')); }
  function saveLegacy(title, weekdays, business) {
    Object.assign(customRules.find(row => row.id === 'legacy'),{title,weekdays:[...weekdays],business,after:operations.length});
  }
  reset();
  return {today,initialDay,lastDay,templates,timeline,preview,apply,save,reset,registerRule,removeLunch,legacyRule,saveLegacy,
    categories,categoryReferences,deleteCategory};
})();
