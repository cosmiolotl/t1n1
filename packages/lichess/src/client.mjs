import { setTimeout as sleep } from 'node:timers/promises';

const STREAM_IDLE_MS = 45_000; // Lichess sends a keepalive newline every few seconds

export class LichessError extends Error {
  constructor(message, status = 0, retryAfterMs = null) {
    super(message);
    this.status = status;
    this.retryAfterMs = retryAfterMs;
  }
}

export class LichessClient {
  constructor({ token, url }) {
    this.token = token;
    this.url = url;
  }

  async request(method, path, { form, signal, accept = 'application/json' } = {}) {
    const res = await fetch(this.url + path, {
      method,
      signal,
      headers: { Authorization: `Bearer ${this.token}`, Accept: accept },
      body: form && new URLSearchParams(form),
    });
    if (!res.ok) {
      const body = await res.text().catch(() => '');
      const retryAfter = Number(res.headers.get('retry-after'));
      const retryAfterMs = retryAfter > 0 ? retryAfter * 1000 : res.status === 429 ? 60_000 : null;
      throw new LichessError(`${method} ${path} failed (${res.status}): ${body.slice(0, 200)}`, res.status, retryAfterMs);
    }
    return res;
  }

  async json(method, path, opts) {
    const text = await (await this.request(method, path, opts)).text();
    return text.trim() ? JSON.parse(text) : {};
  }

  account = () => this.json('GET', '/api/account');
  upgrade = () => this.json('POST', '/api/bot/account/upgrade');

  challenge = (user, { rated, clockLimit, clockIncrement, color }) =>
    this.json('POST', `/api/challenge/${encodeURIComponent(user)}`, {
      form: { rated, 'clock.limit': clockLimit, 'clock.increment': clockIncrement, color },
    });
  accept = (id) => this.json('POST', `/api/challenge/${id}/accept`);
  decline = (id, reason) => this.json('POST', `/api/challenge/${id}/decline`, { form: { reason } });
  cancel = (id) => this.json('POST', `/api/challenge/${id}/cancel`);

  chat = (game, room, text) => this.json('POST', `/api/bot/game/${game}/chat`, { form: { room, text } });
  draw = (game, accept) => this.json('POST', `/api/bot/game/${game}/draw/${accept ? 'yes' : 'no'}`);

  async move(game, uci, signal) {
    for (let attempt = 1; ; attempt++) {
      try {
        return await this.json('POST', `/api/bot/game/${game}/move/${uci}`, { signal });
      } catch (err) {
        const transient = !err.status || err.status === 429 || err.status >= 500;
        if (signal?.aborted || !transient || attempt === 4) throw err;
        await sleep(Math.min(err.retryAfterMs ?? 250 * attempt, 5_000), undefined, { signal });
      }
    }
  }

  streamEvents = (opts) => this.stream('/api/stream/event', opts);
  streamGame = (game, opts) => this.stream(`/api/bot/game/stream/${game}`, opts);

  async stream(path, { signal, onOpen, onEvent }) {
    const idle = new AbortController();
    let timer;
    const touch = () => {
      clearTimeout(timer);
      timer = setTimeout(() => idle.abort(new LichessError(`${path} idle for ${STREAM_IDLE_MS} ms`)), STREAM_IDLE_MS);
    };
    touch();
    try {
      const res = await this.request('GET', path, {
        signal: AbortSignal.any([signal, idle.signal]),
        accept: 'application/x-ndjson',
      });
      onOpen();
      let buf = '';
      for await (const chunk of res.body.pipeThrough(new TextDecoderStream())) {
        touch();
        const lines = (buf + chunk).split('\n');
        buf = lines.pop();
        for (const line of lines) if (line.trim()) await onEvent(JSON.parse(line));
      }
    } catch (err) {
      throw idle.signal.aborted ? idle.signal.reason : err;
    } finally {
      clearTimeout(timer);
    }
  }
}
