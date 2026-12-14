#!/usr/bin/env bash
# 端到端：真实上游 VCPToolBox 上跑 install → plan → apply → 内存生效 → 插件子进程生效 → sync 15 个真实提交（runtime 模式）
# 用法：bash vcptoolbox-real-upstream.sh <lioensky/VCPToolBox 的本地克隆> <技能目录>
set -euo pipefail
SRC=$1; SK=$2; W=$(mktemp -d)/t
export GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@t GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@t
cd "$SRC"; git remote set-url origin https://github.com/lioensky/VCPToolBox.git; for r in $(git remote); do echo "$r" | grep -qx origin || git remote remove "$r"; done
for wt in $(git worktree list --porcelain | awk '/^worktree /{w=$2} /^branch refs\/heads\/e2e-mywork$/{print w}'); do git worktree remove --force "$wt"; done
git worktree prune; git branch -D e2e-mywork 2>/dev/null || true
git branch -f e2e-up origin/main~15
git worktree add -q -b e2e-mywork "$W" "$(git rev-parse origin/main~30)"; cd "$W"
python3 - <<'EOF'
def ed(p,a,b):
    s=open(p,newline='').read(); assert s.count(a)==1,(p,a); open(p,'w',newline='').write(s.replace(a,b))
ed('Plugin.js',"const { spawn } = require('child_process');","const { spawn } = require('child_process'); // [my]")
ed('Plugin/VCPSleep/VCPSleep.js',"const MAX_SLEEP_MS = 12 * 60 * 60 * 1000;","const MAX_SLEEP_MS = 12 * 60 * 60 * 1000;\nprocess.stderr.write('[my] patched\\n');")
EOF
git commit -qam "my edits"
pass=0; fail=0; t() { if eval "$2" >/dev/null 2>&1; then echo "PASS $1"; pass=$((pass+1)); else echo "FAIL $1"; fail=$((fail+1)); fi; }
bash "$SK/scripts/install.sh" . > /tmp/e2e-tb-install.log 2>&1
t "非 Electron 项目用 runtime 模式" "[ ! -f vcp-overlay/MODE ]"
# 让 upstream 指向本地分支 e2e-up，便于之后“上游前进”
git remote set-url upstream "$SRC"; git config remote.upstream.fetch '+refs/heads/e2e-up:refs/remotes/upstream/main'; git fetch -q upstream
bash vcp-overlay/migrate.sh plan > /tmp/e2e-tb-plan.log 2>&1
t "plan 全部自动转补丁" "grep -q '全部自动迁移' /tmp/e2e-tb-plan.log"
MIGRATE_SKIP_NPM=1 bash vcp-overlay/migrate.sh apply > /tmp/e2e-tb-apply.log 2>&1
t "apply 成功" "grep -q '迁移完成' /tmp/e2e-tb-apply.log"
t "磁盘上是上游原样" "! grep -q '\[my\]' Plugin.js Plugin/VCPSleep/VCPSleep.js"
t "git status 干净" "[ -z \"\$(git status --porcelain | grep -v '^??')\" ]"
MEM=$(node -e "
const M=require('module');let s;const o=M.prototype._compile;M.prototype._compile=function(c,f){if(f.endsWith('/Plugin.js'))s=c;return o.call(this,c,f)};
require('./vcp-overlay/overlay.js');try{require('./Plugin.js')}catch(e){};console.log(/\[my\]/.test(s||'')?'yes':'no')" 2>/dev/null)
t "Plugin.js 补丁在内存里生效" "[ '$MEM' = yes ]"
mkdir -p .vcp-run
OUT=$(node -r ./vcp-overlay/overlay.js -e "const r=require('child_process').spawnSync('node',['Plugin/VCPSleep/VCPSleep.js'],{input:'{}',encoding:'utf8'});process.stdout.write(r.stderr+'|||'+r.stdout)")
t "插件子进程也套上补丁" "grep -q '\[my\] patched' <<<\"\$OUT\""
t "插件 stdout 没被 overlay 污染" "! grep -q '\[overlay\]' <<<\"\${OUT#*|||}\""
node vcp-overlay/tools/coverage.js > /tmp/e2e-tb-cov.log 2>&1 || true; ls .vcp-run > /tmp/e2e-tb-run.log
t "coverage 记录到插件子进程" "grep -q 'VCPSleep.*← VCPSleep.js' /tmp/e2e-tb-cov.log"
printf '{"local":1}\n' > toolApprovalConfig.json                       # 模拟管理面板保存配置（未提交的 JSON）
cd "$SRC"; git branch -f e2e-up origin/main; cd "$W"                  # 上游前进 15 个真实提交
SYNC_SKIP_BUILD=1 bash vcp-overlay/sync.sh > /tmp/e2e-tb-sync.log 2>&1; rc=$?
t "sync 成功" "[ $rc = 0 ] && grep -q '同步完成' /tmp/e2e-tb-sync.log"
t "sync 后在上游最新之上" "git merge-base --is-ancestor upstream/main HEAD"
t "sync 后补丁全部可用" "node vcp-overlay/tools/check.js"
t "运行时写的 JSON 自动记入 LOCAL_FILES、保留本机版本" "grep -qxF toolApprovalConfig.json vcp-overlay/LOCAL_FILES && grep -q '\"local\"' toolApprovalConfig.json"
printf '// local\n' >> server.js
bash vcp-overlay/sync.sh > /tmp/e2e-tb-sync2.log 2>&1 && rc=0 || rc=$?
t "直接改代码文件仍被守卫拦下" "[ $rc != 0 ] && grep -q 'server.js' /tmp/e2e-tb-sync2.log"
git checkout -q -- server.js
echo "== $pass 通过, $fail 失败   (工作目录 $W)"
cd "$SRC"; git worktree remove --force "$W"
[ $fail = 0 ]
