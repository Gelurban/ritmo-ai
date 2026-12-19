// Each account's white mark is tied to its own reset, even inside a group.
export function remainingTarget(reset, durationMinutes, now) {
  if (!Number.isFinite(reset) || reset <= now ||
      !Number.isFinite(durationMinutes) || durationMinutes <= 0) return null;
  return Math.min(100, 100 * (reset - now) / (durationMinutes * 60000));
}

export function pace(left, target) {
  const gap = left - target;
  const tone = gap > 5 ? 'good' : gap < -5 ? 'bad' : '';
  const points = Math.round(Math.abs(gap));
  const delta = points ? (gap > 0 ? '+' : '−') + points + ' pt' : '0 pt';
  return { tone, delta };
}

export function summarize(readings) {
  if (!readings.length || readings.some(r => r.stale || !Number.isFinite(r.left))) return null;

  // Use the same accounts and weights for both means. Round only when displaying.
  const mean = key => readings.reduce((sum, r) => sum + r[key], 0) / readings.length;
  const left = mean('left');
  if (readings.some(r => !Number.isFinite(r.target))) return { left, target: null };

  const target = mean('target');
  const { tone, delta } = pace(left, target);
  if (left === 0) return { left, target, tone: 'empty', message: 'Cuota agotada' };
  const message = tone === 'good' ? delta + ' de margen'
    : tone === 'bad' ? delta + ' · Gasto alto' : 'A ritmo · ' + delta;
  return { left, target, tone, message };
}
