import { DatabaseSync } from 'node:sqlite';
import { isAbsolute } from 'node:path';
import { accountDetails, checkPlanWeights } from './plans.js';
import { activeResets, validWeight } from './pace.js';

export function checkConfig(config) {
  const { port, accounts, tailscaleUser, intervalSeconds } = config;
  if (!Number.isInteger(port) || port < 1024 || port > 65535 ||
      !Number.isInteger(intervalSeconds) || intervalSeconds < 300 ||
      intervalSeconds > 86400 || typeof tailscaleUser !== 'string' || !tailscaleUser.trim() ||
      !Array.isArray(accounts) || accounts.length === 0) throw new Error('Invalid settings');
  if (config.planWeights !== undefined) checkPlanWeights(config.planWeights);
  const ids = new Set(), paths = new Set();
  for (const { id, provider, alias, binary, profile, weight } of accounts) {
    if (weight !== undefined && !validWeight(weight)) throw new Error('Invalid account weight');
    if (typeof id !== 'string' || !/^[a-z0-9][a-z0-9-]{0,47}$/.test(id) || ids.has(id) ||
        typeof alias !== 'string' || !alias.trim() || alias.length > 32 ||
        !['claude','codex','antigravity'].includes(provider) ||
        !isAbsolute(binary) || !isAbsolute(profile) || paths.has(provider + profile)) {
      throw new Error('Invalid or duplicate account');
    }
    ids.add(id);
    paths.add(provider + profile);
  }
  return config;
}

export function store(path) {
  const db = new DatabaseSync(path);
  db.exec(`
    PRAGMA journal_mode = WAL;
    PRAGMA busy_timeout = 3000;
    CREATE TABLE IF NOT EXISTS samples (
      account TEXT NOT NULL, stamp INTEGER NOT NULL, windows TEXT NOT NULL, plan TEXT,
      PRIMARY KEY (account, stamp)
    ) WITHOUT ROWID;
    CREATE TABLE IF NOT EXISTS account_weights (
      account TEXT PRIMARY KEY, weight REAL NOT NULL
    ) WITHOUT ROWID;
  `);
  if (!db.prepare('PRAGMA table_info(samples)').all().some(column => column.name === 'plan')) {
    db.exec('ALTER TABLE samples ADD COLUMN plan TEXT');
  }
  const save = db.prepare('INSERT OR REPLACE INTO samples (account, stamp, windows, plan) VALUES (?, ?, ?, ?)');
  const setWeight = db.prepare('INSERT OR REPLACE INTO account_weights VALUES (?, ?)');
  const clearWeight = db.prepare('DELETE FROM account_weights WHERE account = ?');
  const getWeight = db.prepare('SELECT weight FROM account_weights WHERE account = ?');
  const latest = db.prepare('SELECT * FROM samples WHERE account = ? ORDER BY stamp DESC LIMIT 1');
  const history = db.prepare('SELECT * FROM samples WHERE account = ? AND stamp >= ? ORDER BY stamp');
  const prune = db.prepare('DELETE FROM samples WHERE stamp < ?');
  const failures = new Map();
  const iso = stamp => new Date(stamp).toISOString();
  const day = 86_400_000;
  return {
    close: () => db.close(),
    updateWeights(changes) {
      db.exec('BEGIN IMMEDIATE');
      try {
        for (const { id, weight } of changes) {
          if (weight === null) clearWeight.run(id);
          else setWeight.run(id, weight);
        }
        db.exec('COMMIT');
      } catch (error) {
        db.exec('ROLLBACK');
        throw error;
      }
    },
    record(id, windows, stamp, plan = null) {
      // A failure is not a new sample. Preserve the previous successful reading.
      if (!windows?.length) {
        failures.set(id, stamp);
        return;
      }
      save.run(id, stamp, JSON.stringify(windows), plan);
      failures.delete(id);
    },
    prune: now => prune.run(now - 90 * day),
    history(id, days, now) {
      return history.all(id, now - days * day).map(row => ({
        checkedAt: iso(row.stamp), windows: JSON.parse(row.windows),
      }));
    },
    snapshot(config, now) {
      return {
        version: 1, generatedAt: iso(now), intervalSeconds: config.intervalSeconds,
        accounts: config.accounts.map(account => {
          const { id, provider, alias } = account;
          const row = latest.get(id);
          const windows = row ? JSON.parse(row.windows).filter(w =>
            !w.resetsAt || Date.parse(w.resetsAt) > now) : [];
          for (const window of windows) {
            if (!window.resetCredits) continue;
            const active = activeResets(window.resetCredits, now);
            if (active) window.resetCredits = active;
            else delete window.resetCredits;
          }
          const expired = row && now - row.stamp > 2 * config.intervalSeconds * 1000;
          const status = !windows.length ? 'unavailable'
            : expired || failures.get(id) >= row.stamp ? 'stale' : 'ok';
          const details = accountDetails(config, account, row?.plan, getWeight.get(id)?.weight);
          return {id, provider, alias, ...details, status, checkedAt: row ? iso(row.stamp) : null, windows};
        }),
      };
    },
  };
}

export async function refresh(config, db, read, clock = Date.now) {
  for (const account of config.accounts) {
    let sample;
    try { sample = await read(account); }
    catch { /* Provider errors may contain secrets. Report only the local account ID. */ }
    const windows = sample?.windows ?? [];
    if (!windows.length) console.warn('No quota available', account.id);
    db.record(account.id, windows, clock(), sample?.plan);
  }
  db.prune(clock());
}
