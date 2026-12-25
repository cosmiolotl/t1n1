import { EventEmitter } from 'node:events';
import { statSync } from 'node:fs';
import { setTimeout as sleep } from 'node:timers/promises';
import { LichessClient } from './client.mjs';
import { computeGoParams, evaluateChallenge, isActive, isStandardFen, parseMoves, sideToMove, uciMoves } from './policy.mjs';
import { Engine } from './uci.mjs';

const RECONNECT_MIN_MS = 1_000;
const RECONNECT_MAX_MS = 60_000;
const ACCEPT_TIMEOUT_MS = 30_000;
const FATAL_STATUS = new Set([400, 401, 403, 404]);
const QR_LIMIT = 2953;

const defaultLog = (level, msg) => console.log(`${new Date().toISOString().slice(11, 19)} ${level.padEnd(5)} ${msg}`);

async function keepStreaming(open, signal, log, label) {
  let backoff = RECONNECT_MIN_MS;
  while (!signal.aborted) {
    let delay = backoff;
    try {
      await open(() => (backoff = delay = RECONNECT_MIN_MS));
      if (signal.aborted) return;
      log('WARN', `${label} closed; reconnecting in ${delay} ms`);
    } catch (err) {
      if (signal.aborted) return;
      if (FATAL_STATUS.has(err.status)) throw err;
      delay = err.retryAfterMs ?? backoff;
      log('WARN', `${label} error: ${err.message}; reconnecting in ${delay} ms`);
    }
    await sleep(delay, undefined, { signal }).catch(() => {});
    backoff = Math.min(backoff * 2, RECONNECT_MAX_MS);
  }
}

class Game {
  constructor(bot, id) {
    this.bot = bot;
    this.id = id;
    this.ctrl = new AbortController();
    this.search = null;
    this.engine = null;
    this.said = new Set();
    this.lastPly = -1;
    this.color = this.opponent = this.speed = this.status = this.winner = null;
    this.initialFen = 'startpos';
    this.moves = [];
  }

  log(level, msg) {
    this.bot.log(level, `[${this.id}] ${msg}`);
  }

  async run() {
    const { client } = this.bot;
    const signal = this.ctrl.signal;
    try {
      await keepStreaming(
        (onOpen) => client.streamGame(this.id, { signal, onOpen, onEvent: (evt) => this.onEvent(evt) }),
        signal,
        (level, msg) => this.log(level, msg),
        'game stream',
      );
    } catch (err) {
      this.log('ERROR', err.message);
    } finally {
      this.stop();
      await this.engine?.quit();
    }
  }

  onEvent(evt) {
    if (evt.type === 'gameFull') {
      this.color = evt.white?.id === this.bot.id ? 'white' : evt.black?.id === this.bot.id ? 'black' : null;
      if (!this.color) {
        this.log('ERROR', `${this.bot.id} is not playing in this game`);
        return this.stop();
      }
      const opp = this.color === 'white' ? evt.black : evt.white;
      this.opponent = opp?.name ?? (opp?.aiLevel ? `Stockfish level ${opp.aiLevel}` : 'opponent');
      this.initialFen = evt.initialFen ?? 'startpos';
      if (this.initialFen !== 'startpos' && !isStandardFen(this.initialFen)) {
        this.log('ERROR', 'unsupported start position');
        return this.stop();
      }
      this.speed = evt.speed;
      this.log('INFO', `playing ${this.color} vs ${this.opponent} (${evt.variant?.key}, ${evt.speed}, ${evt.rated ? 'rated' : 'casual'})`);
      if (parseMoves(evt.state.moves).length < 2 && isActive(evt.state.status)) this.greet('greeting', 'spectatorGreeting');
      this.onState(evt.state);
    } else if (evt.type === 'gameState') {
      this.onState(evt);
    } else if (evt.type === 'chatLine') {
      const fromSelf = evt.username?.toLowerCase() === this.bot.id;
      if (!fromSelf && /^!(info|size|help)$/i.test(evt.text?.trim())) this.say('info', evt.room === 'spectator' ? 'spectator' : 'player');
    }
  }

  onState(state) {
    if (this.ctrl.signal.aborted) return;
    const moves = parseMoves(state.moves);
    this.moves = moves;
    if (!isActive(state.status)) return this.finish(state.status, state.winner);

    const { client, config } = this.bot;
    if (config.declineDraws && state[this.color === 'white' ? 'bdraw' : 'wdraw']) client.draw(this.id, false).catch(() => {});

    const ply = moves.length;
    if (sideToMove(this.initialFen, ply) !== this.color || ply === this.lastPly) return;
    this.lastPly = ply;

    // Not awaited: the stream must keep delivering aborts and resigns.
    this.search?.abort();
    const search = (this.search = new AbortController());
    this.think(ply, moves, state, search.signal).catch((err) => {
      if (search.signal.aborted || this.ctrl.signal.aborted) return;
      this.lastPly = -1; // forces a retry on the next state update
      this.log('ERROR', `move ${ply} failed: ${err.message}`);
    });
  }

