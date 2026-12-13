'use strict';
// 把“你对上游文件的改动”自动转成锚点补丁。
// 用法：node vcp-overlay/tools/gen-patches.js --base <merge-base> --ours <你的快照> --target <upstream/main> 文件...
// 对每个 diff 块（hunk）：
//   ✅ 锚点在新上游里唯一        → 生成补丁
//   ♻️ 上游已包含同样的改动      → 丢弃
//   ⏸ 上游改了这一块，锚点对不上 → 写进补丁但标 pending，并列入 MIGRATE-REPORT.md 等人工处理
const fs = require('fs');
const os = require('os');
const path = require('path');
const { execFileSync, spawnSync } = require('child_process');
const { ROOT, PATCH_DIR, PATCHABLE, norm, countOf, replaceOnce } = require('../lib');

const git = (...a) => execFileSync('git', a, { cwd: ROOT, encoding: 'utf8', maxBuffer: 256 << 20 });
const show = (ref, f) => { try { return norm(git('show', `${ref}:${f}`)); } catch { return null; } };
const tpl = (s) => '`' + s.replace(/\\/g, '\\\\').replace(/`/g, '\\`').replace(/\$\{/g, '\\${') + '`';
const slug = (f) => f.replace(/[\/\\]/g, '__');
const AUTO_MARK = '// 自动生成：';

// 两段文本的 unified diff（借 git diff --no-index）
function textDiff(a, b, U = 3) {
  const d = fs.mkdtempSync(path.join(os.tmpdir(), 'zt-'));
  const fa = path.join(d, 'a'), fb = path.join(d, 'b');
  fs.writeFileSync(fa, a); fs.writeFileSync(fb, b);
  const r = spawnSync('git', ['diff', '--no-index', `-U${U}`, '--ignore-cr-at-eol', '--no-color', '--no-ext-diff', fa, fb], { encoding: 'utf8', maxBuffer: 256 << 20 });
  fs.rmSync(d, { recursive: true, force: true });
  return r.stdout || '';
}

function parseHunks(diff) {
  const hunks = [];
  let h = null;
  for (const line of norm(diff).split('\n')) {
    const m = line.match(/^@@ -(\d+)(?:,(\d+))? \+(\d+)(?:,(\d+))? @@/);
    if (m) { h = { a: +m[1], b: m[2] === undefined ? 1 : +m[2], header: line, lines: [] }; hunks.push(h); continue; }
    if (!h || line.startsWith('\\')) continue;
    const t = line[0];
    if (t === ' ' || t === '-' || t === '+') h.lines.push([t, line.slice(1)]);
  }
  return hunks;
}
const blocks = (lines) => ({
  old: lines.filter(([t]) => t !== '+').map(([, s]) => s).join('\n'),
  neu: lines.filter(([t]) => t !== '-').map(([, s]) => s).join('\n'),
});

// 给 hunk 找一个在当前上游文本 cur 里唯一的锚点
function resolve(h, baseLines, cur) {
  const L = h.lines;
  let lead = 0; while (lead < L.length && L[lead][0] === ' ') lead++;
  let trail = 0; while (trail < L.length - lead && L[L.length - 1 - trail][0] === ' ') trail++;
  const core = L.slice(lead, L.length - trail);
  const hasDel = core.some(([t]) => t === '-');
  const all = blocks(L);

  if (countOf(cur, all.old) === 0 && countOf(cur, all.neu) === 1) return { kind: 'upstreamed' };

  // a) 原样或扩大上下文直到唯一（上下文取自 base）
  const start = h.b === 0 ? h.a : h.a - 1;
  const end = start + L.filter(([t]) => t !== '+').length;
  for (let k = 0; k <= 30; k++) {
    const up = baseLines.slice(Math.max(0, start - k), start).map((s) => [' ', s]);
    const down = baseLines.slice(end, end + k).map((s) => [' ', s]);
    const b = blocks([...up, ...L, ...down]);
    const n = countOf(cur, b.old);
    if (n === 1) return { kind: 'ok', find: b.old, replace: b.neu };
    if (n === 0) break;
    if (start - k <= 0 && end + k >= baseLines.length) break;
  }
  // b) 上游改了上下文：逐步缩小上下文再试（优先保留更多上下文）
  const combos = [];
  for (let l = lead; l >= 0; l--) for (let t = trail; t >= 0; t--) combos.push([l, t]);
  combos.sort((x, y) => (y[0] + y[1]) - (x[0] + x[1]));
  for (const [l, t] of combos) {
    if (!hasDel && l + t === 0) continue;
    const b = blocks([...L.slice(lead - l, lead), ...core, ...L.slice(L.length - trail, L.length - trail + t)]);
    if (b.old && countOf(cur, b.old) === 1) return { kind: 'ok', find: b.old, replace: b.neu, shrunk: true };
  }
  return { kind: 'pending', find: all.old, replace: all.neu };
}

// 核心：base→ours 是你的改动，target 是新上游。返回补丁 edits 与待处理报告
function buildEdits(file, baseText, oursText, targetText) {
  const diff = textDiff(baseText, oursText);
  const baseLines = baseText.split('\n');
  const upHunks = parseHunks(textDiff(baseText, targetText, 0));
  let cur = targetText;
  const edits = [], report = [];
  let ok = 0, ups = 0, pend = 0;
  for (const h of parseHunks(diff)) {
    const r = resolve(h, baseLines, cur);
    if (r.kind === 'upstreamed') { ups++; continue; }
    if (r.kind === 'ok') { ok++; cur = replaceOnce(cur, r.find, r.replace); edits.push({ ...r, header: h.header }); continue; }
    pend++;
    edits.push({ ...r, header: h.header, pending: true });
    const lo = h.a, hi = h.a + h.b;
    const near = upHunks.filter((u) => u.a <= hi + 3 && u.a + Math.max(u.b, 1) >= lo - 3)
      .map((u) => [u.header, ...u.lines.map(([t, s]) => t + s)].join('\n')).join('\n');
    report.push(`## ⏸ ${file} ${h.header}\n\n你的改动：\n\n\`\`\`diff\n${h.lines.map(([t, s]) => t + s).join('\n')}\n\`\`\`\n\n上游在同一区域的改动：\n\n\`\`\`diff\n${near || '（附近没有直接改动；可能是上下文被挪动/重排）'}\n\`\`\`\n`);
  }
  return { edits, report, ok, ups, pend, diff };
}

