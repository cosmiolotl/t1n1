import { test, describe } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

import { loadConfig, parseConfig } from '../src/config.mjs';
import { evaluateChallenge, sideToMove, computeGoParams, isStandardFen, uciMoves } from '../src/policy.mjs';
import { Engine, UciError } from '../src/uci.mjs';
import { LichessBot } from '../src/bot.mjs';

const PKG = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const EXAMPLE = path.join(PKG, 'config.example.yaml');
const ENGINE_BIN = path.resolve(PKG, '..', 'engine', 'build', 't1n1');
const quiet = { log: () => {} };

function testConfig(url = 'http://127.0.0.1:1', tweak = () => {}) {
  const cfg = loadConfig(EXAMPLE);
  Object.assign(cfg.lichess, { token: 'lip_test_token', url });
  tweak(cfg);
  return cfg;
}

function pidAlive(pid) {
  try {
    process.kill(pid, 0);
    return true;
  } catch (err) {
    return err.code === 'EPERM';
  }
}

async function waitFor(fn, { timeoutMs = 15_000, stepMs = 20, what = 'condition' } = {}) {
  const deadline = Date.now() + timeoutMs;
  for (;;) {
    const v = await fn();
    if (v) return v;
    if (Date.now() > deadline) throw new Error(`timed out waiting for ${what}`);
    await new Promise((r) => setTimeout(r, stepMs));
  }
}

