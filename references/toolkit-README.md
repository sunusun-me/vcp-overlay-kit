# vcp-overlay/ —— VCP 定制层

**目标：同步上游只需一条命令，不需要人工（也不需要 Claude）介入。**

> 第一次接触？先看图文版 [快速上手手册](docs/QUICKSTART.md)。

做法：上游文件不在 git 里改；所有定制都是 `vcp-overlay/patches/` 里的“锚点补丁”，同步时 `git rebase` 到上游最新，
补丁自动重新套上；上游动了补丁附近，自动三方合并修复；只有你和上游改了同一行，才需要人看一眼。

用在两个仓库：

| 仓库 | 模式 | 补丁在哪生效 | 启动方式 |
|---|---|---|---|
| VCPToolBox | `runtime`（默认） | Node 编译文件前，在**内存**里套；磁盘上永远是上游原样 | `node -r ./vcp-overlay/overlay.js server.js`（其他启动方式见下方“启动接入”） |
| VCPChat | `disk`（`vcp-overlay/MODE` 写 `disk`） | 直接写进**磁盘**文件，`skip-worktree` 让 git 视而不见 | 不变（`electron .`） |

为什么 VCPChat 不用 runtime：Electron 的渲染进程、preload、CSS、HTML 不经过 Node 的 `require`，内存钩子管不到。

---

## 日常：只有一条命令

```bash
bash vcp-overlay/sync.sh          # 或者：bash <vcp-overlay-kit>/setup.sh <仓库>（顺便升级工具）
```

sync 做的事（任何一步失败都会安全退出，不留半成品）：

1. **（disk）捕获**：你直接改过的上游文件 → 自动转成补丁并提交（`🧷`）；补丁文件暂时还原成上游原样
2. **守卫**：仍有无法转成补丁的上游文件被改（如 `package.json`）→ 拒绝同步，告诉你是哪个
3. **变基**到上游最新（不 merge）；你的提交只含自己的文件和 `vcp-overlay/`，不会冲突
4. **本机专属文件**（`LOCAL_FILES`）：上游没动 → 保留你的；上游动了 → 文本三方合并 / 二进制保留你的
5. **检查补丁**；失效的自动修复（三方合并 → 不行再缩小锚点重新定位），修好的自动提交
6. **按需重建**：依赖变了 `npm ci`（Electron 二进制缺失会补装）；Rust/管理面板源码变了重编
7. **（disk）写回**：补丁重新写到磁盘 —— 无论成功还是中途失败都会执行，应用不会退回上游原样

同步后推送（历史被变基改写过）：`git push --force-with-lease`

## 同步结果怎么看

| 输出 | 含义 | 你要做什么 |
|---|---|---|
| `✅ 同步完成`，补丁全部可用 | 正常 | 无 |
| `🧷 xxx：发现你直接改过，已捕获进补丁` | （disk）手改变成了补丁 | 无 |
| `🩹 xxx：上游动了附近，已自动…重写补丁` | 自动修复 | 无 |
| `⚔️ N 个补丁需要人工处理：vcp-overlay/CONFLICTS.md` | 你和上游改了同一行；**只有这个补丁**被跳过，其余照常 | 见下 |
| `⚔️ xxx：…合并稿在 vcp-overlay/CONFLICTS-local/` | 本机配置和上游改了同一处；先保留你的 | 对照合并稿手工补上上游新增项 |
| `📌 这些配置文件被本机改过…已记为本机专属` | VCP 启动迁移 / 管理面板 / 插件商店写了受跟踪的 JSON 等配置（未提交、非代码），已自动记入 `LOCAL_FILES`，同步照常 | 无（不想保留本机版本：从 `LOCAL_FILES` 删掉那一行） |
| `❌ 这些上游文件被直接改了` | 守卫拦截，什么都没变（代码文件，或已提交的改动） | 按提示处理后重跑 |
| `❌ 变基冲突` | 已自动撤销，回到同步前 | 运行 `bash vcp-overlay/doctor.sh`，把 `doctor.log` 发给 Claude |

