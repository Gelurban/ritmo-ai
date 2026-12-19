// Each account's white mark is tied to its own reset, even inside a group.
export function remainingTarget(reset, durationMinutes, now) {
  if (!Number.isFinite(reset) || reset <= now ||
      !Number.isFinite(durationMinutes) || durationMinutes <= 0) return null;
  const span = durationMinutes * 60000;
  return reset - now > span ? null : 100 * (reset - now) / span;
}

// Round magnitudes only for display, after removing binary noise in percentage points.
function roundedPoints(value) {
  return Math.round(Math.round(value * 1e9) / 1e9);
}

export function pace(left, target) {
  const gap = left - target;
  const limit = 5 + 1e-9;
  const tone = gap > limit ? 'good' : gap < -limit ? 'bad' : '';
  const points = roundedPoints(Math.abs(gap));
  const magnitude = tone && points === 5
    ? Math.abs(gap).toLocaleString('es-ES', { maximumFractionDigits: 10 }) : points;
  const delta = points ? (gap > 0 ? '+' : '−') + magnitude + ' pt' : '0 pt';
  const label = tone === 'good' ? 'Con margen' : tone === 'bad' ? 'Gasto alto' : 'A ritmo';
  return { tone, delta, label };
}

export function validWeight(value) {
  return Number.isFinite(value) && value >= 0.001 && value <= 1_000_000;
}

export function weighted(readings) {
  return readings.length > 1 && readings.every(({ account }) => validWeight(account?.weight));
}

export function summarize(readings) {
  if (!readings.length || readings.some(r => r.stale || !Number.isFinite(r.left))) return null;

  // Use the same accounts and weights for both means. Round only when displaying.
  const useWeights = weighted(readings);
  const weight = r => useWeights ? r.account.weight : 1;
  const total = readings.reduce((sum, r) => sum + weight(r), 0);
  const mean = key => readings.reduce((sum, r) => sum + weight(r) * r[key], 0) / total;
  const left = mean('left');
  const target = readings.every(r => Number.isFinite(r.target)) ? mean('target') : null;
  if (left === 0) return { left, target, tone: 'empty', message: 'Agotada' };
  if (target == null) return { left, target };
  const { tone, delta, label } = pace(left, target);
  return { left, target, tone, message: label + ' · ' + delta };
}

export function duration(ms) {
  const mins = Math.max(0, Math.floor(ms / 60000));
  const hours = Math.floor(mins / 60);
  if (hours >= 24) return Math.floor(hours / 24) + 'd ' + hours % 24 + 'h';
  return hours ? hours + 'h ' + mins % 60 + 'min' : mins + 'min';
}

// Also re-evaluate the last response when the dashboard is offline.
export function activeResets(credits, now) {
  if (!credits) return;
  const expirations = credits.expirations.filter(iso => Date.parse(iso) > now);
  const expired = credits.expirations.length - expirations.length;
  const availableCount = Math.max(0, credits.availableCount - expired);
  if (availableCount) return { availableCount, expirations };
}

export function resetBadge(credits, now) {
  const active = activeResets(credits, now);
  if (!active) return;
  const count = active.availableCount;
  const next = active.expirations.length ? Date.parse(active.expirations[0]) : null;
  let label = count === 1 ? '1 reinicio guardado' : count + ' reinicios guardados';
  if (next != null) {
    const left = next - now;
    label += (count === 1 ? ' · caduca en ' : ' · próximo en ') + (left < 60000 ? '<1min' : duration(left));
  }
  return { label, next, urgent: next != null && next - now <= 48 * 3600000 };
}

export function percent(value) {
  if (value == null) return '—';
  return value > 0 && value < 1 ? '<1%' : roundedPoints(value) + '%';
}

// Only retain renewal evidence for accounts in the most recent response.
export function renewalHistory(accounts, previous, now) {
  const next = new Map();
  for (const account of accounts) {
    const prior = previous.get(account.id);
    const sampled = Date.parse(account.checkedAt);
    const resets = new Map();
    for (const key of ['weekly', 'fable', 'gemini-weekly']) {
      const w = account.windows.find(w => w.key === key);
      const reset = Date.parse(w?.resetsAt);
      const last = prior?.resets.get(key);
      if (w && Number.isFinite(reset) && now - sampled <= 86400000 &&
          reset - now <= w.durationMinutes * 60000) {
        resets.set(key, { reset, sampled });
      } else if (!w && last && !(sampled > last.reset) && now - last.sampled <= 86400000) {
        resets.set(key, last);
      }
    }
    const fable = account.provider === 'claude' &&
      (prior?.fable || account.windows.some(w => w.key === 'fable'));
    next.set(account.id, { resets, fable });
  }
  return next;
}

export function reading(account, key, now, intervalSeconds, history) {
  const w = account.windows.find(w => w.key === key);
  const sampled = Date.parse(account.checkedAt);
  if (!w) {
    const last = history?.get(account.id)?.resets.get(key);
    const expired = last && last.reset <= now && now - last.sampled <= 86400000;
    return { account, message: expired ? 'Esperando renovación' : 'Sin lectura' };
  }
  if (!Number.isFinite(sampled) || now - sampled > 86400000) return { account, message: 'Sin lectura' };
  const reset = Date.parse(w.resetsAt);
  if (reset <= now) return { account, message: 'Esperando renovación' };
  const left = w.remainingPercent;
  const age = now - sampled;
  if (account.status !== 'ok' || age < 0 || age > intervalSeconds * 2000) {
    const message = age < 0 ? 'Lectura futura'
      : ['stale', 'ok'].includes(account.status) ? 'Lectura caducada' : 'No disponible';
    return { account, stale: true, sampled, left, message, badge: resetBadge(w.resetCredits, now) };
  }
  const span = w.durationMinutes * 60000;
  if (reset - now > span) return { account, message: 'Revisar fecha' };
  const exhausted = left === 0;
  const target = remainingTarget(reset, w.durationMinutes, now);
  const r = { account, left, reset, target, badge: resetBadge(w.resetCredits, now) };
  if (exhausted) return { ...r, tone: 'empty', message: 'Agotada' };
  if (target == null) return { ...r, message: 'Sin fecha de reinicio' };
  const { tone, delta, label } = pace(left, target);
  const elapsed = span - (reset - sampled);
  const prefix = label + (tone ? ' · ' + delta : '') + ' · ';
  if (elapsed < 12 * 3600000) return { ...r, tone, message: prefix + 'Inicio de ciclo' };
  const rate = (1 - left / 100) / elapsed;
  const projected = 1 - rate * span;
  const untilEmpty = (left / 100) / rate - age;
  const prediction = projected >= 0 ? 'Sobraría ≈ ' + percent(projected * 100)
    : untilEmpty <= 0 ? 'Podría agotarse pronto' : 'Duraría ≈ ' + duration(untilEmpty);
  return { ...r, tone, message: prefix + prediction };
}
