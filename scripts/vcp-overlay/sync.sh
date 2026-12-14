#!/usr/bin/env bash
# 日常同步上游：一条命令，不需要人工介入。
#   bash vcp-overlay/sync.sh
# 1) 守卫：上游文件不应被直接修改（定制在 vcp-overlay/patches；本机专属文件在 vcp-overlay/LOCAL_FILES）
# 2) git rebase upstream/main（不 merge）—— 你的提交不碰上游文件，不会冲突
# 3) 本机专属文件：和上游三方合并（文本）/ 保留你的版本（二进制）
# 4) 检查补丁；失效的自动三方合并修复
# 5) 按改动自动重装依赖 / 重编 Rust / 重建管理面板
set -euo pipefail
IFS=$'\n'
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
UP="${OVERLAY_UPSTREAM:-$(cat vcp-overlay/UPSTREAM 2>/dev/null || echo upstream/main)}"
G() { git -c core.quotepath=off "$@"; }
LF=$(grep -v '^\s*#' vcp-overlay/LOCAL_FILES 2>/dev/null | sed 's/[[:space:]]*$//' | grep . || true)
LOCALS=$(printf '%s\n' $LF | grep -v '^-' || true)              # 保留你的版本
DELS=$(printf '%s\n' $LF | grep '^-' | cut -c2- || true)         # 本机删除（如停用插件删掉的 manifest）
# 注意：本脚本开了 pipefail，“生产者 | grep -q/head” 会因 SIGPIPE 误判甚至让 set -e 中途退出，一律用 <<< 代替管道
is_local() { grep -qxF -- "$1" <<<"$LOCALS
$DELS"; }
STASH="$(git rev-parse --git-dir)/vcp-overlay-local"

git fetch "${UP%%/*}" --quiet
BASE=$(git merge-base HEAD "$UP")

# 0) 磁盘模式：手改先捕获成补丁，补丁文件暂时还原成上游；退出时（成功或失败）一律重新写回
MODE=$(node -p "require('./vcp-overlay/lib').MODE")
if [ "$MODE" = disk ]; then
  trap 'node vcp-overlay/tools/materialize.js apply || echo "⚠️  有补丁没套上，见上面的 ✗"' EXIT
  node vcp-overlay/tools/materialize.js revert --up "$UP"
  if [ -n "$(git status --porcelain -- vcp-overlay/patches)" ]; then
    git add vcp-overlay/patches && git commit -q -m "overlay: 捕获本机手改为补丁" -- vcp-overlay/patches && echo "   （已提交到本机分支）"
  fi
fi

# 1) 守卫
ALLOW="$(cat vcp-overlay/ALLOW_MODIFIED 2>/dev/null || true)"
bad=(); allowed=()
for f in $( { G diff --name-only --diff-filter=M "$BASE" HEAD; G diff --name-only --diff-filter=M HEAD; } | sort -u ); do
  git cat-file -e "$UP:$f" 2>/dev/null || continue
  is_local "$f" && continue
  if grep -qxF -- "$f" <<<"$ALLOW"; then allowed+=("$f"); else bad+=("$f"); fi
done
# 1b) 未提交的非代码文件（VCP 启动时的配置迁移、管理面板/插件商店保存的 JSON 等）= 本机配置：
#     自动记入 LOCAL_FILES（保留你的版本，上游更新时三方合并），不拦同步。代码文件仍然拦下。
if [ ${#bad[@]} -gt 0 ]; then
  PAT=$(node -p "require('./vcp-overlay/lib').PATCHABLE.source")
  WT=$(G diff --name-only --diff-filter=M HEAD); CM=$(G diff --name-only --diff-filter=M "$BASE" HEAD)
  auto=(); rest=()
  for f in "${bad[@]}"; do
    if [[ ! "$f" =~ $PAT ]] && grep -qxF -- "$f" <<<"$WT" && ! grep -qxF -- "$f" <<<"$CM"; then auto+=("$f"); else rest+=("$f"); fi
  done
  if [ ${#auto[@]} -gt 0 ]; then
    touch vcp-overlay/LOCAL_FILES
    grep -q '^#' vcp-overlay/LOCAL_FILES || printf '%s\n' '# 本机专属文件：保留你的版本；sync 时上游若有更新，文本自动三方合并，二进制保留你的' >> vcp-overlay/LOCAL_FILES
    printf '%s\n' "${auto[@]}" >> vcp-overlay/LOCAL_FILES
    git add vcp-overlay/LOCAL_FILES && git commit -q -m "overlay: 本机配置文件记入 LOCAL_FILES" -- vcp-overlay/LOCAL_FILES
    LOCALS=$(printf '%s\n' $LOCALS "${auto[@]}" | grep . || true)
    git update-index --skip-worktree -- "${auto[@]}"
    echo "📌 这些配置文件被本机改过（多半是 VCP 运行或管理面板写的），已记为本机专属（写进 vcp-overlay/LOCAL_FILES）："
    printf '   %s\n' "${auto[@]}"
  fi
  bad=(${rest[@]+"${rest[@]}"})
fi
if [ ${#bad[@]} -gt 0 ]; then
  echo "❌ 这些上游文件被直接改了，同步可能冲突："; printf '   %s\n' ${bad[@]+"${bad[@]}"}
  echo "   处理：代码改动用 bash vcp-overlay/migrate.sh plan 转成补丁（磁盘模式下 sync 会自动捕获）；配置/二进制写进 vcp-overlay/LOCAL_FILES"
  exit 1
fi
[ ${#allowed[@]} -gt 0 ] && { echo "⚠️  允许直接修改的上游文件（可能冲突）："; printf '   %s\n' ${allowed[@]+"${allowed[@]}"}; }

N=$(git rev-list --count "HEAD..$UP")
BEFORE=$(git rev-parse HEAD)
if [ "$N" = 0 ]; then
  echo "✅ 已是最新"
else
  # 3a) 本机专属文件先放一边，工作区还原成提交里的上游版本，合并才不会被它们挡住
  rm -rf "$STASH"; mkdir -p "$STASH"
  for f in $LOCALS; do
    [ -e "$f" ] || continue
    mkdir -p "$STASH/$(dirname "$f")"; cp -p "$f" "$STASH/$f"
    git update-index --no-skip-worktree -- "$f" 2>/dev/null || true
    git checkout HEAD -- "$f" 2>/dev/null || true
  done
  for f in $DELS; do   # 本机删除的文件先放回，变基完再删
    git update-index --no-skip-worktree -- "$f" 2>/dev/null || true
    git checkout HEAD -- "$f" 2>/dev/null || true
  done
  re_delete() { for f in $DELS; do rm -f "$f"; git update-index --skip-worktree -- "$f" 2>/dev/null || true; done; true; }
  put_back() { for f in $LOCALS; do [ -e "$STASH/$f" ] && cp -p "$STASH/$f" "$f" && git update-index --skip-worktree -- "$f" 2>/dev/null; done; re_delete; }

  # 2) 变基到上游（不 merge）：你的提交只动自己的文件，所以不会冲突
  echo "▶ 变基到上游最新（$N 个新提交）"
  git --no-pager log --oneline --no-merges -5 "HEAD..$UP"
  if ! git rebase --autostash -q "$UP"; then
    echo "❌ 变基冲突："; G diff --name-only --diff-filter=U
    git rebase --abort; put_back; echo "   已撤销，工作区回到同步前"; exit 1
  fi
  echo "   （分支历史已改写，推送用：git push --force-with-lease）"

  # 3b) 本机专属文件：上游没动 → 放回你的；上游动了 → 文本三方合并，二进制保留你的
  for f in $LOCALS; do
    [ -e "$STASH/$f" ] || continue
    if G diff --quiet "$BEFORE" HEAD -- "$f"; then cp -p "$STASH/$f" "$f"
    elif grep -q '^-' <<<"$(G diff --numstat "$BEFORE" HEAD -- "$f")"; then
      cp -p "$STASH/$f" "$f"; echo "⚠️  ${f}：上游更新了这个二进制，保留了你本机的版本（需要的话重新编译）"
    else
      tmp=$(mktemp); git show "$BEFORE:$f" > "$tmp.base"
      if git merge-file -p "$STASH/$f" "$tmp.base" "$f" > "$tmp" 2>/dev/null; then
        cp "$tmp" "$f"; echo "🩹 ${f}：上游有更新，已和你的本机版本自动合并"
      else
        mkdir -p vcp-overlay/CONFLICTS-local/"$(dirname "$f")"; cp "$tmp" "vcp-overlay/CONFLICTS-local/$f"
        cp -p "$STASH/$f" "$f"
        echo "⚔️  ${f}：你和上游改了同一处，先保留你的版本；合并稿（带冲突标记）在 vcp-overlay/CONFLICTS-local/$f"
      fi
      rm -f "$tmp" "$tmp.base"
    fi
    git update-index --skip-worktree -- "$f"
  done
  re_delete
fi

# 4) 补丁检查
echo "▶ 检查补丁"
if node vcp-overlay/tools/check.js; then
  rm -f vcp-overlay/CONFLICTS.md   # 全部可用：上次的冲突清单已过时
else
  echo "▶ 尝试自动修复失效补丁（三方合并）"
  node vcp-overlay/tools/heal.js --base "$BASE" && node vcp-overlay/tools/check.js \
    || echo "⚠️  仍失效的补丁启动时会被跳过（其余照常）。把 vcp-overlay/CONFLICTS.md 发给 Claude 即可。"
  { git add vcp-overlay/patches && git commit -q -m "overlay: 同步后自动修复补丁" -- vcp-overlay/patches; } >/dev/null 2>&1 || true
fi

# 5) 按需重建
if [ "$N" != 0 ]; then
  CHANGED=$(G diff --name-only "$BEFORE" HEAD)
  has() { grep -qE "$1" <<<"$CHANGED"; }
  [ "${SYNC_SKIP_BUILD:-0}" = 1 ] && CHANGED=""
  if has '^package-lock\.json$|^package\.json$'; then
    echo "▶ 依赖有变：npm ci"; npm ci --no-audit --no-fund || echo "⚠️  npm ci 失败"
    # 新版 npm 可能跳过安装脚本 → Electron 二进制没下载；补跑它自己的安装器
    if [ -f node_modules/electron/install.js ] && ! node -e "require('electron')" >/dev/null 2>&1; then
      echo "▶ 补装 Electron 二进制"; node node_modules/electron/install.js || echo "⚠️  Electron 安装失败"
    fi
  fi
  has '^Plugin/DailyNoteSearcher/' && { echo "▶ 重编 DailyNoteSearcher"; npm run -s build:daily-note-searcher || echo "⚠️  编译失败"; }
  has '^Plugin/CodeSearcher/' && { echo "▶ 重编 CodeSearcher"; npm run -s build:code-searcher || echo "⚠️  编译失败"; }
  has '^AdminPanel-Vue/' && { echo "▶ 管理面板有变"; npm run -s ensure:admin || echo "⚠️  管理面板构建失败"; }
  has '^rust-vexus-lite/(src|crates|Cargo)' && { echo "▶ vexus-lite 源码有变，本机重编"; (cd rust-vexus-lite && npm run -s build) || echo "⚠️  vexus-lite 编译失败，仍用旧的本机版本"; }
  echo "✅ 同步完成"
fi
true
