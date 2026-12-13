'use strict';
// 磁盘模式（vcp-overlay/MODE = disk）：补丁直接写进工作区文件，用 skip-worktree 让 git 视而不见。
//   node vcp-overlay/tools/materialize.js apply                 把补丁写到磁盘（幂等）
//   node vcp-overlay/tools/materialize.js revert [--up <ref>]   先把你对上游文件的新改动“捕获”成补丁，再把文件还原成上游版本
//   node vcp-overlay/tools/materialize.js status                哪些文件已写入、哪些补丁失效
// sync.sh 的顺序：revert → 守卫 → 变基 → 检查/修复补丁 → apply（出错退出时也会 apply，保证应用不断）
const fs = require('fs');
const path = require('path');
const { execFileSync, spawnSync } = require('child_process');
const { ROOT, PATCHABLE, norm, loadPatches, applyEdits } = require('../lib');
const { buildEdits, writePatch, slug } = require('./gen-patches');

const git = (...a) => execFileSync('git', ['-c', 'core.quotepath=off', ...a], { cwd: ROOT, encoding: 'utf8', maxBuffer: 256 << 20 });
const gitOk = (...a) => spawnSync('git', a, { cwd: ROOT }).status === 0;
const headText = (f) => { try { return git('show', `HEAD:${f}`); } catch { return null; } };
const abs = (f) => path.join(ROOT, f);
const STATE = path.join(git('rev-parse', '--absolute-git-dir').trim(), 'vcp-overlay-materialized');
const readState = () => { try { return fs.readFileSync(STATE, 'utf8').split('\n').filter(Boolean); } catch { return []; } };
const red = (s) => `\x1b[31m${s}\x1b[0m`;

function byFile() {
  const m = new Map();
  for (const p of loadPatches()) {
    if (p.wrap) console.error(`⚠️  ${p.id} 含 wrap()：磁盘模式不支持，只应用 edits`);
    if (!m.has(p.file)) m.set(p.file, []);
    m.get(p.file).push(p);
  }
  return m;
}
// 按补丁顺序套到文本上；返回 { out, failed:[id] }。单个补丁原子：失败就整体跳过
function patchText(text, list) {
  let out = norm(text); const failed = [];
  for (const p of list) {
    const r = applyEdits(out, p.edits);
    if (r.errors.length) { failed.push(p.id); continue; }
    out = r.out;
  }
  return { out, failed };
}
const withEol = (s, crlf) => (crlf ? s.replace(/\n/g, '\r\n') : s);

function apply() {
  const files = byFile();
  let wrote = 0, ok = 0; const bad = [], done = [];
  for (const [f, list] of files) {
    const head = headText(f);
    if (head === null) { bad.push(`${f}：上游已没有这个文件`); continue; }
    // 以提交里的上游版本为底重新套（不依赖磁盘现状，天然幂等）；磁盘若已有未捕获的改动则不覆盖
    const disk = fs.existsSync(abs(f)) ? fs.readFileSync(abs(f), 'utf8') : null;
    const { out, failed } = patchText(head, list);
    failed.forEach((id) => bad.push(`${id}（${f}）：锚点对不上，已跳过；node vcp-overlay/tools/check.js -v 看详情`));
    if (out === norm(head)) continue;
    const want = withEol(out, head.includes('\r\n'));
    if (disk !== null && disk !== want && norm(disk) !== norm(head)) {
      bad.push(`${f}：磁盘上有未捕获的手改，未覆盖（先运行 materialize.js revert 捕获）`); continue;
    }
    if (disk !== want) { fs.writeFileSync(abs(f), want); wrote++; }
    gitOk('update-index', '--skip-worktree', '--', f);
    done.push(f); ok++;
  }
  fs.writeFileSync(STATE, done.join('\n') + '\n');
  console.log(`▶ 定制层（磁盘模式）：${ok} 个文件已套上补丁${wrote ? `（本次写入 ${wrote} 个）` : ''}`);
  bad.forEach((b) => console.log(red(`   ✗ ${b}`)));
  return bad.length ? 1 : 0;
}

