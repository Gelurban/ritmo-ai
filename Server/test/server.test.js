import test from 'node:test';
import assert from 'node:assert/strict';
import { once } from 'node:events';
import { checkConfig, refresh, store } from '../state.js';
import { makeServer } from '../http.js';
import { claudeWindows, codexWindows, geminiWindows } from '../providers.js';

const now = Date.now(), reset = new Date(now+7200000).toISOString();
const account = { id:'alpha', provider:'claude', alias:'A', profile:'/private/a', binary:'/bin/claude' };
const config = { accounts:[account], port:18437, intervalSeconds:300, tailscaleUser:'example@test.invalid' };
const usage = { rate_limits_available:true, rate_limits:{
  seven_day:{utilization:28,resets_at:reset},
  model_scoped:[{display_name:'other',utilization:67},{display_name:'Fable',utilization:100,resets_at:reset}],
} };

test('Claude weekly allowance remains separate from an exhausted model', () => {
  const values = claudeWindows(usage);
  assert.deepEqual(values.map(w => [w.key,w.remainingPercent]), [['weekly',72],['fable',0]]);
  assert.deepEqual(claudeWindows({rate_limits_available:false}), []);
  assert.deepEqual(claudeWindows({rate_limits_available:true,rate_limits:{seven_day:{utilization:null}}}), []);
  assert.equal(claudeWindows({rate_limits_available:true,rate_limits:{seven_day:{utilization:0}}}).length,1);
});

test('Select the weekly Codex window by duration, independent of order', () => {
  const w = {usedPercent:4,windowDurationMins:10080,resetsAt:1800000000};
  for (const key of ['primary','secondary']) {
    const [result] = codexWindows({rateLimits:{[key]:w}});
    assert.equal(result.remainingPercent,96);
    assert.equal(Date.parse(result.resetsAt),1800000000000);
  }
  assert.deepEqual(codexWindows({rateLimits:{primary:{...w,windowDurationMins:300}}}), []);
});

test('Only Gemini weekly buckets contribute to Antigravity', () => {
  const buckets = [{id:'3p-weekly',remaining_fraction:1},{id:'gemini-5h',remaining_fraction:0.98},
      {id:'gemini-weekly',remaining_fraction:0.32,reset_time:reset}];
  const windows=geminiWindows({command:{data:{groups:[{buckets}]}}});
  assert.deepEqual(windows.map(w => [w.key,w.remainingPercent]), [['gemini-weekly',32]]);
});

test('Reject duplicate accounts, missing identity and short refresh intervals', () => {
  assert.equal(checkConfig(config),config);
  assert.throws(()=>checkConfig({...config,tailscaleUser:''}));
  assert.throws(()=>checkConfig({...config,intervalSeconds:10}));
  assert.throws(()=>checkConfig({...config,accounts:[account,{...account,id:'beta'}]}));
});

test('Keep the last good sample on failure but never project expired quota', async t => {
  const db = store(':memory:');
  t.after(()=>db.close());
  await refresh(config,db,async()=>claudeWindows(usage),()=>now);
  assert.equal(db.snapshot(config,now).accounts[0].status,'ok');
  db.record('alpha',[],now+60);
  assert.equal(db.snapshot(config,now+60).accounts[0].status,'stale');
  assert.equal(db.snapshot(config,now+7200001).accounts[0].windows.length,0);
  assert.equal(db.history('alpha',7,now+7200001).length,1);
  db.prune(now+91*86400000);
  assert.equal(db.history('alpha',7,now).length,0);
});

test('Expose only allowlisted data and require the Tailscale owner', async t => {
  const db = store(':memory:');
  db.record('alpha',claudeWindows(usage),now);
  const server = makeServer(config,db);
  t.after(()=>{server.close();db.close()});
  server.listen(0,'127.0.0.1');
  await once(server,'listening');
  const get = (path,user,method='GET') => fetch('http://127.0.0.1:' + server.address().port + path,
    { method, headers: user ? {'tailscale-user-login':user} : {} });
  assert.equal((await get('/healthz')).status,200);
  assert.equal((await get('/v1/quotas')).status,403);
  assert.equal((await get('/v1/quotas','guest@test.invalid')).status,403);
  assert.equal((await get('/','guest@test.invalid')).status,403);
  assert.equal((await get('/v1/quotas',config.tailscaleUser,'POST')).status,405);
  const data = await (await get('/v1/quotas',config.tailscaleUser)).json();
  assert.equal(data.accounts.length,1);
  assert.doesNotMatch(JSON.stringify(data), /private|binary|test\.invalid|profile/);
  assert.equal((await get('/v1/history?account=alpha&days=999',config.tailscaleUser)).status,400);
  const h = await get('/v1/history?account=alpha',config.tailscaleUser);
  assert.equal((await h.json()).samples.length,1);
});

