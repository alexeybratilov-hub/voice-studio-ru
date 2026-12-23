import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const app = path.join(root, 'app');
const excludeTop = new Set(['logs', 'temp', 'workspace', 'webview-data', 'studio-hub.json', 'agent-files']);
function walk(dir) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    const rel = path.relative(app, p).replaceAll('\\', '/');
    if (excludeTop.has(rel.split('/')[0]) || rel.startsWith('models/.download')) continue;
    if (e.isDirectory()) out.push(...walk(p)); else if (e.isFile()) out.push(p);
  }
  return out;
}
function hashFile(p) { return new Promise((resolve, reject) => { const h = crypto.createHash('sha256'); fs.createReadStream(p).on('data', d => h.update(d)).on('end', () => resolve(h.digest('hex'))).on('error', reject); }); }
const files = walk(app).sort();
const rows = [];
const sumLines = [];
let total = 0;
for (const p of files) {
  const rel = path.relative(app, p).replaceAll('\\', '/');
  const size = fs.statSync(p).size;
  const sha = await hashFile(p);
  rows.push({ path: rel, size: size, sha256: sha });
  sumLines.push(sha + '  app/' + rel);
  total += size;
}
fs.mkdirSync(path.join(root, 'manifest'), { recursive: true });
fs.writeFileSync(path.join(root, 'manifest', 'files.json'), JSON.stringify({ generatedAt: new Date().toISOString(), app: 'Speech Studio 0.6.0', totalBytes: total, count: rows.length, files: rows }, null, 2));
fs.writeFileSync(path.join(root, 'SHA256SUMS.txt'), sumLines.join('\n') + '\n');
console.log('files=' + rows.length + ' totalGB=' + (total / 1073741824).toFixed(2));
for (const r of rows.filter(r => /qwen\.dll|qwen3-tts\/ggml-cuda\.dll|qwen-talker-1\.7b-customvoice|Speech-Studio\.exe|ffmpeg\.exe/.test(r.path))) console.log(r.path, r.size);