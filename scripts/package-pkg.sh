#!/usr/bin/env bash
set -euo pipefail

# Builds a standard macOS .pkg installer (dist/NTFSBuddy-1.0.0-arm64.pkg) strictly inside the project.

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DIST_DIR="$PROJECT_ROOT/dist"
APP_BUNDLE="$DIST_DIR/NTFSBuddy.app"
PKG_WORK="$DIST_DIR/pkg-work"
VERSION="1.1.0"
COMPONENT_PKG="$PKG_WORK/NTFSBuddy-component.pkg"
FINAL_PKG="$DIST_DIR/NTFSBuddy-${VERSION}-arm64.pkg"

if [[ ! -d "$APP_BUNDLE" ]]; then
  "$PROJECT_ROOT/scripts/build-app.sh"
fi

rm -rf "$PKG_WORK" "$FINAL_PKG"
mkdir -p "$PKG_WORK/root/Applications" "$PKG_WORK/resources"

cp -R "$APP_BUNDLE" "$PKG_WORK/root/Applications/NTFSBuddy.app"

cat > "$PKG_WORK/resources/welcome.html" <<'EOF'
<!DOCTYPE html>
<html lang="zh-CN">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px; line-height: 1.6; }
h2 { margin-top: 4px; }
</style></head>
<body>
<h2>欢迎安装 NTFSBuddy</h2>
<p>NTFSBuddy 是一款轻量、原生的 macOS NTFS 磁盘读写挂载助手（菜单栏常驻应用）。</p>
<ul>
  <li><b>开箱即用</b>：已内置 FUSE-T 1.2.9 与高性能定制版 ntfs-3g（支持 /dev/rdisk DMA 直通与双缓冲异步预读）。</li>
  <li><b>免内核扩展</b>：无需进入恢复模式降低系统安全策略，也不修改 /etc/hosts。</li>
  <li><b>数据安全优先</b>：自动拦截 Windows 休眠 / 快速启动与脏卷写入，安全推出前强制刷盘。</li>
</ul>
<p>本安装程序会将 <b>NTFSBuddy.app</b> 安装到您的 <code>/Applications</code>（应用程序）目录。</p>
</body>
</html>
EOF

cat > "$PKG_WORK/resources/conclusion.html" <<'EOF'
<!DOCTYPE html>
<html lang="zh-CN">
<head><meta charset="utf-8"><style>
body { font-family: -apple-system, BlinkMacSystemFont, sans-serif; font-size: 13px; line-height: 1.6; }
code { background: rgba(128,128,128,0.15); padding: 2px 6px; border-radius: 4px; }
</style></head>
<body>
<h2>NTFSBuddy 安装完成</h2>
<p>请前往「应用程序」双击打开 <b>NTFSBuddy</b>，屏幕右上角菜单栏会出现硬盘图标。</p>
<p><b>温馨提示：</b>如果从网络下载此安装包后首次打开遇到系统未公证拦截提示，可在终端运行一行命令解除隔离：</p>
<p><code>xattr -cr /Applications/NTFSBuddy.app</code></p>
</body>
</html>
EOF

pkgbuild \
  --root "$PKG_WORK/root" \
  --identifier "local.niko.NTFSBuddy.pkg" \
  --version "$VERSION" \
  --install-location "/" \
  "$COMPONENT_PKG"

cat > "$PKG_WORK/Distribution.xml" <<EOF
<?xml version="1.0" encoding="utf-8"?>
<installer-gui-script minSpecVersion="2">
    <title>NTFSBuddy ${VERSION}</title>
    <welcome file="welcome.html" mime-type="text/html"/>
    <conclusion file="conclusion.html" mime-type="text/html"/>
    <options customize="never" require-scripts="false" hostArchitectures="arm64"/>
    <choices-outline>
        <line choice="default">
            <line choice="local.niko.NTFSBuddy.pkg"/>
        </line>
    </choices-outline>
    <choice id="default"/>
    <choice id="local.niko.NTFSBuddy.pkg" visible="false">
        <pkg-ref id="local.niko.NTFSBuddy.pkg"/>
    </choice>
    <pkg-ref id="local.niko.NTFSBuddy.pkg" version="${VERSION}" onConclusion="none">NTFSBuddy-component.pkg</pkg-ref>
</installer-gui-script>
EOF

productbuild \
  --distribution "$PKG_WORK/Distribution.xml" \
  --resources "$PKG_WORK/resources" \
  --package-path "$PKG_WORK" \
  "$FINAL_PKG"

rm -rf "$PKG_WORK"

echo ""
echo "✅ PKG installer ready: $FINAL_PKG"
ls -lh "$FINAL_PKG"
