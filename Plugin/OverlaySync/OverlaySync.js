#!/usr/bin/env node
'use strict';
// OverlaySync：给 VCP 的 AI 用的定制层入口。引擎是仓库里已装好的定制层工具（vcp-overlay/ 或改名后的目录），
// 本插件只做两件事：Status（只读）和 Sync（需管理员验证码）。不推送、不 merge、不读取任何配置内容。
// 协议：stdin 一行 JSON 参数 → stdout 一行 JSON 结果；调试信息只写 stderr。
const fs = require('fs');
const path = require('path');
const { spawnSync } = require('child_process');

const BASE = process.env.PROJECT_BASE_PATH || path.resolve(__dirname, '..', '..');
const SELF = real(BASE);

function real(p) { try { return fs.realpathSync(p); } catch { return path.resolve(p); } }
function out(obj) { process.stdout.write(JSON.stringify(obj) + '\n'); }
function ok(text) { out({ status: 'success', result: text }); }
function fail(msg) { out({ status: 'error', error: msg }); }
const strip = (s) => String(s || '').replace(/\x1b\[[0-9;]*[A-Za-z]/g, '');
function run(cmd, args, cwd, opts = {}) {
  const r = spawnSync(cmd, args, {
    cwd, encoding: 'utf8', timeout: opts.timeout || 60000, maxBuffer: 64 << 20,
    env: { ...process.env, ...(opts.env || {}), NODE_OPTIONS: '', GIT_TERMINAL_PROMPT: '0' },
  });
  return { code: r.status, out: strip((r.stdout || '') + (r.stderr || '')), err: r.error };
}
const git = (cwd, ...a) => run('git', ['-c', 'core.quotepath=off', ...a], cwd);

// 仓库列表：自身 + OVERLAY_REPOS + 同级目录里已接入定制层的仓库（VCPChat 通常和 VCPToolBox 放在一起）。
// 自动发现让插件零配置可用，也不怕插件商店更新时 Plugin/OverlaySync/config.env 被挪进 Plugin/.backup/。
function siblings() {
  const parent = path.dirname(SELF);
  try {
    return fs.readdirSync(parent, { withFileTypes: true })
      .filter((d) => d.isDirectory() && !d.name.startsWith('.'))
      .map((d) => path.join(parent, d.name))
      .filter((p) => fs.existsSync(path.join(p, '.git')) && toolDir(p));
  } catch { return []; }
}
function repoList() {
  const extra = (process.env.OVERLAY_REPOS || '').split(/[,\n]/).map((s) => s.trim()).filter(Boolean);
  const seen = new Set(), list = [];
  for (const p of [BASE, ...extra, ...siblings()]) {
    const r = real(p.replace(/^~(?=$|\/)/, process.env.HOME || '~'));
    if (!seen.has(r)) { seen.add(r); list.push(r); }
  }
  return list;
}
// 定制层目录：仓库根下含 lib.js + sync.sh + tools/check.js 的目录（默认 vcp-overlay，也可能被改名）
function toolDir(repo) {
  const prefer = ['vcp-overlay'];
  let names = [];
  try { names = fs.readdirSync(repo, { withFileTypes: true }).filter((d) => d.isDirectory() && !d.name.startsWith('.')).map((d) => d.name); } catch { return null; }
  names.sort((a, b) => (prefer.includes(b) - prefer.includes(a)));
  return names.find((n) => ['lib.js', 'sync.sh', 'tools/check.js'].every((f) => fs.existsSync(path.join(repo, n, f)))) || null;
}
function upstreamRef(repo, td) {
  try { const s = fs.readFileSync(path.join(repo, td, 'UPSTREAM'), 'utf8').trim(); if (s) return s; } catch {}
  return 'upstream/main';
}
const lastLine = (s, re) => s.split('\n').map((l) => l.trim()).filter((l) => re.test(l)).pop() || '';

function status(repo) {
  const name = path.basename(repo), lines = [`## ${name}${repo === SELF ? '（本 VCPToolBox）' : ''}`, `路径：${repo}`];
  if (!fs.existsSync(repo)) return [...lines, '❌ 路径不存在。检查 config.env 的 OVERLAY_REPOS'].join('\n');
  if (git(repo, 'rev-parse', '--git-dir').code !== 0) return [...lines, '❌ 不是 git 仓库（Docker/压缩包部署不适用定制层）'].join('\n');
  const td = toolDir(repo);
  if (!td) return [...lines, '⚪ 还没接入定制层。第一次接入需要人确认，请在电脑上运行 vcp-overlay-kit 的 setup.sh，或让 AI 按 vcp-overlay-kit/AGENTS.md 操作'].join('\n');
  const UP = upstreamRef(repo, td), remote = UP.split('/')[0];
  let mode = 'runtime'; try { mode = fs.readFileSync(path.join(repo, td, 'MODE'), 'utf8').trim() || 'runtime'; } catch {}
  lines.push(`定制层：${td}/（${mode === 'disk' ? '磁盘模式' : '内存模式'}），上游：${UP}`);
  const f = git(repo, 'fetch', '--quiet', remote);
  if (f.code !== 0) lines.push(`⚠️ 拉取上游失败（网络？），以下按本地缓存：${f.out.split('\n')[0]}`);
  const br = git(repo, 'branch', '--show-current').out.trim() || '（分离头指针）';
  const behind = git(repo, 'rev-list', '--count', `HEAD..${UP}`).out.trim();
  const ahead = git(repo, 'rev-list', '--count', `${UP}..HEAD`).out.trim();
  lines.push(`分支：${br}；落后上游 ${behind} 个提交，本机提交 ${ahead} 个`);
  const dirty = git(repo, 'status', '--porcelain', '--untracked-files=no').out.trim();
  if (dirty) lines.push(`⚠️ 有未提交的改动（${dirty.split('\n').length} 个文件），同步前的守卫可能会拦下`);
  if (fs.existsSync(path.join(repo, td, 'CONFLICTS.md'))) lines.push(`⚔️ 有未处理的补丁冲突：${td}/CONFLICTS.md（可交给 AI 处理）`);
  if (fs.existsSync(path.join(repo, td, 'CONFLICTS-local'))) lines.push(`⚔️ 本机配置有待手工合并的项：${td}/CONFLICTS-local/（含配置，请用户本人查看，AI 不要读取）`);
  const node = process.execPath, chk = path.join(td, 'tools', 'check.js');
  const now = run(node, [chk], repo);
  lines.push(`现在：${lastLine(now.out, /^补丁 \d+ 个/) || '（检查失败）'}`);
  if (Number(behind) > 0) {
    const nx = run(node, [chk], repo, { env: { CHECK_REF: UP } });
    const bad = nx.out.split('\n').filter((l) => /^❌/.test(l)).map((l) => l.replace(/^❌\s*/, ''));
    lines.push(bad.length
      ? `下次同步：${bad.length} 个补丁需要处理（大多会被自动修复，修不了的才进 CONFLICTS.md）：${bad.map((b) => b.split('（')[0]).join('、')}`
      : '下次同步：补丁全部能直接贴上 ✅');
  }
  if (mode !== 'disk' && repo === SELF && fs.existsSync(path.join(repo, td, 'tools', 'coverage.js'))) {
    const cv = run(node, [path.join(td, 'tools', 'coverage.js')], repo);
    const l = lastLine(cv.out, /补丁|生效|加载/); if (l) lines.push(`运行中：${l}`);
  }
  return lines.join('\n');
}

function checkAdmin(args) {
  const code = process.env.DECRYPTED_AUTH_CODE;
  if (!code) throw new Error('无法获取管理员验证码（UserAuth 插件未运行？）。');
  if (!args.requireAdmin) throw new Error('同步会修改仓库文件，需要管理员验证码：请向用户索取管理面板首页显示的 6 位验证码，不要猜测。');
  if (String(args.requireAdmin).trim() !== code) throw new Error('管理员验证码错误（它每小时更新一次，请让用户在管理面板首页重新查看）。');
}

function sync(args) {
  checkAdmin(args);
  const want = String(args.repo || '').trim();
  if (!want) throw new Error('请指定 repo（仓库目录名，以 Status 的输出为准）。');
  const repo = repoList().find((r) => path.basename(r) === want || r === real(want));
  if (!repo) throw new Error(`没有找到仓库 ${want}。可管理的：${repoList().map((r) => path.basename(r)).join('、')}（在 config.env 的 OVERLAY_REPOS 里添加）`);
  const td = toolDir(repo);
  if (!td) throw new Error(`${want} 还没接入定制层，第一次接入需要人确认：在电脑上运行 vcp-overlay-kit 的 setup.sh。`);
  if (repo === SELF) {
    return `VCPToolBox 正在运行，不能在运行中同步自己（同步会改动正在运行的代码和依赖）。\n请用户在停服后执行：\n  cd ${repo} && bash ${td}/sync.sh\n然后照常启动。若用的是启动脚本，可以把这一行加在启动之前，每次启动自动同步。`;
  }
  const gd = git(repo, 'rev-parse', '--absolute-git-dir').out.trim();
  const lock = path.join(gd, 'overlay-sync.lock');
  try {
    const st = fs.statSync(lock);
    if (Date.now() - st.mtimeMs < 30 * 60 * 1000) throw new Error('这个仓库正在同步中（或上次同步异常中断）。稍后再试；确认没有在同步的话，删除 ' + lock);
  } catch (e) { if (e.code !== 'ENOENT') throw e; }
  fs.writeFileSync(lock, String(process.pid));
  let r;
  try { r = run('bash', [path.join(td, 'sync.sh')], repo, { timeout: 14 * 60 * 1000 }); }
  finally { fs.rmSync(lock, { force: true }); }
  if (r.err && r.err.code === 'ENOENT') throw new Error('找不到 bash。Windows 请安装 Git for Windows，并让 VCPToolBox 能在 PATH 里找到 bash。');
  const tail = r.out.split('\n').filter((l) => l.trim()).slice(-60).join('\n');
  const head = r.code === 0 ? `✅ ${want} 同步完成。` : `❌ ${want} 同步没有完成（已自动撤回到同步前，仓库不会坏在半路）。`;
  const next = [];
  if (r.code === 0) next.push(`- 重启 ${want} 让改动生效`, `- 推送到用户自己的仓库由用户决定：cd ${repo} && git push --force-with-lease`);
  if (/CONFLICTS\.md/.test(r.out)) next.push(`- 有补丁冲突：${td}/CONFLICTS.md（只跳过了那几个补丁，其余已生效）`);
  if (/CONFLICTS-local/.test(r.out)) next.push(`- 本机配置有待合并项：${td}/CONFLICTS-local/，请用户本人查看（含配置，AI 不要读取）`);
  if (r.code !== 0) next.push(`- 诊断：cd ${repo} && bash ${td}/doctor.sh，把 ${td}/doctor.log 交给 AI`);
  return `${head}\n\n同步输出（末尾）：\n${tail}${next.length ? `\n\n下一步：\n${next.join('\n')}` : ''}`;
}

let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (c) => { input += c; });
process.stdin.on('end', () => {
  try {
    const args = input.trim() ? JSON.parse(input) : {};
    const cmd = String(args.command || args.Command || 'Status').trim().toLowerCase();
    if (cmd === 'status') {
      const repos = repoList(), parts = ['# 定制层状态', ...repos.map(status)];
      if (repos.length === 1) parts.push('（只找到 VCPToolBox 自身。VCPChat 不在同级目录的话，在 Plugin/OverlaySync/config.env 或 VCPToolBox 的 config.env 里写 OVERLAY_REPOS=<VCPChat 路径>）');
      return ok(parts.join('\n\n'));
    }
    if (cmd === 'sync') return ok(sync(args));
    fail(`未知命令 ${args.command}。可用：Status、Sync`);
  } catch (e) { fail(e.message); }
});
