import fs from 'node:fs';
import path from 'node:path';
import crypto from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const BUNDLE = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const ROOT = path.join(BUNDLE, 'app');
const CACHE = process.env.VOICE_PRELOAD_CACHE ? path.resolve(process.env.VOICE_PRELOAD_CACHE) : path.join(BUNDLE, '.cache', 'preload');

const hf = (repo, rev, file) => 'https://huggingface.co/' + repo + '/resolve/' + rev + '/' + file;
const HIGGS = (f) => hf('drbaph/Higgs-Audio-v3-Studio', 'c6e9db5a2062c15accc1b9bfa54d927bbdb124dc', 'models/higgs-q4_k_m/' + f);
const QWEN = (f) => hf('Serveurperso/Qwen3-TTS-GGUF', 'b7ee2e8c7459c3bea99da23e3d178125a7d1713c', f);
const RUACC = (f) => hf('ruaccent/accentuator', 'b78ae5ea1e62beaf138bed1865cd8c3b0b5ca855', f);
const QWEN_REL = 'https://github.com/timoncool/qwentts.cpp/releases/download/engine-0.2.2/';
const HIGGS_Q4_DIR = 'models/higgs-q4_k_m/';
const QA_DIR = 'models/ruaccent/';

const specs = [
  // Higgs Audio v3 Q4_K_M: installs a variant of the default TTS group, which satisfies the app's readiness gate on GPU.
  { id: 'higgs-q4_k_m', files: [
    { url: HIGGS('q4_k_m.gguf'), dest: HIGGS_Q4_DIR + 'q4_k_m.gguf', size: 4086922976, sha: 'a6c8a9b5c8c72965865988c6ef411d32446aeb0df730f59e7bd4a3e801cea3a1' },
    { url: HIGGS('config.json'), dest: HIGGS_Q4_DIR + 'config.json', size: 2755, sha: '2ead4442c079ee35c2123a5b197e126e18eccfc0bdb65d31c94767e75d7864d4' },
    { url: HIGGS('chat_template.jinja'), dest: HIGGS_Q4_DIR + 'chat_template.jinja', size: 2427, sha: '44d5f08f3f72b837eaad09f13a54c1f9f4eb58d75240334548b7fd52a5437fa5' },
    { url: HIGGS('tokenizer.json'), dest: HIGGS_Q4_DIR + 'tokenizer.json', size: 11433924, sha: 'eb883de2de5adc5113f1f02b54830a0ea7cd6ef191cde65c41aceb3737d4d1c1' },
    { url: HIGGS('tokenizer_config.json'), dest: HIGGS_Q4_DIR + 'tokenizer_config.json', size: 1937, sha: 'b4d632e1239569fb1829bf0bfa3c674fa54f22c42e9cb2669d77c438d4b4e02c' },
    { url: HIGGS('higgs_audio_v2_tokenizer_config.json'), dest: HIGGS_Q4_DIR + 'higgs_audio_v2_tokenizer_config.json', size: 2251, sha: '1f96f10516c2bb59d5a127e04e659a331a50fb1684217b1492fabd1dc94def26' },
  ]},
  // Required audio.cpp server (CUDA 13) and ASR / helper components that Speech Studio's readiness policy requires.
  { id: 'higgs-engine', files: [
    { url: 'https://github.com/timoncool/audio.cpp/releases/download/server-b257ecbf/audiocpp-server-win-cuda13-x64.zip', dest: 'tools/audiocpp/_server.zip', size: 141810158, sha: '9aa6a886353169669c5c9d832ae9c0bcf414387208a4e8d7f027a6613e17a927', mode: 'flat' },
  ]},
  { id: 'parakeet', files: [
    { url: hf('handy-computer/parakeet-tdt-0.6b-v3-gguf', 'd8d8c32cb2017c57e5307767343e97870f8a7f53', 'parakeet-tdt-0.6b-v3-Q8_0.gguf'), dest: 'models/asr-gguf-parakeet-v3/parakeet-tdt-0.6b-v3-Q8_0.gguf', size: 739508576, sha: '5859f77944efcd8eafa23a6350731960b2b55b2203df51f319665c807d802cc7' },
  ]},
  { id: 'transcribe-engine', files: [
    { url: 'https://github.com/timoncool/transcribe.cpp/releases/download/engine-0.2.1/transcribe-windows-cuda13-x64.zip', dest: 'models/transcribe-engine/_engine.zip', size: 131057853, sha: '82d5a570f3413ab6621aa4fa71662095ec0d0724630a67bf7a7ed01b7e291121', mode: 'flat' },
  ]},
  { id: 'langid', files: [
    { url: hf('handy-computer/lang-id-voxlingua107-ecapa-gguf', 'e59f0f3847e77723b7d58447ef9456fa0c7e9436', 'lang-id-voxlingua107-ecapa-Q8_0.gguf'), dest: 'models/langid-voxlingua107/lang-id-voxlingua107-ecapa-Q8_0.gguf', size: 26693632, sha: '063e6cb0af3d53085fc7d68356dfde5ecee2ffa7bc79855f7e4ff930081bfe3a' },
  ]},
  { id: 'onnxruntime', files: [
    { url: 'https://github.com/microsoft/onnxruntime/releases/download/v1.31.1/onnxruntime-win-x64-1.31.1.zip', dest: 'models/runtime/_ort.zip', size: 82929944, sha: '5869e26bb25314375f2d5ef1877e3ea06b1543d6c710e6e4a1ec2f7177ab4b2c', mode: 'tree' },
  ]},
  { id: 'onnxruntime-gpu', files: [
    { url: 'https://github.com/microsoft/onnxruntime/releases/download/v1.31.1/onnxruntime-win-x64-gpu_cuda13-1.31.1.zip', dest: 'models/runtime/_ort_gpu.zip', size: 309101542, sha: '6c64508de9c04f9d938297287e9d81fa47a2fbbb30cc04e6fac0db88f6cb68c1', mode: 'tree' },
  ]},
  { id: 'ffmpeg', files: [
    { url: 'https://github.com/BtbN/FFmpeg-Builds/releases/download/autobuild-2026-09-30-13-08/ffmpeg-N-127021-ge0c94b2d1c-win64-gpl.zip', dest: 'tools/ffmpeg/_ffmpeg.zip', size: 198589424, sha: '85c4a4636b93d681a07588ffa6f1d8f5c064d9c3fb0622066662906b6fd718a1', mode: 'pick' },
  ]},
  { id: 'cuda-runtime', files: [
    { url: 'https://files.pythonhosted.org/packages/86/00/d5436004268f049214193659ebc36550b5ef3925c3d13b4cc980e13be6f5/nvidia_cuda_runtime-13.4.92-py3-none-win_amd64.whl', dest: 'models/higgs-engine/_cudart.whl', size: 2778543, sha: '08dca5e4aba480c2fd5b55075c0fa71b84ef9dcf0521f2d58baa14a803a7311c', mode: 'libs' },
    { url: 'https://files.pythonhosted.org/packages/a3/df/f1246959833e2c437db8be3e5b477f66b87f8817821ed40de6c7561c9a36/nvidia_cublas-13.8.0.4-py3-none-win_amd64.whl', dest: 'models/higgs-engine/_cublas.whl', size: 423266897, sha: '8c5494423bb8a46822cb6b0cb95d7fa4be2d7b96a31155dff083839ec8297910', mode: 'libs' },
    { url: 'https://developer.download.nvidia.com/compute/cuda/redist/libcufft/windows-x86_64/libcufft-windows-x86_64-12.4.0.43-archive.zip', dest: 'models/higgs-engine/_cufft.zip', size: 159602693, sha: '69d0ad8dc3a1be66f01a748a8206d0ceaafa56939474663fbe790dc3e91d2009', mode: 'libs' },
  ]},
  { id: 'cudnn', files: [
    { url: 'https://files.pythonhosted.org/packages/87/6a/e55ff0ac26a5c6e2b21f41c9d04ad096b4ed6da593fba7e25845c61b0532/nvidia_cudnn_cu13-9.27.0.42-py3-none-win_amd64.whl', dest: 'models/higgs-engine/_cudnn.whl', size: 436469905, sha: '7d96f634adafd55c72231eb0500ca77ab109ec8ebff7b33000b76e081bc4558e', mode: 'libs' },
  ]},
  // Qwen3-TTS 1.7B: engine + codec, Q4_K_M talkers (CustomVoice + Base), CUDA 13 backend module, Russian stress LoRA.
  { id: 'qwen3-tts-engine', files: [
    { url: QWEN('qwen-tokenizer-12hz-Q8_0.gguf'), dest: 'models/qwen3-tts/qwen-tokenizer-12hz-Q8_0.gguf', size: 291150624, sha: '1883beeed99348fc35e23dd225e9082f93f6f8c109330a33d935baa8acdbfd94' },
    { url: QWEN_REL + 'qwen-windows-x64.zip', dest: 'models/qwen3-tts/_engine.zip', size: 3565914, sha: '2ed5d533f3a55ddefd694c28bcb9ffb752ce69986eaa97b0ed78a4735ff9f719', mode: 'flat' },
  ]},
  { id: 'qwen3-tts', files: [
    { url: QWEN('qwen-talker-1.7b-customvoice-Q4_K_M.gguf'), dest: 'models/qwen3-tts/qwen-talker-1.7b-customvoice-Q4_K_M.gguf', size: 1182631296, sha: 'cc328834a631bc08bf9f43e62fa23f8a1383d9b429864ce6690cfb172077fc4a' },
    { url: QWEN('qwen-talker-1.7b-base-Q4_K_M.gguf'), dest: 'models/qwen3-tts/qwen-talker-1.7b-base-Q4_K_M.gguf', size: 1219245248, sha: 'ea393ebaf2167ea23ce9fc18b093822851358a950d7075cd47ab4f6ce23e887d' },
  ]},
  { id: 'qwen3-tts-cuda', files: [
    { url: QWEN_REL + 'ggml-cuda13-windows-x64.dll', dest: 'models/qwen3-tts/ggml-cuda.dll', size: 142189568, sha: 'cacab903a89fce91fb3189be458126d81e14bac547c8d39a4bc0099b45ba5251', program: true },
  ]},
  { id: 'qwen3-tts-ru-stress', files: [
    { url: 'https://huggingface.co/siriusfreak/qwen3-tts-12hz-1.7b-ru-stress-cf/resolve/c16b3af3db3095120efc1ebb73f6522442bcb3b1/lora/adapter.safetensors', dest: 'models/qwen3-tts/qwen-talker-1.7b-base-ru-stress-lora.safetensors', size: 34908456, sha: '88a94c0fbe85800d309f94bb9c28d698bf9c86d9494617b6cf4dd996cc13648b' },
  ]},
  // RUAccent and its large homograph int8 model.
  { id: 'ruaccent', files: [
    { url: RUACC('nn/nn_accent/model.onnx'), dest: QA_DIR + 'nn/nn_accent/model.onnx', size: 803402, sha: '4e393144e45626f6f1062a0784ef06f921b97321a8e7b87ac2a09a892286500a' },
    { url: RUACC('nn/nn_accent/config.json'), dest: QA_DIR + 'nn/nn_accent/config.json', size: 841, sha: 'e377f159a8fc8673e211f100d4a237d5fe3dceb3b6789a5a738bf50bda23be49' },
    { url: RUACC('nn/nn_accent/vocab.txt'), dest: QA_DIR + 'nn/nn_accent/vocab.txt', size: 140, sha: '242882b2f27800e49a6babf46867dabf6dc9b6535b600776a68815fe4d4f4382' },
    { url: RUACC('nn/nn_omograph/tiny2/model.onnx'), dest: QA_DIR + 'nn/nn_omograph/tiny2/model.onnx', size: 10528004, sha: 'c28840ab333be5870451a57b28839d3896e3332b791e8be29e75eb1c13338882' },
    { url: RUACC('nn/nn_omograph/tiny2/tokenizer.json'), dest: QA_DIR + 'nn/nn_omograph/tiny2/tokenizer.json', size: 882532, sha: 'd39943ce113bf88db2556a096c7929080b8c6afedfeefa7e3c3c736ac1eb0090' },
    { url: RUACC('dictionary/accents.json.gz'), dest: QA_DIR + 'dictionary/accents.json.gz', size: 20954156, sha: 'aa460ebba90de00fbbf3d41d121961f605b98667e45efb7920f127473b15515e' },
    { url: RUACC('dictionary/omographs.json.gz'), dest: QA_DIR + 'dictionary/omographs.json.gz', size: 219047, sha: '04a9e81c68d65f65ba493fe0110f99e79087548c2beeec3032e2b66e28706f36' },
    { url: RUACC('dictionary/yo_words.json.gz'), dest: QA_DIR + 'dictionary/yo_words.json.gz', size: 548914, sha: 'a19fa89a964a0691d9fe4ee384783e3934904891843d8f59a1c480d67947a82a' },
    { url: RUACC('dictionary/yo_homographs.json.gz'), dest: QA_DIR + 'dictionary/yo_homographs.json.gz', size: 5747, sha: 'c4ee777bbbab87f9eac838f370ad92974e079d02b21903e480c54b5f0c8c60d1' },
  ]},
  { id: 'ruaccent-omograph-big', files: [
    { url: hf('nerualdreming/ruaccent-omograph-int8', 'd5c4eb6864d55cfc24ae45530eb4ef96843efb2b', 'big_poetry/model.onnx'), dest: QA_DIR + 'nn/nn_omograph/big_poetry/model.onnx', size: 181553054, sha: '028407ff85d499b56efd25c31c326ecb7bd6496399f52a002b11789a7fc63964' },
    { url: hf('nerualdreming/ruaccent-omograph-int8', 'd5c4eb6864d55cfc24ae45530eb4ef96843efb2b', 'big_poetry/tokenizer.json'), dest: QA_DIR + 'nn/nn_omograph/big_poetry/tokenizer.json', size: 3715061, sha: '0f120fc8462d8684194e7fff76bd43a3b8535bb63df158ee7cd37b8ba5c92f03' },
  ]},
];

