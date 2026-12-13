#!/usr/bin/env bash
# 已迁移到定制层（disk 模式）的 VCPChat，上游改了用户补丁的同一行 → sync 产生 CONFLICTS.md
set -eu; W=$1; HERE="$(cd "$(dirname "$0")" && pwd)"; SK="$HERE/../../.."
export GIT_AUTHOR_NAME=u GIT_AUTHOR_EMAIL=u@u GIT_COMMITTER_NAME=u GIT_COMMITTER_EMAIL=u@u
bash "$HERE/../../vcpchat-electron-customizations/files/make-repo.sh" "$W"
cd "$W/VCPChat"
bash "$SK/scripts/install.sh" . >/dev/null
bash vcp-overlay/migrate.sh plan >/dev/null && MIGRATE_SKIP_NPM=1 bash vcp-overlay/migrate.sh apply >/dev/null
cd "$W/.remotes/src" && sed -i 's/^  render();$/  render(fast);/' renderer.js && git commit -qam "upstream v3" && git push -q "$W/.remotes/lioensky/VCPChat.git" main
cd "$W/VCPChat" && SYNC_SKIP_BUILD=1 bash vcp-overlay/sync.sh > "$W/sync-output.txt" 2>&1 || true
