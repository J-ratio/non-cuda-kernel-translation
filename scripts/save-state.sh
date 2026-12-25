#!/usr/bin/env bash
# Persists Sunshine pairing/config, NetBird identity, and local user state to /workspace
set -euo pipefail

DEV_USER="${DEV_USER:-dev}"
DEV_HOME="/home/${DEV_USER}"
WORKSPACE="${WORKSPACE:-/workspace}"

mkdir -p \
  "${WORKSPACE}/sunshine" \
  "${WORKSPACE}/.workstation/netbird/var_lib" \
  "${WORKSPACE}/.workstation/netbird/etc" \
  "${WORKSPACE}/.workstation/steam-state/config" \
  "${WORKSPACE}/.workstation/steam-state/userdata"

# 1. Sunshine pairing, certs, apps, and config (skip rotating logs)
if [ -d "${DEV_HOME}/.config/sunshine" ]; then
  for item in sunshine.conf sunshine_state.json apps.json credentials; do
    if [ -e "${DEV_HOME}/.config/sunshine/${item}" ]; then
      cp -rf "${DEV_HOME}/.config/sunshine/${item}" "${WORKSPACE}/sunshine/"
    fi
  done
fi

# 2. NetBird identity & profile
[ -d /var/lib/netbird ] && cp -rf /var/lib/netbird/. "${WORKSPACE}/.workstation/netbird/var_lib/" 2>/dev/null || true
[ -d /etc/netbird ] && cp -rf /etc/netbird/. "${WORKSPACE}/.workstation/netbird/etc/" 2>/dev/null || true

# 3. Steam login tokens & userdata
STEAM_DIR="${DEV_HOME}/.local/share/Steam"
if [ -d "${STEAM_DIR}/config" ]; then
  for f in loginusers.vdf config.vdf libraryfolders.vdf; do
    [ -f "${STEAM_DIR}/config/${f}" ] && cp -f "${STEAM_DIR}/config/${f}" "${WORKSPACE}/.workstation/steam-state/config/"
  done
fi
if [ -d "${STEAM_DIR}/userdata" ]; then
  rsync -a --delete "${STEAM_DIR}/userdata/" "${WORKSPACE}/.workstation/steam-state/userdata/" 2>/dev/null || \
    cp -rf "${STEAM_DIR}/userdata/." "${WORKSPACE}/.workstation/steam-state/userdata/"
fi

echo "[save-state] Synced workstation state to ${WORKSPACE}."