// 把 HEAD→磁盘 的差异重写成该文件的补丁（保留原补丁的 why 和 pending 项）
function capture(f, list, disk, head) {
  const r = buildEdits(f, norm(head), norm(disk), norm(head));
  const pend = list.flatMap((p) => p.edits.filter((e) => e.pending));
  const why = (list[0] && list[0].why) || '磁盘模式：从工作区手改自动捕获（可补充说明）';
  writePatch(f, [...r.edits, ...pend], `${new Date().toISOString().slice(0, 10)} 从工作区手改自动捕获`, why);
  for (const p of list) if (p.id !== `${slug(f)}.js`) fs.rmSync(path.join(ROOT, 'vcp-overlay/patches', p.id), { force: true });
  console.log(`🧷 ${f}：发现你直接改过，已捕获进补丁 vcp-overlay/patches/${slug(f)}.js`);
}

function revert(up) {
  const files = byFile();
  // 候选：已写入的 + 有补丁的 + 当前被直接改动的上游文件（可补丁类型）
  const modified = git('diff', '--name-only', '--diff-filter=M', 'HEAD').split('\n').filter(Boolean)
    .filter((f) => PATCHABLE.test(f) && !f.startsWith('vcp-overlay/'))
    .filter((f) => !up || gitOk('cat-file', '-e', `${up}:${f}`));
  const all = [...new Set([...readState(), ...files.keys(), ...modified])];
  let captured = 0, reverted = 0;
  for (const f of all) {
    const head = headText(f);
    if (head === null || !fs.existsSync(abs(f))) continue;
    const disk = fs.readFileSync(abs(f), 'utf8');
    const list = files.get(f) || [];
    const expected = patchText(head, list).out;
    if (norm(disk) !== expected && norm(disk) !== norm(head)) { capture(f, list, disk, head); captured++; }
    gitOk('update-index', '--no-skip-worktree', '--', f);
    if (disk !== head) { git('checkout', 'HEAD', '--', f); reverted++; }
  }
  fs.rmSync(STATE, { force: true });
  console.log(`▶ 定制层（磁盘模式）：${reverted} 个文件暂时还原成上游版本${captured ? `；${captured} 个手改已捕获成补丁` : ''}`);
  return captured;
}

function status() {
  const files = byFile(), st = new Set(readState());
  for (const [f, list] of files) {
    const head = headText(f);
    const { out, failed } = head === null ? { out: null, failed: list.map((p) => p.id) } : patchText(head, list);
    const disk = fs.existsSync(abs(f)) ? norm(fs.readFileSync(abs(f), 'utf8')) : null;
    const tag = failed.length ? '❌ 补丁失效' : disk === out ? '✅ 已套上' : disk === (head && norm(head)) ? '○ 未套（上游原样）' : '✎ 磁盘有额外手改';
    console.log(`${tag}  ${f}${st.has(f) ? '' : '  (不在写入记录里)'}${failed.length ? `  ${failed.join(',')}` : ''}`);
  }
}

if (require.main === module) {
  const [cmd, ...rest] = process.argv.slice(2);
  const i = rest.indexOf('--up');
  const up = i >= 0 ? rest[i + 1] : process.env.OVERLAY_UPSTREAM || (() => { try { return fs.readFileSync(path.join(ROOT, 'vcp-overlay/UPSTREAM'), 'utf8').trim(); } catch { return 'upstream/main'; } })();
  if (cmd === 'apply') process.exit(apply());
  else if (cmd === 'revert') { revert(up); process.exit(0); }
  else if (cmd === 'status') status();
  else { console.log(fs.readFileSync(__filename, 'utf8').split('\n').slice(1, 6).join('\n')); process.exit(2); }
}
module.exports = { apply, revert, status };
