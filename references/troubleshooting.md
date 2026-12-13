# 排障与踩坑记录

每一条都来自真实迁移（VCPToolBox 15 个补丁 + VCPChat 22 个补丁）。先跑 `bash vcp-overlay/doctor.sh`，大多数问题在 `doctor.log` 里一眼可见。

## 目录

1. 迁移阶段
2. 启动 / 生效
3. 同步阶段
4. 推送
5. 平台与 shell
6. 诊断思路

---

## 1. 迁移阶段

**plan 报告里有 ⏸（待处理）**
上游改了你改动的同一区域，锚点在新上游里找不到。处理：打开 `vcp-overlay/MIGRATE-REPORT.md` 看“你的改动”和“上游在同一区域的改动”，
然后编辑对应补丁文件里标 `pending: true` 的那一项：按新上游重写 `find`（新上游里完整、唯一的几行）和 `replace`，删掉 `pending: true`。
验证：`CHECK_REF=upstream/main node vcp-overlay/tools/check.js`（对着新上游检查）。也可以把那处改动拆成两三个更小的 edit。

**apply 预检失败：`❌ 预检没过，什么都没切换`**
安全：没有建分支、没有切换、工作区未动。按报错修补丁后重跑 `apply`（不用重跑 plan）。重跑是幂等的：`LOCAL_FILES` 去重；`.git/info/exclude` 可能多一份重复规则，无害。

**`套上后语法错误：Cannot use import statement outside a module`**
旧版 check.js 只按 CommonJS 检查，ES 模块（Electron 渲染进程）会误报。当前版本先按 CommonJS、再按 ES 模块检查；若仍报错，就是真的语法错误。

**迁移把删掉的文件“复活”了 / 删掉了本机配置**
提交里删除的上游文件分三种，apply 会自动区分：磁盘上也没有 → 记为 `-路径`（本机删除）；磁盘上还在且与上游相同 → 不处理；
磁盘上还在但不同（典型：`git rm --cached` 过的 `config.env`）→ 记为本机专属文件，保留磁盘版本。

**`git checkout -f` 会覆盖“未跟踪、但上游有同名文件”的本机文件**
apply 会自动备份到 `.git/vcp-overlay-backup/`（当前版本）；旧版需要手动：
```bash
comm -12 <(git ls-files --others | sort) <(git ls-tree -r --name-only upstream/main | sort) > /tmp/collide.txt
[ -s /tmp/collide.txt ] && tar -czf ~/overlay-untracked-backup.tgz -T /tmp/collide.txt
```

**依赖**
只改了 `package-lock.json`（`package.json` 没动）→ lock 还原为上游，不重装（node_modules 照旧能用）。
`package.json` 改了 → 还原并 `npm ci`；需要保留自己的依赖时用 `MIGRATE_KEEP_PKG=1`。
新版 npm 可能跳过安装脚本：原生模块（如 better-sqlite3）用 `node -e "require('better-sqlite3')"` 验证；Electron 二进制缺失时 `node node_modules/electron/install.js`（sync.sh 会自动补）。

**Electron 应用迁移前要先退出**（磁盘模式会改写它正在读的文件）。

## 2. 启动 / 生效

**加了 `-r vcp-overlay/overlay.js` 后服务起不来：`MODULE_NOT_FOUND`**
`-r` 指向的文件不存在（工具包还没装到这个目录，或路径相对于错误的工作目录）。启动脚本里写成条件式，文件不在就跳过：
```bash
node $([ -f "$DIR/vcp-overlay/overlay.js" ] && echo -r "$DIR/vcp-overlay/overlay.js") server.js
```

**`check.js` 全部可用，但功能没变化**
“能套上”≠“生效了”。`node vcp-overlay/tools/coverage.js`：
- `从未被加载`：对应代码还没被触发（按需加载的插件），或跑在没带 overlay 的进程里。VCP 的同步/异步插件是 server 另起的 `node xxx.js` 子进程；当前 overlay 会经 `NODE_OPTIONS` 自动传下去，旧版不会。
- 运行记录的 pid 已退出：服务重启过，等新进程跑 3 秒再看。
- 进程根本没有记录：启动命令没带 `-r`（检查 pm2 / Docker / 启动脚本到底执行了什么：`ps -o args= -p <pid>`）。

**插件输出被污染（JSON 解析失败）**：overlay 的摘要只打到 stderr；如果你手写补丁往 stdout 打印，会破坏 stdio 插件协议。

**磁盘模式：应用表现像上游原样** → `node vcp-overlay/tools/materialize.js status`；`… apply` 重新写回。

## 3. 同步阶段

**sync 显示“变基到上游最新（N 个新提交）”，但 HEAD 没动**
旧版 bug：`set -o pipefail` 下 `git log | head -5` 在新提交 >5 个时被 SIGPIPE 杀掉，脚本静默退出。当前版本已修。
自查：`git merge-base --is-ancestor upstream/main HEAD && echo 已同步`。

