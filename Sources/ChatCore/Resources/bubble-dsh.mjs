import { open, unlink } from 'node:fs/promises';
import { watch, constants } from 'node:fs';
import { join } from 'node:path';
import { createRequire } from 'node:module';
import { pathToFileURL } from 'node:url';

// Loaded only in Bubble's dedicated DSH profile, alongside the original ACP server.
// A private, one-slot mailbox keeps ACP's stdin owned by the upstream transport.
export const name = 'bubble-dsh';
export const inject = ['sessions', 'agents', 'permissionPresets', 'credentials', 'tools'];
const bytesLimit = 2_000_000;
const deepSeekRef = 'DEEPSEEK_API_KEY';

// Only the API key reference is shared, not the credential store or login grants.
// Parse with the installed DSH's own reader without mounting its writable store.
export function terminalKeyReader(filename, cliEntry) {
  let parser;
  return async () => {
    try {
      const file = await open(filename, constants.O_RDONLY | constants.O_NOFOLLOW | constants.O_NONBLOCK);
      try {
        const info = await file.stat();
        if (!info.isFile() || info.uid !== process.getuid() || info.mode & 0o077 || info.size > 262144) return undefined;
        parser ??= import(pathToFileURL(createRequire(pathToFileURL(cliEntry)).resolve('@deepseek-ai/dsh-credentials-local')).href);
        const { parseCredentialsDocument, renderFlatLayoutMigration } = await parser;
        const raw = await file.readFile('utf8');
        if (Buffer.byteLength(raw, 'utf8') > 262144) return undefined;
        const doc = parseCredentialsDocument(renderFlatLayoutMigration?.(raw) ?? raw, filename);
        return doc.refs.get(deepSeekRef) || undefined;
      } finally { await file.close(); }
    } catch { return undefined; } // Never surface parser diagnostics, which might contain a secret.
  };
}

function useTerminalKey(ctx, config) {
  if (!config.terminalCredentials || !config.cliEntry) return;
  const read = terminalKeyReader(config.terminalCredentials, config.cliEntry);
  const credentials = ctx.credentials;
  const resolve = credentials.resolve.bind(credentials);
  const describe = credentials.describe.bind(credentials);
  credentials.resolve = async ref => {
    const local = await resolve(ref);
    if (local || ref !== deepSeekRef) return local;
    const value = await read();
    return value ? { value, source: 'file' } : undefined;
  };
  credentials.describe = async ref => {
    const local = await describe(ref);
    if (local.configured || ref !== deepSeekRef || !await read()) return local;
    return { configured: true, source: 'file', writable: false };
  };
}

function write(method, params) {
  process.stdout.write(JSON.stringify({ jsonrpc: '2.0', method, params }) + '\n');
}

