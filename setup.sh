#!/usr/bin/env bash
# 一行命令：bash setup.sh [仓库路径，默认当前目录] [--yes]
#   第一次：预检 → 安装 → 生成补丁（只读）→ 你确认 → 迁移 → 验证
#   之后  ：升级工具 → 同步上游
# 安全边界：不推送、不删分支、不碰未跟踪的数据目录、不读取配置内容、不需要 sudo；
#          迁移前自动备份，结束时打印回退命令；唯一的不可逆前一步（切分支）会先征求你同意。
set -euo pipefail
KIT="$(cd "$(dirname "$0")" && pwd)"
REPO="."; YES=0; ARGS=(); NEXT=""
for a in "$@"; do
  if [ -n "$NEXT" ]; then ARGS+=("$a"); NEXT=""; continue; fi
  case "$a" in --yes|-y) YES=1 ;; --mode|--upstream) ARGS+=("$a"); NEXT=1 ;; -*) echo "未知参数 $a"; exit 2 ;; *) REPO="$a" ;; esac
done
cd "$REPO"; REPO="$(pwd)"
hr() { printf '\n━━ %s ━━\n' "$1"; }

# ---------- 已接入：升级 + 同步 ----------
if git ls-files --error-unmatch vcp-overlay/lib.js >/dev/null 2>&1; then
  hr "已接入定制层：升级工具并同步上游"
  bash "$KIT/scripts/install.sh" "$REPO" ${ARGS[@]+"${ARGS[@]}"} | grep -E '^(✅|⚠️|❌)' || true
  if [ -n "$(git status --porcelain -- vcp-overlay ':!vcp-overlay/patches')" ]; then
    git add vcp-overlay && git commit -q -m "vcp-overlay：升级工具" -- vcp-overlay && echo "✅ 工具已升级并提交"
  fi
  bash vcp-overlay/sync.sh
  exit $?
fi

# ---------- 定制层目录被改过名：本工具包按 vcp-overlay/ 工作，不在旁边再装一份 ----------
for d in */; do d=${d%/}; [ "$d" = vcp-overlay ] && continue
  if git ls-files --error-unmatch "$d/lib.js" "$d/sync.sh" "$d/tools/check.js" >/dev/null 2>&1; then
    echo "⚠️  这个仓库已接入定制层，目录名是 $d/（不是 vcp-overlay/）。为免装出第二份，本命令不做任何改动。"
    echo "   同步上游：cd \"$REPO\" && bash $d/sync.sh"
    exit 1
  fi
done

# ---------- 第一次：接入 ----------
hr "1/4 预检与安装（不改动你的代码）"
bash "$KIT/scripts/install.sh" "$REPO" ${ARGS[@]+"${ARGS[@]}"} | grep -v "^下一步"

hr "2/4 把你的改动转成补丁（只读；状态已快照到 backup/ 分支）"
STATE="$(git rev-parse --absolute-git-dir)/vcp-overlay-migrate"
if [ -f "$STATE" ] && grep -q '^## ⏸' vcp-overlay/MIGRATE-REPORT.md 2>/dev/null && ! grep -rqs 'pending: true' vcp-overlay/patches; then
  echo "✅ 上次的 ⏸ 已全部处理，沿用现有补丁（不重新生成，以免覆盖处理结果）"
  UP=$(cat vcp-overlay/UPSTREAM 2>/dev/null || echo upstream/main)
  if ! CHECK_REF="$UP" node vcp-overlay/tools/check.js > /tmp/vcp-overlay-check.$$ 2>&1; then
    grep -E '❌|第 ' /tmp/vcp-overlay-check.$$; rm -f /tmp/vcp-overlay-check.$$
    echo "⏸ 处理后的补丁对新上游还套不上，请再检查（CHECK_REF=$UP node vcp-overlay/tools/check.js -v）。什么都没改动。"; exit 1
  fi
  tail -n 1 /tmp/vcp-overlay-check.$$; rm -f /tmp/vcp-overlay-check.$$
elif bash vcp-overlay/migrate.sh plan | sed -n '/^| 文件/,$p' | grep -v '^下一步' && grep -rqs 'pending: true' vcp-overlay/patches; then
  echo
  echo "⏸ 有改动和上游的新改动重叠，需要先处理（详情：vcp-overlay/MIGRATE-REPORT.md）。"
  echo "  交给你的 AI：「按 vcp-overlay-kit/AGENTS.md 的“处理 ⏸”一节，处理 $REPO 的待处理补丁」"
  echo "  处理完重新运行本命令。到目前为止什么都没改动。"
  exit 1
fi

hr "3/4 迁移（会切换到新分支）"
MODE=$(cat vcp-overlay/MODE 2>/dev/null || echo runtime)
echo "将要发生："
echo "  • 新建分支 local/overlay-$(date +%Y%m%d)：上游最新 + 你自己的文件 + vcp-overlay/（一个提交）"
echo "  • 当前分支 $(git branch --show-current) 原样保留；含未提交改动的完整快照已在 backup/ 分支"
echo "  • 会被覆盖的未跟踪文件先自动备份到 .git/vcp-overlay-backup/"
[ "$MODE" = disk ] && echo "  • 磁盘模式：请先退出这个应用（VCPChat），迁移会改写它正在用的文件"
if [ "$YES" != 1 ]; then
  if [ -t 0 ]; then read -r -p "继续？输入 y 确认：" ans; [ "$ans" = y ] || { echo "已取消，什么都没改动。"; exit 1; }
  else echo "（非交互运行：确认后加 --yes 重跑）"; exit 1; fi
fi
bash vcp-overlay/migrate.sh apply | grep -vE '^\s*$|验证：|满意后推送：'

hr "4/4 验证"
dirty=$(git status --porcelain | grep -v '^??' || true)
[ -z "$dirty" ] && echo "✅ git 工作区干净" || { echo "⚠️  还有改动："; echo "$dirty"; }
node vcp-overlay/tools/check.js | tail -n 1
[ "$MODE" = disk ] && node vcp-overlay/tools/materialize.js status | grep -c '✅' | xargs -I{} echo "✅ {} 个文件已套上补丁"

hr "完成。剩下的事"
if [ "$MODE" = runtime ]; then
  echo "1. 启动命令加上预加载（server.js 和 adminServer.js 都要）："
  echo "     node -r ./vcp-overlay/overlay.js server.js"
  echo "   pm2 / Docker / Windows 写法见 vcp-overlay/README.md「启动接入」。重启后运行 node vcp-overlay/tools/coverage.js 确认生效。"
else
  echo "1. 正常启动应用即可（补丁已在磁盘上）。以后可以直接改文件，同步时会自动转成补丁。"
fi
echo "2. 推送到你自己的仓库（origin 不能是 lioensky）：git push -u origin $(git branch --show-current)"
echo "3. 以后同步上游：再运行一次同样的命令 —— bash $KIT/setup.sh $REPO"
echo "看不懂某一步？图文手册：vcp-overlay/docs/QUICKSTART.md"
