'use strict';
// 同步后自动修复失效补丁：三方合并
//   旧上游（同步前） + 你的补丁  ×  新上游
// 合并干净 → 用新上游重写补丁；真冲突（双方改了同一处）→ 写进 vcp-overlay/CONFLICTS.md，补丁保持原样（启动时跳过）
// 用法：node vcp-overlay/tools/heal.js --base <同步前的上游提交>
const fs = require('fs');
const os = require('os');
const path = require('path');
const { spawnSync } = require('child_process');
const { ROOT, PATCH_DIR, norm, loadPatches, applyEdits } = require('../lib');
const { show, slug, buildEdits, writePatch, AUTO_MARK } = require('./gen-patches');

const i = process.argv.indexOf('--base');
if (i < 0) { console.error('用法：node vcp-overlay/tools/heal.js --base <同步前的上游提交>'); process.exit(2); }
const BASE = process.argv[i + 1];

function mergeFile(ours, base, theirs) {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), 'zt-'));
  const [fo, fb, ft] = ['ours', 'base', 'theirs'].map((n) => path.join(d, n));
  fs.writeFileSync(fo, ours); fs.writeFileSync(fb, base); fs.writeFileSync(ft, theirs);
  const r = spawnSync('git', ['merge-file', '-p', '--diff3', '-L', '你的定制', '-L', '旧上游', '-L', '新上游', fo, fb, ft], { encoding: 'utf8', maxBuffer: 256 << 20 });
  fs.rmSync(d, { recursive: true, force: true });
  return { merged: r.stdout, conflicts: r.status };
}

function conflictRegions(text) {
  const L = text.split('\n'), out = [];
  for (let k = 0; k < L.length; k++) {
    if (!L[k].startsWith('<<<<<<< ')) continue;
    let e = k; while (e < L.length && !L[e].startsWith('>>>>>>> ')) e++;
    out.push(L.slice(Math.max(0, k - 3), Math.min(L.length, e + 4)).join('\n'));
    k = e;
  }
  return out;
}

const conflicts = [];
let healed = 0, broken = 0;
for (const p of loadPatches()) {
  const file = path.join(ROOT, p.file);
  if (!fs.existsSync(file)) continue;
  const disk = norm(fs.readFileSync(file, 'utf8'));
  if (!applyEdits(disk, p.edits).errors.length) continue; // 健康
  broken++;
  const auto = fs.readFileSync(path.join(PATCH_DIR, p.id), 'utf8').startsWith(AUTO_MARK) && !p.wrap;
  const base = show(BASE, p.file);
  const active = p.edits.filter((e) => !e.pending);
  const ours = base && applyEdits(base, active);
  if (!auto || !base || ours.errors.length) {
    conflicts.push(`## ✋ ${p.id}（${p.file}）\n\n${!auto ? '手写补丁（或含 wrap），请手工更新。' : '无法还原同步前的状态，请手工更新。'}\n`);
    continue;
  }
  let m = mergeFile(ours.out, base, disk);
  if (m.conflicts !== 0) {
    // 兜底：git 把“相邻行都被改”也算冲突。改用缩小上下文重新定位锚点（与迁移同一套算法），全部定位成功就算修好
    const r2 = buildEdits(p.file, base, ours.out, disk);
    if (!r2.pend) {
      const out2 = applyEdits(disk, r2.edits);
      if (!out2.errors.length) m = { merged: out2.out, conflicts: 0 };
    }
  }
  if (m.conflicts !== 0) {
    conflicts.push(`## ⚔️ ${p.id}（${p.file}）：你和上游改了同一处\n\n` +
      conflictRegions(m.merged).map((r) => '```\n' + r + '\n```').join('\n\n') + '\n');
    continue;
  }
  const r = buildEdits(p.file, disk, m.merged, disk);
  const pending = p.edits.filter((e) => e.pending);
  writePatch(p.file, [...r.edits, ...pending], `sync 于 ${new Date().toISOString().slice(0, 10)} 自动修复`, p.why);
  // 兼容手工重命名过的补丁文件：新文件名和旧的不同就删旧的
  if (`${slug(p.file)}.js` !== p.id) fs.rmSync(path.join(PATCH_DIR, p.id), { force: true });
  healed++;
  console.log(`🩹 ${p.id}：上游动了附近，已自动三方合并并重写补丁`);
}

const out = path.join(__dirname, '..', 'CONFLICTS.md');
if (conflicts.length) {
  fs.writeFileSync(out, `# 需要人工处理的补丁\n\n生成于 ${new Date().toISOString()}。这些补丁启动时会被跳过，其余照常。\n把本文件发给 Claude，或按标记手工改补丁的 find/replace。\n\n${conflicts.join('\n')}`);
  console.log(`⚔️  ${conflicts.length} 个补丁需要人工处理：vcp-overlay/CONFLICTS.md`);
} else {
  fs.rmSync(out, { force: true });
}
if (broken && !conflicts.length) console.log(`✅ ${healed} 个失效补丁已全部自动修复`);
process.exit(conflicts.length ? 1 : 0);
