# AGENTS.md —— 给 AI 助手的操作规程

> 读者：被用户请来处理 VCP 仓库的 AI 助手（Claude、Codex、Cursor、Copilot、Gemini……任何能读文件、能执行 shell 的都行）。
> 用户通常只会对你说一句话，例如：**「克隆 https://github.com/sunusun-me/vcp-overlay-kit，按它的 AGENTS.md 把我的 ~/VCPToolBox 接入定制层」**。还没有本目录时，先 `git clone https://github.com/sunusun-me/vcp-overlay-kit`（放在用户仓库之外）。
> 读完本文件就能独立完成。工具都在本目录，不需要联网下载任何别的东西。

## 0. 这是什么，为什么这样做

用户 fork 了 lioensky 的 VCPToolBox / VCPChat，并**直接改了上游文件**，于是每次同步上游都冲突。
本工具把这些改动变成 `vcp-overlay/patches/` 里的**锚点补丁**（“上游里这几行唯一的文字 → 改成这样”），用户分支变成“上游最新 + 1 个只含自己文件的提交”。
之后同步 = `git rebase`（天然不冲突）+ 自动重套补丁 + 自动修复补丁。只有用户和上游改了同一行，才需要人（或你）看一眼。

两种模式由 `setup.sh` 自动判断：VCPToolBox 用 **runtime**（启动时 `node -r vcp-overlay/overlay.js` 在内存里套补丁）；VCPChat 等 Electron 项目用 **disk**（补丁写进磁盘，`skip-worktree` 隐藏）。

> 用户是新手、想先弄懂原理：让他看 `docs/QUICKSTART.md`（图文版，接入后也在 `vcp-overlay/docs/` 里）。

## 1. 安全边界（先读这一节）

用户把仓库交给你，你要让他放心。

**可以直接做**（只读或可完全回退）：
- 阅读本目录的脚本（建议先读 `setup.sh`、`scripts/install.sh`，都很短）
- 运行 `bash setup.sh <仓库> `（不带 `--yes`）、`migrate.sh plan`、`check.js`、`coverage.js`、`doctor.sh`、`materialize.js status`
- 编辑 `vcp-overlay/patches/*.js`（处理 ⏸ / ⚔️）

**先征得用户同意再做**：
- 迁移（`setup.sh --yes` 或 `migrate.sh apply`）：会切换分支。先把 setup 打印的“将要发生”转述给用户
- 修改用户的启动脚本（加 `-r vcp-overlay/overlay.js`）
- `git push`（包括同步后的 `--force-with-lease`）、改 `origin`

**不要做**：
- 不读取、不打印、不外发任何配置内容（`config.env`、`.env`、`*.json` 配置、`CONFLICTS-local/` 里的合并稿）——里面可能有 API Key。需要判断时只看文件名、行数
- 不 `git merge` / `git pull` 上游，不 `git reset --hard`、`git clean`、`git branch -D`、`git stash drop`
- 不推送到 lioensky 的仓库；不提交 `vcp-overlay/MIGRATE-REPORT.md`、`CONFLICTS*`、`doctor.log`（工具自带 `.gitignore` 已排除）
- 不用 sudo，不全局安装任何东西，不改系统设置
- 不动未跟踪的数据目录（VCPChat 的 `AppData/`、VCPToolBox 的数据库/日志等）

工具本身的保证：迁移前把全部状态（含未提交改动）快照到 `backup/pre-overlay-*` 分支；会被覆盖的未跟踪文件自动备份到 `.git/vcp-overlay-backup/`；预检不过就什么都不切换；结束时打印回退命令；同步失败自动撤销。

## 2. 标准流程

```bash
bash <本目录>/setup.sh <仓库路径>
```

按输出走：

| setup 停在 | 你要做的 |
|---|---|
| `❌`（预检失败：不是 git 仓库、node<18、拉不到上游…） | 按提示修环境，告诉用户原因 |
| `⚠️ origin 指向上游` | 告诉用户：定制没有备份处，推送会 403。建议先 fork 或建私有仓库，再 `git remote set-url origin <地址>`（征得同意） |
| `⏸ 有改动和上游的新改动重叠` | 见第 3 节，处理后重跑同一命令 |
| `继续？输入 y 确认` / `非交互运行：确认后加 --yes 重跑` | 把“将要发生”转述给用户，同意后加 `--yes` 重跑。磁盘模式先请用户退出应用 |
| `完成。剩下的事` | 见第 4 节 |

## 3. 处理 ⏸（迁移时的重叠）

