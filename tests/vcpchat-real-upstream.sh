#!/usr/bin/env bash
# 端到端：真实上游 VCPChat 上跑 install → plan → apply → 手改 → sync（磁盘模式）
# 用法：bash vcpchat-real-upstream.sh <lioensky/VCPChat 的本地克隆> <技能目录>
set -euo pipefail
SRC=$1; SK=$2; W=$(mktemp -d)/t
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
cd "$SRC"; git remote set-url origin https://github.com/lioensky/VCPChat.git; for r in $(git remote); do echo "$r" | grep -qx origin || git remote remove "$r"; done
for wt in $(git worktree list --porcelain | awk '/^worktree /{w=$2} /^branch refs\/heads\/e2e-mywork$/{print w}'); do git worktree remove --force "$wt"; done
git worktree prune; git branch -D e2e-mywork 2>/dev/null || true
git worktree add -q -b e2e-mywork "$W" "$(git rev-parse origin/main~40)"; cd "$W"
python3 - <<'EOF'
def ed(p,a,b):
    s=open(p,newline='').read(); assert s.count(a)==1,(p,a); open(p,'w',newline='').write(s.replace(a,b))
ed('main.js','    app.whenReady().then(async () => { // Make the function async','    app.whenReady().then(async () => { // Make the function async  [my]')
ed('renderer.js',"import { createMessageRenderer } from './modules/messageRenderer.js';","import { createMessageRenderer } from './modules/messageRenderer.js';\n// [my] 自定义")
EOF
git commit -qam "my edits"; sed -i 's/    --danger-color: #E06C5F;/    --danger-color: #FF0000;/' styles/themes.css
pass=0; fail=0; t() { if eval "$2" >/dev/null 2>&1; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }
bash "$SK/scripts/install.sh" . > /tmp/e2e-install.log 2>&1
t "install 警告 origin 指向上游" "grep -q 'origin 指向上游' /tmp/e2e-install.log"
t "install 添加独立的 upstream 远端" "git remote get-url upstream | grep -q lioensky/VCPChat"
t "Electron 项目自动用 disk 模式" "grep -qx disk vcp-overlay/MODE"
bash vcp-overlay/migrate.sh plan > /tmp/e2e-plan.log 2>&1
t "plan 全部自动转补丁" "grep -q '全部自动迁移' /tmp/e2e-plan.log"
MIGRATE_SKIP_NPM=1 bash vcp-overlay/migrate.sh apply > /tmp/e2e-apply.log 2>&1
t "apply 成功" "grep -q '迁移完成' /tmp/e2e-apply.log"
t "apply 后在上游最新之上" "git merge-base --is-ancestor upstream/main HEAD"
t "apply 后 git status 干净" "[ -z \"\$(git status --porcelain | grep -v '^??')\" ]"
t "补丁写在磁盘上（CRLF 文件 main.js）" "grep -q '\[my\]' main.js && [ -z \"\$(git diff HEAD -- main.js)\" ]"
t "未提交的 CSS 改动也迁移了" "grep -q '#FF0000' styles/themes.css"
git remote set-url origin https://example.invalid/me/VCPChat.git      # 用户改成自己的 fork
sed -i 's|^// \[my\] 自定义$|// [my] 自定义 v2|' renderer.js
SYNC_SKIP_BUILD=1 bash vcp-overlay/sync.sh > /tmp/e2e-sync.log 2>&1; rc=$?
t "改 origin 后 sync 仍成功" "[ $rc = 0 ] && grep -q '已是最新\|同步完成' /tmp/e2e-sync.log"
t "sync 捕获手改并提交" "grep -q '捕获' /tmp/e2e-sync.log && git log -1 --format=%s | grep -q 捕获"
t "手改保留在磁盘上" "grep -q '自定义 v2' renderer.js"
t "status 全部已套上" "! node vcp-overlay/tools/materialize.js status | grep -v '✅'"
echo "== $pass 通过, $fail 失败   (工作目录 $W)"
cd "$SRC"; git worktree remove --force "$W"
[ $fail = 0 ]
