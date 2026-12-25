#!/usr/bin/env bash
# Fast sequential .tar.zst archive helper between /workspace/.workstation/archives (Global S3 FUSE) and /opt/local-data (local NVMe)
set -euo pipefail

LOCAL_DIR="${LOCAL_DATA_DIR:-/opt/local-data}"
ARCHIVE_DIR="${WORKSPACE:-/workspace}/.workstation/archives"
mkdir -p "${LOCAL_DIR}" "${ARCHIVE_DIR}"

cmd="${1:-help}"
name="${2:-}"

case "${cmd}" in
  list)
    echo "=== Archived on ${ARCHIVE_DIR} ==="
    ls -lh "${ARCHIVE_DIR}"/*.tar.zst 2>/dev/null || echo "(none)"
    echo "=== Unpacked on local NVMe (${LOCAL_DIR}) ==="
    ls -lh "${LOCAL_DIR}" 2>/dev/null || echo "(none)"
    ;;
  pack)
    [ -n "${name}" ] || { echo "Usage: workspace-sync.sh pack <folder_name_in_/opt/local-data>"; exit 1; }
    [ -d "${LOCAL_DIR}/${name}" ] || { echo "Not found: ${LOCAL_DIR}/${name}"; exit 1; }
    echo "Packing ${LOCAL_DIR}/${name} -> ${ARCHIVE_DIR}/${name}.tar.zst ..."
    tar -C "${LOCAL_DIR}" -cf - "${name}" | zstd -T0 -3 -o "${ARCHIVE_DIR}/${name}.tar.zst.tmp"
    mv -f "${ARCHIVE_DIR}/${name}.tar.zst.tmp" "${ARCHIVE_DIR}/${name}.tar.zst"
    echo "Done: $(ls -lh "${ARCHIVE_DIR}/${name}.tar.zst")"
    ;;
  unpack)
    [ -n "${name}" ] || { echo "Usage: workspace-sync.sh unpack <archive_base_name>"; exit 1; }
    src="${ARCHIVE_DIR}/${name}.tar.zst"
    [ -f "${src}" ] || { echo "Not found: ${src}"; exit 1; }
    echo "Unpacking ${src} -> ${LOCAL_DIR}/ ..."
    zstd -dc "${src}" | tar -C "${LOCAL_DIR}" -xf -
    chown -R "${DEV_USER:-dev}:${DEV_USER:-dev}" "${LOCAL_DIR}/${name}" 2>/dev/null || true
    echo "Ready at ${LOCAL_DIR}/${name}"
    ;;
  *)
    echo "Usage: workspace-sync.sh {list|pack <name>|unpack <name>}"
    exit 1
    ;;
esac
