const T1N1_HARD_DIV = 16; // must equal TM_HARD_DIV in packages/engine/src/params.h
const DAY_MS = 86_400_000; // Lichess sends clocks this long for correspondence/unlimited
const FEN = /^([1-8pnbrqkPNBRQK]+\/){7}[1-8pnbrqkPNBRQK]+ [wb] (-|[KQkq]{1,4}) (-|[a-h][36])( \d{1,3} \d{1,4})?$/;
const KING_TAKES_ROOK = { e1h1: 'e1g1', e1a1: 'e1c1', e8h8: 'e8g8', e8a8: 'e8c8' };

export const isActive = (status) => status === 'created' || status === 'started';
export const parseMoves = (moves) => (moves ? moves.split(' ').filter(Boolean) : []);

// ranks(fen)[0] is rank 8.
const ranks = (fen) => fen.split(' ')[0].replace(/\d/g, (n) => '.'.repeat(n)).split('/');

export function isStandardFen(fen) {
  if (!FEN.test(fen ?? '')) return false;
  const board = ranks(fen);
  const [, side, castling, ep] = fen.split(' ');
  if (board.some((rank) => rank.length !== 8) || /p/i.test(board[0] + board[7])) return false;

  // Lichess allows any material, but over 256 moves overflow the engine's move list and crash it.
  const count = (piece) => board.join('').split(piece).length - 1;
  const materialOk = ([p, n, b, r, q, k]) => {
    const promoted = [count(n) - 2, count(b) - 2, count(r) - 2, count(q) - 1].reduce((sum, extra) => sum + Math.max(0, extra), 0);
    return count(k) === 1 && count(p) + promoted <= 8;
  };
  if (!materialOk('PNBRQK') || !materialOk('pnbrqk')) return false;

  const rightOk = (c) => {
    const [king, rook, rank] = c < 'a' ? ['K', 'R', board[7]] : ['k', 'r', board[0]];
    return rank[4] === king && rank[/k/i.test(c) ? 7 : 0] === rook;
  };
  if (castling !== '-' && ![...castling].every(rightOk)) return false;

  if (ep === '-') return true;
  const file = 'abcdefgh'.indexOf(ep[0]);
  const [rank, from, to, pawn] = side === 'w' ? ['6', 1, 3, 'p'] : ['3', 6, 4, 'P'];
  return ep[1] === rank && board[from][file] === '.' && board[(from + to) / 2][file] === '.' && board[to][file] === pawn;
}

// In fromPosition games Lichess sends castling as king takes rook, which t1n1 does not know.
export function uciMoves(fen, moves) {
  const board = fen === 'startpos' ? null : ranks(fen);
  const kings = new Set(['e1', 'e8'].filter((sq) => !board || board[sq === 'e1' ? 7 : 0][4].toLowerCase() === 'k'));
  return moves.map((move) => (kings.delete(move.slice(0, 2)) && KING_TAKES_ROOK[move]) || move);
}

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
  if (variant === 'fromPosition' && !isStandardFen(ch.initialFen)) return decline('variant', 'unsupported start position');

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

  // >= 50 ms: t1n1 falls back to a fixed depth on 0.
  const left = Math.max(50, mine - time.overheadMs);
  if (ply <= 1) return movetime(Math.min(time.firstMoveMaxMs, Math.max(100, left / 10 + inc / 2)));
  if (left < 1500 && inc < 1000) return movetime(Math.max(25, Math.min(left / 12 + inc / 2, left / 3)));

  // t1n1 has no move cap: shrink the clock it sees so its hard limit <= maxMoveMs.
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
