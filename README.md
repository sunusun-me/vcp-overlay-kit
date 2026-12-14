# vcp-overlay-kit

**改了 VCPToolBox / VCPChat 的源码，每次同步上游都冲突？** 这个工具把你的改动变成“补丁”，以后同步上游只要一条命令，你的改动自动重新套上。

> 第一次接触？先看图文版 **[快速上手手册](docs/QUICKSTART.md)**（10 分钟，从零讲起）。

## 一句话（交给你自己的 AI）

对你的 AI 助手（Claude Code、Codex、Cursor……）说：

> **克隆 https://github.com/sunusun-me/vcp-overlay-kit，按它的 `AGENTS.md` 把我的 `~/VCPToolBox` 接入定制层。**

AI 会读规程、先给你看要做什么、征得你同意后再迁移。VCPChat 同理，把路径换掉即可。

## 一行命令（不用 AI）

```bash
git clone https://github.com/sunusun-me/vcp-overlay-kit && bash vcp-overlay-kit/setup.sh ~/VCPToolBox
```

升级工具包：在 `vcp-overlay-kit` 目录里 `git pull`。

- **第一次**：检查环境 → 把你的改动转成补丁 → 告诉你将要发生什么 → 你输入 `y` 后迁移 → 自动验证
- **以后**：同一条命令 = 升级工具 + 同步上游

Windows：在 Git Bash 里运行（安装 Git for Windows 自带）。需要 node 18+。

## 在聊天里用（VCP 插件，可选）

接入之后，可以装上 **OverlaySync** 插件，让 VCP 里的 AI 帮你看状态、同步 VCPChat：

> 看看我的 VCP 定制层状态。  /  帮我同步 VCPChat。

只读查询直接回答；同步要你给出管理员验证码才会执行。安装：管理面板 → 插件商店 → 添加源（类型选 GitHub）`https://github.com/sunusun-me/vcp-overlay-kit`；或把 `Plugin/OverlaySync/` 复制进 `VCPToolBox/Plugin/`。详见 [Plugin/OverlaySync/README.md](Plugin/OverlaySync/README.md)。

## 迁移后还需要做的

| | |
|---|---|
| **VCPToolBox** | 启动命令加一个参数：`node -r ./vcp-overlay/overlay.js server.js`（adminServer.js 也一样；pm2 / Docker / .bat 写法见 `vcp-overlay/README.md`） |
| **VCPChat** | 什么都不用改，照常启动 |
| **两者** | 推送到**你自己的**仓库：`git push -u origin <新分支名>`（如果 origin 是 lioensky 的仓库，先在 GitHub 上 fork） |

## 安全

为了让你放心把仓库交给工具（或交给 AI）：

- **只在本机运行，不上传任何东西**：联网只有两种——从 GitHub 拉取上游代码；上游依赖有变化时运行项目自己的 `npm ci`（和你手动更新上游时一样，会从 npm 下载依赖）。不推送，推送永远由你决定
- **配置不外泄**：`config.env` 等配置只在本机做合并，内容不会写进任何报告、日志或提交（API Key 不会被带进 git）
- **不碰你的数据**：聊天记录、数据库等未跟踪的数据目录不动；万一与上游新增文件同名，先自动备份再覆盖
- **处处可回退**：迁移前完整快照到 `backup/` 分支；会被覆盖的文件自动备份到 `.git/vcp-overlay-backup/`；旧分支原样保留；结束时打印回退命令
- **先预检、再动手**：补丁对不上就什么都不切换；同步失败自动撤销到同步前
- **不需要管理员权限**，不安装全局软件
- 脚本都是可读的 shell / JavaScript，几百行；建议运行前让你的 AI 先读一遍 `setup.sh`

AI 助手的权限边界写在 `AGENTS.md` 第 1 节：哪些可以直接做、哪些必须先问你、哪些绝不做。

## 原理（一段话）

你的分支 = 上游最新 + 1 个只含你自己文件的提交。你对上游文件的每处改动，存成一个“锚点补丁”：“上游里这几行唯一的文字 → 改成这样”。同步时把分支 rebase 到上游最新（天然不冲突），再把补丁套回去；上游改了补丁附近会自动三方合并修复；只有你和上游改了同一行，才需要你（或你的 AI）看一眼，而且只跳过那一个补丁，其余照常。

VCPToolBox 的补丁在启动时于内存里生效（磁盘上永远是上游原样）；VCPChat 是 Electron 应用，补丁直接写在磁盘上（git 里隐藏）。

## 目录

```
setup.sh                 一行命令入口
docs/QUICKSTART.md       图文快速上手手册（给新手）
Plugin/OverlaySync/      VCP 插件：在聊天里查看状态、同步（本仓库可直接作为插件商店的源）
AGENTS.md                给 AI 助手的操作规程（含安全边界）
SKILL.md                 Claude 技能入口（指向 AGENTS.md）
scripts/install.sh       预检 + 安装（setup.sh 会调用）
scripts/vcp-overlay/     装进你仓库的工具
references/              仓库内说明、排障手册
tests/                   在真实上游代码上的端到端测试
evals/                   AI 行为测试用例
```

## 出问题

```bash
bash ~/VCPToolBox/vcp-overlay/doctor.sh
```

把生成的 `vcp-overlay/doctor.log` 交给你的 AI（不含任何配置内容）。
