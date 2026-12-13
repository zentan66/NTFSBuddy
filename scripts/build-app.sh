#!/usr/bin/env bash
set -euo pipefail

# Builds a completely self-contained dist/NTFSBuddy.app bundle strictly inside this repository.

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
RUNTIME_DIR="$PROJECT_ROOT/.build/runtime"
DIST_DIR="$PROJECT_ROOT/dist"
APP_BUNDLE="$DIST_DIR/NTFSBuddy.app"
CONTENTS="$APP_BUNDLE/Contents"
ICON_PATH="$PROJECT_ROOT/Resources/AppIcon.icns"

cd "$PROJECT_ROOT"

if [[ ! -x "$RUNTIME_DIR/bin/ntfs-3g" || ! -x "$RUNTIME_DIR/bin/go-nfsv4" || ! -f "$RUNTIME_DIR/Frameworks/libfuse-t.dylib" ]]; then
  echo "==> Embedded ntfs-3g + FUSE-T runtime missing; building now..."
  "$PROJECT_ROOT/scripts/build-ntfs3g.sh"
fi

# Always sync latest helper script into dev runtime too
cp "$PROJECT_ROOT/Resources/ntfsbuddy-helper.sh" "$RUNTIME_DIR/bin/ntfsbuddy-helper.sh"
chmod +x "$RUNTIME_DIR/bin/ntfsbuddy-helper.sh"

if [[ ! -f "$ICON_PATH" ]]; then
  echo "==> Generating AppIcon.icns..."
  swift "$PROJECT_ROOT/scripts/generate-icon.swift" "$ICON_PATH"
fi

echo "==> Building NTFSBuddy (release)..."
swift build -c release

BIN_PATH="$(swift build -c release --show-bin-path)/NTFSBuddy"
if [[ ! -x "$BIN_PATH" ]]; then
  echo "Error: compiled binary not found at $BIN_PATH" >&2
  exit 1
fi

echo "==> Assembling $APP_BUNDLE..."
rm -rf "$APP_BUNDLE"
mkdir -p "$CONTENTS/MacOS" "$CONTENTS/Resources/runtime/bin" "$CONTENTS/Resources/runtime/Frameworks"

cp "$BIN_PATH" "$CONTENTS/MacOS/NTFSBuddy"
chmod +x "$CONTENTS/MacOS/NTFSBuddy"

cp "$PROJECT_ROOT/Resources/Info.plist" "$CONTENTS/Info.plist"
cp "$ICON_PATH" "$CONTENTS/Resources/AppIcon.icns"
printf 'APPL????' > "$CONTENTS/PkgInfo"

# Copy self-contained ntfs-3g + FUSE-T runtime inside Contents/Resources/runtime
cp "$RUNTIME_DIR/Frameworks/libfuse-t.dylib" "$CONTENTS/Resources/runtime/Frameworks/libfuse-t.dylib"
for tool in ntfs-3g ntfs-3g.probe ntfsfix ntfsinfo ntfslabel go-nfsv4 ntfsbuddy-helper.sh; do
  if [[ -f "$RUNTIME_DIR/bin/$tool" ]]; then
    cp "$RUNTIME_DIR/bin/$tool" "$CONTENTS/Resources/runtime/bin/$tool"
    chmod +x "$CONTENTS/Resources/runtime/bin/$tool"
  fi
done
# Preserve official Apple Developer ID signature of FUSE-T's FSKit helper app untouched
if [[ -d "$RUNTIME_DIR/fuse-t.app" ]]; then
  rm -rf "$CONTENTS/Resources/runtime/fuse-t.app"
  ditto "$RUNTIME_DIR/fuse-t.app" "$CONTENTS/Resources/runtime/fuse-t.app"
fi

echo "==> Ad-hoc code signing bundle from inside out..."
codesign --force --sign - "$CONTENTS/Resources/runtime/Frameworks/libfuse-t.dylib"
for tool in ntfs-3g ntfs-3g.probe ntfsfix ntfsinfo ntfslabel go-nfsv4; do
  if [[ -f "$CONTENTS/Resources/runtime/bin/$tool" ]]; then
    codesign --force --sign - "$CONTENTS/Resources/runtime/bin/$tool"
  fi
done
codesign --force --sign - "$CONTENTS/MacOS/NTFSBuddy"
codesign --force --sign - "$APP_BUNDLE"

echo "==> Verifying signature and dynamic linkage..."
if [[ -d "$CONTENTS/Resources/runtime/fuse-t.app" ]]; then
  codesign --verify --deep --strict "$CONTENTS/Resources/runtime/fuse-t.app"
fi
codesign --verify --deep --strict --verbose=1 "$APP_BUNDLE"
otool -L "$CONTENTS/MacOS/NTFSBuddy"
otool -L "$CONTENTS/Resources/runtime/bin/ntfs-3g"

echo ""
echo "✅ Build complete: $APP_BUNDLE"
du -sh "$APP_BUNDLE"
