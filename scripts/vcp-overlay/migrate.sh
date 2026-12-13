#!/usr/bin/env bash
# 一次性迁移：把“直接改上游文件”的定制，转成 vcp-overlay/patches/ 里的运行时补丁。
#
#   bash vcp-overlay/migrate.sh plan          只生成补丁 + 报告，不动任何上游文件（可反复跑）
#   bash vcp-overlay/migrate.sh apply         上游文件还原成上游版本 → 提交 → 合并上游
#   bash vcp-overlay/migrate.sh apply --force 有“待处理”时也继续（那几处改动暂时不生效，但都保存在补丁里）
set -euo pipefail
IFS=$'\n'
ROOT="$(cd "$(dirname "$0")/.." && pwd)"; cd "$ROOT"
UP="${OVERLAY_UPSTREAM:-$(cat vcp-overlay/UPSTREAM 2>/dev/null || echo upstream/main)}"
STATE="$(git rev-parse --git-dir)/vcp-overlay-migrate"
G() { git -c core.quotepath=off "$@"; }

plan() {
  echo "▶ 拉取上游 $UP"; git fetch "${UP%%/*}" --quiet
  SNAP=$(git stash create || true); SNAP=${SNAP:-$(git rev-parse HEAD)}   # 含未提交改动的快照，不动工作区
  BACKUP="backup/pre-overlay-$(date +%Y%m%d-%H%M%S)"
  git branch "$BACKUP" "$SNAP"
  BASE=$(git merge-base HEAD "$UP")
  FILES=$(G diff --no-renames --name-only --diff-filter=M "$BASE" "$SNAP" -- . ':(exclude)vcp-overlay' || true)
  echo "▶ 快照已备份到分支 $BACKUP"
  echo "▶ 你改过的上游文件 $(printf '%s\n' $FILES | grep -c . || true) 个"
  # 只清掉自动生成的补丁，手写补丁保留
  for f in vcp-overlay/patches/*.js; do [ -f "$f" ] && head -1 "$f" | grep -q '^// 自动生成' && rm -f "$f"; done
  node vcp-overlay/tools/gen-patches.js --base "$BASE" --ours "$SNAP" --target "$UP" $FILES
  printf 'BASE=%s\nSNAP=%s\nBACKUP=%s\n' "$BASE" "$SNAP" "$BACKUP" > "$STATE"
  printf '%s\n' $FILES > "$STATE.files"
  echo
  echo "下一步：看 vcp-overlay/MIGRATE-REPORT.md；没有 ⏸ 就运行  bash vcp-overlay/migrate.sh apply"
}

apply() {
  [ -f "$STATE" ] || { echo "先运行 bash vcp-overlay/migrate.sh plan"; exit 1; }
  . "$STATE"
  local force="${1:-}" restore=() pending=() manual=()
  local MODE PRE
  MODE=$(node -p "require('./vcp-overlay/lib').MODE"); PRE=$(node -p "require('./vcp-overlay/lib').PATCHABLE.source")
  while read -r f; do
    [ -n "$f" ] || continue
    if ! echo "$f" | grep -qE "$PRE"; then manual+=("$f"); continue; fi
    p="vcp-overlay/patches/${f//\//__}.js"
    if [ -f "$p" ] && grep -q 'pending: true' "$p"; then pending+=("$f"); else restore+=("$f"); fi
  done < "$STATE.files"

  if [ ${#pending[@]} -gt 0 ] && [ "$force" != "--force" ]; then
    echo "⏸ 这些文件还有待处理的改动，先处理（见 vcp-overlay/MIGRATE-REPORT.md），或加 --force："
    printf '   %s\n' ${pending[@]+"${pending[@]}"}; exit 1
  fi
  [ "$force" = "--force" ] && restore+=(${pending[@]+"${pending[@]}"})

  # 非 JS 文件分四类：
  #   .gitignore      → 你加的规则挪到 .git/info/exclude，文件还原成上游
  #   只改了换行符     → 直接还原
  #   依赖清单        → 还原成上游（随后 npm ci）；MIGRATE_KEEP_PKG=1 则当作本机专属文件
  #   其余（配置/二进制）→ 本机专属文件：写进 vcp-overlay/LOCAL_FILES，保留你的版本，同步时自动三方合并
  local locals=() pkg=0
  for f in ${manual[@]+"${manual[@]}"}; do
    if [ "$(basename "$f")" = ".gitignore" ]; then
      EX="$(git rev-parse --git-dir)/info/exclude"; mkdir -p "$(dirname "$EX")"
      d="$(dirname "$f")"
      { echo; echo "# 从 $f 迁来（${BACKUP}）"
        git diff --ignore-cr-at-eol "$BASE" "$SNAP" -- "$f" | grep '^+[^+]' | cut -c2- | tr -d '\r' |
        awk -v d="$d" '
          /^[[:space:]]*$/ || /^#/ { print; next }
          { neg=""; p=$0; if (substr(p,1,1)=="!") { neg="!"; p=substr(p,2) }
            if (d==".") { print neg p; next }
            q=p; sub(/\/$/, "", q)
            if (substr(p,1,1)=="/") print neg "/" d p
            else if (index(q,"/")) print neg "/" d "/" p
            else print neg "/" d "/**/" p }'
      } >> "$EX"
      grep -q '^-[^-]' <<<"$(git diff --ignore-cr-at-eol "$BASE" "$SNAP" -- "$f")" && echo "⚠️  $f 里你还删过上游的规则，exclude 无法表达“删除”，请自行确认"
      echo "▶ ${f}：你加的规则已挪到 .git/info/exclude"
      restore+=("$f")
    elif git diff --quiet --ignore-cr-at-eol "$BASE" "$SNAP" -- "$f" 2>/dev/null; then
      echo "▶ ${f}：只是换行符变了，还原"; restore+=("$f")
    elif [ "${MIGRATE_KEEP_PKG:-0}" != 1 ] && echo "$f" | grep -qxE 'package\.json|package-lock\.json|requirements\.txt'; then
      echo "▶ ${f}：依赖清单还原为上游版本"; restore+=("$f")
      [ "$f" = package.json ] && pkg=1   # 只动了 lock：node_modules 照旧可用，不必重装
    else
      locals+=("$f")
    fi
  done

  if [ ${#locals[@]} -gt 0 ]; then
    touch vcp-overlay/LOCAL_FILES
    grep -q '^#' vcp-overlay/LOCAL_FILES || printf '%s\n' '# 本机专属文件：保留你的版本；sync 时上游若有更新，文本自动三方合并，二进制保留你的' >> vcp-overlay/LOCAL_FILES
    for f in "${locals[@]}"; do grep -qxF "$f" vcp-overlay/LOCAL_FILES || echo "$f" >> vcp-overlay/LOCAL_FILES; done
    echo "▶ 本机专属文件 ${#locals[@]} 个（写进 vcp-overlay/LOCAL_FILES）："; printf '   %s\n' "${locals[@]}"
  fi

  # 不 merge 上游：在 upstream/main 上新建分支，只放“你自己的文件 + vcp-overlay/”，一个提交。
  # 旧分支原样保留；工作区未提交的改动都在快照 $SNAP 里。
  local OLD NEW OWN TMPIDX tree commit
  OLD=$(git symbolic-ref --short HEAD)
  NEW="local/overlay-$(date +%Y%m%d)"; local n=1
  while git show-ref -q "refs/heads/$NEW"; do n=$((n+1)); NEW="local/overlay-$(date +%Y%m%d)-$n"; done
  OWN=$(G diff --no-renames --name-only --diff-filter=A "$BASE" "$SNAP" -- . ':(exclude)vcp-overlay' || true)
  DEL=$(G diff --no-renames --name-only --diff-filter=D "$BASE" "$SNAP" -- . || true)
  echo "▶ 你自己新增的文件 $(printf '%s\n' $OWN | grep -c . || true) 个，随新分支带走"
  # 提交里删了、磁盘上却还在的（如 git rm --cached 的 config.env、又改回来的插件 manifest）不算删除：
  #   和上游一样 → 什么都不做；不一样 → 本机专属文件，保留磁盘上的版本
  local dels=() keep=() KEEPDIR; KEEPDIR=$(mktemp -d)
  for f in $DEL; do
    git cat-file -e "$UP:$f" 2>/dev/null || continue          # 上游也没有了
    if [ -e "$f" ]; then
      [ "$(git hash-object -- "$f")" = "$(git rev-parse "$UP:$f")" ] && continue
      keep+=("$f"); mkdir -p "$KEEPDIR/$(dirname "$f")"; cp -p "$f" "$KEEPDIR/$f"
    else dels+=("$f"); fi
  done
  DEL=$(printf '%s\n' ${dels[@]+"${dels[@]}"})
  if [ ${#dels[@]} -gt 0 ] || [ ${#keep[@]} -gt 0 ]; then
    touch vcp-overlay/LOCAL_FILES
    for f in ${dels[@]+"${dels[@]}"}; do grep -qxF -- "-$f" vcp-overlay/LOCAL_FILES || echo "-$f" >> vcp-overlay/LOCAL_FILES; done
    for f in ${keep[@]+"${keep[@]}"}; do grep -qxF -- "$f" vcp-overlay/LOCAL_FILES || echo "$f" >> vcp-overlay/LOCAL_FILES; done
    [ ${#dels[@]} -gt 0 ] && echo "▶ 你删过的上游文件 ${#dels[@]} 个，记为本机删除（LOCAL_FILES 里以 - 开头）"
    [ ${#keep[@]} -gt 0 ] && { echo "▶ 提交里删了但磁盘上还在、且和上游不同的 ${#keep[@]} 个，记为本机专属文件："; printf '   %s\n' "${keep[@]}"; }
  fi

  TMPIDX=$(mktemp); rm -f "$TMPIDX"
  GIT_INDEX_FILE="$TMPIDX" git read-tree "$UP"
  printf '%s\n' $OWN > "$TMPIDX.own"
  G ls-tree -r "$SNAP" | awk -F'\t' 'NR==FNR{own[$0]=1;next} ($2 in own)' "$TMPIDX.own" - \
    | GIT_INDEX_FILE="$TMPIDX" git update-index --index-info
  GIT_INDEX_FILE="$TMPIDX" git add -- vcp-overlay
  tree=$(GIT_INDEX_FILE="$TMPIDX" git write-tree); rm -f "$TMPIDX" "$TMPIDX.own"
  commit=$(git commit-tree "$tree" -p "$(git rev-parse "$UP")" -m "local: 本机定制（定制层 vcp-overlay/，基于上游 $(git rev-parse --short "$UP")；迁移自 ${OLD}，备份 ${BACKUP}）")

  echo "▶ 在新分支的内容上预检补丁"
  CHECK_REF="$commit" node vcp-overlay/tools/check.js || { echo "❌ 预检没过，什么都没切换（新提交 $commit 未建分支）"; exit 1; }
  git branch "$NEW" "$commit"

  # 安全：git checkout -f 会覆盖“未跟踪、但新分支里有同名文件”的本机文件 —— 先打包备份到 .git/（永不提交）
  local COL BK; COL=$(comm -12 <(git ls-files --others -- . ':(exclude)vcp-overlay' | sort) <(git ls-tree -r --name-only "$NEW" | sort) || true)
  if [ -n "$COL" ]; then
    BK="$(git rev-parse --absolute-git-dir)/vcp-overlay-backup/untracked-$(date +%Y%m%d-%H%M%S).tgz"; mkdir -p "$(dirname "$BK")"
    printf '%s\n' $COL | tar -czf "$BK" -T - && echo "▶ 会被覆盖的未跟踪文件 $(printf '%s\n' $COL | grep -c .) 个，已备份到 $BK"
  fi
  echo "▶ 切换到新分支 ${NEW}（旧分支 $OLD 原样保留）"
  git checkout -f -q "$NEW"
  # 本机专属文件：工作区放回你的版本，并让 git 不再把它们算作“改动”
  for f in ${locals[@]+"${locals[@]}"}; do
    mkdir -p "$(dirname "$f")"; git show "$SNAP:$f" > "$f"
    git update-index --skip-worktree -- "$f"
  done
  for f in ${keep[@]+"${keep[@]}"}; do cp -p "$KEEPDIR/$f" "$f"; git update-index --skip-worktree -- "$f"; done
  rm -rf "$KEEPDIR"
  for f in $DEL; do rm -f "$f"; git update-index --skip-worktree -- "$f" 2>/dev/null || true; done
  if [ "$MODE" = disk ]; then node vcp-overlay/tools/materialize.js apply || true; else node vcp-overlay/tools/check.js || true; fi
  if [ "$pkg" = 1 ] && [ "${MIGRATE_SKIP_NPM:-0}" != 1 ]; then echo "▶ 依赖还原为上游版本：npm ci"; npm ci --no-audit --no-fund || echo "⚠️  npm ci 失败，请手动检查"; fi
  echo
  echo "✅ 迁移完成：现在在 $NEW = 上游最新 + 1 个本机提交。"
  echo "   验证：重启服务（VCPToolBox 启动命令要带 -r vcp-overlay/overlay.js），再运行 node vcp-overlay/tools/coverage.js"
  echo "   满意后推送：git push -u origin $NEW"
  if [ "$MODE" = disk ]; then echo "   回退：node vcp-overlay/tools/materialize.js revert && git checkout -f $OLD && git stash apply $SNAP"
  else echo "   回退：git checkout -f $OLD && git stash apply $SNAP"; fi
}

case "${1:-plan}" in
  plan) plan ;;
  apply) shift; apply "${1:-}" ;;
  *) sed -n '2,6p' "$0"; exit 1 ;;
esac
