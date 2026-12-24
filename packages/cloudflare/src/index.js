import { DurableObject } from 'cloudflare:workers';
import qrPng from '../../../dist/qr/t1n1.png';
import qrSvg from '../../../dist/qr/t1n1.svg';

const TICK_MS = 60_000;
const INACTIVITY_MS = 6 * 60 * 60_000; 
const PORT = 8080;
const SIGTERM = 15;

// Container labels are capped at 64 bytes: use a hash.
async function imageTag(image) {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(image));
  return [...new Uint8Array(digest)].slice(0, 16).map((b) => b.toString(16).padStart(2, '0')).join('');
}

export class T1N1Bot extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    ctx.blockConcurrencyWhile(async () => {
      if (ctx.container.running) await ctx.container.setInactivityTimeout(INACTIVITY_MS);
    });
  }

  async ensure() {
    const { container, storage } = this.ctx;
    try {
      const image = container.images.base;
      const tag = await imageTag(image);
      if (!container.running) {
        container.start({
          image,
          instance: this.instance(),
          enableInternet: true,
          env: { LICHESS_TOKEN: this.env.LICHESS_TOKEN ?? '' },
          labels: { image: tag },
        });
        await storage.delete('drainingFor');
        console.log(`started bot container (${image})`);
      } else {
        const info = await container.inspect();
        const running = info?.labels?.image;
        if (running && running !== tag && (await storage.get('drainingFor')) !== tag) {
          console.log(`new image deployed; draining container running ${running}`);
          container.signal(SIGTERM);
          await storage.put('drainingFor', tag);
        }
      }
      await container.setInactivityTimeout(INACTIVITY_MS);
    } finally {
      const next = await storage.getAlarm();
      if (!next || next > Date.now() + TICK_MS) await storage.setAlarm(Date.now() + TICK_MS);
    }
  }

  async alarm() {
    await this.ctx.storage.deleteAlarm();
    await this.ensure();
  }

  async status() {
    await this.ensure();
    const { container } = this.ctx;
    try {
      const res = await container.getTcpPort(PORT).fetch(`http://container/status`);
      return { container: 'running', ...(await res.json()) };
    } catch (err) {
      return { container: container.running ? 'starting' : 'stopped', error: String(err?.message ?? err) };
    }
  }

  async restart() {
    const { container } = this.ctx;
    if (container.running) container.signal(SIGTERM);
    return { ok: true, note: 'container is draining, waiting to restart' };
  }

  instance() {
    const value = this.env.INSTANCE ?? 'basic';
    return typeof value === 'string' && value.trim().startsWith('{') ? JSON.parse(value) : value;
  }
}

const bot = (env) => env.BOT.get(env.BOT.idFromName('singleton'));
const QR = {
  '/qr': [qrPng, 'image/png'],
  '/qr.png': [qrPng, 'image/png'],
  '/qr.svg': [qrSvg, 'image/svg+xml'],
};

const json = (body, status = 200) =>
  new Response(JSON.stringify(body, null, 2), { status, headers: { 'content-type': 'application/json' } });

export default {
  async fetch(request, env) {
    const { pathname } = new URL(request.url);
    if (request.method === 'GET' && (pathname === '/' || pathname === '/status')) {
      return json(await bot(env).status());
    }
    if ((request.method === 'GET' || request.method === 'HEAD') && QR[pathname]) {
      const [body, type] = QR[pathname];
      return new Response(request.method === 'HEAD' ? null : body, {
        headers: { 'content-type': type, 'cache-control': 'public, max-age=300' },
      });
    }
    if (request.method === 'POST' && pathname === '/restart') {
      const auth = request.headers.get('authorization') ?? '';
      if (!env.ADMIN_TOKEN || auth !== `Bearer ${env.ADMIN_TOKEN}`) return json({ error: 'unauthorized' }, 401);
      return json(await bot(env).restart());
    }
    return json({ error: 'not found' }, 404);
  },

  async scheduled(_controller, env, ctx) {
    ctx.waitUntil(bot(env).ensure());
  },
};
