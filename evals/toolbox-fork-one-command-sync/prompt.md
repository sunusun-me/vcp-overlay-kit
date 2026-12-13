---
tags: [vcp-overlay-kit]
max_turns: 40
timeout_seconds: 900
allowed_tools: [Read, Glob, Grep, Skill, Write, Edit, Bash]
---

我 fork 了 VCPToolBox（在当前目录 VCPToolBox/），直接改了 modules/handler.js 和插件 Plugin/Sleep/sleep.js，还改了 config.env。每次 git pull upstream main 都冲突，烦死了。帮我弄成以后一条命令就能同步上游，我的改动别丢。我平时用 node server.js 启动。
Input files: make-repo.sh