export function apply(ctx, config) {
  useTerminalKey(ctx, config);
  if (config.background) ctx.tools.guard(() => 'Background requests cannot execute tools');
  const directory = config.directory;
  const mailbox = join(directory, 'request.json');
  // Emit stage changes only: never duplicate the provider's text or stream tool inputs here.
  if (!config.background) {
    const stages = new WeakMap();
    ctx.on('agent/assistant-stream', ({ agent, frame }) => {
      const session = agent.session;
      if (session.header.origin === 'subagent') return;
      const chunk = frame.type === 'chunk' ? frame.chunk : null;
      const stage = frame.type === 'start' ? 'waiting'
        : chunk?.type === 'reasoning-delta' && chunk.text.trim() ? 'reasoning'
        : chunk?.type === 'text-delta' && chunk.text.trim() ? 'responding' : null;
      if (stage && stages.get(session) !== stage) {
        stages.set(session, stage);
        write('bubble/progress', { sessionId: session.id, stage });
      }
    }, { global: true });
  }
  const phase = new Map();
  ctx.on('agent/status', ({ agent, status }) => phase.set(agent.session.id, status));
  ctx.on('session/event', (session, event) => {
    if (event.type === 'turn/end' && session.header.origin !== 'subagent') {
      write('bubble/turnEnd', { sessionId: session.id, reason: event.data.reason.kind });
    }
  });
  let disposed = false;
  let draining = false;
  let dirty = false;
  async function drain() {
    if (disposed || draining) return;
    draining = true;
    try {
      do {
        dirty = false;
        let file;
        try { file = await open(mailbox, 'r'); } catch (error) { if (error.code === 'ENOENT') continue; throw error; }
        let raw;
        try {
          await unlink(mailbox);
          if ((await file.stat()).size > bytesLimit) throw new Error('request too large');
          raw = await file.readFile();
        } finally { await file.close(); }
        if (disposed) return;
        const request = JSON.parse(raw.toString('utf8'));
        try {
          if (raw.length > bytesLimit) throw new Error('request too large');
          const session = ctx.sessions.get(request.session);
          if (!session || phase.get(request.session) === 'running') throw new Error('session unavailable');
          if (request.method !== 'prepare' && request.method !== 'deliver') throw new Error('unsupported');
          const rows = request.rows;
          if (!Array.isArray(rows) || (request.method === 'deliver' && (rows.length !== 1 || rows[0]?.role !== 'assistant'))) throw new Error('invalid rows');
          if (config.background) {
            if (request.permission !== 'read-only' || request.method !== 'prepare' || rows.length !== 0) throw new Error('invalid background request');
            const agent = ctx.agents.list().find(agent => agent.session.id === request.session);
            if (!agent) throw new Error('background agent unavailable');
            agent.ctx.tools.restrict({ allow: [] });
            if (ctx.tools.getAll(agent).length !== 0) throw new Error('tools remain visible');
          }
          if (request.method === 'prepare' && !(config.background ? ['read-only'] : ['workspace-write', 'danger-full-access']).includes(request.permission)) throw new Error('invalid mode');
          for (const row of rows) {
            if (!['user','assistant'].includes(row.role) || typeof row.text !== 'string' || !row.text.trim() ||
                typeof row.id !== 'string' || !/^[\da-f-]{36}$/i.test(row.id)) throw new Error('invalid row');
          }
          const before = session.deriveMessages();
          const userFacing = messages => messages.filter(m => m.role === 'user' || m.role === 'assistant');
          if (request.method === 'prepare' && userFacing(before).length !== 0) throw new Error('target already has history');
          if (request.method === 'prepare') ctx.permissionPresets.set(session, request.permission);
          // Standalone imported surface entries. Do not submit inbox items, call the model,
          // or re-create tool calls. The original author role remains in model context.
          const boundary = ctx.agents.turnBoundaryOf(session);
          if (boundary.openTurnStartSeq !== null) throw new Error('open turn');
          const turn = boundary.lastTurn;
          const batch = rows.flatMap(row => {
            const content = [{ type: 'text', text: row.text }];
            const surface = { surfaceOp: 'append' };
            if (row.role === 'user') return [['user/message', { id: row.id, role: row.role, content, source: { kind: 'user' } }, surface]];
            // A closed accounting step outside any live turn. No fake tool call, usage,
            // request, or turn-end notification; the agent's live turn counter is unchanged.
            const step = 0;
            return [['step/start', { turn, step }], ['assistant/message', { turn, step, stream: [], message: {
              id: row.id, role: row.role, content, source: { kind: 'model', provider: 'bubble-chat-import', model: 'bubble-chat-import' }
            } }, surface], ['step/end', { turn, step }]];
          });
          if (batch.length) session.append(batch);
          const observed = userFacing(session.deriveMessages()).slice(userFacing(before).length);
          if (observed.length !== rows.length || observed.some((m,i) => m.id !== rows[i].id || m.role !== rows[i].role ||
            m.content.length !== 1 || m.content[0].type !== 'text' || m.content[0].text !== rows[i].text)) throw new Error('history verification failed');
          await ctx.sessions.flush(session);
          const permission = ctx.permissionPresets.current(session);
          if (request.method === 'prepare' && permission !== request.permission) throw new Error('permission verification failed');
          write('bubble/receipt', { id: request.id, ok: true, count: observed.length, permission });
        } catch {
          write('bubble/receipt', { id: request.id, ok: false });
        }
      } while (dirty && !disposed);
    } catch {
      write('bubble/failure', {});
    } finally { draining = false; }
  }
  const watcher = watch(directory, (_event, file) => {
    if (file == null || String(file) === 'request.json') { dirty = true; void drain(); }
  });
  watcher.on('error', () => write('bubble/failure', {}));
  ctx.effect(() => () => { disposed = true; watcher.close(); });
}