function writePatch(file, edits, from, why = '从 local/overlay 分支迁移（可补充说明）') {
  const out = path.join(PATCH_DIR, `${slug(file)}.js`);
  if (!edits.length) { fs.rmSync(out, { force: true }); return; }
  const body = edits.map((e, i) => `    { // ${i + 1}. ${e.header || ''}${e.pending ? '  ⏸ 上游改了这里，待人工合并后删掉 pending' : ''}${e.shrunk ? '  （已缩小上下文）' : ''}\n` +
    (e.pending ? `      pending: true,\n` : '') +
    `      find: ${tpl(e.find)},\n      replace: ${tpl(e.replace)},\n    },`).join('\n');
  fs.mkdirSync(PATCH_DIR, { recursive: true });
  fs.writeFileSync(out,
    `${AUTO_MARK}${file} 的本地定制，${from}。\n// 规则：find 必须是上游文件里完整、唯一的若干行；可以手工改写，改完跑 node vcp-overlay/tools/check.js\n` +
    `module.exports = {\n  file: ${JSON.stringify(file)},\n  why: ${JSON.stringify(why)},\n  edits: [\n${body}\n  ],\n};\n`);
}

module.exports = { git, show, slug, textDiff, buildEdits, writePatch, AUTO_MARK };

// ---------------- CLI ----------------
if (require.main === module) {
  const args = process.argv.slice(2);
  const opt = (k) => { const i = args.indexOf(k); if (i < 0) throw new Error(`缺少参数 ${k}`); const v = args[i + 1]; args.splice(i, 2); return v; };
  const BASE = opt('--base'), OURS = opt('--ours'), TARGET = opt('--target');
  const report = [], summary = [];
  for (const f of args) {
    const base = show(BASE, f), ours = show(OURS, f), target = show(TARGET, f);
    if (!PATCHABLE.test(f)) {
      summary.push(`| \`${f}\` | — | — | — | apply 自动处理（依赖清单 / .gitignore / 本机文件） |`);
      // 安全：配置类文件可能含密钥，报告里只记录统计，绝不写入内容
      const st = (base === null || ours === null) ? '（二进制或缺失）' : (() => { const d = textDiff(base, ours).split('\n'); return `+${d.filter((l) => /^\+(?!\+\+)/.test(l)).length} / -${d.filter((l) => /^-(?!--)/.test(l)).length} 行`; })();
      report.push(`## ✋ ${f}（不适用锚点补丁，apply 时自动处理）\n\n改动 ${st}。为避免泄露配置/密钥，内容不写入本报告。\n依赖清单 → 还原为上游；.gitignore → 规则挪到 .git/info/exclude；其他 → 本机专属文件（保留你的版本）。\n`);
      continue;
    }
    if (target === null) {
      summary.push(`| \`${f}\` | — | — | 全部 | 上游已删除/改名 |`);
      report.push(`## ⏸ ${f}（上游已删除或改名）\n\n\`\`\`diff\n${textDiff(base, ours)}\`\`\`\n`);
      continue;
    }
    const r = buildEdits(f, base, ours, target);
    summary.push(`| \`${f}\` | ${r.ok} | ${r.ups} | ${r.pend} | ${r.pend ? '需人工' : '✅'} |`);
    report.push(...r.report);
    writePatch(f, r.edits, `从 ${OURS.slice(0, 12)} 迁移`);
  }
  const md = `# 迁移报告\n\n| 文件 | ✅ 已转补丁 | ♻️ 上游已包含 | ⏸ 待处理 | 状态 |\n|---|---|---|---|---|\n${summary.join('\n')}\n\n${report.join('\n') || '没有需要人工处理的改动 🎉\n'}`;
  fs.writeFileSync(path.join(__dirname, '..', 'MIGRATE-REPORT.md'), md);
  console.log(md.split('\n\n').slice(0, 2).join('\n\n'));
  const n = report.filter((s) => s.startsWith('## ⏸')).length;
  console.log(n ? `\n⏸ 有 ${n} 处需要人工处理，详情见 vcp-overlay/MIGRATE-REPORT.md` : '\n全部自动迁移 🎉');
}
