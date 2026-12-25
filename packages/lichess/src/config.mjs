import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import YAML from 'yaml';

export const CONFIG_PATH = fileURLToPath(new URL('../config.yaml', import.meta.url));

const VARIANTS = ['standard', 'fromPosition'];
const SPEEDS = ['ultraBullet', 'bullet', 'blitz', 'rapid', 'classical', 'correspondence'];

const str = (v) => (typeof v === 'string' && v !== '') || 'a non-empty string';
const bool = (v) => typeof v === 'boolean' || 'true or false';
const int = (min, max) => (v) => (Number.isInteger(v) && v >= min && v <= max) || `an integer from ${min} to ${max}`;
const orNull = (rule) => (v) => v === null || rule(v) === true || `null or ${rule(v)}`;
const list = (allowed) => (v) =>
  (Array.isArray(v) && v.every((x) => (allowed ? allowed.includes(x) : str(x) === true))) ||
  (allowed ? `a list composed of elements of: ${allowed.join(', ')}` : 'a list of strings');

const SCHEMA = {
  lichess: { token: str, account: str, url: str },
  engine: { path: str, args: list() },
  challenges: {
    concurrency: int(1, 32),
    variants: list(VARIANTS),
    speeds: list(SPEEDS),
    rated: bool,
    casual: bool,
    bots: bool,
    humans: bool,
    minInitialSec: int(0, 86_400),
    maxInitialSec: int(1, 86_400),
    maxIncrementSec: int(0, 600),
    allowUsers: list(),
    blockUsers: list(),
  },
  time: {
    overheadMs: int(0, 10_000),
    firstMoveMaxMs: int(100, 15_000),
    maxMoveMs: int(100, 300_000),
    correspondenceMoveMs: int(100, 60_000),
    fixedMoveMs: orNull(int(10, 120_000)),
  },
  chat: { greeting: orNull(str), goodbye: orNull(str), spectatorGreeting: orNull(str), spectatorGoodbye: orNull(str), info: bool },
  declineDraws: bool,
};

function check(schema, value, at) {
  if (!value || typeof value !== 'object' || Array.isArray(value)) throw new Error(`${at || 'config'} must be a mapping`);
  for (const key of Object.keys(value)) {
    if (!Object.hasOwn(schema, key)) throw new Error(`unknown key ${at}${key}`);
  }
  for (const [key, rule] of Object.entries(schema)) {
    if (!Object.hasOwn(value, key)) throw new Error(`missing key ${at}${key}`);
    if (typeof rule === 'object') check(rule, value[key], `${at}${key}.`);
    else if (rule(value[key]) !== true) throw new Error(`${at}${key} must be ${rule(value[key])}`);
  }
}

const ENV_OVERRIDES = {
  LICHESS_TOKEN: ['lichess', 'token'],
  LICHESS_ACCOUNT: ['lichess', 'account'],
  LICHESS_URL: ['lichess', 'url'],
  T1N1_ENGINE: ['engine', 'path'],
};

export function parseConfig(text, baseDir, env = {}) {
  const config = YAML.parse(text);
  for (const [name, [section, key]] of Object.entries(ENV_OVERRIDES)) {
    if (env[name] && config?.[section] && typeof config[section] === 'object') config[section][key] = env[name];
  }
  check(SCHEMA, config, '');
  config.engine.path = path.resolve(baseDir, config.engine.path);
  config.lichess.url = config.lichess.url.replace(/\/+$/, '');
  const { challenges: c } = config;
  c.allowUsers = c.allowUsers.map((u) => u.toLowerCase());
  c.blockUsers = c.blockUsers.map((u) => u.toLowerCase());
  return config;
}

export function loadConfig(file = process.env.T1N1_CONFIG || CONFIG_PATH, env = process.env) {
  let text;
  try {
    text = fs.readFileSync(file, 'utf8');
  } catch (err) {
    if (err.code !== 'ENOENT') throw err;
    throw new Error(`${file} not found (copy config.example.yaml!)`);
  }
  try {
    return parseConfig(text, path.dirname(file), env);
  } catch (err) {
    throw new Error(`${file}: ${err.message}`);
  }
}
