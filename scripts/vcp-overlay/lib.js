'use strict';
// VCP 定制层公共函数：补丁加载、锚点替换。overlay.js / tools/*.js 共用。
const fs = require('fs');
const path = require('path');

const ROOT = path.resolve(__dirname, '..');
const PATCH_DIR = path.join(__dirname, 'patches');

// 模式（vcp-overlay/MODE 文件，默认 runtime）：
//   runtime：node -r overlay.js 在内存里套补丁，磁盘上永远是上游原样（VCPToolBox 这类纯 Node 服务）
//   disk   ：补丁直接写到磁盘（skip-worktree 隐藏），sync 时先还原、变基、再写回
//            —— 适合 Electron 这类有渲染进程 / preload / CSS / HTML 的项目，require 钩子管不到它们
const MODE = (() => { try { return fs.readFileSync(path.join(__dirname, 'MODE'), 'utf8').trim() || 'runtime'; } catch { return 'runtime'; } })();
// 哪些文件可以用锚点补丁表达（其余走 LOCAL_FILES）
const PATCHABLE = MODE === 'disk' ? /\.(c?js|mjs|ts|css|html?|vue|md)$/ : /\.c?js$/;

const norm = (s) => s.replace(/\r\n/g, '\n');
const rel = (file) => path.relative(ROOT, file).split(path.sep).join('/');

// 锚点按“整行”匹配：find 必须是完整的若干行，避免 `x = 1` 误匹配到 `x = 10`
const pad = (s) => '\n' + s + '\n';
function countOf(hay, needle) {
  if (!needle) return 0;
  const H = pad(hay), N = pad(needle);
  let n = 0, i = 0;
  while ((i = H.indexOf(N, i)) !== -1) { n++; i += N.length - 1; }
  return n;
}
function replaceOnce(hay, find, repl) {
  const H = pad(hay), i = H.indexOf(pad(find));
  const R = repl === '' ? '\n' : pad(repl);
  return (H.slice(0, i) + R + H.slice(i + find.length + 2)).slice(1, -1);
}

// 读取 patches/*.js。每个补丁：{ file, why, edits: [{find, replace, why?, pending?}], wrap?(exports) }
function loadPatches(dir = PATCH_DIR) {
  if (!fs.existsSync(dir)) return [];
  return fs.readdirSync(dir)
    .filter((f) => f.endsWith('.js') && !f.startsWith('_'))
    .sort()
    .map((f) => {
      const p = require(path.join(dir, f));
      p.id = f;
      p.edits = p.edits || [];
      return p;
    });
}

// 依次应用 edits；每个 find 在“当下”的文本里必须恰好出现一次。pending 的跳过。
function applyEdits(content, edits) {
  let out = norm(content);
  const errors = [];
  let skipped = 0, already = 0;
  edits.forEach((e, i) => {
    if (e.pending) { skipped++; return; }
    const find = norm(e.find), repl = norm(e.replace);
    // 文件里已经是改后的样子（还没 apply 迁移，或上游采纳了同样的改动）→ 视为已生效
    if (repl && repl !== find && countOf(out, repl) === 1) { already++; return; }
    const n = countOf(out, find);
    if (n !== 1) { errors.push({ index: i, count: n, find }); return; }
    out = replaceOnce(out, find, repl);
  });
  return { out, errors, skipped, already };
}

module.exports = { ROOT, PATCH_DIR, MODE, PATCHABLE, norm, rel, countOf, replaceOnce, loadPatches, applyEdits };
