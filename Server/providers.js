import { execFile, spawn } from 'node:child_process';
import { createInterface } from 'node:readline';
import { promisify } from 'node:util';
import { planCode } from './plans.js';
import { query } from '@anthropic-ai/claude-agent-sdk';

const run = promisify(execFile);
const week = 7 * 24 * 60;
const method = 'usage_EXPERIMENTAL_MAY_CHANGE_DO_NOT_RELY_ON_THIS_API_YET';

function windowOf(key, used, reset) {
  if (!Number.isFinite(used) || used < 0 || used > 100) return null;
  const time = typeof reset === 'string' ? Date.parse(reset)
    : Number.isFinite(reset) ? reset * 1000 : NaN;
  return {
    key, durationMinutes: week,
    usedPercent: used, remainingPercent: 100 - used,
    resetsAt: Number.isFinite(time) && time > 0 && time <= 8.64e15
      ? new Date(time).toISOString() : null,
  };
}

export function claudeWindows(data) {
  if (!data?.rate_limits_available) return [];
  const limits = data.rate_limits;
  const general = limits?.seven_day;
  const fable = limits?.model_scoped?.find(w => w?.display_name?.trim().toLowerCase() === 'fable');
  return [
    windowOf('weekly', general?.utilization, general?.resets_at),
    windowOf('fable', fable?.utilization, fable?.resets_at),
  ].filter(Boolean);
}

export function codexWindows(data) {
  const limits = data?.rateLimits;
  const w = [limits?.primary, limits?.secondary].find(w => w?.windowDurationMins === week);
  const weekly = windowOf('weekly', w?.usedPercent, w?.resetsAt);
  if (!weekly) return [];
  const { availableCount, credits } = data?.rateLimitResetCredits ?? {};
  if (Number.isSafeInteger(availableCount) && availableCount > 0) {
    // The provider may return only part of the list. Never persist credit metadata.
    const expirations = [];
    for (const credit of Array.isArray(credits) ? credits : []) {
      if (credit?.status !== 'available') continue;
      const value = credit.expiresAt;
      const time = typeof value === 'string' ? Date.parse(value)
        : Number.isFinite(value) ? value * 1000 : NaN;
      if (Math.abs(time) <= 8.64e15) expirations.push(time);
    }
    weekly.resetCredits = {
      availableCount,
      expirations: expirations.sort((a, b) => a - b).slice(0, availableCount)
        .map(time => new Date(time).toISOString()),
    };
  }
  return [weekly];
}

export function geminiWindows(data) {
  const groups = data?.command?.data?.groups ?? [];
  const w = groups.flatMap(group => group.buckets ?? []).find(b => b.id === 'gemini-weekly');
  if (!Number.isFinite(w?.remaining_fraction)) return [];
  const used = Math.round((1 - w.remaining_fraction) * 1e6) / 1e4;
  return [windowOf('gemini-weekly', used, w.reset_time)].filter(Boolean);
}

export function providerSample(provider, data) {
  switch (provider) {
    case 'claude': return { windows: claudeWindows(data), plan: planCode(provider, data?.subscription_type) };
    case 'codex': return { windows: codexWindows(data), plan: planCode(provider, data?.rateLimits?.planType) };
    case 'antigravity': return { windows: geminiWindows(data), plan: null };
  }
}

// Only the CLI should handle a profile's credentials. Never forward provider API keys,
// gateway overrides, web server secrets or the caller's project configuration.
function environment() {
  const { PATH, LANG, HOME, USER, TMPDIR } = process.env;
  return { PATH, HOME, USER, LANG: LANG || 'C.UTF-8', ...(TMPDIR && { TMPDIR }) };
}

async function readClaude({ binary, profile }, controller) {
  const { signal } = controller;
  async function* idle() {
    // Never submit a user message. The SDK initializes its control channel first.
    if (!signal.aborted) await new Promise(resolve => signal.addEventListener('abort', resolve, { once: true }));
  }
  const session = query({
    prompt: idle(),
    options: {
      pathToClaudeCodeExecutable: binary,
      abortController: controller,
      persistSession: false, settingSources: [],
      settings: { disableAllHooks: true }, tools: [], allowedTools: [],
      mcpServers: {}, strictMcpConfig: true,
      env: {
        ...environment(), CLAUDE_CONFIG_DIR: profile,
        ENABLE_CLAUDEAI_MCP_SERVERS: 'false',
        CLAUDE_CODE_AUTO_CONNECT_IDE: '0',
        CLAUDE_CODE_IDE_SKIP_AUTO_INSTALL: '1',
      },
      stderr: () => {},
    },
  });
  try {
    await session.initializationResult();
    return providerSample('claude', await session[method]({ skipBehaviors: true }));
  } finally {
    controller.abort();
    session.close();
  }
}

async function readCodex({ binary, profile }, { signal }) {
  const child = spawn(binary, ['app-server', '--listen', 'stdio://'], {
    env: { ...environment(), CODEX_HOME: profile }, signal,
    stdio: ['pipe', 'pipe', 'ignore'],
  });
  const reader = createInterface({ input: child.stdout });
  // An unavailable CLI, early exit or timeout closes the stream. Never log the payload.
  child.on('error', () => reader.close());
  child.stdin.on('error', () => reader.close());
  const send = request => child.stdin.write(JSON.stringify(request) + '\n');
  try {
    send({ id: 1, method: 'initialize', params: { clientInfo: { name: 'ritmo', version: '0.1.0' } } });
    for await (const line of reader) {
      const msg = JSON.parse(line);
      if (msg.error) throw new Error('RPC failed');
      if (msg.id === 1) {
        send({ method: 'initialized' });
        send({ id: 2, method: 'account/rateLimits/read' });
      } else if (msg.id === 2) {
        return providerSample('codex', msg.result);
      }
    }
    throw new Error('RPC closed');
  } finally {
    reader.close();
    child.stdin.end();
    child.kill();
  }
}

async function readGemini({ binary, profile }, { signal }) {
  const { stdout } = await run(binary, ['usage', '--json'], {
    env: { ...environment(), HOME: profile }, signal, maxBuffer: 2 * 1024 * 1024,
  });
  return providerSample('antigravity', JSON.parse(stdout));
}

export async function collect(account) {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 30_000);
  try {
    const read = { claude: readClaude, codex: readCodex, antigravity: readGemini }[account.provider];
    return await read(account, controller);
  } finally {
    clearTimeout(timer);
    controller.abort();
  }
}
