---
name: vcp-overlay-kit
description: 让直接改过上游源码的 VCPToolBox / VCPChat（lioensky）fork 一条命令同步上游：把改动迁移成“定制层”（锚点补丁 + 本机专属文件），以后 rebase 同步、补丁自动重套和自动修复，不再手工解决冲突。只要用户提到 VCPToolBox、VCPChat、VCP 的 fork / 本地分支同步上游、git merge/pull/rebase upstream 冲突、“每次同步都要手动处理冲突”、想把本地改动和上游解耦，就使用本技能——即使用户没说“补丁”或“定制层”。已接入的仓库出现同步报错、CONFLICTS.md、doctor.log、补丁失效或不生效时也使用。其他 fork 了上游的 Node / Electron 项目同样适用。
---

# vcp-overlay-kit

完整操作规程在本目录的 **`AGENTS.md`**——它写给任何 AI 助手，你照它做即可。先读它的第 1 节“安全边界”。

最短路径：

```bash
bash <本技能目录>/setup.sh <用户仓库路径>
```

第一次运行会预检、安装、把改动转成补丁（只读），然后停在确认处——把“将要发生”转述给用户，同意后加 `--yes` 重跑完成迁移。已接入的仓库，同一条命令会升级工具并同步上游。

按需阅读：
- `Plugin/OverlaySync/README.md`：VCP 插件，让用户在聊天里查看状态、同步 VCPChat（接入之后的日常）
- `docs/QUICKSTART.md`：图文版新手手册。用户问“这是什么 / 怎么用 / 原理”时，引用或转述它（配图在 `docs/img/`）
- `AGENTS.md`：流程、安全边界、处理 ⏸ / ⚔️、收尾
- `references/toolkit-README.md`：装进用户仓库的说明（同步结果对照表、启动接入写法、LOCAL_FILES）
- `references/troubleshooting.md`：踩坑记录与诊断思路

如果你无法直接操作用户的机器，把本目录打包发给用户，让用户运行 `setup.sh`，出问题时让用户上传 `vcp-overlay/doctor.log`。