**处理 ⚔️ 冲突**（任选其一）：
- disk 模式：直接在那个文件里改成你要的样子，下次 sync 自动捕获成新补丁
- 任意模式：打开 `vcp-overlay/CONFLICTS.md`，按冲突标记改对应补丁的 `find/replace`，再 `node vcp-overlay/tools/check.js`
- 或者把 `CONFLICTS.md` 发给 Claude

## 新增定制：按优先级

1. **通用修复** → 给上游提 PR；合进去后删掉对应补丁（补丁越少，越不会冲突）
2. **参数/开关** → `config.env` 等配置（不进 git 的写进 `LOCAL_FILES`）
3. **新功能** → 放进**自己的新文件**（`Plugin/你的插件/`、`modules/zt-*.js`），上游文件里只留一行接入点
4. **改上游行为** → 补丁：
   - disk 模式（VCPChat）：**直接改文件就行**，下次 sync 自动转成补丁
   - runtime 模式（VCPToolBox）：直接改文件，然后 `bash vcp-overlay/migrate.sh plan && bash vcp-overlay/migrate.sh apply`；或手写补丁（格式见下）

补丁格式（`vcp-overlay/patches/任意名.js`）：

```js
module.exports = {
  file: 'modules/chatCompletionHandler.js',   // 相对仓库根
  why: '为什么要改',
  edits: [
    { find: `上游里完整、唯一的若干行`, replace: `改成的样子` },
  ],
  // 可选（仅 runtime）：wrap(exports) { … } —— 模块加载后包装导出
};
```

规则：`find` 是**整行**、在上游文件里**恰好出现一次**；同一补丁内的 edits **原子生效**（一处对不上，整个补丁跳过，不会只改一半）。

## 启动接入（仅 runtime / VCPToolBox）

补丁要在 Node 启动时预加载 `vcp-overlay/overlay.js`。按你的启动方式选一种（`server.js` 和 `adminServer.js` 都要）：

| 启动方式 | 写法 |
|---|---|
| 直接 node | `node -r ./vcp-overlay/overlay.js server.js` |
| 任意方式通用 | 环境变量 `NODE_OPTIONS=--require ./vcp-overlay/overlay.js`（相对路径以启动目录为准，稳妥起见写绝对路径） |
| pm2 | `pm2 start server.js --node-args="-r ./vcp-overlay/overlay.js"`，或 ecosystem 里 `node_args: '-r ./vcp-overlay/overlay.js'` |
| Docker Compose | `environment: - NODE_OPTIONS=--require /usr/src/app/vcp-overlay/overlay.js`（路径按镜像里的项目目录改；镜像必须包含 vcp-overlay/） |
| Windows .bat | `set NODE_OPTIONS=--require %~dp0vcp-overlay\overlay.js` 然后 `node server.js` |

插件子进程不用管：overlay 会自动经 `NODE_OPTIONS` 传下去。启动 3 秒后运行 `node vcp-overlay/tools/coverage.js` 确认生效。

## Windows

脚本是 bash：在 **Git Bash**（装 Git for Windows 自带）里运行 `bash vcp-overlay/sync.sh` 等命令。`node vcp-overlay/tools/*.js` 在任何终端都能跑。CRLF 换行会被保留。

## 命令

| 命令 | 作用 |
|---|---|
| `bash vcp-overlay/sync.sh` | 日常同步 |
| `bash vcp-overlay/doctor.sh` | **一键诊断**，写 `vcp-overlay/doctor.log`；出问题时只发这一个文件 |
| `node vcp-overlay/tools/check.js -v` | 补丁**能否套上**当前上游（+ 语法检查，CommonJS / ES 模块都认） |
| `node vcp-overlay/tools/coverage.js` | 补丁**是否真的生效**：runtime 看各进程实际加载了哪些；disk 看磁盘上是否已套上 |
| `node vcp-overlay/tools/materialize.js status\|apply\|revert` | （disk）查看 / 写回 / 还原 |
| `bash vcp-overlay/migrate.sh plan` / `apply` | 一次性迁移：把“直接改上游文件”的旧分支转成定制层（已完成，一般不再需要） |