async function createMockLichess({
  account = { id: 't1n1', username: 'T1N1', title: 'BOT' },
  expectedToken = 'lip_test_token',
} = {}) {
  let currentAccount = { ...account };
  const requests = [];
  const acceptedChallenges = [];
  const declinedChallenges = [];
  const moves = [];
  const chats = [];
  const drawReplies = [];
  let eventStreamCount = 0;

  const eventStreams = new Set();
  const gameStreams = new Map();
  const queuedGameEvents = new Map();
  let onMoveHook = null;

  function sendJson(res, status, obj) {
    const body = JSON.stringify(obj);
    res.writeHead(status, { 'content-type': 'application/json', 'content-length': Buffer.byteLength(body) });
    res.end(body);
  }

  function pushEvent(evt) {
    const line = JSON.stringify(evt) + '\n';
    for (const res of eventStreams) res.write(line);
  }

  function pushGameEvent(gameId, evt) {
    const line = JSON.stringify(evt) + '\n';
    const set = gameStreams.get(gameId);
    if (set && set.size > 0) {
      for (const res of set) res.write(line);
    } else {
      if (!queuedGameEvents.has(gameId)) queuedGameEvents.set(gameId, []);
      queuedGameEvents.get(gameId).push(evt);
    }
  }

  function closeEventStreams() {
    for (const res of [...eventStreams]) {
      res.end();
      eventStreams.delete(res);
    }
  }

  const server = http.createServer(async (req, res) => {
    const url = new URL(req.url, 'http://127.0.0.1');
    const auth = req.headers.authorization;
    if (auth !== `Bearer ${expectedToken}`) {
      return sendJson(res, 401, { error: 'Unauthorized' });
    }

    const chunks = [];
    for await (const c of req) chunks.push(c);
    const bodyText = Buffer.concat(chunks).toString('utf8');
    requests.push({ method: req.method, path: url.pathname, body: bodyText });

    if (req.method === 'GET' && url.pathname === '/api/account') {
      return sendJson(res, 200, currentAccount);
    }

    if (req.method === 'POST' && url.pathname === '/api/bot/account/upgrade') {
      currentAccount = { ...currentAccount, title: 'BOT' };
      return sendJson(res, 200, { ok: true });
    }

    if (req.method === 'GET' && url.pathname === '/api/stream/event') {
      eventStreamCount++;
      res.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-cache' });
      res.write('\n');
      eventStreams.add(res);
      req.on('close', () => eventStreams.delete(res));
      return;
    }

    let m;
    if (req.method === 'POST' && (m = url.pathname.match(/^\/api\/challenge\/([^/]+)\/accept$/))) {
      acceptedChallenges.push(m[1]);
      return sendJson(res, 200, { ok: true });
    }
    if (req.method === 'POST' && (m = url.pathname.match(/^\/api\/challenge\/([^/]+)\/decline$/))) {
      const params = new URLSearchParams(bodyText);
      declinedChallenges.push({ id: m[1], reason: params.get('reason') });
      return sendJson(res, 200, { ok: true });
    }
    if (req.method === 'POST' && (m = url.pathname.match(/^\/api\/challenge\/([^/]+)\/cancel$/))) {
      return sendJson(res, 200, { ok: true });
    }
    if (req.method === 'POST' && (m = url.pathname.match(/^\/api\/challenge\/([^/]+)$/))) {
      const targetUser = m[1];
      const id = 'outg1234';
      sendJson(res, 200, { id, destUser: { id: targetUser.toLowerCase(), name: targetUser } }); // real Lichess shape: unwrapped
      setTimeout(() => {
        pushEvent({ type: 'gameStart', game: { gameId: id } });
        pushGameEvent(id, {
          type: 'gameFull',
          id,
          variant: { key: 'standard' },
          speed: 'blitz',
          rated: true,
          white: { id: 't1n1', name: 'T1N1', title: 'BOT' },
          black: { id: targetUser.toLowerCase(), name: targetUser, title: 'BOT' },
          initialFen: 'startpos',
          clock: { initial: 180_000, increment: 0 },
          state: { type: 'gameState', moves: '', wtime: 180_000, btime: 180_000, winc: 0, binc: 0, status: 'started' },
        });
      }, 20);
      return;
    }

    if (req.method === 'GET' && (m = url.pathname.match(/^\/api\/bot\/game\/stream\/([^/]+)$/))) {
      const gameId = m[1];
      res.writeHead(200, { 'content-type': 'application/x-ndjson', 'cache-control': 'no-cache' });
      res.write('\n');
      if (!gameStreams.has(gameId)) gameStreams.set(gameId, new Set());
      gameStreams.get(gameId).add(res);
      req.on('close', () => gameStreams.get(gameId)?.delete(res));
      const queued = queuedGameEvents.get(gameId);
      if (queued) {
        queuedGameEvents.delete(gameId);
        for (const evt of queued) res.write(JSON.stringify(evt) + '\n');
      }
      return;
    }

    if (req.method === 'POST' && (m = url.pathname.match(/^\/api\/bot\/game\/([^/]+)\/move\/([^/]+)$/))) {
      const entry = { gameId: m[1], move: m[2] };
      moves.push(entry);
      sendJson(res, 200, { ok: true });
      if (onMoveHook) onMoveHook(entry);
      return;
    }

    if (req.method === 'POST' && (m = url.pathname.match(/^\/api\/bot\/game\/([^/]+)\/chat$/))) {
      const params = new URLSearchParams(bodyText);
      chats.push({ gameId: m[1], room: params.get('room'), text: params.get('text') });
      return sendJson(res, 200, { ok: true });
    }

    if (req.method === 'POST' && (m = url.pathname.match(/^\/api\/bot\/game\/([^/]+)\/draw\/(yes|no)$/))) {
      drawReplies.push({ gameId: m[1], accept: m[2] === 'yes' });
      return sendJson(res, 200, { ok: true });
    }

    sendJson(res, 404, { error: 'Not found' });
  });

  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  const { port } = server.address();
  const baseUrl = `http://127.0.0.1:${port}`;

  return {
    baseUrl,
    requests,
    acceptedChallenges,
    declinedChallenges,
    moves,
    chats,
    drawReplies,
    get eventStreamCount() {
      return eventStreamCount;
    },
    setOnMove(fn) {
      onMoveHook = fn;
    },
    pushEvent,
    pushGameEvent,
    closeEventStreams,
    async close() {
      closeEventStreams();
      for (const set of gameStreams.values()) {
        for (const res of set) res.end();
      }
      await new Promise((resolve) => server.close(resolve));
    },
  };
}

