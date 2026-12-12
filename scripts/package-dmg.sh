#!/usr/bin/env bash
set -euo pipefail

# Packages dist/NTFSBuddy.app into a shareable dist/NTFSBuddy-1.0.0-arm64.dmg strictly inside the project.

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_ROOT/dist"
APP_BUNDLE="$DIST_DIR/NTFSBuddy.app"
STAGE_DIR="$DIST_DIR/dmg-stage"
VERSION="1.0.0"
DMG_PATH="$DIST_DIR/NTFSBuddy-${VERSION}-arm64.dmg"

if [[ ! -d "$APP_BUNDLE" ]]; then
  "$PROJECT_ROOT/scripts/build-app.sh"
fi

rm -rf "$STAGE_DIR" "$DMG_PATH"
mkdir -p "$STAGE_DIR"

cp -R "$APP_BUNDLE" "$STAGE_DIR/NTFSBuddy.app"
ln -s /Applications "$STAGE_DIR/Applications"

cat > "$STAGE_DIR/首次打开说明.txt" <<'EOF'
NTFSBuddy 安装与首次打开说明
============================

1. 将 NTFSBuddy.app 拖入右侧的 Applications（应用程序）文件夹。
2. 由于本软件为个人自制未购买苹果年度开发者公证，如果首次双击提示
   “无法验证开发者” 或 “已损坏”，请打开终端运行下面任意一行命令即可：

   xattr -cr /Applications/NTFSBuddy.app

   然后再次双击打开 NTFSBuddy（它会在屏幕右上角菜单栏出现硬盘图标）。
3. 本软件已内置 FUSE-T 与 ntfs-3g 引擎，无需安装 Homebrew，也无需进恢复模式降低系统安全策略。
4. 插入 NTFS 硬盘后，点击菜单栏图标中的「开启读写」即可；如需插盘免输密码自动挂载，
   可在「设置 → 环境与免密」中按需开启（随时可一键彻底清理）。
5. 拔硬盘前请务必点击「安全推出」，确保缓存完全落盘。
EOF

echo "==> Creating DMG image at $DMG_PATH..."
hdiutil create \
  -volname "NTFSBuddy" \
  -srcfolder "$STAGE_DIR" \
  -ov \
  -format UDZO \
  "$DMG_PATH"

rm -rf "$STAGE_DIR"

echo ""
echo "✅ DMG ready: $DMG_PATH"
ls -lh "$DMG_PATH"
