#!/usr/bin/env node
import { createHash } from 'node:crypto';
import { chmod, mkdir, readFile, writeFile } from 'node:fs/promises';
import path from 'node:path';
import QRCode from 'qrcode';
import jsQR from 'jsqr';
import { PNG } from 'pngjs';

const MAX_BYTES = 2953;
const SCALE = 4;
const MARGIN = 4;

const USAGE = `Usage:
  t1n1-qr export <binary> [out-dir]   write <name>.png and <name>.svg (default out-dir: .)
  t1n1-qr decode <png> [out-file]     write the decoded bytes (default: <png> without .png)
`;

const sha256 = (buf) => createHash('sha256').update(buf).digest('hex');
const fmt = (n) => n.toLocaleString('en-US');

function encode(bytes) {
  for (const ec of ['H', 'Q', 'M', 'L']) {
    try {
      // A Uint8Array segment keeps qrcode from UTF-8 re-encoding octets 0x80..0xFF.
      const qr = QRCode.create([{ data: new Uint8Array(bytes), mode: 'byte' }], { errorCorrectionLevel: ec });
      return { ec, version: qr.version, size: qr.modules.size, dark: (r, c) => qr.modules.get(r, c) === 1 };
    } catch (err) {
      if (!/too big/.test(err.message)) throw err;
    }
  }
  throw new Error(`${fmt(bytes.length)} bytes exceeds the ${fmt(MAX_BYTES)}-byte QR v40-L limit by ${fmt(bytes.length - MAX_BYTES)}`);
}

function toPng(qr) {
  const dim = (qr.size + 2 * MARGIN) * SCALE;
  const png = new PNG({ width: dim, height: dim });
  for (let y = 0; y < dim; y++) {
    for (let x = 0; x < dim; x++) {
      const r = Math.floor(y / SCALE) - MARGIN;
      const c = Math.floor(x / SCALE) - MARGIN;
      const inside = r >= 0 && c >= 0 && r < qr.size && c < qr.size;
      const v = inside && qr.dark(r, c) ? 0 : 255;
      png.data.set([v, v, v, 255], (y * dim + x) * 4);
    }
  }
  return PNG.sync.write(png, { colorType: 0 });
}

function toSvg(qr) {
  const total = qr.size + 2 * MARGIN;
  let d = '';
  for (let r = 0; r < qr.size; r++) {
    for (let c = 0; c < qr.size; c++) {
      if (!qr.dark(r, c)) continue;
      const start = c;
      while (c < qr.size && qr.dark(r, c)) c++;
      d += `M${start + MARGIN} ${r + MARGIN}h${c - start}v1h-${c - start}z`;
    }
  }
  return (
    `<svg xmlns="http://www.w3.org/2000/svg" width="${total * SCALE}" height="${total * SCALE}" viewBox="0 0 ${total} ${total}" shape-rendering="crispEdges">` +
    `<rect width="${total}" height="${total}" fill="#fff"/><path d="${d}"/></svg>\n`
  );
}

function toTerminal(qr, quiet = 2) {
  const light = (r, c) => !(r >= 0 && c >= 0 && r < qr.size && c < qr.size && qr.dark(r, c));
  const lines = [];
  for (let r = -quiet; r < qr.size + quiet; r += 2) {
    let line = '';
    for (let c = -quiet; c < qr.size + quiet; c++) {
      const top = light(r, c);
      const bottom = r + 1 < qr.size + quiet && light(r + 1, c);
      line += top && bottom ? '█' : top ? '▀' : bottom ? '▄' : ' ';
    }
    lines.push(line);
  }
  return lines.join('\n');
}

function decode(pngBytes) {
  const img = PNG.sync.read(pngBytes);
  const result = jsQR(new Uint8ClampedArray(img.data), img.width, img.height, { inversionAttempts: 'attemptBoth' });
  if (!result) throw new Error('no QR code found in the image');
  return { bytes: Buffer.from(result.binaryData), version: result.version };
}

async function exportQr(input, outDir = '.') {
  const bytes = await readFile(input);
  const qr = encode(bytes);
  const png = toPng(qr);
  if (!decode(png).bytes.equals(bytes)) throw new Error('round-trip check failed: the PNG does not decode to the input');

  const base = path.join(outDir, path.basename(input));
  await mkdir(outDir, { recursive: true });
  await writeFile(`${base}.png`, png);
  await writeFile(`${base}.svg`, toSvg(qr));

  console.log(toTerminal(qr));
  console.log(`\n${input}: ${fmt(bytes.length)} / ${fmt(MAX_BYTES)} bytes, ${fmt(MAX_BYTES - bytes.length)} spare`);
  console.log(`QR v${qr.version}-${qr.ec}, ${qr.size}×${qr.size} modules, round-trip verified`);
  console.log(`sha256 ${sha256(bytes)}`);
  console.log(`wrote ${base}.png, ${base}.svg`);
}

async function decodeQr(input, out = input.replace(/\.png$/i, '')) {
  if (path.resolve(out) === path.resolve(input)) throw new Error('output would overwrite the input PNG');
  const { bytes, version } = decode(await readFile(input));
  await writeFile(out, bytes);
  const elf = bytes.subarray(0, 4).equals(Buffer.from('\x7fELF', 'latin1'));
  if (elf) await chmod(out, 0o755);

  console.log(`${input}: QR v${version}, ${fmt(bytes.length)} bytes${elf ? ', ELF executable' : ''}`);
  console.log(`sha256 ${sha256(bytes)}`);
  console.log(`wrote ${out}`);
}

const [cmd, input, out, ...extra] = process.argv.slice(2);
const run = { export: exportQr, decode: decodeQr }[cmd];
if (!run || !input || extra.length) {
  process.stderr.write(USAGE);
  process.exit(64);
}
run(input, out).catch((err) => {
  console.error(`error: ${err.message}`);
  process.exit(1);
});
