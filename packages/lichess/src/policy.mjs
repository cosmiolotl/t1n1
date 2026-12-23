const T1N1_HARD_DIV = 16; // TM_HARD_DIV in packages/engine/src/params.h: hard limit = clock / 16
const DAY_MS = 86_400_000; // clocks this long are correspondence/unlimited
const FEN = /^([1-8pnbrqkPNBRQK]+\/){7}[1-8pnbrqkPNBRQK]+ [wb] (-|[KQkq]{1,4}) (-|[a-h][36])( \d+ \d+)?$/;

export const isActive = (status) => status === 'created' || status === 'started';
export const parseMoves = (moves) => (moves ? moves.split(' ').filter(Boolean) : []);
export const isStandardFen = (fen) => FEN.test(fen?.trim() ?? '');

export const sideToMove = (fen, ply) => ((fen.split(' ')[1] === 'b') === (ply % 2 === 0) ? 'black' : 'white');

export function evaluateChallenge(ch, { challenges: c }, { botId, activeGames }) {
  const from = ch.challenger?.id ?? '';
  const decline = (reason, detail) => ({ action: 'decline', reason, detail });

  if (from === botId || (ch.destUser && ch.destUser.id !== botId)) return { action: 'ignore', detail: 'not addressed to us' };
  if (activeGames >= c.concurrency) return decline('later', `busy (${activeGames}/${c.concurrency} games)`);
  if (c.blockUsers.includes(from) || (c.allowUsers.length && !c.allowUsers.includes(from))) {
    return decline('generic', `${from} is not allowed`);
  }

  const isBot = ch.challenger?.title === 'BOT';
  if (isBot && !c.bots) return decline('noBot', 'not playing bots');
  if (!isBot && !c.humans) return decline('onlyBot', 'not playing humans');

  const variant = ch.variant?.key ?? 'standard';
  if (!c.variants.includes(variant)) return decline(variant === 'standard' ? 'variant' : 'standard', `variant ${variant}`);
  if (variant === 'fromPosition' && !isStandardFen(ch.initialFen)) return decline('variant', 'invalid start position');

  const rated = Boolean(ch.rated);
  if (rated && !c.rated) return decline('casual', 'not playing rated');
  if (!rated && !c.casual) return decline('rated', 'not playing casual');

  if (!c.speeds.includes(ch.speed)) return decline(ch.speed === 'ultraBullet' ? 'tooFast' : 'timeControl', `speed ${ch.speed}`);
  const { type, limit = 0, increment = 0 } = ch.timeControl ?? {};
  if (type === 'clock') {
    const clock = `${limit}+${increment}`;
    if (limit + 40 * increment < c.minInitialSec) return decline('tooFast', `clock ${clock} too fast`);
    if (limit > c.maxInitialSec || increment > c.maxIncrementSec) return decline('tooSlow', `clock ${clock} too slow`);
  }

  return { action: 'accept', detail: `${variant} ${ch.speed} ${rated ? 'rated' : 'casual'}` };
}

export function computeGoParams({ color, ply, state, speed, config: { time } }) {
  const movetime = (ms) => ({ movetime: Math.round(ms), timeoutMs: Math.round(ms) + 10_000 });
  if (time.fixedMoveMs) return movetime(time.fixedMoveMs);

  const white = color === 'white';
  const [mine, theirs] = white ? [state.wtime, state.btime] : [state.btime, state.wtime];
  const inc = (white ? state.winc : state.binc) || 0;
  if (speed === 'correspondence' || !(mine > 0 && mine < DAY_MS)) return movetime(time.correspondenceMoveMs);

  // Keep >= 50 ms so t1n1 stays in clock mode (it falls back to fixed depth on 0).
  const left = Math.max(50, mine - time.overheadMs);
  if (ply <= 1) return movetime(Math.min(time.firstMoveMaxMs, Math.max(100, left / 10 + inc / 2)));
  if (left < 1500 && inc < 1000) return movetime(Math.max(25, Math.min(left / 12 + inc / 2, left / 3)));

  // Cap the clock t1n1 sees so its hard limit (clock / 16) stays within maxMoveMs.
  const cap = Math.max(1000, time.maxMoveMs * T1N1_HARD_DIV);
  const my = Math.round(Math.min(left, cap));
  const opp = Math.round(Math.max(50, Math.min(theirs || my, cap)));
  const winc = Math.min(state.winc || 0, time.maxMoveMs);
  const binc = Math.min(state.binc || 0, time.maxMoveMs);
  return {
    wtime: white ? my : opp,
    btime: white ? opp : my,
    winc,
    binc,
    timeoutMs: Math.ceil(my / T1N1_HARD_DIV) * 2 + 10_000,
  };
}
