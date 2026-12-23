import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { fileURLToPath } from 'node:url';
const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const app = path.join(root, 'app');
const excludeTop = new Set(['logs', 'temp', 'workspace', 'webview-data', 'studio-hub.json', 'agent-files']);
function walk(dir) { const out=[]; for (const e of fs.readdirSync(dir,{withFileTypes:true})) { const p=path.join(dir,e.name); const rel=path.relative(app,p).replaceAll('\\','/'); if (excludeTop.has(rel.split('/')[0]) || rel.startsWith('models/.download')) continue; if (e.isDirectory()) out.push(...walk(p)); else if (e.isFile()) out.push(p); } return out; }
function hashFile(p) { return new Promise((res,rej)=>{ const h=crypto.createHash('sha256'); fs.createReadStream(p).on('data',d=>h.update(d)).on('end',()=>res(h.digest('hex'))).on('error',rej); }); }
const manifest = JSON.parse(fs.readFileSync(path.join(root,'manifest','files.json'),'utf8'));
const actual = walk(app).sort().map(p=>path.relative(app,p).replaceAll('\\','/'));
const expected = manifest.files.map(f=>f.path).sort();
let bad=0;
if (JSON.stringify(actual) !== JSON.stringify(expected)) { console.error('file list mismatch', actual.length, expected.length); const sa=new Set(actual), se=new Set(expected); console.error('extra',actual.filter(x=>!se.has(x)).slice(0,10),'missing',expected.filter(x=>!sa.has(x)).slice(0,10)); bad++; }
const sums = new Map(fs.readFileSync(path.join(root,'SHA256SUMS.txt'),'utf8').trim().split(/\r?\n/).map(l=>{ const m=l.match(/^([0-9a-f]{64})  app\/(.+)$/); return m?[m[2],m[1]]:null; }).filter(Boolean));
if (sums.size !== manifest.files.length) { console.error('SHA256SUMS count mismatch', sums.size, manifest.files.length); bad++; }
for (const f of manifest.files) {
  const p=path.join(app,f.path);
  const size=fs.statSync(p).size;
  const sha=await hashFile(p);
  if (size!==f.size || sha!==f.sha256) { console.error('manifest mismatch', f.path, size, f.size, sha, f.sha256); bad++; }
  if (sums.get(f.path)!==f.sha256) { console.error('SHA256SUMS mismatch', f.path); bad++; }
}
console.log('files='+actual.length+' totalGB='+(actual.reduce((a,p)=>a+fs.statSync(path.join(app,p)).size,0)/1073741824).toFixed(2)+' bad='+bad);
process.exit(bad?1:0);