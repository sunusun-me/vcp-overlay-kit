#!/usr/bin/env bash
# 把 vcp-overlay 定制层装进一个 VCP 仓库（VCPToolBox / VCPChat / 其他 fork 了上游的 Node 项目）。
#   bash install.sh <仓库路径> [--mode runtime|disk] [--upstream <git url>]
# 只做：预检 → 复制工具 → 写 MODE → 本机忽略 doctor.log。不改动任何上游文件、不提交、不推送。
# 升级：再运行一次即可；已有的 patches/、LOCAL_FILES、MODE 不会被覆盖。
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="${1:?用法：bash install.sh <仓库路径> [--mode runtime|disk] [--upstream <git url>]}"; shift
MODE=""; UPURL=""
while [ $# -gt 0 ]; do case "$1" in
  --mode) MODE="$2"; shift 2 ;; --upstream) UPURL="$2"; shift 2 ;; *) echo "未知参数 $1"; exit 2 ;; esac; done
cd "$REPO"
ok() { echo "✅ $*"; }; warn() { echo "⚠️  $*"; }; die() { echo "❌ $*"; exit 1; }

# ---- 预检 ----
git rev-parse --show-toplevel >/dev/null 2>&1 || die "$REPO 不是 git 仓库"
[ "$(git rev-parse --show-toplevel)" = "$(pwd -P)" ] || die "请传仓库根目录：$(git rev-parse --show-toplevel)"
command -v node >/dev/null || die "没有 node（需要 18+）"
NV=$(node -p 'process.versions.node.split(".")[0]'); [ "$NV" -ge 18 ] || die "node 版本 $NV 太旧（需要 18+）"
ok "node $(node -v)，git $(git --version | cut -d' ' -f3)，bash $BASH_VERSION"

NAME=$(basename "$(pwd)")
case "$NAME" in *[Cc]hat*) GUESS=VCPChat ;; *) GUESS=VCPToolBox ;; esac
[ -f package.json ] && grep -q '"electron"' package.json && GUESS=VCPChat
EXPLICIT=0; [ -n "$UPURL" ] && EXPLICIT=1
[ -n "$UPURL" ] || UPURL="https://github.com/lioensky/${GUESS}.git"

# 上游远端：用一个“不叫 origin”的远端指向 lioensky —— origin 以后要改成用户自己的仓库，不能拿来当上游
if [ $EXPLICIT = 1 ]; then   # 显式 --upstream：用 URL 相同的远端；已有的 upstream 指向别处则停下
  UPREMOTE=$(git remote -v | awk -v u="$UPURL" '$2 == u && /\(fetch\)/ && $1 != "origin" {print $1; exit}')
  if [ -z "$UPREMOTE" ] && git remote get-url upstream >/dev/null 2>&1; then
    die "upstream 远端指向 $(git remote get-url upstream)，与 --upstream $UPURL 不同；请先 git remote set-url upstream $UPURL"
  fi
else
  UPREMOTE=$(git remote -v | awk '/lioensky\// && /\(fetch\)/ && $1 != "origin" {print $1; exit}')
fi
if [ -z "$UPREMOTE" ]; then
  git remote get-url upstream >/dev/null 2>&1 && die "已有 upstream 远端但不指向 lioensky：$(git remote get-url upstream)；请确认后用 --upstream 指定"
  if [ $EXPLICIT = 1 ]; then SRC=$UPURL; else SRC=$(git remote get-url origin 2>/dev/null | grep 'lioensky/' || echo "$UPURL"); fi
  git remote add upstream "$SRC"; UPREMOTE=upstream; ok "已添加上游远端 upstream → $SRC"
else ok "上游远端：$UPREMOTE → $(git remote get-url "$UPREMOTE")"; fi
git fetch -q "$UPREMOTE" || die "拉取上游失败（网络？）"
git rev-parse -q --verify "$UPREMOTE/main" >/dev/null || die "上游没有 main 分支；请用 OVERLAY_UPSTREAM=<远端>/<分支> 指定"

# 推送目标：origin 若指向上游，推送会被拒（或更糟：推到别人仓库）
if ORIGIN=$(git remote get-url origin 2>/dev/null); then
  if echo "$ORIGIN" | grep -q 'lioensky/'; then
    warn "origin 指向上游 ($ORIGIN)：你的定制没有地方备份。先在 GitHub 上 fork（或建私有仓库），然后："
    echo "      git remote set-url origin <你的仓库地址>"
  else ok "推送目标 origin → $ORIGIN"; fi
else warn "没有 origin 远端：你的定制只在本机。建议建一个自己的（私有）仓库作为 origin"; fi

# ---- 模式 ----
if [ -z "$MODE" ]; then
  if [ -f package.json ] && grep -q '"electron"' package.json; then MODE=disk; else MODE=runtime; fi
fi
case "$MODE" in runtime|disk) ;; *) die "--mode 只能是 runtime 或 disk" ;; esac

# ---- 安装 / 升级 ----
UPGRADE=0; [ -d vcp-overlay ] && UPGRADE=1
mkdir -p vcp-overlay
( cd "$HERE/vcp-overlay" && tar -cf - --exclude=patches --exclude=MODE --exclude=LOCAL_FILES --exclude=UPSTREAM . ) | ( cd vcp-overlay && tar -xf - )
cp "$HERE/../references/toolkit-README.md" vcp-overlay/README.md 2>/dev/null || true
if [ -d "$HERE/../docs" ]; then rm -rf vcp-overlay/docs; cp -R "$HERE/../docs" vcp-overlay/docs; fi   # 图文快速上手手册
mkdir -p vcp-overlay/patches
if [ -f vcp-overlay/MODE ]; then [ "$(cat vcp-overlay/MODE)" = "$MODE" ] || warn "保留已有模式 $(cat vcp-overlay/MODE)（本次推断为 $MODE）"
elif [ "$MODE" = disk ]; then echo disk > vcp-overlay/MODE; fi
EX="$(git rev-parse --git-dir)/info/exclude"; mkdir -p "$(dirname "$EX")"
grep -qxF 'vcp-overlay/doctor.log' "$EX" 2>/dev/null || echo 'vcp-overlay/doctor.log' >> "$EX"
grep -qxF '.vcp-run/' "$EX" 2>/dev/null || echo '.vcp-run/' >> "$EX"   # overlay.js 的运行记录（coverage.js 读它）
chmod +x vcp-overlay/*.sh
[ "$UPREMOTE" = upstream ] || { echo "$UPREMOTE/main" > vcp-overlay/UPSTREAM; ok "上游远端名为 $UPREMOTE，已记入 vcp-overlay/UPSTREAM"; }
ok "$([ $UPGRADE = 1 ] && echo 已升级 || echo 已安装) vcp-overlay/（模式：$(cat vcp-overlay/MODE 2>/dev/null || echo runtime)）"

# ---- 现状 ----
BASE=$(git merge-base HEAD "$UPREMOTE/main")
echo
echo "当前分支 $(git branch --show-current)：领先上游 $(git rev-list --count "$UPREMOTE/main..HEAD") 个提交，落后 $(git rev-list --count "HEAD..$UPREMOTE/main") 个"
echo "直接改过的上游文件：$(git diff --no-renames --name-only --diff-filter=M "$BASE" -- . ':(exclude)vcp-overlay' | grep -c . || true) 个（含未提交改动）"
echo
if [ $UPGRADE = 1 ]; then echo "下一步：git add vcp-overlay && git commit -m 'vcp-overlay 升级'"
else echo "下一步：bash vcp-overlay/migrate.sh plan   （只生成补丁和报告，不改动任何文件）"; fi