  async think(ply, moves, state, signal) {
    const { client, config } = this.bot;
    if (!this.engine?.alive) {
      this.engine = new Engine(config.engine.path, config.engine.args);
      await this.engine.start();
    }
    this.engine.position(this.initialFen, uciMoves(this.initialFen, moves));
    const limits = computeGoParams({ color: this.color, ply, state, speed: this.speed, config });
    const { move, ms } = await this.engine.go(limits, signal);
    if (!/^[a-h][1-8][a-h][1-8][qrbn]?$/.test(move)) return this.log('WARN', `engine returned "${move}" at ply ${ply}`);
    this.log('INFO', `ply ${ply}: ${move} (${ms} ms)`);
    await client.move(this.id, move, this.ctrl.signal);
  }

  say(kind, room) {
    const { chat } = this.bot.config;
    const bytes = this.bot.engineBytes.toLocaleString('en-US');
    const text = {
      greeting: chat.greeting,
      goodbye: chat.goodbye,
      spectatorGreeting: chat.spectatorGreeting,
      spectatorGoodbye: chat.spectatorGoodbye,
      info: chat.info && [
        this.bot.engineBytes <= QR_LIMIT
          ? `T1N1 is a x86-64 UCI chess engine (${bytes} bytes) compressed to fit inside a single Version 40-L QR code (<= 2,953 bytes).`
          : 'T1N1 is a x86-64 UCI chess engine compressed to fit inside a single Version 40-L QR code (<= 2,953 bytes).',
        this.bot.engineBytes > QR_LIMIT && `This build contains a patch that adds support for the position fen UCI command and is ${bytes} bytes.`,
      ],
    }[kind];
    if (!text || this.said.has(kind)) return;
    this.said.add(kind);
    this.chat(room, [text].flat().filter(Boolean));
  }

  async chat(room, lines) {
    try {
      for (const line of lines) await this.bot.client.chat(this.id, room, line);
    } catch (err) {
      this.log('WARN', `chat failed: ${err.message}`);
    }
  }

  greet(player, spectator) {
    this.say(player, 'player');
    this.say(spectator, 'spectator');
  }

  finish(status, winner) {
    if (this.ctrl.signal.aborted) return;
    this.status = status ?? 'finished';
    this.winner = winner ?? null;
    this.log('INFO', `game over: ${this.status}${this.winner ? `, ${this.winner} wins` : ''}`);
    if (status !== 'aborted' && status !== 'noStart') this.greet('goodbye', 'spectatorGoodbye');
    this.stop();
  }

  stop() {
    this.search?.abort();
    this.engine?.kill();
    this.ctrl.abort();
  }
}

export class LichessBot extends EventEmitter {
  constructor(config, { log = defaultLog } = {}) {
    super();
    this.config = config;
    this.log = log;
    this.client = new LichessClient(config.lichess);
    this.games = new Map();
    this.pending = new Set();
    this.ctrl = null;
    this.outgoingOnly = false;
  }

  async verify({ upgrade = false } = {}) {
    const { engine, lichess, challenges } = this.config;
    this.engineBytes = statSync(engine.path).size;
    const probe = new Engine(engine.path, engine.args);
    try {
      await probe.start();
      if (challenges.variants.includes('fromPosition')) {
        // The shipped t1n1 ignores the FEN and plays from the initial position, where h1 cannot move.
        probe.position('k7/8/8/8/8/8/8/7K w - - 0 1', []);
        if (!(await probe.go({ depth: 1 })).move.startsWith('h1')) {
          this.log('WARN', `${engine.path} cannot read a FEN: declining fromPosition`);
          challenges.variants = challenges.variants.filter((v) => v !== 'fromPosition');
        }
      }
    } catch (err) {
      throw new Error(`engine ${engine.path} failed to start: ${err.message}`);
    } finally {
      await probe.quit();
    }
    this.engineName = probe.name;

    let account = await this.client.account();
    if (account.id !== lichess.account.toLowerCase()) {
      throw new Error(`token belongs to "${account.username}", but config.yaml expects "${lichess.account}"`);
    }
    if (account.title !== 'BOT' && upgrade) {
      this.log('INFO', `upgrading ${account.username} to a BOT account`);
      await this.client.upgrade();
      account = await this.client.account();
    }
    if (account.title !== 'BOT') {
      throw new Error(`${account.username} is not a BOT account; run with --upgrade (requires zero games played)`);
    }
    this.account = account;
    this.id = account.id;
    return { account, engine: this.engineName, engineBytes: this.engineBytes };
  }