“能套上”≠“生效了”：VCPToolBox 的插件跑在子进程里，补丁要靠 overlay 经 `NODE_OPTIONS` 传进去。
改完补丁后用 `coverage.js` 确认；某补丁显示“从未被加载”，说明它对应的代码还没被触发，或跑在没带 overlay 的进程里。

## 安全

- 生成物不进 git：`MIGRATE-REPORT.md`、`CONFLICTS.md`、`CONFLICTS-local/`、`doctor.log` 已在 `vcp-overlay/.gitignore` 里
- 迁移报告和诊断日志只写文件名和行数，不写配置内容；`CONFLICTS-local/` 里的合并稿含你的配置，只在本机，别发给别人
- 迁移前快照在 `backup/pre-overlay-*` 分支；被覆盖的未跟踪文件备份在 `.git/vcp-overlay-backup/`
- 工具从不推送；同步后由你执行 `git push --force-with-lease`

## 本机专属文件 `vcp-overlay/LOCAL_FILES`

“就是要和上游不一样”的文件（配置、本机编译的二进制），一行一个路径：git 里是上游版本，工作区保留你的（`skip-worktree`）。

- `路径` —— 保留你的版本；sync 时上游若更新：文本自动三方合并，二进制保留你的
- `-路径` —— 本机删除（例如停用插件删掉的 manifest）；sync 后自动再删掉
- 依赖清单（`package.json` / `package-lock.json` / `requirements.txt`）不放这里，跟上游走

## 排障

| 现象 | 办法 |
|---|---|
| 不知道哪里不对 | `bash vcp-overlay/doctor.sh`，把 `vcp-overlay/doctor.log` 发给 Claude |
| 怀疑是补丁导致的问题（runtime） | 启动时加环境变量 `OVERLAY_OFF=1` 跑纯上游对比 |
| 想让任一补丁失效就拒绝启动（runtime） | `OVERLAY_STRICT=1` |
| 启动日志里的 `[overlay] ✗ …已跳过` | 该补丁锚点对不上：`node vcp-overlay/tools/check.js -v` |
| （disk）应用表现像上游原样 | `node vcp-overlay/tools/materialize.js status`；需要时 `… apply` |
| （disk）`git status` 看不到改动 | 正常：补丁文件被 `skip-worktree` 隐藏；`git ls-files -v \| grep '^S'` 可列出 |

**回退**：迁移前的状态都在 `backup/pre-overlay-*` 分支和旧分支里；`migrate.sh apply` 结束时打印了确切的回退命令。
disk 模式回退前先 `node vcp-overlay/tools/materialize.js revert`。

## 注意事项（踩过的坑）

- 脚本要在 macOS 自带的 bash 3.2 上跑：`$变量` 后紧跟中文要写成 `${变量}`；空数组用 `${arr[@]+"${arr[@]}"}`
- 脚本开了 `pipefail`：不要写 `生产者 | head` / `生产者 | grep -q`（SIGPIPE 会让脚本中途静默退出），用 `<<<` 或 `-n` 参数
- 启动脚本后面别接 `| grep`：后台服务继承管道会让命令卡住，Ctrl+C 还会连带杀掉子服务
- 不要在这两个仓库里 `git merge upstream/main`、`git pull`；只用 `bash vcp-overlay/sync.sh`
- disk 模式下不要用 `git checkout 其他分支` / `git stash` 处理被隐藏的补丁文件，先 `materialize.js revert`

## 文件清单

```
vcp-overlay/
  MODE              disk（仅 VCPChat）；没有此文件 = runtime
  LOCAL_FILES       本机专属文件 / 本机删除
  patches/          补丁（自动生成的首行带“// 自动生成”，同步时可被自动修复；手写的不会被改）
  overlay.js        runtime：内存补丁 + 传给子进程 + 写 .vcp-run/overlay-<进程>.json
  lib.js            公共：锚点匹配、模式、可补丁文件类型
  sync.sh           日常同步
  doctor.sh         一键诊断
  migrate.sh        一次性迁移
  tools/check.js    能否套上 + 语法
  tools/coverage.js 是否生效
  tools/materialize.js  disk 模式：apply / revert（含捕获手改）/ status
  tools/gen-patches.js  diff → 补丁
  tools/heal.js     同步后自动修复失效补丁
```
