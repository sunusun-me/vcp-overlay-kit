#!/usr/bin/env bash
# 一键诊断：把定制层的全部状态写进一个文件，出问题时只需上传这一个文件。
#   bash vcp-overlay/doctor.sh          → 生成 vcp-overlay/doctor.log（不改动任何东西）
set -uo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
UP="${OVERLAY_UPSTREAM:-$(cat vcp-overlay/UPSTREAM 2>/dev/null || echo upstream/main)}"
OUT=vcp-overlay/doctor.log
sec() { printf '\n===== %s =====\n' "$1"; }
{
  echo "定制层诊断  $(date '+%F %T')  $ROOT"
  sec 环境;   echo "node $(node -v)  git $(git --version | cut -d' ' -f3)  bash $BASH_VERSION  $(uname -sm)"
  echo "MODE=$(node -p "require('./vcp-overlay/lib').MODE" 2>&1)"
  sec 分支;   git branch --show-current; git --no-pager log --oneline -5
  echo "相对 $UP（本机领先 上游领先）：$(git rev-list --left-right --count "HEAD...$UP" 2>&1)"
  echo "上游最新：$(git --no-pager log --oneline -1 "$UP" 2>&1)"
  sec 未提交改动（不含未跟踪）; git -c core.quotepath=off status -s | grep -v '^??' || echo "（无）"
  sec skip-worktree 文件; git -c core.quotepath=off ls-files -v | grep '^S' | cut -c3- || echo "（无）"
  sec LOCAL_FILES; grep -v '^\s*#' vcp-overlay/LOCAL_FILES 2>/dev/null || echo "（无）"
  sec 补丁能否套上（check.js）; node vcp-overlay/tools/check.js 2>&1
  sec 补丁是否生效（coverage.js）; node vcp-overlay/tools/coverage.js 2>&1
  sec 冲突; for f in vcp-overlay/CONFLICTS.md; do [ -f "$f" ] && cat "$f" || echo "（无 $f）"; done
  [ -d vcp-overlay/CONFLICTS-local ] && find vcp-overlay/CONFLICTS-local -type f
  sec 最近日志里的 overlay 行; grep -h '\[overlay\]' .vcp-run/*.log 2>/dev/null | tail -20 || echo "（无）"
} > "$OUT" 2>&1
echo "✅ 已写入 $ROOT/$OUT （$(wc -l < "$OUT") 行）——出问题时把这个文件发给 Claude"
