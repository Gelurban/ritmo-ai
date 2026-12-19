import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { pace, remainingTarget, summarize, reading, percent, renewalHistory } from '../pace.js';

test('Each account contributes equally with its own time to reset', () => {
  const hour = 3600000;
  const now = 1700000000000;
  const week = 7 * 24 * 60;
  const summary = summarize([
    {left:20, target: remainingTarget(now + 42*hour, week, now)},
    {left:54, target: remainingTarget(now + 126*hour, week, now)},
  ]);
  assert.equal(summary.left, 37);
  assert.equal(summary.target, 50);
  assert.equal(summary.tone, 'bad');
  assert.match(summary.message, /−13 pt/);
});

test('Do not round individual percentages before averaging', () => {
  const summary = summarize([{left:22.3,target:39.7},{left:92.5,target:48.2}]);
  assert.equal(summary.left,57.4);
  assert.equal(summary.target,43.95);
  assert.equal(summary.tone,'good');
  assert.match(summary.message,/\+13 pt/);
});

test('A group can be on pace with one subscription exhausted', () => {
  const summary = summarize([{left:0,target:40},{left:86,target:48}]);
  assert.equal(summary.message,'A ritmo · −1 pt');
  assert.equal(summarize([{left:0,target:40},{left:0,target:48}]).tone,'empty');
  for (const gap of [-5,0,5]) assert.equal(pace(50+gap,50).tone,'');
  assert.equal(pace(44.9,50).tone,'bad');
  assert.equal(pace(55.1,50).tone,'good');
});

test('Never mix partial or stale readings into the group pace', () => {
  const fresh = {left:62, target:45};
  assert.equal(summarize([]), null);
  assert.equal(summarize([fresh, {}]), null);
  assert.equal(summarize([fresh, {...fresh, stale:true}]), null);
  assert.deepEqual(summarize([fresh,{left:20,target:null}]), {left:41,target:null});
  assert.equal(remainingTarget(NaN,10080,0), null);
  assert.equal(remainingTarget(50,10080,51), null);
  assert.equal(remainingTarget(100,0,50), null);
});


const fixture = JSON.parse(readFileSync(new URL('../../Fixtures/pace-parity.json', import.meta.url)));
for (const group of fixture.groups) {
  test('Shared pace fixture · ' + group.name, () => {
    const now = Date.parse(group.now ?? fixture.now);
    const results = [];
    for (const row of group.rows) {
      const key = group.name === 'claudeFable' ? 'fable'
        : group.name === 'antigravityGemini' ? 'gemini-weekly' : 'weekly';
      const resetsAt = row.reset ?? (row.ideal == null ? null
        : new Date(now + row.ideal * 6048000).toISOString());
      const account = {
        id: row.id, weight: row.weight, status: row.status ?? 'ok', checkedAt: new Date(now - (row.age ?? 0) * 1000).toISOString(),
        windows: row.left == null ? [] : [{ key, durationMinutes: 10080, resetsAt,
          remainingPercent: row.left, usedPercent: 100 - row.left }],
      };
      const result = reading(account, key, now, group.intervalSeconds ?? fixture.intervalSeconds);
      assert.equal(result.message.split(' · ')[0], row.state);
      if (row.display) assert.equal(percent(result.left), row.display);
      if (row.idealLabel) assert.equal('Ideal ' + percent(result.target), row.idealLabel);
      if (row.delta) assert.equal(result.message.split(' · ')[1], row.delta);
      if (row.prediction) assert.ok(result.message.endsWith(row.prediction));
      if (row.precise) assert.match(result.message, /5,\d+ pt/);
      if (result.stale || result.left == null) {
        assert.equal(result.target, undefined);
        assert.equal(result.message, row.state);
      } else {
        assert.equal(result.target, row.ideal ?? null);
      }
      for (let i = 0; i < (row.count ?? 1); i++) results.push(result);
    }
    const average = summarize(results);
    if (group.partial) assert.equal(average, null);
    if (group.mean != null) {
      assert.equal(average.left, group.mean);
      assert.equal(average.target, group.ideal ?? null);
      if (group.pace) assert.equal(average.message.split(' · ')[0], group.pace);
      if (group.display) assert.equal(percent(average.left), group.display);
    }
  });
}

test('Omitted reset survives only until a newer sample, expiry or removal', () => {
  const now = Date.parse(fixture.now);
  const account = {id: 'a', provider: 'claude', checkedAt: fixture.now,
    windows: [{key:'fable', durationMinutes:10080, resetsAt: new Date(now + 60000).toISOString()}]};
  const initial = renewalHistory([account], new Map(), now);
  const missing = {...account, windows: []};
  const history = renewalHistory([missing], initial, now + 60000);
  assert.equal(history.get('a').fable, true);
  assert.equal(reading(missing, 'fable', now + 60000, 300, history).message, 'Esperando renovación');
  assert.equal(reading(missing, 'weekly', now + 60000, 300, history).message, 'Sin lectura');
  assert.equal(reading(missing, 'fable', now + 86400001, 300, history).message, 'Sin lectura');
  const next = {...missing, checkedAt: new Date(now + 61000).toISOString()};
  const newer = renewalHistory([next], history, now + 61000);
  assert.equal(reading(next, 'fable', now + 61000, 300, newer).message, 'Sin lectura');
  assert.equal(renewalHistory([], history, now + 61000).size, 0);
});

test('Display ties survive floating point noise in points', () => {
  assert.equal(percent(0.285 * 100), '29%');
  assert.equal(percent(0.145 * 100), '15%');
  assert.equal(pace((0.445 - 0.5) * 100, 0).delta, '−6 pt');
});

test('Dashboard labels count down to the next active expiration even between polls', () => {
  const now = Date.parse(fixture.now), hour = 3600000;
  const badge = (count, ...hours) => {
    const resetCredits = { availableCount: count, expirations: hours.map(h => new Date(now + h * hour).toISOString()) };
    const window = { key: 'weekly', remainingPercent: 0, resetCredits };
    return reading({ status: 'ok', checkedAt: fixture.now, windows: [window] }, 'weekly', now, 300).badge;
  };
  assert.deepEqual(badge(1, 54), { label: '1 reinicio guardado · caduca en 2d 6h', next: now + 54 * hour, urgent: false });
  assert.deepEqual(badge(3, 0, 18.5), { label: '2 reinicios guardados · próximo en 18h 30min', next: now + 18.5 * hour, urgent: true });
  assert.equal(badge(1, 48).urgent, true);
  assert.deepEqual(badge(2), { label: '2 reinicios guardados', next: null, urgent: false });
  assert.equal(badge(1, 0), undefined);
});