`vcp-overlay/MIGRATE-REPORT.md` 里每个 `## ⏸` 给出“你的改动”和“上游在同一区域的改动”。对应补丁文件 `vcp-overlay/patches/<路径用__连接>.js` 里有一项 `pending: true`。

1. 理解双方意图：用户想改什么、上游改了什么。不要机械拼接
2. 打开新上游的该文件（`git show upstream/main:<路径>`；上游远端名见 `vcp-overlay/UPSTREAM`，默认 `upstream/main`），找到对应位置
3. 改写这一项：`find` = 新上游里**完整、唯一**的若干行（整行），`replace` = 合并了用户意图的新内容；删掉 `pending: true`
4. 验证：`CHECK_REF=upstream/main node vcp-overlay/tools/check.js` 全部 ✅
5. 重跑 `bash <本目录>/setup.sh <仓库>`（它会识别“⏸ 已处理”，不会重新生成覆盖你的修改）

一处太大就拆成几个小 edit。实在判断不了用户意图，就问用户。

## 4. 收尾

- **runtime（VCPToolBox）**：`server.js` 和 `adminServer.js` 的启动都要预加载 overlay。找到用户实际的启动方式（启动脚本 / `package.json` scripts / pm2 / Docker / `.bat`；用 `ps -o args= -p <pid>` 看真实进程），写法见 `vcp-overlay/README.md` 的「启动接入」。**写成条件式**（文件不存在就不加），否则工具没装好时服务起不来。改之前征得同意。
  重启后 3 秒运行 `node vcp-overlay/tools/coverage.js`：插件补丁显示“从未被加载”通常只是还没被调用。
- **disk（VCPChat）**：无需改启动。请用户把改过的功能点一遍。
- 推送：征得同意后 `git push -u origin <新分支>`（origin 必须是用户自己的仓库）。
- 告诉用户以后只需一条命令：`bash <本目录>/setup.sh <仓库>`（已接入的仓库会自动升级工具 + 同步上游）。
- 用户把定制层目录改过名（不叫 `vcp-overlay/`）：setup.sh 会识别并停下、不做改动；这种仓库直接用它自己的 `<目录>/sync.sh`。

## 5. 日常同步时的问题

同步输出与处理办法的对照表在 `vcp-overlay/README.md`「同步结果怎么看」。要点：

- `⚔️ … CONFLICTS.md`：用户和上游改了同一行，**只有这一个补丁**被跳过，其余照常。读 `CONFLICTS.md`（只含代码），按冲突标记更新补丁；disk 模式也可以直接把文件改成想要的样子，下次同步自动捕获。**不要 `git merge`**
- `⚔️ … CONFLICTS-local/`：本机配置和上游改了同一处，已保留用户版本。这类文件可能含密钥：**不要读内容**，请用户自己对照合并稿补上上游新增的配置项
- `📌 … 已记为本机专属`：VCP 自己写了受跟踪的配置（启动时的配置迁移、管理面板、插件商店），未提交的非代码文件会自动记入 `LOCAL_FILES`，无需处理
- `❌ 这些上游文件被直接改了`：守卫拦截、什么都没变（只剩代码文件或已提交的改动）。代码 → runtime 模式重跑 setup（会转补丁）；`package.json` 等 → 还原或写进 `vcp-overlay/LOCAL_FILES`
- 任何不明情况：`bash vcp-overlay/doctor.sh`，读 `vcp-overlay/doctor.log`（不含配置内容）

更多踩坑与诊断思路：`references/troubleshooting.md`。

## 5.5 VCP 插件 OverlaySync（可选）

用户想“在聊天里同步”时，介绍并（征得同意后）安装 `Plugin/OverlaySync/`：复制到 `VCPToolBox/Plugin/OverlaySync/`。和 VCPToolBox 放在同一目录下、已接入的仓库（如 VCPChat）会被自动找到；不在同一目录时才按其 README 写 `config.env`（`OVERLAY_REPOS` 填 VCPChat 路径；只写路径，不碰其他配置），并提醒用户在 Agent 提示词里加 `{{VCPOverlaySync}}`。它只覆盖接入后的日常：`Status` 只读，`Sync` 需要用户给出管理员验证码。你（或 VCP 里的 AI）**绝不猜测、记录或复用验证码**。

## 6. 工作方式上的建议

- 先读用户仓库自己的约定（docs、AGENTS.md/CLAUDE.md、近期提交说明），服从它们
- 修问题前先确认**实际在运行的是哪一份**（同一组件可能有多个副本）
- “能套上”（check）≠“生效了”（coverage）
- 给用户的命令要短；用户贴回来的输出常被截断，宁可让他跑 `doctor.sh` 上传一个文件
