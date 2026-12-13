'use strict';
// 不启动服务，检查每个补丁能否干净地套在当前上游文件上，并做语法检查。
// 用法：node vcp-overlay/tools/check.js [-v]     退出码：0 全部通过，1 有失效
const fs = require('fs');
const path = require('path');
const vm = require('vm');
const Module = require('module');
const { ROOT, MODE, loadPatches, applyEdits } = require('../lib');

const verbose = process.argv.includes('-v');
// CHECK_REF=<提交>：检查该提交里的文件（迁移前预检用），默认检查磁盘
const REF = process.env.CHECK_REF;
function readSrc(f) {
  if (REF) { try { return require('child_process').execFileSync('git', ['show', `${REF}:${f}`], { cwd: ROOT, encoding: 'utf8', maxBuffer: 256 << 20 }); } catch { return null; } }
  const file = path.join(ROOT, f);
  return fs.existsSync(file) ? fs.readFileSync(file, 'utf8') : null;
}
// 语法检查：先按 CommonJS（Node 服务、Electron 主进程）；不行再按 ES 模块（渲染进程里的 import/export）
function syntaxError(code, file) {
  let cjs;
  try { new vm.Script(Module.wrap(code), { filename: file }); return null; } catch (e) { cjs = e.message; }
  const os = require('os');
  const d = fs.mkdtempSync(path.join(os.tmpdir(), 'zt-chk-')), f = path.join(d, 'x.mjs');
  fs.writeFileSync(f, code);
  const r = require('child_process').spawnSync(process.execPath, ['--check', f], { encoding: 'utf8' });
  fs.rmSync(d, { recursive: true, force: true });
  if (r.status === 0) return null;
  const esm = (r.stderr.split('\n').find((l) => /Error/.test(l)) || '').trim();
  return `${cjs}${esm ? `；按 ES 模块：${esm}` : ''}`;
}
const patches = loadPatches();
let bad = 0, pendingTotal = 0, alreadyFiles = [];

for (const p of patches) {
  const text = readSrc(p.file);
  if (text === null) { bad++; console.log(`❌ ${p.id}：上游已没有 ${p.file}（被删或改名）`); continue; }
  const r = applyEdits(text, p.edits);
  pendingTotal += r.skipped;
  if (r.errors.length) {
    bad++;
    console.log(`❌ ${p.id}（${p.file}）`);
    for (const e of r.errors) {
      console.log(`   第 ${e.index + 1} 处锚点${e.count ? `出现 ${e.count} 次（应为 1）` : '找不到'}${p.edits[e.index].why ? `：${p.edits[e.index].why}` : ''}`);
      if (verbose) console.log(e.find.split('\n').map((l) => '     │ ' + l).join('\n'));
    }
    continue;
  }
  if (/\.(c?js|mjs)$/.test(p.file)) {
    const err = syntaxError(r.out, p.file);
    if (err) { bad++; console.log(`❌ ${p.id}（${p.file}）套上后语法错误：${err}`); continue; }
  }
  if (r.already) alreadyFiles.push(p.file);
  console.log(`✅ ${p.id}（${p.file}）${p.edits.length - r.skipped} 处${r.already ? `（其中 ${r.already} 处${MODE === 'disk' ? '已写在磁盘上' : '磁盘上已是改后版本'}）` : ''}${r.skipped ? `，⏸ 待处理 ${r.skipped} 处` : ''}${p.wrap ? ' + wrap' : ''}`);
}

console.log(`\n补丁 ${patches.length} 个：${bad ? `❌ 失效 ${bad} 个` : '全部可用'}${pendingTotal ? `；⏸ 共 ${pendingTotal} 处待人工处理（见 vcp-overlay/MIGRATE-REPORT.md）` : ''}`);
if (alreadyFiles.length && MODE !== 'disk') console.log(`ℹ️  ${alreadyFiles.length} 个文件磁盘上还是你直接改过的版本（迁移 apply 之前属正常；apply 之后应为 0）`);
process.exit(bad ? 1 : 0);
