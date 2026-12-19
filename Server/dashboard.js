import { duration, reading, percent, summarize, weighted, renewalHistory } from './pace.js';

const $ = selector => document.querySelector(selector);
const clock = new Intl.DateTimeFormat('es-ES', { hour: '2-digit', minute: '2-digit' });
const resetClock = new Intl.DateTimeFormat('es-ES', { dateStyle: 'medium', timeStyle: 'short' });
let historyByAccount = new Map();
let snapshot, offline = false, loading = false;

function el(tag, name, content) {
  const node = document.createElement(tag);
  node.className = name;
  if (content != null) node.textContent = content;
  return node;
}

function track(r, now) {
  const block = el('div', 'account');
  const bar = el('div', 'track');
  const fill = el('span', 'fill');
  fill.style.setProperty('--fill', (r.left ?? 0) + '%');
  bar.append(fill, el('span', 'tag', r.account.alias), el('strong','',percent(r.left)));
  if (r.target != null) {
    const marker = el('span', 'tick');
    marker.style.setProperty('--at', r.target + '%');
    marker.title = 'Ritmo ideal · ' + percent(r.target);
    bar.append(marker);
  }
  if (r.stale) bar.style.opacity = '0.55';
  if (Number.isFinite(r.reset) && r.target != null) {
    const reset = el('span', 'reset', '↻ ' + duration(r.reset - now));
    reset.title = 'Reinicio · ' + resetClock.format(r.reset);
    bar.append(reset);
  }
  const message = r.stale && Number.isFinite(r.sampled)
    ? r.message + ' · ' + clock.format(r.sampled) : r.message;
  block.append(bar, el('p', r.tone || '', message));
  const { plan, weight, weightSource } = r.account;
  const source = { plan: 'por plan', manual: 'manual', config: 'configurado' }[weightSource];
  const info = [plan, weight != null ? 'Peso ' + weight + '× · ' + source : null].filter(Boolean);
  if (info.length) block.append(el('p', 'plan', info.join(' · ')));
  if (r.badge) {
    const badge = el('p', r.badge.urgent ? 'banked urgent' : 'banked', '↻ ' + r.badge.label);
    if (r.badge.next != null) badge.title = 'Caduca el ' + resetClock.format(r.badge.next);
    block.append(badge);
  }
  return block;
}

function addSummary(title, readings, key) {
  const average = summarize(readings);
  const summary = el('div', 'summary');
  const noFable = key === 'fable' && readings.every(r => !historyByAccount.get(r.account.id)?.fable);
  const meanLabel = weighted(readings) ? 'media ponderada' : 'media simple';
  const label = noFable ? 'sin lectura' : !average ? 'Datos parciales' : readings.length > 1 ? meanLabel
    : key === 'gemini-weekly' ? 'Gemini' : 'disponible';
  const captions = el('span', 'captions', label);
  summary.append(el('b', '', average ? percent(average.left) : '—'), captions);
  title.append(summary);

  if (average && readings.length > 1 && !weighted(readings) && readings.some(r => r.account.weight != null)) {
    title.append(el('p', 'weight-note', 'Faltan pesos por asignar'));
  }

  // A single subscription already shows its own pace in the account bar.
  if (!average || readings.length < 2) return;
  if (average.target == null) {
    title.append(el('p', 'pace-note', average.message ?? 'Ritmo sin calcular'));
    return;
  }
  const ideal = 'Ideal ' + percent(average.target);
  captions.append(el('span', 'ideal', ideal));
  const meter = el('div', 'pace-track');
  meter.style.setProperty('--fill', average.left + '%');
  meter.style.setProperty('--at', average.target + '%');
  meter.setAttribute('aria-hidden', 'true');
  meter.title = 'Cuota media disponible frente al tiempo medio que queda de la semana';
  const status = el('p', 'pace-note ' + average.tone, average.message);
  title.append(meter, status);
}

