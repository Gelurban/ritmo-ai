import { readFileSync } from 'node:fs';
import { checkConfig, refresh, store } from './state.js';
import { collect } from './providers.js';
import { makeServer } from './http.js';

process.umask(0o077);
const config = checkConfig(JSON.parse(readFileSync(process.env.RITMO_CONFIG || 'config.json', 'utf8')));
const db = store(process.env.RITMO_DB || 'ritmo.sqlite');
const server = makeServer(config, db);
let timer, stopped = false;
async function cycle() {
  const start = Date.now();
  await refresh(config, db, collect);
  if (!stopped) timer = setTimeout(cycle, Math.max(1000, config.intervalSeconds * 1000 - (Date.now() - start)));
}
server.listen(config.port, process.env.RITMO_BIND || '127.0.0.1', () => {
  console.log('Ritmo ready on port', config.port, 'accounts', config.accounts.length);
  void cycle();
});
for (const name of ['SIGINT', 'SIGTERM']) {
  process.once(name, () => {
    stopped = true;
    clearTimeout(timer);
    server.close(() => process.exit(0));
  });
}
