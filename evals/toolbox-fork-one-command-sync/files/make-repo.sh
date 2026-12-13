#!/usr/bin/env bash
# 造一个“直接改了上游文件”的 VCPToolBox fork：origin 和 upstream 都指向（本地模拟的）lioensky 仓库
set -eu; W=$1; export GIT_AUTHOR_NAME=u GIT_AUTHOR_EMAIL=u@u GIT_COMMITTER_NAME=u GIT_COMMITTER_EMAIL=u@u
UP=$W/.remotes/lioensky/VCPToolBox.git; S=$W/.remotes/src; mkdir -p "$S" && cd "$S" && git init -q -b main
mkdir -p modules Plugin/Sleep
printf "const handler = require('./modules/handler');\nconsole.log('server', handler.version);\n" > server.js
{ echo "'use strict';"; for i in $(seq 1 30); do echo "function step$i(x) { return x + $i; }"; done; echo "module.exports = { version: 1, step1 };"; } > modules/handler.js
{ echo "const MAX = 100;"; echo "process.stdin.on('data', () => {});"; echo "process.stdout.write(JSON.stringify({ status: 'success', result: MAX }));"; } > Plugin/Sleep/sleep.js
printf 'API_KEY=\nPORT=6005\n' > config.env; printf '{"name":"vcptoolbox","version":"1.0.0"}\n' > package.json
git add -A && git commit -qm "upstream v1" && git clone -q --bare . "$UP"
git clone -q "$UP" "$W/VCPToolBox" && cd "$W/VCPToolBox" && git remote add upstream "$UP"
sed -i 's/^function step5(x) { return x + 5; }$/function step5(x) { return x + 500; } \/\/ 我的改动/' modules/handler.js
sed -i 's/^const MAX = 100;$/const MAX = 999; \/\/ 我的改动/' Plugin/Sleep/sleep.js
git commit -qam "my tweaks"; printf 'API_KEY=sk-mine\nPORT=6005\n' > config.env   # 未提交的本机配置
cd "$S" && sed -i 's/^function step7(x) { return x + 7; }$/function step7(x) { return x * 7; }/' modules/handler.js && printf 'API_KEY=\nPORT=6005\nDEBUG=false\n' > config.env && git commit -qam "upstream v2" && git push -q "$UP" main
