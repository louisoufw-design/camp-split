#!/bin/sh
# 每次改版前執行：同時更新 index.html 和 version.json 的版本號，已開著網頁的人會看到「有新版本」提示
v=$(date +%Y-%m-%d-%H%M%S)
sed -i "s/^const APP_VERSION = '.*';/const APP_VERSION = '$v';/" index.html
printf '{"v":"%s"}\n' "$v" > version.json
echo "version -> $v"