describe('config.yaml', () => {
  const example = fs.readFileSync(EXAMPLE, 'utf8');

  test('example config is complete and resolves the engine path next to the file', () => {
    const cfg = loadConfig(EXAMPLE);
    assert.equal(cfg.lichess.account, 'T1N1');
    assert.equal(cfg.engine.path, ENGINE_BIN);
    assert.deepEqual(cfg.challenges.variants, ['standard', 'fromPosition']);
    assert.equal(cfg.time.fixedMoveMs, null);
  });

  test('rejects missing, unknown, and invalid keys', () => {
    assert.throws(() => parseConfig(example.replace(/^ {2}overheadMs:.*$/m, ''), PKG), /missing key time\.overheadMs/);
    assert.throws(() => parseConfig(example.replace(/^declineDraws:.*$/m, ''), PKG), /missing key declineDraws/);
    assert.throws(() => parseConfig(`${example}\nextra: 1\n`, PKG), /unknown key extra/);
    assert.throws(() => parseConfig(example.replace('[standard, fromPosition]', '[atomic]'), PKG), /challenges\.variants must be/);
    assert.throws(() => parseConfig(example.replace('concurrency: 1', 'concurrency: 0'), PKG), /concurrency must be an integer/);
    assert.throws(() => parseConfig(example.replace('greeting: glhf!', 'greeting: 5'), PKG), /greeting must be null or/);
    assert.throws(() => parseConfig('', PKG), /config must be a mapping/);
    assert.throws(() => loadConfig(path.join(PKG, 'nope.yaml')), /not found/);
  });

  test('LICHESS_* environment variables override the lichess section', () => {
    const cfg = parseConfig(example.replace(/^ {2}token:.*$/m, '  token: from-env'), PKG, {
      LICHESS_TOKEN: 'lip_env',
      LICHESS_ACCOUNT: 'Other',
    });
    assert.equal(cfg.lichess.token, 'lip_env');
    assert.equal(cfg.lichess.account, 'Other');
    assert.equal(parseConfig(example, PKG, {}).lichess.token, 'lip_your_token_here');
  });

  test('lowercases user lists and trims the URL', () => {
    const cfg = parseConfig(
      example.replace('allowUsers: []', 'allowUsers: [Alice]').replace('url: https://lichess.org', 'url: https://lichess.org/'),
      PKG,
    );
    assert.deepEqual(cfg.challenges.allowUsers, ['alice']);
    assert.equal(cfg.lichess.url, 'https://lichess.org');
  });
});

describe('policy & time management', () => {
  const cfg = testConfig();
  const ctx = { botId: 't1n1', activeGames: 0 };
  const base = {
    id: 'ch1',
    challenger: { id: 'alice', name: 'Alice', rating: 1800 },
    destUser: { id: 't1n1', name: 'T1N1', title: 'BOT' },
    variant: { key: 'standard' },
    rated: true,
    speed: 'blitz',
    timeControl: { type: 'clock', limit: 180, increment: 2 },
  };
  const decide = (ch, c = cfg, x = ctx) => evaluateChallenge({ ...base, ...ch }, c, x);

  test('evaluateChallenge enforces variant, speed, concurrency, self-origin, and rated/bot policies', () => {
    assert.equal(decide({}).action, 'accept');
    assert.equal(decide({ challenger: { id: 't1n1' }, destUser: { id: 'bob' } }).action, 'ignore');
    assert.deepEqual(
      [decide({}, cfg, { botId: 't1n1', activeGames: 1 })].map((d) => [d.action, d.reason])[0],
      ['decline', 'later'],
    );
    assert.equal(decide({ variant: { key: 'atomic' } }).reason, 'standard');

    const fen = 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1';
    assert.equal(decide({ rated: false, variant: { key: 'fromPosition' }, initialFen: fen }).action, 'accept');
    assert.equal(decide({ rated: false, variant: { key: 'fromPosition' } }).reason, 'variant');

    assert.equal(decide({ speed: 'ultraBullet', timeControl: { type: 'clock', limit: 15, increment: 0 } }).reason, 'tooFast');
    assert.equal(decide({ speed: 'bullet', timeControl: { type: 'clock', limit: 15, increment: 1 } }).action, 'accept');
    assert.equal(decide({ timeControl: { type: 'clock', limit: 180, increment: 90 } }).reason, 'tooSlow');

    const noBots = testConfig(undefined, (c) => (c.challenges.bots = false));
    assert.equal(decide({ challenger: { id: 'otherbot', title: 'BOT' } }, noBots).reason, 'noBot');
    const blocked = testConfig(undefined, (c) => (c.challenges.blockUsers = ['alice']));
    assert.equal(decide({}, blocked).reason, 'generic');
  });

  test('sideToMove handles startpos and Black-to-move custom FENs', () => {
    assert.equal(sideToMove('startpos', 0), 'white');
    assert.equal(sideToMove('startpos', 1), 'black');
    assert.equal(sideToMove('startpos', 2), 'white');

    const blackFen = 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq - 0 1';
    assert.equal(isStandardFen(blackFen), true);
    assert.equal(isStandardFen('not a fen'), false);
    assert.equal(sideToMove(blackFen, 0), 'black');
    assert.equal(sideToMove(blackFen, 1), 'white');
    assert.equal(sideToMove(blackFen, 2), 'black');
  });

  test('computeGoParams protects first moves, low clocks, classical caps, and correspondence', () => {
    const go = (color, ply, state, speed) => computeGoParams({ color, ply, state, speed, config: cfg });
    const { time } = cfg;

    const first = go('white', 0, { wtime: 1_800_000, btime: 1_800_000, winc: 0, binc: 0 }, 'classical');
    assert.ok(first.movetime <= time.firstMoveMaxMs);

    const blitz = go('black', 11, { wtime: 150_000, btime: 120_000, winc: 2000, binc: 2000 }, 'blitz');
    assert.equal(blitz.movetime, undefined);
    assert.equal(blitz.btime, 120_000 - time.overheadMs);
    assert.equal(blitz.wtime, 150_000);
    assert.equal(blitz.binc, 2000);

    const classical = go('white', 10, { wtime: 3_600_000, btime: 3_600_000, winc: 0, binc: 0 }, 'classical');
    assert.equal(classical.wtime, time.maxMoveMs * 8);

    const corr = go('white', 6, { wtime: 2_147_483_647, btime: 2_147_483_647, winc: 0, binc: 0 }, 'correspondence');
    assert.equal(corr.movetime, time.correspondenceMoveMs);

    const scramble = go('white', 50, { wtime: 800, btime: 5000, winc: 0, binc: 0 }, 'bullet');
    assert.ok(scramble.movetime > 0 && scramble.movetime <= 200);

    const fixed = computeGoParams({ color: 'white', ply: 10, state: {}, speed: 'blitz', config: testConfig(undefined, (c) => (c.time.fixedMoveMs = 40)) });
    assert.equal(fixed.movetime, 40);
  });
});