**`❌ 这些上游文件被直接改了`**：守卫拦截，什么都没变。代码文件：runtime 模式用 `migrate.sh plan/apply` 转补丁；磁盘模式会自动捕获，出现在这里的是不可补丁类型（如 package.json、二进制）——还原它，或写进 `LOCAL_FILES`。

**`⚔️ … CONFLICTS.md`**：你和上游改了同一行。只有这个补丁被跳过（同一补丁的多处 edit 原子生效，所以同文件其他改动也暂停）。
处理：磁盘模式直接改文件，下次 sync 自动捕获；或按 `CONFLICTS.md` 的冲突标记改补丁。git 把“相邻行都被改”也算冲突，heal 会先尝试缩小锚点重新定位，所以真正出现在这里的通常是真冲突。

**`⚔️ config.env：…合并稿在 CONFLICTS-local/`**：本机配置与上游改了同一处，已保留你的版本；对照合并稿手工补上上游新增的键。

**变基冲突 `❌ 变基冲突`**：已自动 `rebase --abort`，回到同步前。通常是有人在本机提交里改了上游文件。`doctor.log` 里看最近提交。

## 4. 推送

**`Permission to lioensky/VCPChat.git denied` / 403**
`origin` 指向的是上游。这是好事——否则你的定制可能被推到别人的仓库。先 fork（或建私有仓库），然后：
```bash
git remote set-url origin git@github.com:<你>/<仓库>.git
git push -u origin <分支>
```
每次 sync 会变基，之后推送用 `git push --force-with-lease`。

注意：GitHub 上公开仓库的 fork 只能是公开的。定制里有个人配置时，建**私有仓库**（`gh repo create <你>/<名字> --private`）而不是点 Fork。

**推送前/后发现报告被提交过（旧版本工具的问题）**
早期版本的 `MIGRATE-REPORT.md` 会写入配置的改动内容（可能含 API Key），且可能随 `git add vcp-overlay` 进入提交。检查与清理：
```bash
git log --oneline --all -- vcp-overlay/MIGRATE-REPORT.md vcp-overlay/CONFLICTS.md      # 有输出 = 进过提交
git filter-branch -f --index-filter 'git rm -q --cached --ignore-unmatch vcp-overlay/MIGRATE-REPORT.md vcp-overlay/CONFLICTS.md' upstream/main..HEAD
git update-ref -d refs/original/refs/heads/$(git branch --show-current)
git log --oneline --all -- vcp-overlay/MIGRATE-REPORT.md vcp-overlay/CONFLICTS.md      # 应为空；仍有输出说明别的分支也带着
git push --force-with-lease                                                             # 已推送过才需要
```
仓库公开过（或不确定）：把报告里出现过的 Key 全部作废重建——旧提交在 GitHub 上按哈希仍可能被打开，也可能早被别人拉取。

## 5. 平台与 shell

**复制来的命令报 `invalid value … for '--time <FIELD>'` 之类的怪错**
终端里的 `ls`、`cat` 等被别名换成了 eza、bat（不少一键装机配置会这样做），参数含义不同。`type ls` 可确认。解决：`~/.zshrc` 末尾加 `unalias ls 2>/dev/null`，日常改用 `l`/`ll`；或临时写 `command ls`。脚本不受影响（别名只在交互式终端生效）。

- **macOS 自带 bash 3.2**：`$变量` 后紧跟中文会被当成变量名一部分（写 `${变量}`）；`set -u` 下空数组展开报错（用 `${arr[@]+"${arr[@]}"}`）。工具包已按此编写；手改脚本时注意。
- **pipefail**：不要写 `生产者 | head` / `生产者 | grep -q`，用 `<<<` 或命令自带的 `-n`/`-5`。
- **Windows**：在 Git Bash 里运行 `.sh`；CRLF 文件会保持 CRLF。
- **`启动脚本 | grep …` 会卡住**：后台服务继承了管道；此时 Ctrl+C 会把整个进程组（包括子服务）一起杀掉。
- 用户粘贴多行命令时末尾常带进多余字符（如 `-15v`、`.logv`）：给用户的命令尽量短，或让他运行脚本文件。

## 6. 诊断思路（从这次迁移学到的）

- **先确认实际运行的是哪一份**：同一组件可能有多个副本（本次 broker 在仓库内、仓库外各有一份，修了不运行的那份）。看启动脚本里解析后的真实路径、`ps -o args=` 和日志，再动手修。
- **先读用户仓库自己的约定**（docs、CLAUDE.md、近期提交说明）：例如有人明确“禁止 merge 上游”，方案必须用 rebase。
- **子进程的输出被 `piped()`/重定向吞掉时，先把它导到日志文件**，原因往往就在里面（本次 broker 超时的真因是子进程启动即 panic）。
- **用真实上游代码测试**：lioensky 的仓库是公开的；在动用户的仓库之前，克隆上游、造一组同形态的改动，把 plan → apply → sync 跑一遍。模拟数据测不出 ESM、CRLF、>5 个提交这类问题。
