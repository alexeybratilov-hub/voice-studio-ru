import http from 'node:http';
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
const PORT = 8797;
const work = path.resolve(process.env.VOICE_TEST_DIR || '.cache/voice-studio');
const badStatus = process.env.MOCK_DEMO_BAD_STATUS === '1';
const exportDir = path.join(work, 'mock-exports');
fs.rmSync(exportDir, { recursive: true, force: true }); fs.mkdirSync(exportDir, { recursive: true });
const fixture = path.join(path.dirname(fileURLToPath(import.meta.url)), 'fixtures', 'mock-valid.mp3');
const exportFile = path.join(exportDir, 'demo-export.mp3');
const lines = [
  'Уж сколько раз твердили миру, что лесть гнусна, вредна; но только всё не впрок, и в сердце льстец всегда отыщет уголок.',
  'Вороне где-то бог послал кусочек сыру; на ель Ворона взгромоздясь, позавтракать было совсем уж собралась, да позадумалась, а сыр во рту держала.',
  'На ту беду Лиса близехонько бежала; вдруг сырный дух Лису остановил: Лисица видит сыр, Лисицу сыр пленил.',
  'Плутовка к дереву на цыпочках подходит, вертит хвостом, с Вороны глаз не сводит и говорит так сладко, чуть дыша:',
  'Голубушка, как хороша! Ну что за шейка, что за глазки! Рассказывать, так, право, сказки! Какие пёрышки! Какой носок!',
  'И, верно, ангельский быть должен голосок! Спой, светик, не стыдись! Что, ежели, сестрица, при красоте такой и петь ты мастерица, — ведь ты б у нас была царь-птица!',
  'Вещуньина с похвал вскружилась голова, от радости в зобу дыханье спёрло, — и на приветливы Лисицыны слова Ворона каркнула во всё воронье горло:',
  'Кар-р-р! Кар-р-р!',
  'Сыр выпал — и с ним была плутовка такова.'
];
let project = null;
function makeProject() {
  return { kind:'speech', version:1, name:'mock', settings:{ engine:'qwen3-tts', lang:'ru', voice:'uncle_fu', auto_stress:true }, cast:{}, cast_engines:{}, cast_params:{}, chapters:[{ id:'c1', title:'', blocks: lines.map((t,i)=>({ id:'b'+(i+1), speaker:'Рассказчик', text:t, direction:'', pause_ms:null, voice:null, hidden:false, takes:[], active:null })) }] };
}
const server = http.createServer((req, res) => {
  let body = ''; req.on('data', c => body += c); req.on('end', () => {
    const url = new URL(req.url, 'http://127.0.0.1:8797'); const p = url.pathname;
    const send = (code, obj) => { res.writeHead(code, {'content-type':'application/json; charset=utf-8'}); res.end(JSON.stringify(obj)); };
    try {
      if (p === '/health') return send(200, {ok:true});
      if (p === '/projects' && req.method === 'POST') { project = makeProject(); project.name = JSON.parse(body).name || 'demo'; return send(200, {project_id:'demo-test', project}); }
      if (p === '/projects/demo-test' && req.method === 'GET') { if (!project) return send(404,{detail:'no project'}); const out = JSON.parse(JSON.stringify(project)); if (!badStatus) { out.status = {}; for (const b of out.chapters[0].blocks) { out.status[b.id] = {state: (b.active ? 'ready' : 'pending'), key: ''}; } } return send(200, out); }
      if (p === '/projects/demo-test' && req.method === 'PUT') { project = JSON.parse(body); return send(200, {ok:true}); }
      if (p === '/projects/demo-test/synth' && req.method === 'POST') {
        const cast = project && project.cast; if (!cast || !cast['Рассказчик'] || !cast['Лисица'] || !cast['Ворона']) return send(400,{detail:'cast missing'});
        for (const b of project.chapters[0].blocks) { b.takes = [{ n:1, file:'t.wav', duration:1 }]; b.active = 1; }
        return send(200, {job_id:'j-synth'});
      }
      if (p === '/jobs/j-synth') return send(200, {id:'j-synth', status:'done', stage:'done', msg:'ok', pct:100, result:{}});
      if (p === '/projects/demo-test/export' && req.method === 'POST') { fs.copyFileSync(fixture, exportFile); return send(200, {job_id:'j-export'}); }
      if (p === '/jobs/j-export') return send(200, {id:'j-export', status:'done', stage:'done', msg:'ok', pct:100, result:{path:exportFile}});
      if (p === '/projects/demo-test/exports') return send(200, {dir: exportDir, files:[{file:'demo-export.mp3', size: fs.existsSync(exportFile) ? fs.statSync(exportFile).size : 0}]});
      send(404, {detail:'mock: not found ' + req.method + ' ' + p});
    } catch (e) { send(500, {detail:String(e && e.stack || e)}); }
  });
});
server.listen(PORT, '127.0.0.1', () => console.log('mock demo studio listening'));
setTimeout(() => process.exit(0), 90000);