describe('uci wrapper against real compiled t1n1 binary', () => {
  test('starts t1n1, plays a clock search, and kills the process on abort', async () => {
    const eng = await new Engine(ENGINE_BIN).start();
    assert.equal(eng.name, 't1n1');
    eng.position('startpos', ['e2e4', 'e7e5']);
    const res = await eng.go({ wtime: 5000, btime: 5000, winc: 0, binc: 0 });
    assert.match(res.move, /^[a-h][1-8][a-h][1-8][qrbn]?$/);

    const ctrl = new AbortController();
    const pid = eng.proc.pid;
    eng.position('startpos', []);
    setTimeout(() => ctrl.abort(), 40);
    await assert.rejects(eng.go({ movetime: 60_000 }, ctrl.signal), (err) => err instanceof UciError && err.code === 'aborted');
    await waitFor(() => !pidAlive(pid), { timeoutMs: 2000, what: 'aborted t1n1 process exit' });
    assert.equal(eng.alive, false);
  });

  test('a missing engine fails to start with a clear error', async () => {
    await assert.rejects(new Engine('/nonexistent/t1n1').start(), (err) => err instanceof UciError && /ENOENT/.test(err.message));
  });
});

describe('LichessBot end-to-end with real t1n1 binary', () => {
  test('verifies the T1N1 BOT account, rejects mismatched/non-BOT accounts, and supports upgrade', async () => {
    const mock = await createMockLichess({ account: { id: 't1n1', username: 'T1N1', title: 'BOT' } });
    try {
      const info = await new LichessBot(testConfig(mock.baseUrl), quiet).verify();
      assert.equal(info.account.username, 'T1N1');
      assert.equal(info.engine, 't1n1');
      assert.ok(info.engineBytes > 0 && info.engineBytes <= 2953);
    } finally {
      await mock.close();
    }

    const wrongMock = await createMockLichess({ account: { id: 'otherbot', username: 'OtherBot', title: 'BOT' } });
    try {
      await assert.rejects(new LichessBot(testConfig(wrongMock.baseUrl), quiet).verify(), /expects "T1N1"/);
    } finally {
      await wrongMock.close();
    }

    const normalMock = await createMockLichess({ account: { id: 't1n1', username: 'T1N1' } });
    try {
      const bot = new LichessBot(testConfig(normalMock.baseUrl), quiet);
      await assert.rejects(bot.verify(), /not a BOT account/);
      const upgraded = await bot.verify({ upgrade: true });
      assert.equal(upgraded.account.title, 'BOT');
    } finally {
      await normalMock.close();
    }
  });

  test('accepts standard blitz, declines atomic/concurrency, plays moves, handles chat & draw offers', async () => {
    const mock = await createMockLichess();
    const bot = new LichessBot(
      testConfig(mock.baseUrl, (c) => {
        c.time.fixedMoveMs = 40;
        c.declineDraws = true;
      }),
      quiet,
    );
    const challenge = (id, challenger, extra = {}) => ({
      type: 'challenge',
      challenge: {
        id,
        challenger,
        destUser: { id: 't1n1', name: 'T1N1', title: 'BOT' },
        variant: { key: 'standard' },
        rated: false,
        speed: 'blitz',
        timeControl: { type: 'clock', limit: 180, increment: 0 },
        ...extra,
      },
    });

    const loopPromise = bot.start();
    try {
      await waitFor(() => mock.eventStreamCount === 1, { what: 'event stream open' });

      mock.pushEvent(challenge('ch_self', { id: 't1n1', name: 'T1N1', title: 'BOT' }, { destUser: { id: 'human1' } }));
      mock.pushEvent(challenge('ch_atomic', { id: 'human1', name: 'Human1' }, { variant: { key: 'atomic' } }));
      await waitFor(() => mock.declinedChallenges.length === 1, { what: 'atomic decline' });
      assert.deepEqual(mock.declinedChallenges[0], { id: 'ch_atomic', reason: 'standard' });

      mock.pushEvent(challenge('game1234', { id: 'human1', name: 'Human1' }, { rated: true }));
      await waitFor(() => mock.acceptedChallenges.includes('game1234'), { what: 'game1234 accept' });
      mock.pushEvent(challenge('ch_busy', { id: 'human2', name: 'Human2' }));
      await waitFor(() => mock.declinedChallenges.length === 2, { what: 'busy decline' });
      assert.deepEqual(mock.declinedChallenges[1], { id: 'ch_busy', reason: 'later' });

      mock.pushEvent({ type: 'gameStart', game: { gameId: 'game1234' } });
      mock.pushGameEvent('game1234', {
        type: 'gameFull',
        id: 'game1234',
        variant: { key: 'standard' },
        speed: 'blitz',
        rated: true,
        white: { id: 't1n1', name: 'T1N1', title: 'BOT' },
        black: { id: 'human1', name: 'Human1' },
        initialFen: 'startpos',
        clock: { initial: 180_000, increment: 2000 },
        state: { type: 'gameState', moves: '', wtime: 180_000, btime: 180_000, winc: 2000, binc: 2000, status: 'started' },
      });
      await waitFor(() => mock.moves.length === 1, { what: 'ply 0 move' });
      const move1 = mock.moves[0].move;
      assert.match(move1, /^[a-h][1-8][a-h][1-8]$/);

      mock.pushGameEvent('game1234', { type: 'chatLine', room: 'player', username: 'Human1', text: '!info' });
      await waitFor(() => mock.chats.length >= 3, { what: 'greetings + !info chat' });
      assert.deepEqual(mock.chats.slice(0, 2).map((c) => [c.room, c.text]), [['player', 'glhf!'], ['spectator', bot.config.chat.spectatorGreeting]]);
      assert.ok(mock.chats.some((c) => /x86-64/.test(c.text)));

      const movesAfter2 = `${move1} a7a6`;
      const state = { type: 'gameState', wtime: 179_000, btime: 179_000, winc: 2000, binc: 2000, status: 'started' };
      mock.pushGameEvent('game1234', { ...state, moves: movesAfter2, bdraw: true });
      await waitFor(() => mock.moves.length === 2, { what: 'ply 2 move' });
      await waitFor(() => mock.drawReplies.length === 1, { what: 'draw decline' });
      assert.deepEqual(mock.drawReplies[0], { gameId: 'game1234', accept: false });

      mock.pushGameEvent('game1234', { ...state, moves: movesAfter2, wtime: 178_000 });
      await new Promise((r) => setTimeout(r, 120));
      assert.equal(mock.moves.length, 2);

      mock.pushGameEvent('game1234', { ...state, moves: `${movesAfter2} ${mock.moves[1].move}`, status: 'resign', winner: 'white' });
      await waitFor(() => bot.games.size === 0, { what: 'game1234 cleanup' });
      await waitFor(() => mock.chats.some((c) => c.room === 'player' && c.text === 'gg!'), { what: 'goodbye chat' });
      await waitFor(() => mock.chats.some((c) => c.room === 'spectator' && c.text === bot.config.chat.spectatorGoodbye), { what: 'spectator goodbye chat' });
    } finally {
      await bot.stop();
      await loopPromise.catch(() => {});
      await mock.close();
    }
  });

  test('plays fromPosition (Black to move), kills mid-search engine on abort, and reconnects dropped event stream', async () => {
    const mock = await createMockLichess();
    const bot = new LichessBot(
      testConfig(mock.baseUrl, (c) => (c.chat = { greeting: null, goodbye: null, spectatorGreeting: null, spectatorGoodbye: null, info: false })),
      quiet,
    );

    const loopPromise = bot.start();
    try {
      await waitFor(() => mock.eventStreamCount === 1, { what: 'initial stream' });
      mock.closeEventStreams();
      await waitFor(() => mock.eventStreamCount >= 2, { what: 'event stream reconnect' });

      mock.pushEvent({ type: 'gameStart', game: { gameId: 'fp_mate1' } });
      mock.pushGameEvent('fp_mate1', {
        type: 'gameFull',
        id: 'fp_mate1',
        variant: { key: 'fromPosition' },
        speed: 'blitz',
        rated: false,
        white: { id: 'human1', name: 'Human1' },
        black: { id: 't1n1', name: 'T1N1', title: 'BOT' },
        initialFen: '4r1k1/5ppp/8/8/8/8/5PPP/6K1 b - - 0 1',
        clock: { initial: 180_000, increment: 0 },
        state: { type: 'gameState', moves: '', wtime: 180_000, btime: 180_000, winc: 0, binc: 0, status: 'started' },
      });
      await waitFor(() => mock.moves.some((m) => m.gameId === 'fp_mate1'), { what: 'fromPosition mate move' });
      assert.equal(mock.moves.find((m) => m.gameId === 'fp_mate1').move, 'e8e1');
      mock.pushGameEvent('fp_mate1', {
        type: 'gameState',
        moves: 'e8e1',
        wtime: 180_000,
        btime: 179_000,
        winc: 0,
        binc: 0,
        status: 'mate',
        winner: 'black',
      });
      await waitFor(() => bot.games.size === 0, { what: 'fp_mate1 closed' });

      const state = { type: 'gameState', moves: 'e2e4 e7e5', wtime: 1_800_000, btime: 1_800_000, winc: 0, binc: 0 };
      mock.pushEvent({ type: 'gameStart', game: { gameId: 'abort_me' } });
      mock.pushGameEvent('abort_me', {
        type: 'gameFull',
        id: 'abort_me',
        variant: { key: 'standard' },
        speed: 'classical',
        rated: false,
        white: { id: 't1n1', name: 'T1N1', title: 'BOT' },
        black: { id: 'human1', name: 'Human1' },
        initialFen: 'startpos',
        clock: { initial: 1_800_000, increment: 0 },
        state: { ...state, status: 'started' },
      });
      await new Promise((r) => setTimeout(r, 80));
      const t0 = Date.now();
      mock.pushGameEvent('abort_me', { ...state, status: 'aborted' });
      await waitFor(() => bot.games.size === 0, { timeoutMs: 3_000, what: 'abort_me killed cleanly' });
      assert.ok(Date.now() - t0 < 2_500, 'aborted search cleaned up promptly');
      assert.equal(mock.moves.some((m) => m.gameId === 'abort_me'), false);
      assert.equal(mock.chats.length, 0, 'chat disabled by config');
    } finally {
      await bot.stop();
      await loopPromise.catch(() => {});
      await mock.close();
    }
  });

  test('challenge() sends an outgoing challenge, plays, and resolves with the finished game', async () => {
    const mock = await createMockLichess();
    mock.setOnMove(({ gameId, move }) => {
      mock.pushGameEvent(gameId, { type: 'gameState', moves: move, wtime: 179_000, btime: 180_000, winc: 0, binc: 0, status: 'resign', winner: 'white' });
    });
    try {
      const bot = new LichessBot(testConfig(mock.baseUrl, (c) => (c.time.fixedMoveMs = 30)), quiet);
      const game = await bot.challenge('OpponentBot', { rated: true, clockLimit: 180, clockIncrement: 0, color: 'random' });
      assert.equal(game.id, 'outg1234');
      assert.equal(game.opponent, 'OpponentBot');
      assert.equal(game.color, 'white');
      assert.equal(game.status, 'resign');
      assert.equal(game.winner, 'white');
      assert.equal(game.moves.length, 1);
      assert.equal(bot.ctrl, null, 'bot stopped after the game');
    } finally {
      await mock.close();
    }
  });
});

