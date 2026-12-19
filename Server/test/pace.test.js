import test from 'node:test';
import assert from 'node:assert/strict';
import { pace, remainingTarget, summarize } from '../pace.js';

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
