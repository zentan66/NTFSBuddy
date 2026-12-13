#!/usr/bin/env bash
set -euo pipefail

# Builds a self-contained, portable ntfs-3g + FUSE-T runtime strictly inside the project directory.
# Does NOT modify any files outside this repository.

PROJECT_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR_DIR="$PROJECT_ROOT/.vendor"
FUSET_VERSION="1.2.9"
FUSET_PKG="$VENDOR_DIR/fuse-t-macos-installer-${FUSET_VERSION}.pkg"
FUSET_EXPANDED="$VENDOR_DIR/fuse-t-expanded"
FUSET_PAYLOAD="$FUSET_EXPANDED/fuse-t-core.pkg/Payload/Library/Application Support/fuse-t"
STAGE_DIR="$VENDOR_DIR/fuse-t-stage"
NTFS3G_SRC="$VENDOR_DIR/ntfs-3g"
OUT_DIR="$VENDOR_DIR/out"
RUNTIME_DIR="$PROJECT_ROOT/.build/runtime"

mkdir -p "$VENDOR_DIR" "$STAGE_DIR/lib/pkgconfig" "$STAGE_DIR/include" "$STAGE_DIR/bin" "$OUT_DIR"

if [[ ! -f "$FUSET_PKG" ]]; then
  echo "==> Downloading FUSE-T ${FUSET_VERSION} installer into .vendor..."
  curl -fSL -o "$FUSET_PKG" \
    "https://github.com/macos-fuse-t/fuse-t/releases/download/${FUSET_VERSION}/fuse-t-macos-installer-${FUSET_VERSION}.pkg"
fi

if [[ ! -d "$FUSET_PAYLOAD" ]]; then
  echo "==> Extracting FUSE-T package inside .vendor..."
  rm -rf "$FUSET_EXPANDED"
  pkgutil --expand-full "$FUSET_PKG" "$FUSET_EXPANDED"
fi

if [[ ! -d "$NTFS3G_SRC/.git" ]]; then
  echo "==> Cloning macos-fuse-t/ntfs-3g..."
  git clone --depth 1 https://github.com/macos-fuse-t/ntfs-3g "$NTFS3G_SRC"
fi

if [[ -f "$PROJECT_ROOT/scripts/patches/macos-sfm-xattr.patch" ]]; then
  if git -C "$NTFS3G_SRC" apply --check "$PROJECT_ROOT/scripts/patches/macos-sfm-xattr.patch" >/dev/null 2>&1; then
    echo "==> Applying macOS SFM colon-xattr compatibility patch..."
    git -C "$NTFS3G_SRC" apply "$PROJECT_ROOT/scripts/patches/macos-sfm-xattr.patch"
  fi
fi

echo "==> Staging FUSE-T headers and libraries..."
rm -rf "$STAGE_DIR/include/fuse"
cp -R "$FUSET_PAYLOAD/include/fuse" "$STAGE_DIR/include/"
cp "$FUSET_PAYLOAD/lib/libfuse-t-${FUSET_VERSION}.dylib" "$STAGE_DIR/lib/libfuse-t.dylib"
cp "$FUSET_PAYLOAD/lib/libfuse-t-${FUSET_VERSION}.a" "$STAGE_DIR/lib/libfuse-t.a"
cp "$FUSET_PAYLOAD/bin/go-nfsv4-${FUSET_VERSION}" "$STAGE_DIR/bin/go-nfsv4"
chmod +x "$STAGE_DIR/bin/go-nfsv4"

cat > "$STAGE_DIR/lib/pkgconfig/fuse.pc" <<EOF
prefix=$STAGE_DIR
exec_prefix=\${prefix}
libdir=\${exec_prefix}/lib
includedir=\${prefix}/include/fuse

Name: fuse
Description: FUSE-T
Version: 2.9.9
Libs: -L\${libdir} -lfuse-t -liconv -framework CoreFoundation -framework DiskArbitration
Cflags: -I\${includedir} -D_FILE_OFFSET_BITS=64 -DFUSE_USE_VERSION=26 -D__FreeBSD__=10
EOF

# Provide a minimal AM_PATH_LIBGCRYPT stub since crypto tools are disabled (--disable-crypto)
mkdir -p "$NTFS3G_SRC/m4"
cat > "$NTFS3G_SRC/m4/libgcrypt.m4" <<'EOF'
AC_DEFUN([AM_PATH_LIBGCRYPT], [
  ifelse([$3], , :, [$3])
])
EOF

cd "$NTFS3G_SRC"
export PATH="/opt/homebrew/bin:$PATH"
export PKG_CONFIG_PATH="$STAGE_DIR/lib/pkgconfig"
export CPPFLAGS="-I$STAGE_DIR/include/fuse -mmacosx-version-min=14.0"
export CFLAGS="-O2 -mmacosx-version-min=14.0"
export LDFLAGS="-L$STAGE_DIR/lib -Wl,-rpath,@executable_path/../Frameworks -mmacosx-version-min=14.0"

echo "==> Running autogen.sh..."
./autogen.sh

echo "==> Configuring ntfs-3g..."
./configure \
  --prefix="$OUT_DIR" \
  --exec-prefix="$OUT_DIR" \
  --with-fuse=external \
  --disable-crypto \
  --disable-ldconfig \
  --disable-mtab \
  --enable-shared=no \
  --enable-static=yes \
  --enable-ntfsprogs

echo "==> Compiling ntfs-3g and ntfsprogs..."
make -j"$(sysctl -n hw.ncpu)"
make install

echo "==> Assembling portable runtime in $RUNTIME_DIR..."
rm -rf "$RUNTIME_DIR"
mkdir -p "$RUNTIME_DIR/bin" "$RUNTIME_DIR/Frameworks"

cp "$STAGE_DIR/lib/libfuse-t.dylib" "$RUNTIME_DIR/Frameworks/libfuse-t.dylib"
cp "$STAGE_DIR/bin/go-nfsv4" "$RUNTIME_DIR/bin/go-nfsv4"
cp "$PROJECT_ROOT/Resources/ntfsbuddy-helper.sh" "$RUNTIME_DIR/bin/ntfsbuddy-helper.sh"

FUSET_FSKIT_APP="$FUSET_EXPANDED/fuse-t-fskit.pkg/Payload/Applications/fuse-t.app"
if [[ -d "$FUSET_FSKIT_APP" ]]; then
  rm -rf "$RUNTIME_DIR/fuse-t.app"
  ditto "$FUSET_FSKIT_APP" "$RUNTIME_DIR/fuse-t.app"
fi

for tool in ntfs-3g ntfs-3g.probe ntfsfix ntfsinfo ntfslabel mkntfs; do
  if [[ -f "$OUT_DIR/bin/$tool" ]]; then
    cp "$OUT_DIR/bin/$tool" "$RUNTIME_DIR/bin/$tool"
  elif [[ -f "$OUT_DIR/sbin/$tool" ]]; then
    cp "$OUT_DIR/sbin/$tool" "$RUNTIME_DIR/bin/$tool"
  fi
done

chmod +x "$RUNTIME_DIR/bin/"*

echo "==> Verifying dynamic library linkage..."
for bin in "$RUNTIME_DIR/bin/"*; do
  echo "--- $(basename "$bin") ---"
  otool -L "$bin"
done

echo "==> Portable ntfs-3g + FUSE-T runtime ready at: $RUNTIME_DIR"
