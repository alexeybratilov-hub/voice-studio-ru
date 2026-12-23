import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const PORT = 8797;
const work = path.resolve(process.env.VOICE_TEST_DIR || '.cache/voice-studio');
fs.mkdirSync(work, { recursive: true });
const fixtureDir = path.join(path.dirname(fileURLToPath(import.meta.url)), 'fixtures');
const fixture = fs.readFileSync(path.join(fixtureDir, 'mock-valid.mp3'));
const testFile = path.join(work, 'mock-test.mp3');
if (process.env.MOCK_MP3 === 'corrupt') {
  const bad = Buffer.alloc(12000, 1);
  bad.write('ID3', 0, 'ascii');
  fs.writeFileSync(testFile, bad);
} else {
  fs.writeFileSync(testFile, fixture);
}
let calls = 0;
const server = http.createServer((req, res) => {
  let body = '';
  req.on('data', c => body += c);
  req.on('end', () => {
    if (req.url === '/health') { res.writeHead(200, {'content-type':'application/json'}); res.end(JSON.stringify({ok:true})); return; }
    if (req.url === '/setup/status') { res.writeHead(200, {'content-type':'application/json'}); res.end(JSON.stringify({ ready:true, gpu:{ cuda13Ok:true, name:'NVIDIA GeForce RTX 5050', driverVersion:'580.88' }, components:[{id:'qwen3-tts',requirement:'required',delivery:'download',installed:true}] })); return; }
    if (req.url === '/mcp' && req.method === 'POST') {
      let msg = {}; try { msg = JSON.parse(body); } catch {}
      if (msg.method === 'tools/call' && msg.params && msg.params.name === 'speak_text') {
        calls++;
        const sc = calls < 2 ? {done:false, job:{id:'mock-job'}} : {done:true, file:testFile, duration:1.25};
        res.writeHead(200, {'content-type':'application/json'});
        res.end(JSON.stringify({ jsonrpc:'2.0', id: msg.id ?? 1, result:{ isError:false, content:[{type:'text', text:JSON.stringify(sc)}], structuredContent: sc } }));
        return;
      }
      res.writeHead(200, {'content-type':'application/json'}); res.end(JSON.stringify({jsonrpc:'2.0', id:msg.id??1, result:{}})); return;
    }
    res.writeHead(404, {'content-type':'application/json'}); res.end(JSON.stringify({error:'not found'}));
  });
});
server.listen(PORT, '127.0.0.1', () => console.log('mock studio listening on ' + PORT));
setTimeout(() => process.exit(0), 60000);