#!/usr/bin/env bash
# 造一个 Electron 的 VCPChat fork：ESM 渲染进程、CRLF 的 CSS；origin 是用户自己的 fork，upstream 是（本地模拟的）lioensky
set -eu; W=$1; export GIT_AUTHOR_NAME=u GIT_AUTHOR_EMAIL=u@u GIT_COMMITTER_NAME=u GIT_COMMITTER_EMAIL=u@u
UP=$W/.remotes/lioensky/VCPChat.git; ME=$W/.remotes/me/VCPChat.git; S=$W/.remotes/src; mkdir -p "$S" && cd "$S" && git init -q -b main
mkdir -p styles modules
printf '{"name":"vcpchat","main":"main.js","scripts":{"start":"electron ."},"devDependencies":{"electron":"^44.0.0"}}\n' > package.json
{ echo "const { app } = require('electron');"; for i in $(seq 1 20); do echo "const opt$i = $i;"; done; } > main.js
{ printf "import { render } from './modules/render.js';\nexport function boot() {\n  render();\n}\n"; for i in $(seq 1 20); do echo "// r$i"; done; } > renderer.js
echo "export function render() {}" > modules/render.js
printf 'body {\r\n  color: black;\r\n}\r\n.title { font-size: 14px; }\r\n' > styles/themes.css
git add -A && git commit -qm "upstream v1" && git clone -q --bare . "$UP" && git clone -q --bare . "$ME"
git clone -q "$ME" "$W/VCPChat" && cd "$W/VCPChat" && git remote add upstream "$UP"
sed -i 's/^  render();$/  render(); window.zt = true; \/\/ 我的改动/' renderer.js
sed -i 's/  color: black;/  color: #222;/' styles/themes.css
sed -i 's/^const opt3 = 3;$/const opt3 = 33; \/\/ 我的改动/' main.js
git commit -qam "my tweaks"
cd "$S" && sed -i 's|^// r10$|// r10 upstream|' renderer.js && git commit -qam "upstream v2" && git push -q "$UP" main