  async start({ upgrade = false } = {}) {
    if (this.ctrl) throw new Error('bot is already running');
    this.ctrl = new AbortController();
    const { signal } = this.ctrl;
    await this.verify({ upgrade }).catch((err) => {
      this.ctrl = null;
      throw err;
    });
    const { url } = this.config.lichess;
    this.log('INFO', `connected as ${url}/@/${this.account.username} with ${this.engineName} (${this.engineBytes} bytes)`);
    await keepStreaming(
      (onOpen) =>
        this.client.streamEvents({
          signal,
          onOpen: () => {
            onOpen();
            this.log('INFO', 'listening for challenges');
            this.emit('connected');
          },
          onEvent: (evt) => this.onEvent(evt),
        }),
      signal,
      this.log,
      'event stream',
    );
  }

  async onEvent(evt) {
    const id = evt.challenge?.id ?? evt.game?.gameId ?? evt.game?.id;
    switch (evt.type) {
      case 'challenge':
        return this.onChallenge(evt.challenge);
      case 'challengeCanceled':
      case 'challengeDeclined':
        this.pending.delete(id);
        return this.emit(evt.type, evt.challenge);
      case 'gameStart':
        return this.onGameStart(id);
      case 'gameFinish':
        this.pending.delete(id);
        return this.games.get(id)?.finish(evt.game.status?.name ?? evt.game.status, evt.game.winner);
    }
  }

  async onChallenge(ch) {
    if (this.outgoingOnly) return;
    const decision = evaluateChallenge(ch, this.config, { botId: this.id, activeGames: this.games.size + this.pending.size });
    const from = ch.challenger?.name ?? ch.challenger?.id;
    if (decision.action === 'ignore') return;
    try {
      if (decision.action === 'decline') {
        this.log('INFO', `declining ${ch.id} from ${from}: ${decision.detail}`);
        await this.client.decline(ch.id, decision.reason);
      } else {
        this.log('INFO', `accepting ${ch.id} from ${from}: ${decision.detail}`);
        this.pending.add(ch.id);
        await this.client.accept(ch.id);
      }
    } catch (err) {
      this.pending.delete(ch.id);
      this.log('WARN', `could not ${decision.action} ${ch.id}: ${err.message}`);
    }
  }

  onGameStart(id) {
    this.pending.delete(id);
    if (this.games.has(id)) return;
    const game = new Game(this, id);
    this.games.set(id, game);
    game.done = game.run().finally(() => {
      this.games.delete(id);
      this.emit('gameClosed', game);
    });
  }

  async challenge(user, { rated, clockLimit, clockIncrement, color }) {
    this.outgoingOnly = true;
    const connected = new Promise((resolve) => this.once('connected', resolve));
    const running = this.start().then(() => {
      throw new Error('bot stopped before the game finished');
    });
    try {
      await Promise.race([connected, running]);
      // Older Lichess responses wrap the object as { challenge }.
      const res = await this.client.challenge(user, { rated, clockLimit, clockIncrement, color });
      const id = res.challenge?.id ?? res.id;
      if (!id) throw new Error(`unexpected challenge response: ${JSON.stringify(res).slice(0, 200)}`);
      const { url } = this.config.lichess;
      this.log('INFO', `challenged ${user} (${url}/${id}); waiting for acceptance`);
      const finished = new Promise((resolve, reject) => {
        this.on('gameClosed', (game) => game.id === id && resolve(game));
        const refused = (ch) => ch.id === id && reject(new Error(`challenge ${id} was ${ch.declineReason ? `declined: ${ch.declineReason}` : 'canceled'}`));
        this.on('challengeDeclined', refused).on('challengeCanceled', refused);
        setTimeout(() => {
          if (this.games.has(id) || !this.ctrl) return;
          this.client.cancel(id).catch(() => {});
          reject(new Error(`${user} did not accept within ${ACCEPT_TIMEOUT_MS / 1000} s`));
        }, ACCEPT_TIMEOUT_MS).unref();
      });
      return await Promise.race([finished, running]);
    } finally {
      await this.stop();
      await running.catch(() => {});
    }
  }

  async stop() {
    this.ctrl?.abort();
    for (const game of this.games.values()) game.stop();
    await Promise.allSettled([...this.games.values()].map((game) => game.done));
    this.ctrl = null;
  }
}
