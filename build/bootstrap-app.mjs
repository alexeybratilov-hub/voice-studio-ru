import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const BUNDLE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const APP = path.join(BUNDLE, 'app');
const CACHE = process.env.VOICE_PRELOAD_CACHE ? path.resolve(process.env.VOICE_PRELOAD_CACHE) : path.join(BUNDLE, '.cache', 'preload');
const BOOT_CACHE = path.join(CACHE, 'bootstrap');
const RELEASE = 'v0.6.0';
const ZIP_NAME = 'Speech-Studio-0.6.0-portable-windows-x64.zip';
const ZIP_URL = 'https://github.com/timoncool/speech-studio/releases/download/' + RELEASE + '/' + ZIP_NAME;
const ZIP_SIZE = 33290177;
const ZIP_SHA256 = '408bad480d863ee2a5ff2742a83500beb37ea17aeab61e744d23f0678d306031';
const REQUIRED = [
  ['Speech-Studio.exe', 85374976],
  ['frontend/dist/index.html', 0],
  ['frontend/dist/favicon.svg', 0],
  ['models/higgs-engine/VCRUNTIME140.dll', 0],
  ['models/higgs-engine/MSVCP140.dll', 0],
];

function sha256File(p) {
  return new Promise((resolve, reject) => {
    const h = crypto.createHash('sha256');
    fs.createReadStream(p).on('data', d => h.update(d)).on('end', () => resolve(h.digest('hex'))).on('error', reject);
  });
}
function isReady() {
  return REQUIRED.every(([rel, size]) => {
    const p = path.join(APP, rel.split('/').join(path.sep));
    return fs.existsSync(p) && fs.statSync(p).isFile() && (size === 0 || fs.statSync(p).size === size);
  });
}

if (isReady()) {
  console.log('[skip] Speech Studio уже распакована в ' + APP);
  console.log('[i] Следующий шаг: node build/preload.mjs');
  process.exit(0);
}

fs.mkdirSync(BOOT_CACHE, { recursive: true });
const zip = path.join(BOOT_CACHE, ZIP_NAME);
if (fs.existsSync(zip)) {
  const cachedSize = fs.statSync(zip).size;
  const cachedSha = await sha256File(zip);
  if (cachedSize !== ZIP_SIZE || cachedSha !== ZIP_SHA256) {
    console.log('[i] Кэш архива Speech Studio не совпал с закреплённым SHA-256 — скачиваю заново.');
    fs.rmSync(zip, { force: true });
  }
}
if (!fs.existsSync(zip)) {
  const part = zip + '.part';
  if (fs.existsSync(part) && fs.statSync(part).size >= ZIP_SIZE) fs.rmSync(part, { force: true });
  const resume = fs.existsSync(part) && fs.statSync(part).size > 0 && fs.statSync(part).size < ZIP_SIZE;
  const base = ['-L', '--fail', '--retry', '8', '--retry-all-errors', '--retry-delay', '4', '--connect-timeout', '30', '-sS', '--no-progress-meter'];
  const args = [...base];
  if (resume) args.push('-C', '-');
  args.push('-o', part, ZIP_URL);
  console.log('[download] Speech Studio 0.6.0 portable (~32 MB) ...');
  let r = spawnSync('curl.exe', args, { stdio: 'inherit' });
  if (r.error) throw new Error('curl.exe не запущен: ' + r.error.message);
  if (r.status !== 0 && fs.existsSync(part) && fs.statSync(part).size === ZIP_SIZE) {
    fs.renameSync(part, zip);
  } else if (r.status !== 0) {
    fs.rmSync(part, { force: true });
    r = spawnSync('curl.exe', [...base, '-o', part, ZIP_URL], { stdio: 'inherit' });
    if (r.status !== 0) throw new Error('Не удалось скачать ' + ZIP_URL + ' (curl exit ' + r.status + ')');
    fs.renameSync(part, zip);
  } else {
    fs.renameSync(part, zip);
  }
}
const size = fs.statSync(zip).size;
if (size !== ZIP_SIZE) throw new Error('Размер архива Speech Studio ' + size + ' != ' + ZIP_SIZE);
const sha = await sha256File(zip);
if (sha !== ZIP_SHA256) throw new Error('SHA-256 архива Speech Studio не совпал: ' + sha + ' != ' + ZIP_SHA256);

fs.mkdirSync(APP, { recursive: true });
console.log('[extract] ' + zip + ' -> ' + APP);
const t = spawnSync('tar.exe', ['-xf', zip, '-C', APP], { stdio: 'inherit' });
if (t.error) throw new Error('tar.exe не запущен: ' + t.error.message);
if (t.status !== 0) throw new Error('tar.exe не распаковал архив (exit ' + t.status + ')');
const missing = REQUIRED.filter(([rel, wanted]) => {
  const p = path.join(APP, rel.split('/').join(path.sep));
  return !fs.existsSync(p) || !fs.statSync(p).isFile() || (wanted > 0 && fs.statSync(p).size !== wanted);
}).map(x => x[0]);
if (missing.length) throw new Error('После распаковки не хватает файлов Speech Studio: ' + missing.join(', '));
console.log('[ok] Speech Studio ' + RELEASE + ' распакована в app/. Следующий шаг: node build/preload.mjs');