test('A newer sample from an authenticated client supersedes a prior failed poll', async t => {
  const { mkdtempSync, rmSync } = await import('node:fs');
  const { join } = await import('node:path');
  const { tmpdir } = await import('node:os');
  const dir = mkdtempSync(join(tmpdir(), 'ritmo-test-'));
  const file = join(dir,'test.sqlite');
  const db = store(file);
  const writer = store(file);
  t.after(() => { db.close(); writer.close(); rmSync(dir, {recursive:true,force:true}); });
  db.record('alpha',[],now);
  writer.record('alpha',claudeWindows(usage),now+1000);
  assert.equal(db.snapshot(config,now+2000).accounts[0].status,'ok');
});

function codexCredits(availableCount, credits) {
  return codexWindows({
    rateLimits: { secondary: { usedPercent: 40, windowDurationMins: 10080, resetsAt: reset } },
    rateLimitResetCredits: { availableCount, credits },
  });
}

test('Codex keeps the authoritative count and only known dates of available credits', () => {
  const values = codexCredits(5, [
    { status: 'available', expiresAt: '2027-01-03T02:00:00+02:00', resetType: 'unknown' },
    { status: 'redeemed', expiresAt: 1 }, { status: 'redeeming', expiresAt: 2 },
    { status: 'unknown', expiresAt: 3 }, { status: 'available', expiresAt: null },
    { status: 'available' }, { status: 'available', expiresAt: 1800000000, resetType: 'codexRateLimits' },
  ]);
  assert.deepEqual(values[0].resetCredits, { availableCount: 5,
    expirations: ['2027-01-03T00:00:00.000Z', new Date(1800000000000).toISOString()].sort() });
  for (const credits of [null, [], [{status:'available', expiresAt:'bad'}], [{status:'redeemed'}]]) {
    assert.deepEqual(codexCredits(2, credits)[0].resetCredits, { availableCount: 2, expirations: [] });
  }
  for (const count of [0, -1, 0.1, '1', Infinity, null]) {
    assert.ok(!('resetCredits' in codexCredits(count, null)[0]));
  }
});

test('A snapshot subtracts expired dates once, retaining undated credits and original history', t => {
  const db = store(':memory:');
  t.after(() => db.close());
  const dates = [now, now + 60_000].map(time => new Date(time).toISOString());
  const credits = dates.map(expiresAt => ({ status: 'available', expiresAt }));
  const snapshot = time => db.snapshot(config, time).accounts[0].windows[0];
  db.record('alpha', codexCredits(3, credits), now);
  assert.deepEqual(snapshot(now).resetCredits, { availableCount: 2, expirations: dates.slice(1) });
  assert.deepEqual(snapshot(now + 60_000).resetCredits, { availableCount: 1, expirations: [] });
  assert.deepEqual(db.history('alpha', 1, now)[0].windows[0].resetCredits.expirations, dates);
  db.record('alpha', codexCredits(2, credits), now + 1);
  assert.ok(!('resetCredits' in snapshot(now + 60_000)));
});

test('Only the credit count and expirations reach storage and the v1 response', async t => {
  const db = store(':memory:');
  const server = makeServer({...config, accounts:[{...account, provider:'codex'}]}, db);
  t.after(() => { server.close(); db.close(); });
  db.record('alpha', codexCredits(1, [{ status: 'available', expiresAt: reset,
    id: 'opaque-id', title: 'private-title', description: 'private-description', grantedAt: 123 }]), now);
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  const response = await fetch('http://127.0.0.1:' + server.address().port + '/v1/quotas',
    { headers: { 'tailscale-user-login': config.tailscaleUser } });
  const result = await response.json();
  assert.equal(result.version, 1);
  for (const sample of [db.history('alpha', 1, now)[0], result.accounts[0]]) {
    assert.deepEqual(sample.windows[0].resetCredits, { availableCount: 1, expirations: [reset] });
    assert.doesNotMatch(JSON.stringify(sample.windows), /"id"|opaque-id|title|description|grantedAt/);
  }
});
