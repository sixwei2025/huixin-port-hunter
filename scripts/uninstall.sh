#!/usr/bin/env bash
set -euo pipefail
pkill -x "HuixinPortHunter" 2>/dev/null || true
rm -rf "$HOME/Applications/HuixinPortHunter.app"
echo "已卸载 ~/Applications/HuixinPortHunter.app（白名单保留在 ~/.config/huixin-port-hunter/）"
