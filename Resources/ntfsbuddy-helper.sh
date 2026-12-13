#!/usr/bin/env bash
set -euo pipefail

# NTFSBuddy privileged mount helper
# Strictly validates all arguments before performing disk operations.
# Subcommands:
#   probe     <runtime_dir> <bsd_name>
#   mount-rw  <runtime_dir> <bsd_name> <mount_point> <options> <force_flag:0|1>
#   mount-ro  <bsd_name>
#   unmount   <bsd_name> <mount_point_or_empty>
#   eject     <bsd_name> <whole_disk_bsd> <mount_point_or_empty>

export PATH="/usr/sbin:/usr/bin:/sbin:/bin"

die() {
  local code="$1"
  shift
  echo "$*" >&2
  exit "$code"
}

validate_bsd_name() {
  local name="$1"
  if [[ ! "$name" =~ ^disk[0-9]+(s[0-9]+)?$ ]]; then
    die 2 "Invalid BSD device name: $name"
  fi
}

validate_mount_point() {
  local mp="$1"
  if [[ -z "$mp" || "$mp" != /Volumes/* || "$mp" == *".."* ]]; then
    die 2 "Invalid mount point (must be under /Volumes/): $mp"
  fi
}

validate_runtime_dir() {
  local dir="$1"
  if [[ ! -x "$dir/bin/ntfs-3g" || ! -x "$dir/bin/ntfs-3g.probe" || ! -x "$dir/bin/go-nfsv4" ]]; then
    die 3 "Missing NTFSBuddy runtime binaries in: $dir"
  fi
}

is_mounted_at() {
  local mp="$1"
  /sbin/mount | grep -Fq " on ${mp} ("
}

unmount_existing_disk() {
  local bsd="$1"
  local existing_mp="${2:-}"

  # Discover any active ntfs-3g mount point for this BSD device even if caller didn't pass one
  if [[ -z "$existing_mp" ]]; then
    local discovered_mp
    discovered_mp=$(/bin/ps -axo args | grep -E "ntfs-3g .*/dev/${bsd}[[:space:]]+" | grep -v grep | head -n 1 | /usr/bin/sed -E "s|.*/dev/${bsd}[[:space:]]+(/Volumes/.*)[[:space:]]+-o[[:space:]].*|\\1|" || true)
    if [[ -n "$discovered_mp" && "$discovered_mp" == /Volumes/* ]]; then
      existing_mp="$discovered_mp"
    fi
  fi

  # 1. If a specific FUSE-T/NFS mount point is provided and mounted, flush and unmount it first.
  if [[ -n "$existing_mp" ]] && is_mounted_at "$existing_mp"; then
    /bin/sync || true
    /sbin/umount "$existing_mp" 2>/dev/null || /usr/sbin/diskutil unmount "$existing_mp" 2>/dev/null || true
    # Wait up to 4 seconds for ntfs-3g / go-nfsv4 to flush metadata and exit cleanly
    for _ in $(seq 1 20); do
      if ! is_mounted_at "$existing_mp"; then
        break
      fi
      sleep 0.2
    done
    # If mount is still stuck (e.g., stale loopback NFS after sleep/wake), force-unmount it cleanly
    if is_mounted_at "$existing_mp"; then
      /sbin/umount -f "$existing_mp" 2>/dev/null || /usr/sbin/diskutil unmount force "$existing_mp" 2>/dev/null || true
      for _ in $(seq 1 15); do
        if ! is_mounted_at "$existing_mp"; then
          break
        fi
        sleep 0.2
      done
    fi
    if is_mounted_at "$existing_mp"; then
      die 4 "无法卸载挂载点 ${existing_mp}，可能有应用正在读写此磁盘。"
    fi
    # Clean up empty mount directory under /Volumes
    if [[ "$existing_mp" == /Volumes/* && -d "$existing_mp" ]]; then
      rmdir "$existing_mp" 2>/dev/null || true
    fi
  fi

  # 2. If macOS native driver has the block device mounted, unmount it via diskutil.
  local native_mp
  native_mp=$(/usr/sbin/diskutil info "/dev/${bsd}" 2>/dev/null | awk -F': *' '/Mount Point:/ {print $2; exit}')
  if [[ -n "$native_mp" ]]; then
    /bin/sync || true
    if ! /usr/sbin/diskutil unmount "/dev/${bsd}" >/dev/null 2>&1; then
      die 4 "无法卸载 /dev/${bsd}（${native_mp}），请关闭正在使用该磁盘的访达窗口或应用。"
    fi
  fi

  # 3. Ensure no orphaned/hung ntfs-3g or go-nfsv4 processes remain for this device or mount point.
  for _ in $(seq 1 15); do
    if ! /usr/bin/pgrep -f "ntfs-3g .*/dev/${bsd}([[:space:]]|$)" >/dev/null 2>&1; then
      break
    fi
    sleep 0.2
  done

  if /usr/bin/pgrep -f "ntfs-3g .*/dev/${bsd}([[:space:]]|$)" >/dev/null 2>&1; then
    /usr/bin/pkill -TERM -f "ntfs-3g .*/dev/${bsd}([[:space:]]|$)" 2>/dev/null || true
    if [[ -n "$existing_mp" ]]; then
      /usr/bin/pkill -TERM -f "go-nfsv4 .* ${existing_mp}$" 2>/dev/null || true
    fi
    sleep 1
    /usr/bin/pkill -KILL -f "ntfs-3g .*/dev/${bsd}([[:space:]]|$)" 2>/dev/null || true
    if [[ -n "$existing_mp" ]]; then
      /usr/bin/pkill -KILL -f "go-nfsv4 .* ${existing_mp}$" 2>/dev/null || true
    fi
    sleep 0.3
  fi
}

cmd="${1:-}"
shift || true

case "$cmd" in
  probe)
    runtime_dir="${1:-}"
    bsd="${2:-}"
    validate_runtime_dir "$runtime_dir"
    validate_bsd_name "$bsd"
    set +e
    output=$("$runtime_dir/bin/ntfs-3g.probe" --readwrite "/dev/${bsd}" 2>&1)
    rc=$?
    set -e
    if [[ -n "$output" ]]; then
      echo "$output"
    fi
    exit "$rc"
    ;;

  mount-rw)
    runtime_dir="${1:-}"
    bsd="${2:-}"
    mount_point="${3:-}"
    options="${4:-}"
    force_flag="${5:-0}"
    existing_mp="${6:-}"

    validate_runtime_dir "$runtime_dir"
    validate_bsd_name "$bsd"
    validate_mount_point "$mount_point"

    # Unmount any existing mount (native RO or previous FUSE-T)
    unmount_existing_disk "$bsd" "$existing_mp"

    # Probe volume health BEFORE read-write mount unless explicitly forced
    if [[ "$force_flag" != "1" ]]; then
      set +e
      probe_out=$("$runtime_dir/bin/ntfs-3g.probe" --readwrite "/dev/${bsd}" 2>&1)
      probe_rc=$?
      set -e
      if [[ "$probe_rc" -ne 0 ]]; then
        # Safely restore macOS native read-only mount so user keeps read access
        /usr/sbin/diskutil mount readOnly "/dev/${bsd}" >/dev/null 2>&1 || true
        echo "$probe_out" >&2
        exit "$probe_rc"
      fi
    fi

    mkdir -p "$mount_point"

    mount_log=$(/usr/bin/mktemp /tmp/ntfsbuddy-mount.XXXXXX)
    cleanup_log() {
      rm -f "$mount_log" 2>/dev/null || true
    }

    export FUSE_NFSSRV_PATH="$runtime_dir/bin/go-nfsv4"
    export DYLD_LIBRARY_PATH="$runtime_dir/Frameworks"

    # Run ntfs-3g detached from caller stdout/stderr pipes so osascript never hangs
    set +e
    "$runtime_dir/bin/ntfs-3g" "/dev/${bsd}" "$mount_point" -o "$options" </dev/null >"$mount_log" 2>&1
    rc=$?
    set -e

    if [[ "$rc" -ne 0 ]]; then
      err_msg=$(cat "$mount_log" 2>/dev/null || true)
      cleanup_log
      rmdir "$mount_point" 2>/dev/null || true
      # Fallback: restore native read-only mount
      /usr/sbin/diskutil mount readOnly "/dev/${bsd}" >/dev/null 2>&1 || true
      die "$rc" "${err_msg:-ntfs-3g 挂载失败}"
    fi

    # Verify mount point became active (poll up to 8s)
    mounted=0
    for _ in $(seq 1 40); do
      if is_mounted_at "$mount_point"; then
        mounted=1
        break
      fi
      sleep 0.2
    done

    if [[ "$mounted" -ne 1 ]]; then
      err_msg=$(cat "$mount_log" 2>/dev/null || true)
      cleanup_log
      rmdir "$mount_point" 2>/dev/null || true
      /usr/sbin/diskutil mount readOnly "/dev/${bsd}" >/dev/null 2>&1 || true
      die 5 "${err_msg:-挂载超时，未能检测到挂载点 ${mount_point}}"
    fi

    cleanup_log
    echo "MOUNTED:${mount_point}"
    exit 0
    ;;

  mount-ro)
    bsd="${1:-}"
    existing_mp="${2:-}"
    validate_bsd_name "$bsd"
    unmount_existing_disk "$bsd" "$existing_mp"
    if ! /usr/sbin/diskutil mount readOnly "/dev/${bsd}" >/dev/null 2>&1; then
      die 6 "无法以系统只读模式挂载 /dev/${bsd}"
    fi
    exit 0
    ;;

  unmount)
    bsd="${1:-}"
    existing_mp="${2:-}"
    validate_bsd_name "$bsd"
    unmount_existing_disk "$bsd" "$existing_mp"
    exit 0
    ;;

  eject)
    bsd="${1:-}"
    whole_bsd="${2:-}"
    existing_mp="${3:-}"
    validate_bsd_name "$bsd"
    validate_bsd_name "$whole_bsd"

    unmount_existing_disk "$bsd" "$existing_mp"

    # Also gracefully unmount any other FUSE-T mounts belonging to sibling partitions on the same whole disk
    while IFS= read -r line; do
      sib_mp=$(printf '%s\n' "$line" | /usr/bin/sed -E "s|.*/dev/${whole_bsd}s[0-9]+[[:space:]]+(/Volumes/.*)[[:space:]]+-o[[:space:]].*|\\1|")
      if [[ -n "$sib_mp" && "$sib_mp" == /Volumes/* ]] && is_mounted_at "$sib_mp"; then
        /bin/sync || true
        /sbin/umount "$sib_mp" 2>/dev/null || true
        if [[ -d "$sib_mp" ]]; then
          rmdir "$sib_mp" 2>/dev/null || true
        fi
      fi
    done < <(/bin/ps -axo args | grep -E "ntfs-3g .*/dev/${whole_bsd}s[0-9]+ " | grep -v grep || true)

    /bin/sync || true
    if ! /usr/sbin/diskutil eject "/dev/${whole_bsd}" >/dev/null 2>&1; then
      die 7 "安全推出 /dev/${whole_bsd} 失败，可能有其他分区或程序正在占用。"
    fi
    exit 0
    ;;

  *)
    die 2 "Unknown subcommand: ${cmd}"
    ;;
esac
