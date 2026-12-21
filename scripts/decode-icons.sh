#!/bin/sh
# 图标 PNG 以 base64 文本存仓库（推送通道只支持文本），构建前解码还原。
set -e
ROOT="${SRCROOT:-$(pwd)}"
decode() {
  mkdir -p "$(dirname "$ROOT/$2")"
  base64 -D -i "$ROOT/scripts/$1" -o "$ROOT/$2" 2>/dev/null || base64 -d "$ROOT/scripts/$1" > "$ROOT/$2"
}
decode icon-1024.png.b64 "Sources/SaveDecrypt/Assets.xcassets/AppIcon.appiconset/icon-1024.png"
decode icon-1024-dark.png.b64 "Sources/SaveDecrypt/Assets.xcassets/AppIcon.appiconset/icon-1024-dark.png"
decode grass-block.png.b64 "Sources/SaveDecrypt/Assets.xcassets/GrassBlock.imageset/grass-block.png"
decode icon-grass.png.b64 "Sources/SaveDecrypt/AppIcon.icon/Assets/grass.png"
decode icon-lock.png.b64 "Sources/SaveDecrypt/AppIcon.icon/Assets/lock.png"