const style = (p) => p.replaceAll('\\', '/');
const destPath = (rel) => path.join(ROOT, rel.split('/').join(path.sep));
function sha256File(p) {
  return new Promise((resolve, reject) => {
    const h = crypto.createHash('sha256');
    fs.createReadStream(p).on('data', d => h.update(d)).on('end', () => resolve(h.digest('hex'))).on('error', reject);
  });
}
function recordPathFor(dest) { return destPath(dest) + '.json'; }
function recordOk(f) {
  const rp = recordPathFor(f.dest);
  if (!fs.existsSync(rp)) return false;
  try {
    const r = JSON.parse(fs.readFileSync(rp, 'utf8'));
    return r.sha256 === f.sha && Array.isArray(r.files) && r.files.length > 0 && r.files.every(x => {
      const p = destPath(x.path); return fs.existsSync(p) && fs.statSync(p).size === x.size;
    });
  } catch { return false; }
}
function fileOk(f) {
  const p = destPath(f.dest);
  return fs.existsSync(p) && fs.statSync(p).isFile() && fs.statSync(p).size === f.size;
}
function writeRecord(f, files) {
  const rp = recordPathFor(f.dest);
  fs.mkdirSync(path.dirname(rp), { recursive: true });
  const rec = { sha256: f.sha, url: f.url, files: files.map(p => ({ path: style(path.relative(ROOT, p)), size: fs.statSync(p).size })).sort((a, b) => a.path.localeCompare(b.path)) };
  fs.writeFileSync(rp, JSON.stringify(rec, null, 2));
}
function walk(dir) {
  const out = [];
  for (const e of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, e.name);
    if (e.isDirectory()) out.push(...walk(p)); else if (e.isFile()) out.push(p);
  }
  return out;
}
async function cacheComplete(p, expectedSize, expectedSha) {
  return fs.existsSync(p) && fs.statSync(p).isFile() && fs.statSync(p).size === expectedSize && (await sha256File(p)) === expectedSha;
}
async function download(url, expectedSize, expectedSha, tag) {
  fs.mkdirSync(CACHE, { recursive: true });
  const part = path.join(CACHE, tag + '.part');
  const final = path.join(CACHE, tag + '.bin');
  if (fs.existsSync(final) && !(await cacheComplete(final, expectedSize, expectedSha))) {
    console.log('[i] Повреждённый кэш ' + tag + ' — удаляю и качаю заново.');
    fs.rmSync(final, { force: true });
  }
  if (!fs.existsSync(final) && fs.existsSync(part)) {
    if (await cacheComplete(part, expectedSize, expectedSha)) fs.renameSync(part, final);
    else if (fs.statSync(part).size >= expectedSize) fs.rmSync(part, { force: true });
  }
  if (!fs.existsSync(final)) {
    const resume = fs.existsSync(part) && fs.statSync(part).size > 0 && fs.statSync(part).size < expectedSize;
    const base = ['-L', '--fail', '--retry', '8', '--retry-all-errors', '--retry-delay', '4', '--connect-timeout', '30', '-sS', '--no-progress-meter'];
    const args = [...base];
    if (resume) args.push('-C', '-');
    args.push('-o', part, url);
    console.log('[download] ' + tag + ' ...');
    let r = spawnSync('curl.exe', args, { stdio: 'inherit' });
    if (r.status !== 0 && !(await cacheComplete(part, expectedSize, expectedSha))) {
      // Some CDNs reject Range or the connection dropped: retry once from scratch without -C -.
      fs.rmSync(part, { force: true });
      r = spawnSync('curl.exe', [...base, '-o', part, url], { stdio: 'inherit' });
    }
    if (!fs.existsSync(part)) throw new Error('curl failed for ' + url + ' (exit ' + r.status + ', файл не создан)');
    const gotSize = fs.statSync(part).size;
    const gotSha = gotSize === expectedSize ? await sha256File(part) : '';
    if (gotSize !== expectedSize || gotSha !== expectedSha) {
      fs.rmSync(part, { force: true });
      throw new Error('download verification failed for ' + url + ': size ' + gotSize + ' (expected ' + expectedSize + '), sha256 ' + (gotSha || 'not checked') + ' (expected ' + expectedSha + ')');
    }
    fs.renameSync(part, final);
  }
  return final;
}
async function installFile(f, tag) {
  const isArchive = !!f.mode;
  if (!isArchive && !f.program && fileOk(f)) { console.log('[skip] ' + f.dest); return; }
  if ((isArchive || f.program) && recordOk(f)) { console.log('[skip] ' + f.dest); return; }
  const archive = await download(f.url, f.size, f.sha, tag);
  const hash = await sha256File(archive);
  if (hash !== f.sha) { fs.rmSync(archive, { force: true }); throw new Error('sha256 mismatch for ' + f.url + ': ' + hash + ' != ' + f.sha); }
  const dest = destPath(f.dest);
  fs.mkdirSync(path.dirname(dest), { recursive: true });
  if (!isArchive) {
    fs.copyFileSync(archive, dest);
    if (f.program) writeRecord(f, [dest]);
    console.log('[ok] ' + f.dest);
    return;
  }
  const tmp = path.join(CACHE, 'extract-' + f.sha.slice(0, 12));
  fs.rmSync(tmp, { recursive: true, force: true });
  fs.mkdirSync(tmp, { recursive: true });
  console.log('[extract] ' + f.dest + ' (' + f.mode + ')');
  const r = spawnSync('tar.exe', ['-xf', archive, '-C', tmp], { stdio: 'inherit' });
  if (r.status !== 0) throw new Error('tar failed for ' + f.url);
  const all = walk(tmp).map(p => ({ abs: p, rel: style(path.relative(tmp, p)) }));
  const outDir = path.dirname(dest);
  let selected = [];
  if (f.mode === 'flat') selected = all;
  else if (f.mode === 'tree') selected = all;
  else if (f.mode === 'libs') selected = all.filter(x => /\.dll$/i.test(x.rel) && !x.rel.toLowerCase().includes('/stubs/'));
  else if (f.mode === 'pick') selected = all.filter(x => ['ffmpeg.exe', 'ffprobe.exe'].includes(path.basename(x.rel).toLowerCase()));
  if (!selected.length) throw new Error('no files extracted for ' + f.dest);
  const written = [];
  for (const x of selected) {
    let target;
    if (f.mode === 'flat' || f.mode === 'libs' || f.mode === 'pick') target = path.join(outDir, path.basename(x.rel));
    else target = path.join(outDir, x.rel.split('/').join(path.sep));
    fs.mkdirSync(path.dirname(target), { recursive: true });
    fs.renameSync(x.abs, target);
    written.push(target);
  }
  fs.rmSync(tmp, { recursive: true, force: true });
  writeRecord(f, written);
  console.log('[ok] ' + f.dest + ' -> ' + written.length + ' file(s)');
}

