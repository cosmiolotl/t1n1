// t1n1 ignores `stop` mid-search, so an aborted or overdue search kills the
// process; the caller starts a fresh one for the next move.

import { spawn } from 'node:child_process';
import path from 'node:path';
import readline from 'node:readline';

export class UciError extends Error {
  constructor(message, code) {
    super(message);
    this.code = code;
  }
}

export class Engine {
  #waiter = null;

  constructor(file, args = []) {
    this.file = file;
    this.args = args;
    this.name = path.basename(file);
    this.alive = false;
  }

  async start(timeoutMs = 10_000) {
    this.proc = spawn(this.file, this.args, { stdio: ['pipe', 'pipe', 'ignore'] });
    this.alive = true;
    const gone = (why) => {
      this.alive = false;
      this.#waiter?.reject(new UciError(`${this.name} ${why}`, 'crash'));
    };
    this.proc.on('error', (err) => gone(`failed: ${err.message}`));
    this.proc.on('exit', (code, signal) => gone(`exited (${signal ?? `code ${code}`})`));
    this.proc.stdin.on('error', () => {}); // EPIPE after a crash is reported via 'exit'
    readline.createInterface({ input: this.proc.stdout }).on('line', (line) => this.#onLine(line.trim()));
    try {
      await this.#ask('uci', 'uciok', timeoutMs);
      await this.#ask('isready', 'readyok', timeoutMs);
    } catch (err) {
      this.kill();
      throw err;
    }
    return this;
  }

  position(fen, moves) {
    const base = fen === 'startpos' ? 'position startpos' : `position fen ${fen}`;
    this.send(moves.length ? `${base} moves ${moves.join(' ')}` : base);
  }

  async go({ timeoutMs = 60_000, ...limits }, signal) {
    const args = Object.entries(limits).map(([k, v]) => `${k} ${Math.max(0, Math.round(v))}`);
    const t0 = Date.now();
    try {
      const line = await this.#ask(`go ${args.join(' ')}`, 'bestmove', timeoutMs, signal);
      return { move: line.split(/\s+/)[1], ms: Date.now() - t0 };
    } catch (err) {
      this.kill();
      throw err;
    }
  }

  send(cmd) {
    if (this.alive) this.proc.stdin.write(cmd + '\n');
  }

  async quit() {
    if (!this.alive) return;
    const exited = new Promise((resolve) => this.proc.once('exit', resolve));
    this.send('quit');
    const timer = setTimeout(() => this.kill(), 1_000);
    await exited;
    clearTimeout(timer);
  }

  kill() {
    if (this.alive) this.proc.kill('SIGKILL');
  }

  #onLine(line) {
    if (line.startsWith('id name ')) this.name = line.slice(8);
    const w = this.#waiter;
    if (w && (line === w.token || line.startsWith(w.token + ' '))) w.resolve(line);
  }

  #ask(cmd, token, timeoutMs, signal) {
    return new Promise((resolve, reject) => {
      const fail = (message, code) => w.reject(new UciError(message, code));
      const onAbort = () => fail(`${cmd} aborted`, 'aborted');
      const timer = setTimeout(() => fail(`${this.name} sent no ${token} within ${timeoutMs} ms`, 'timeout'), timeoutMs);
      const settle = (fn) => (value) => {
        clearTimeout(timer);
        signal?.removeEventListener('abort', onAbort);
        this.#waiter = null;
        fn(value);
      };
      const w = (this.#waiter = { token, resolve: settle(resolve), reject: settle(reject) });
      if (!this.alive) return fail(`${this.name} is not running`, 'closed');
      if (signal?.aborted) return onAbort();
      signal?.addEventListener('abort', onAbort, { once: true });
      this.send(cmd);
    });
  }
}
