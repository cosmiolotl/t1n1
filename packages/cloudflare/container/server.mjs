import http from 'node:http';
import { LichessBot } from '../../lichess/src/bot.mjs';
import { loadConfig } from '../../lichess/src/config.mjs';

const PORT = Number(process.env.PORT) || 8080;
const DRAIN_MS = Number(process.env.DRAIN_MS) || 10 * 60_000;
const startedAt = new Date();

const status = { state: 'starting', lastError: null, draining: false };
const log = (level, msg) => {
  console.log(`${level.padEnd(5)} ${msg}`);
  if (level === 'ERROR' || level === 'WARN') status.lastError = { at: new Date().toISOString(), msg };
};

const bot = new LichessBot(loadConfig(), { log });
bot.on('connected', () => (status.state = 'listening'));

const server = http.createServer((req, res) => {
  const body = {
    ...status,
    account: bot.account?.username ?? null,
    engine: bot.engineName ? { name: bot.engineName, bytes: bot.engineBytes } : null,
    startedAt: startedAt.toISOString(),
    games: [...bot.games.values()].map((g) => ({
      id: g.id,
      url: `${bot.config.lichess.url}/${g.id}`,
      color: g.color,
      opponent: g.opponent,
      speed: g.speed,
      ply: g.moves.length,
    })),
  };
  res.writeHead(status.state === 'failed' ? 503 : 200, { 'content-type': 'application/json' });
  res.end(JSON.stringify(body, null, 2));
});
server.listen(PORT, () => log('INFO', `status server on :${PORT}`));

async function exit(code) {
  await bot.stop();
  server.close();
  process.exit(code);
}

let signals = 0;
for (const sig of ['SIGTERM', 'SIGINT']) {
  process.on(sig, () => {
    if (++signals > 1 || bot.games.size + bot.pending.size === 0) {
      log('INFO', `${sig}: shutting down`);
      return exit(0);
    }
    log('INFO', `${sig}: draining ${bot.games.size} game(s), declining new challenges`);
    status.draining = true;
    bot.config.challenges.concurrency = 0;
    const deadline = Date.now() + DRAIN_MS;
    const timer = setInterval(() => {
      if (bot.games.size + bot.pending.size > 0 && Date.now() < deadline) return;
      clearInterval(timer);
      log('INFO', 'drained; shutting down');
      exit(0);
    }, 1_000);
  });
}

bot.start().then(
  () => exit(0),
  (err) => {
    status.state = 'failed';
    log('ERROR', `bot stopped: ${err.message}`);
    exit(1);
  },
);