if (process.argv[2] === '--verify') {
  let bad = 0, checked = 0;
  for (const comp of specs) {
    for (const f of comp.files) {
      checked++;
      if (f.mode || f.program) {
        if (!recordOk(f)) { console.error('[BAD] record/files ' + f.dest); bad++; }
        else { const rp = recordPathFor(f.dest); const r = JSON.parse(fs.readFileSync(rp, 'utf8')); console.log('[ok] ' + comp.id + ' ' + f.dest + ' -> ' + r.files.length + ' file(s)'); }
      } else if (!fileOk(f)) { console.error('[BAD] file ' + f.dest); bad++; }
      else {
        const h = await sha256File(destPath(f.dest));
        if (h !== f.sha) { console.error('[BAD] sha256 ' + f.dest); bad++; } else console.log('[ok] ' + f.dest);
      }
    }
  }
  console.log('CHECKED ' + checked + ' files, BAD ' + bad);
  process.exit(bad ? 1 : 0);
}
const only = process.argv[2] ? new Set(process.argv[2].split(',')) : null;
for (const comp of specs) {
  if (only && !only.has(comp.id)) continue;
  console.log('=== ' + comp.id + ' ===');
  for (let i = 0; i < comp.files.length; i++) {
    const f = comp.files[i];
    const tag = (comp.id + '-' + f.sha.slice(0, 12)).slice(0, 70);
    await installFile(f, tag);
  }
}
console.log('ALL DONE');
