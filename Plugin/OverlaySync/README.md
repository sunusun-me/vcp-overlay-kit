# OverlaySync：在聊天里查看和同步定制层

让 VCP 里的 AI 帮你回答“我的 VCP 落后上游多少？补丁还好吗？”，并在你同意后同步 VCPChat。

> 前提：仓库已经按 vcp-overlay-kit 接入定制层（第一次接入需要人确认，插件不做）。

## 它能做什么

| 命令 | 作用 | 需要验证码 |
|---|---|---|
| `Status` | 每个仓库：落后上游几个提交、补丁现在是否可用、**下次同步预计有几个补丁要处理**、有没有未处理的冲突 | 否（只读） |
| `Sync` | 把指定仓库同步到上游最新并重新贴上补丁；失败自动撤回 | **是** |

不做的事：不推送、不 `merge`、不读取任何配置内容、不执行任意命令；VCPToolBox 不在运行中同步自己（会告诉你正确做法）。

## 安装

**方式 1：插件商店**（推荐）
管理面板 → 插件商店 → 添加源 → 类型选 GitHub，填写 `https://github.com/sunusun-me/vcp-overlay-kit` → 找到 OverlaySync → 安装。

**方式 2：手动**
把本目录复制到 `VCPToolBox/Plugin/OverlaySync/`，VCPToolBox 会自动加载（无需重启）。

## 配置（多数人不用配）

插件自动管理：VCPToolBox 自身 + **和它放在同一个目录下**、已接入定制层的仓库（例如 `~/VCP/VCPToolBox` 旁边的 `~/VCP/VCPChat`）。定制层目录改过名也能认出来。

VCPChat 放在别处时，复制 `config.env.example` 为 `config.env`：

```env
OVERLAY_REPOS=/Users/me/Documents/Project/VCPChat
```

> 从插件商店**更新**插件时，VCPToolBox 会把旧目录（连同 `config.env`）整个挪进 `Plugin/.backup/`。不想每次更新后重写，可以把这一行写进 VCPToolBox 根目录的 `config.env`，效果相同。

VCPChat 必须和 VCPToolBox 在**同一台电脑**上，插件才能管理它。

## 让 AI 能用它

在 Agent 的系统提示词里加入占位符：

```
{{VCPOverlaySync}}
```

然后就可以说：

> 看看我的 VCP 定制层状态。
> 帮我同步 VCPChat。（AI 会向你要验证码）

## 安全

- **验证码**：`Sync` 必须带上管理员验证码（管理面板首页显示的 6 位数字，每小时更新）。AI 不知道验证码，只能向你要，所以每次同步都需要你本人确认。
- **再加一道人工审批（可选）**：管理面板 → 工具审批 → 开启，并把 `OverlaySync:Sync` 加入审批列表。之后每次同步都会弹窗等你点“批准”。
- **同一仓库不会同时跑两次同步**（有锁文件）。
- 同步输出只包含文件名和补丁名，不包含配置内容。

## VCPToolBox 自身怎么同步

服务运行中不能同步自己（会改动正在运行的代码和依赖）。在启动脚本里、启动服务之前加一行：

```bash
bash vcp-overlay/sync.sh
```

这样每次启动都会先同步。`Status` 会照常显示 VCPToolBox 的状态，提醒你什么时候该重启。

VCP 运行时自己会改写几个受 git 跟踪的配置（启动时的配置迁移、在插件商店添加源、管理面板保存设置）。同步时它们会被自动记为本机专属（输出里的 `📌`），保留你的版本，不会拦住同步。

## 自测

```bash
cd VCPToolBox/Plugin/OverlaySync
echo '{"command":"Status"}' | PROJECT_BASE_PATH=../.. node OverlaySync.js
```

（直接运行时不会读取本目录的 `config.env`；同级目录的仓库照样会被找到。）

## 实测

0.2.0 在真实运行的 VCPToolBox（上游 2026-12-14 版本，带 `-r overlay.js` 启动）里验证过：插件被加载并热重载；`{{VCPOverlaySync}}` 展开进系统提示词；AI 发出的 `Status` / `Sync` 调用被执行、结果回灌给 AI；缺验证码 / 错验证码 / 同步自身 / 未知仓库都被正确拒绝；带正确验证码真实同步了 VCPChat（磁盘模式）；`OverlaySync:Sync` 审批规则命中 `Sync`、不命中 `Status`；插件商店添加本仓库为 GitHub 源后能列出并安装 OverlaySync。