describe('custom start positions with the patched t1n1', () => {
  const LICHESS_BIN = path.join(PKG, 'build', 't1n1-lichess');
  const START = 'rnbqkbnr/pppppppp/8/8/8/8/PPPPPPPP/RNBQKBNR w KQkq - 0 1';
  // Black's only move is e8f7; castling then gives check on the f-file.
  const FORCED = '1R2k3/8/3P4/8/8/7B/8/4K2R b K - 0 1';

  test('isStandardFen accepts playable positions and rejects malformed or unsafe ones', () => {
    const accepted = [
      START,
      FORCED,
      '4k3/8/8/8/8/8/8/4K3 w - -',
      'rnbqkbnr/ppp1pppp/8/3pP3/8/8/PPPP1PPP/RNBQKBNR w KQkq d6 0 3',
      'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR b KQkq e3 0 1',
      'rnbqkbnr/pppppppp/8/8/8/8/QQQQQQQQ/RNBQKBNR w kq - 0 1',
    ];
    for (const fen of accepted) assert.equal(isStandardFen(fen), true, fen);

    const rejected = {
      'missing fields': '4k3/8/8/8/8/8/8/4K3 w',
      'injected command': `${START}\nquit`,
      'seven ranks': '4k3/8/8/8/8/8/4K3 w - - 0 1',
      'short rank': '4k3/7/8/8/8/8/8/4K3 w - - 0 1',
      'long rank': '4k3/8/8/44p/8/8/8/4K3 w - - 0 1',
      'no black king': '8/8/8/8/8/8/8/4K3 w - - 0 1',
      'two white kings': '4k3/8/8/8/8/8/8/K3K3 w - - 0 1',
      'pawn on rank 8': '4k2P/8/8/8/8/8/8/4K3 w - - 0 1',
      'castling without a rook': '4k3/8/8/8/8/8/8/4K3 w K - 0 1',
      'castling with a displaced king': '4k3/8/8/8/8/8/8/R2K3R w KQ - 0 1',
      'en passant without a pawn': '4k3/8/8/8/8/8/8/4K3 w - d6 0 1',
      'en passant for the wrong side': 'rnbqkbnr/pppppppp/8/8/4P3/8/PPPP1PPP/RNBQKBNR w KQkq e3 0 1',
      'nine pawns': '4k3/8/8/8/8/P7/PPPPPPPP/4K3 w - - 0 1',
      '258 moves': 'QQQQQK1k/p4Qpp/Q5QQ/p1Q4Q/Q6Q/p1Q4Q/Q6Q/1QQQQQQQ w - - 0 1',
    };
    for (const [why, fen] of Object.entries(rejected)) assert.equal(isStandardFen(fen), false, why);
  });

  test('uciMoves rewrites only castling', () => {
    const both = 'r3k2r/8/8/8/8/8/8/R3K2R w KQkq - 0 1';
    assert.deepEqual(uciMoves(both, ['e1h1', 'e8a8']), ['e1g1', 'e8c8']);
    assert.deepEqual(uciMoves(both, ['e1a1', 'e8h8']), ['e1c1', 'e8g8']);
    assert.deepEqual(uciMoves(both, ['e1g1', 'e8c8', 'f1e1', 'h8g8', 'e1a1']), ['e1g1', 'e8c8', 'f1e1', 'h8g8', 'e1a1']);
    assert.deepEqual(uciMoves('4k3/8/8/8/8/8/K7/4R3 w - - 0 1', ['e1h1']), ['e1h1']);
    assert.deepEqual(uciMoves('startpos', ['e2e4', 'e7e5']), ['e2e4', 'e7e5']);
  });

  test('T1N1_ENGINE overrides the configured engine', () => {
    const cfg = parseConfig(fs.readFileSync(EXAMPLE, 'utf8'), PKG, { T1N1_ENGINE: '/tmp/engine' });
    assert.equal(cfg.engine.path, '/tmp/engine');
  });

  test('the packed engine plays from a FEN, and the initial FEN equals startpos', async () => {
    const eng = await new Engine(LICHESS_BIN).start();
    const best = async (fen, moves = []) => {
      eng.send('ucinewgame');
      eng.position(fen, moves);
      return (await eng.go({ depth: 7 })).move;
    };
    try {
      assert.equal(await best(FORCED), 'e8f7');
      for (const moves of [[], ['e2e4'], ['e2e4', 'e7e5', 'g1f3', 'b8c6', 'f1c4', 'f8c5', 'e1g1']]) {
        assert.equal(await best(START, moves), await best('startpos', moves));
      }
    } finally {
      await eng.quit();
    }
  });

  test('the engine answers in time when many queens can capture each other', async () => {
    const eng = await new Engine(LICHESS_BIN).start();
    const fen = '2Kbn1N1/P1P3N1/q1P1r2r/Qn1N2B1/1B1rPq2/R2R2bq/1qRqrqP1/2Q2q1k w - - 0 1';
    try {
      eng.position(fen, []);
      const { move } = await eng.go({ movetime: 100, timeoutMs: 5_000 });
      assert.match(move, /^[a-h][1-8][a-h][1-8][qrbn]?$/);
    } finally {
      eng.kill();
    }
  });

  test('declines fromPosition when the engine ignores FENs', async () => {
    const mock = await createMockLichess();
    try {
      const bot = new LichessBot(testConfig(mock.baseUrl, (c) => (c.engine.path = ENGINE_BIN)), quiet);
      await bot.verify();
      assert.deepEqual(bot.config.challenges.variants, ['standard']);
      const patched = new LichessBot(testConfig(mock.baseUrl, (c) => (c.engine.path = LICHESS_BIN)), quiet);
      await patched.verify();
      assert.deepEqual(patched.config.challenges.variants, ['standard', 'fromPosition']);
    } finally {
      await mock.close();
    }
  });

  test('plays a fromPosition game as Black, through castling, and describes itself truthfully', async () => {
    const mock = await createMockLichess();
    const bot = new LichessBot(
      testConfig(mock.baseUrl, (c) => {
        c.engine.path = LICHESS_BIN;
        c.time.fixedMoveMs = 40;
      }),
      quiet,
    );
    const challenge = (id, initialFen) => ({
      type: 'challenge',
      challenge: {
        id,
        challenger: { id: 'human1', name: 'Human1' },
        destUser: { id: 't1n1', name: 'T1N1', title: 'BOT' },
        variant: { key: 'fromPosition' },
        initialFen,
        rated: false,
        speed: 'blitz',
        timeControl: { type: 'clock', limit: 180, increment: 0 },
      },
    });
    const gameFull = (id, initialFen) => ({
      type: 'gameFull',
      id,
      variant: { key: 'fromPosition' },
      speed: 'blitz',
      rated: false,
      white: { id: 'human1', name: 'Human1' },
      black: { id: 't1n1', name: 'T1N1', title: 'BOT' },
      initialFen,
      state,
    });
    const state = { type: 'gameState', moves: '', wtime: 180_000, btime: 180_000, winc: 0, binc: 0, status: 'started' };

    const loopPromise = bot.start();
    try {
      await waitFor(() => mock.eventStreamCount === 1, { what: 'event stream open' });
      mock.pushEvent(challenge('too_many', 'QQQQQK1k/p4Qpp/Q5QQ/p1Q4Q/Q6Q/p1Q4Q/Q6Q/1QQQQQQQ w - - 0 1'));
      await waitFor(() => mock.declinedChallenges.length === 1, { what: 'unsafe position declined' });
      assert.deepEqual(mock.declinedChallenges[0], { id: 'too_many', reason: 'variant' });

      mock.pushEvent(challenge('fen_game', FORCED));
      await waitFor(() => mock.acceptedChallenges.includes('fen_game'), { what: 'fromPosition accept' });
      mock.pushEvent({ type: 'gameStart', game: { gameId: 'fen_game' } });
      mock.pushGameEvent('fen_game', gameFull('fen_game', FORCED));
      await waitFor(() => mock.moves.length === 1, { what: 'first move as Black' });
      assert.equal(mock.moves[0].move, 'e8f7');

      mock.pushGameEvent('fen_game', { ...state, moves: 'e8f7' });
      mock.pushGameEvent('fen_game', { ...state, moves: 'e8f7 e1h1' });
      await waitFor(() => mock.moves.length === 2, { what: 'reply to castling' });
      assert.match(mock.moves[1].move, /^f7g[67]$/, 'the only legal replies to the castling check');

      mock.pushGameEvent('fen_game', { type: 'chatLine', room: 'player', username: 'Human1', text: '!info' });
      await waitFor(() => mock.chats.some((c) => /patch/.test(c.text)), { what: '!info chat' });
      const info = mock.chats.filter((c) => /x86-64|patch/.test(c.text)).map((c) => c.text);
      assert.equal(info.length, 2);
      assert.match(info[0], /QR code/);
      assert.match(info[1], new RegExp(`is ${fs.statSync(LICHESS_BIN).size.toLocaleString('en-US')} bytes`));
      for (const line of info) assert.ok(line.length <= 140, 'Lichess cuts chat lines at 140 characters');

      mock.pushGameEvent('fen_game', { ...state, moves: 'e8f7 e1h1', status: 'resign', winner: 'white' });
      await waitFor(() => bot.games.size === 0, { what: 'fen_game cleanup' });

      const abandoned = new Promise((resolve) => bot.once('gameClosed', resolve));
      mock.pushEvent({ type: 'gameStart', game: { gameId: 'bad_fen' } });
      mock.pushGameEvent('bad_fen', gameFull('bad_fen', '4k3/8/8 b'));
      assert.equal((await abandoned).id, 'bad_fen');
      assert.equal(mock.moves.length, 2);
    } finally {
      await bot.stop();
      await loopPromise.catch(() => {});
      await mock.close();
    }
  });
});
