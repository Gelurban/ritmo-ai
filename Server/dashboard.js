const $ = selector => document.querySelector(selector);
const clock = new Intl.DateTimeFormat('es-ES', { hour: '2-digit', minute: '2-digit' });
const resetClock = new Intl.DateTimeFormat('es-ES', { dateStyle: 'medium', timeStyle: 'short' });
const round = Math.round;
let snapshot, offline = false, loading = false;

function el(tag, name, content) {
  const node = document.createElement(tag);
  node.className = name;
  if (content != null) node.textContent = content;
  return node;
}

function duration(ms) {
  const mins = Math.max(0, Math.floor(ms / 60000));
  const hours = Math.floor(mins / 60);
  if (hours >= 24) return Math.floor(hours / 24) + 'd ' + hours % 24 + 'h';
  return hours ? hours + 'h ' + mins % 60 + 'min' : mins + 'min';
}

function reading(account, key, now) {
  const w = account.windows.find(w => w.key === key);
  if (!w) return { account, message: 'Sin lectura' };
  const reset = Date.parse(w.resetsAt);
  if (reset <= now) return { account, message: 'Esperando renovación' };
  const left = w.remainingPercent;
  const sampled = Date.parse(account.checkedAt);
  const stale = account.status !== 'ok' || now - sampled > snapshot.intervalSeconds * 2000;
  const r = { account, left, reset, stale };
  if (stale) return { ...r, message: 'Última lectura hace ' + duration(now - sampled) };
  if (!Number.isFinite(reset)) return { ...r, message: 'Sin fecha de reinicio' };
  const span = w.durationMinutes * 60000;
  r.target = Math.min(100, 100 * (reset - now) / span);
  const elapsed = span - (reset - sampled);
  const gap = left - r.target;
  const delta = Math.abs(gap) <= 5 ? 'A ritmo' : (gap > 0 ? '+' : '−') + round(Math.abs(gap)) + ' pt';
  r.tone = gap > 5 ? 'good' : gap < -5 ? 'bad' : '';
  if (left === 0) return { ...r, tone: 'empty', message: 'Cuota agotada' };
  if (elapsed < 12 * 3600000) return { ...r, message: delta + ' · Inicio de ciclo' };
  const usedPerMs = w.usedPercent / elapsed;
  const projected = 100 - usedPerMs * span;
  const untilEmpty = left / usedPerMs - (now - sampled);
  r.message = delta + ' · ' + (projected >= 0
    ? 'Sobraría ≈ ' + round(projected) + '%'
    : untilEmpty <= 0 ? 'Podría agotarse pronto' : 'Duraría ≈ ' + duration(untilEmpty));
  return r;
}

function track(r, now) {
  const block = el('div', 'account');
  const bar = el('div', 'track');
  const fill = el('span', 'fill');
  fill.style.setProperty('--fill', (r.left ?? 0) + '%');
  bar.append(fill, el('span', 'tag', r.account.alias), el('strong','',r.left == null ? '—' : round(r.left) + '%'));
  if (r.target != null) {
    const marker = el('span', 'tick');
    marker.style.setProperty('--at', r.target + '%');
    marker.title = 'Ritmo ideal · ' + round(r.target) + '%';
    bar.append(marker);
  }
  if (Number.isFinite(r.reset)) {
    const reset = el('span', 'reset', '↻ ' + duration(r.reset - now));
    reset.title = 'Reinicio · ' + resetClock.format(r.reset);
    bar.append(reset);
  }
  block.append(bar, el('p', r.tone || '', r.message));
  return block;
}

function row(accounts, key, icon, name, now) {
  const list = accounts.map(a => reading(a, key, now));
  const group = el('div', 'row');
  const title = el('div','title');
  const h3 = el('h3','');
  h3.append(el('span','',icon), name);
  const summary = el('div','summary');
  const available = list.filter(r => r.left != null && !r.stale);
  const avg = available.reduce((sum,r) => sum + r.left,0) / available.length;
  const complete = available.length === list.length;
  summary.append(el('b','',complete ? round(avg)+'%' : '—'),
    !complete ? 'Datos parciales' : list.length > 1 ? 'de media' : key === 'gemini-weekly' ? 'Gemini' : 'disponible');
  title.append(h3, summary);
  const tracks = el('div', 'accounts');
  for (const r of list) tracks.append(track(r, now));
  group.append(title, tracks);
  return group;
}

function fitMarks() {
  for (const mark of document.querySelectorAll('.tick')) {
    const bar = mark.parentElement;
    const edge = mark.getBoundingClientRect().left;
    const overlap = edge < bar.querySelector('strong').getBoundingClientRect().right + 3 ||
      edge > (bar.querySelector('.reset')?.getBoundingClientRect().left ?? Infinity) - 4;
    mark.classList.toggle('cut', overlap);
  }
}
function render() {
  const now = Date.now();
  $('#notice').textContent = offline ? 'No se ha podido actualizar. Comprueba la conexión con Tailscale.' : '';
  if (!snapshot) return;
  const times = snapshot.accounts.filter(a=>a.checkedAt).map(a=>Date.parse(a.checkedAt));
  $('#time').textContent = times.length ? 'Última lectura · ' + clock.format(Math.max(...times)) : 'Esperando datos';
  $('#interval').textContent = 'Consultas cada ' + round(snapshot.intervalSeconds / 60) + ' min';
  const sections = [];
  for (const [provider, icon, name] of [['claude','✳','Claude'],['codex','⌘','Codex'],['antigravity','✦','Antigravity']]) {
    const accounts = snapshot.accounts.filter(a=>a.provider===provider);
    if (!accounts.length) continue;
    const section = el('article', provider);
    section.append(row(accounts, provider === 'antigravity' ? 'gemini-weekly' : 'weekly', icon, name, now));
    if (provider === 'claude') section.append(row(accounts, 'fable', '↳', 'Fable', now));
    sections.push(section);
  }
  $('#rows').replaceChildren(...sections);
  fitMarks();
}
async function load() {
  if (loading) return;
  loading = true;
  try {
    const response = await fetch('/v1/quotas', { cache: 'no-store', signal: AbortSignal.timeout(10000) });
    if (!response.ok) throw new Error();
    snapshot = await response.json();
    offline = false;
  } catch { offline = true; }
  finally { loading = false; render(); }
}
$('#refresh').onclick = load;
window.addEventListener('resize', fitMarks);
document.addEventListener('visibilitychange', () => { if (!document.hidden) load(); });
setInterval(() => { if (!document.hidden) load(); }, 60000);
load();