function row(accounts, key, icon, name, now) {
  const list = accounts.map(a => reading(a, key, now, snapshot.intervalSeconds, historyByAccount));
  const group = el('div', 'row');
  const title = el('div','title');
  const h3 = el('h3','');
  h3.append(el('span','',icon), name);
  title.append(h3);
  addSummary(title, list, key);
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
  $('#notice').classList.remove('saved');
  $('#notice').textContent = offline ? 'No se ha podido actualizar. Comprueba la conexión con Tailscale.' : '';
  $('#edit').disabled = offline || !snapshot?.accounts.length;
  if (!snapshot) return;
  const times = snapshot.accounts.filter(a=>a.checkedAt).map(a=>Date.parse(a.checkedAt));
  $('#time').textContent = times.length ? 'Última lectura · ' + clock.format(Math.max(...times)) : 'Esperando datos';
  $('#interval').textContent = 'Consultas cada ' + duration(snapshot.intervalSeconds * 1000);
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
async function acceptSnapshot(response) {
  if (!response.ok) throw new Error();
  snapshot = await response.json();
  historyByAccount = renewalHistory(snapshot.accounts, historyByAccount, Date.now());
  offline = false;
}

async function load() {
  if (loading || $('#weights').open) return;
  loading = true;
  $('#edit').disabled = true;
  try {
    const response = await fetch('/v1/quotas', { cache: 'no-store', signal: AbortSignal.timeout(10000) });
    await acceptSnapshot(response);
  } catch { offline = true; }
  finally { loading = false; render(); }
}
const dialog = $('#weights');
const form = $('#weight-form');
const names = { claude: 'Claude', codex: 'Codex', antigravity: 'Gemini' };
$('#edit').onclick = () => {
  $('#weight-error').textContent = '';
  $('#fields').replaceChildren(...snapshot.accounts.map(account => {
    const label = el('label', '');
    const title = el('span', '', names[account.provider] + ' · ' + account.alias);
    const plan = account.plan ?? 'Plan sin identificar';
    const preset = account.defaultWeight != null ? ' · Por defecto ' + account.defaultWeight + '×' : '';
    title.append(el('small', '', plan + preset));
    const input = el('input', '');
    Object.assign(input, { type: 'number', min: '0.001', max: '1000000', step: 'any',
      inputMode: 'decimal', placeholder: String(account.defaultWeight ?? 'Sin peso'),
      defaultValue: account.weightSource === 'manual' ? String(account.weight) : '' });
    input.dataset.account = account.id;
    label.append(title, input);
    return label;
  }));
  dialog.showModal();
};
$('#cancel').onclick = () => dialog.close();
dialog.oncancel = event => { if ($('#save').disabled) event.preventDefault(); };
form.onsubmit = async event => {
  event.preventDefault();
  const inputs = [...form.querySelectorAll('input')];
  const changes = inputs.filter(input => input.value !== input.defaultValue)
    .map(input => ({ id: input.dataset.account, weight: input.value === '' ? null : input.valueAsNumber }));
  if (!changes.length) return dialog.close();
  const controls = [...form.elements];
  for (const control of controls) control.disabled = true;
  try {
    const response = await fetch('/v1/weights', { method: 'PUT', signal: AbortSignal.timeout(10000),
      headers: { 'Content-Type': 'application/json', 'X-Ritmo-Action': 'weights' },
      body: JSON.stringify(changes) });
    await acceptSnapshot(response);
    dialog.close();
    render();
    $('#notice').classList.add('saved');
    $('#notice').textContent = 'Pesos guardados.';
  } catch {
    $('#weight-error').textContent = 'No se han podido guardar los pesos. Revisa la conexión e inténtalo de nuevo.';
  } finally {
    for (const control of controls) control.disabled = false;
  }
};
$('#refresh').onclick = load;
window.addEventListener('resize', fitMarks);
document.addEventListener('visibilitychange', () => { if (!document.hidden) load(); });
setInterval(() => { if (!document.hidden) load(); }, 60000);
load();
