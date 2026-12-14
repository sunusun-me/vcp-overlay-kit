'use strict';
// VCP 定制层（预加载）：node -r ./vcp-overlay/overlay.js server.js
// 在 Node 编译上游文件前，于内存中按锚点应用 patches/ 里的补丁；磁盘上的上游文件保持原样，
// 所以 git 同步上游永远不会冲突。上游若改动了某个锚点，只有那一个补丁失效，并在启动时大声报出。
//
// 环境变量：
//   OVERLAY_STRICT=1   任一补丁失效就拒绝启动（默认：跳过该补丁、打红字警告、继续启动）
//   OVERLAY_OFF=1      完全关闭定制层（排障用：跑纯上游）
if (process.env.OVERLAY_OFF === '1') return;

const fs = require('fs');
const path = require('path');
const Module = require('module');
const { ROOT, rel, loadPatches, applyEdits } = require('./lib');

const strict = process.env.OVERLAY_STRICT === '1';
const red = (s) => `\x1b[31m${s}\x1b[0m`;
const main = path.basename(process.argv[1] || 'node');
const isChild = process.env.ZT_OVERLAY_CHILD === '1';

// 0) 传给子进程：VCP 的 stdio 插件是 server 另起的 `node xxx.js` 子进程，不带 -r；
//    写进 NODE_OPTIONS，让所有 node 子进程同样预加载本文件（无关进程无补丁命中，零影响）。
{
  const self = __filename.includes(' ') ? `"${__filename}"` : __filename;
  const cur = process.env.NODE_OPTIONS || '';
  if (!cur.includes(__filename)) process.env.NODE_OPTIONS = `${cur} --require ${self}`.trim();
  process.env.ZT_OVERLAY_CHILD = '1';
}
const status = { process: main, pid: process.pid, startedAt: new Date().toISOString(), applied: [], failed: [] };

let patches;
try { patches = loadPatches(); } catch (e) {
  console.error(red(`[overlay] 补丁加载失败：${e.stack}`));
  if (strict) throw e;
  patches = [];
}
const byFile = new Map();
for (const p of patches) {
  if (!byFile.has(p.file)) byFile.set(p.file, []);
  byFile.get(p.file).push(p);
}

function fail(p, msg) {
  status.failed.push({ patch: p.id, file: p.file, error: msg });
  const line = `[overlay] ✗ ${p.id}（${p.file}）已跳过：${msg}`;
  console.error(red(line));
  if (strict) throw new Error(line);
}

// 1) 源码补丁：编译前替换
const origCompile = Module.prototype._compile;
Module.prototype._compile = function (content, filename) {
  const list = byFile.get(rel(filename));
  if (list) {
    for (const p of list) {
      if (!p.edits.length) continue;
      const r = applyEdits(content, p.edits);
      if (r.errors.length) {
        const e = r.errors[0];
        fail(p, `第 ${e.index + 1} 处锚点${e.count ? `出现 ${e.count} 次（应为 1）` : '在上游里找不到了'}；运行 node vcp-overlay/tools/check.js 看详情`);
        continue; // 整个补丁原子跳过，避免只应用一半
      }
      content = r.out;
      status.applied.push({ patch: p.id, file: p.file, edits: p.edits.length - r.skipped, pending: r.skipped });
    }
  }
  return origCompile.call(this, content, filename);
};

// 2) 导出钩子：模块首次加载后包装其导出（适合 class 原型 / 导出对象上的函数）
const wraps = patches.filter((p) => typeof p.wrap === 'function');
if (wraps.length) {
  const done = new Set();
  const origLoad = Module._load;
  Module._load = function (request, parent, isMain) {
    const exp = origLoad.apply(this, arguments);
    let file;
    try { file = rel(Module._resolveFilename(request, parent, isMain)); } catch { return exp; }
    for (const p of wraps) {
      if (p.file !== file || done.has(p.id)) continue;
      done.add(p.id);
      try { p.wrap(exp); status.applied.push({ patch: p.id, file, wrap: true }); }
      catch (e) { fail(p, `wrap 失败：${e.message}`); }
    }
    return exp;
  };
}

// 3) 状态：写入 .vcp-run/overlay-<进程>.json（启动 3 秒后 + 退出时各写一次，短命的插件子进程也能留下记录）
//    摘要一律打到 stderr：stdio 插件靠 stdout 与 server 通信，绝不能污染。
function writeStatus() {
  if (isChild && !status.applied.length && !status.failed.length) return; // 与补丁无关的子进程不留痕
  // 主进程负责建目录（git 已在 install.sh 里忽略它）；子进程只在目录已存在时写，建不了才退到系统临时目录
  const run = path.join(ROOT, '.vcp-run');
  if (!isChild) { try { fs.mkdirSync(run, { recursive: true }); } catch {} }
  const dir = fs.existsSync(run) ? run : require('os').tmpdir();
  try { fs.writeFileSync(path.join(dir, `overlay-${main}.json`), JSON.stringify(status, null, 2)); } catch {}
}
setTimeout(() => {
  writeStatus();
  if (!isChild) console.error(`[overlay] ${main}：已应用 ${status.applied.length} 个补丁${status.failed.length ? red(`，失效 ${status.failed.length} 个`) : ''}`);
}, 3000).unref();
process.on('exit', writeStatus);
