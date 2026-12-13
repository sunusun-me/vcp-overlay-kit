'use strict';
// 补丁“是否真的生效”（check.js 只回答“能不能套上”）。
//   runtime 模式：汇总 .vcp-run/overlay-*.json —— 每个补丁被哪些进程实际加载了
//   disk 模式  ：等同 materialize.js status —— 每个文件磁盘上是否已套上
// 用法：node vcp-overlay/tools/coverage.js        退出码：0 全部生效，1 有失效或从未加载
const fs = require('fs');
const path = require('path');
const { ROOT, MODE, loadPatches } = require('../lib');

if (MODE === 'disk') {
  require('./materialize').status();
  process.exit(0);
}

const dir = path.join(ROOT, '.vcp-run');
const alive = (pid) => { try { process.kill(pid, 0); return true; } catch { return false; } };
const recs = (fs.existsSync(dir) ? fs.readdirSync(dir) : [])
  .filter((f) => /^overlay-.*\.json$/.test(f))
  .map((f) => { try { return JSON.parse(fs.readFileSync(path.join(dir, f), 'utf8')); } catch { return null; } })
  .filter(Boolean);

if (!recs.length) { console.log('还没有运行记录：先重启服务，等 3 秒再运行本命令'); process.exit(1); }
console.log('运行记录：');
for (const r of recs) console.log(`   ${r.process.padEnd(28)} pid ${String(r.pid).padEnd(7)} ${alive(r.pid) ? '运行中' : '已退出'}  ${r.startedAt}`);

let bad = 0;
console.log('\n补丁：');
for (const p of loadPatches()) {
  const ok = recs.filter((r) => r.applied.some((a) => a.patch === p.id)).map((r) => r.process);
  const ko = recs.filter((r) => r.failed.some((a) => a.patch === p.id)).map((r) => r.process);
  if (ko.length) { bad++; console.log(`❌ ${p.id}  在 ${[...new Set(ko)].join(', ')} 里失效`); }
  else if (ok.length) console.log(`✅ ${p.id}  ← ${[...new Set(ok)].join(', ')}`);
  else { bad++; console.log(`⚠️  ${p.id}  从未被加载（${p.file}）：可能是按需加载还没触发，或在没带 overlay 的进程里运行`); }
}
console.log(bad ? `\n${bad} 个补丁未确认生效` : '\n全部补丁已在运行中的进程里生效');
process.exit(bad ? 1 : 0);
