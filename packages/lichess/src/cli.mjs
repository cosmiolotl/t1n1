#!/usr/bin/env node
import { parseArgs } from 'node:util';
import { loadConfig } from './config.mjs';
import { LichessBot } from './bot.mjs';

const USAGE = `Usage: t1n1-lichess [--check] [--upgrade] [--challenge <user> [--clock 3+0] [--rated] [--color white|black]]

  (no flags)         accept challenges until Ctrl-C
  --check            verify the engine and BOT account, then exit
  --upgrade          upgrade a zero-game account to BOT before starting
  --challenge <user> challenge <user>, play one game, then exit
`;

async function main() {
  const { values: opts } = parseArgs({
    options: {
      check: { type: 'boolean' },
      upgrade: { type: 'boolean' },
      challenge: { type: 'string' },
      clock: { type: 'string', default: '3+0' },
      rated: { type: 'boolean', default: false },
      color: { type: 'string', default: 'random' },
      help: { type: 'boolean', short: 'h' },
    },
  });
  if (opts.help) return process.stdout.write(USAGE);

  const bot = new LichessBot(loadConfig());
  const { url } = bot.config.lichess;

  if (opts.check) {
    const { account, engine, engineBytes } = await bot.verify({ upgrade: opts.upgrade });
    return console.log(`OK: BOT ${url}/@/${account.username}, engine ${engine} (${engineBytes} bytes)`);
  }

  for (const sig of ['SIGINT', 'SIGTERM']) {
    process.once(sig, () => {
      bot.log('INFO', `${sig}: shutting down`);
      bot.stop();
    });
  }

  if (opts.challenge) {
    const clock = opts.clock.match(/^(\d+(?:\.\d+)?)\+(\d+)$/);
    if (!clock) throw new Error(`--clock must look like 3+0 or 0.5+1 (got "${opts.clock}")`);
    if (!['random', 'white', 'black'].includes(opts.color)) throw new Error('--color must be random, white or black');
    const game = await bot.challenge(opts.challenge, {
      rated: opts.rated,
      clockLimit: Math.round(Number(clock[1]) * 60),
      clockIncrement: Number(clock[2]),
      color: opts.color,
    });
    return console.log(`Finished ${url}/${game.id}: ${game.color} vs ${game.opponent}, ${game.status}${game.winner ? `, ${game.winner} wins` : ''}`);
  }

  await bot.start({ upgrade: opts.upgrade });
}

main().catch((err) => {
  console.error(`Error: ${err.message}`);
  process.exitCode = 1;
});
