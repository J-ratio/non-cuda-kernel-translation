#!/usr/bin/env bash
set -euo pipefail

DEV_USER="${DEV_USER:-dev}"
DEV_HOME="/home/${DEV_USER}"
DISPLAY_RES="${DISPLAY_RES:-1920x1080}"
WORKSPACE="${WORKSPACE:-/workspace}"

mkdir -p \
  /var/log/xorg /var/log/netbird /var/log/sunshine /var/log/kde \
  /etc/netbird /var/lib/netbird /tmp/.X11-unix \
  "/tmp/runtime-${DEV_USER}" \
  "${DEV_HOME}/.config/sunshine" \
  "${DEV_HOME}/.local/share/Steam" \
  "${WORKSPACE}/.workstation/netbird" \
  "${WORKSPACE}/sunshine" \
  "${WORKSPACE}/.workstation/steam-state" \
  "${WORKSPACE}/.workstation/archives"

chmod 1777 /tmp/.X11-unix
chown -R "${DEV_USER}:${DEV_USER}" "/tmp/runtime-${DEV_USER}" "${DEV_HOME}/.config" "${DEV_HOME}/.local" /var/log/kde /var/log/sunshine
chmod 700 "/tmp/runtime-${DEV_USER}"

echo "[boot] Checking /workspace filesystem:"
df -T "${WORKSPACE}" | tail -n 1 || true

# ---------------------------------------------------------------------------
# 1. SSHD (inject RunPod PUBLIC_KEY if provided)
# ---------------------------------------------------------------------------
mkdir -p /root/.ssh "${DEV_HOME}/.ssh"
chmod 700 /root/.ssh "${DEV_HOME}/.ssh"
if [ -n "${PUBLIC_KEY:-}" ]; then
  printf '%s\n' "${PUBLIC_KEY}" >> /root/.ssh/authorized_keys
  printf '%s\n' "${PUBLIC_KEY}" >> "${DEV_HOME}/.ssh/authorized_keys"
fi
if [ -f "${WORKSPACE}/.ssh/authorized_keys" ]; then
  cat "${WORKSPACE}/.ssh/authorized_keys" >> /root/.ssh/authorized_keys
  cat "${WORKSPACE}/.ssh/authorized_keys" >> "${DEV_HOME}/.ssh/authorized_keys"
fi
if [ -f /root/.ssh/authorized_keys ]; then
  sort -u -o /root/.ssh/authorized_keys /root/.ssh/authorized_keys
  sort -u -o "${DEV_HOME}/.ssh/authorized_keys" "${DEV_HOME}/.ssh/authorized_keys"
  chmod 600 /root/.ssh/authorized_keys "${DEV_HOME}/.ssh/authorized_keys"
fi
chown -R "${DEV_USER}:${DEV_USER}" "${DEV_HOME}/.ssh"
/usr/sbin/sshd

# ---------------------------------------------------------------------------
# 2. NetBird in userspace netstack + local forwarding mode
# ---------------------------------------------------------------------------
# Support both new .workstation/netbird layout and legacy backup layout
if [ -d "${WORKSPACE}/.workstation/netbird/var_lib" ]; then
  cp -rf "${WORKSPACE}/.workstation/netbird/var_lib/." /var/lib/netbird/ 2>/dev/null || true
elif [ -d "${WORKSPACE}/gaming/netbird-personal" ]; then
  cp -rf "${WORKSPACE}/gaming/netbird-personal/." /var/lib/netbird/ 2>/dev/null || true
  [ -f /var/lib/netbird/personal.json ] && mv -f /var/lib/netbird/personal.json /etc/netbird/personal.json || true
fi
if [ -d "${WORKSPACE}/.workstation/netbird/etc" ]; then
  cp -rf "${WORKSPACE}/.workstation/netbird/etc/." /etc/netbird/ 2>/dev/null || true
fi
chmod 600 /var/lib/netbird/active_profile.json /etc/netbird/*.json 2>/dev/null || true

echo "[boot] Starting NetBird daemon (netstack + local forwarding)..."
env \
  NB_USE_NETSTACK_MODE=true \
  NB_ENABLE_NETSTACK_LOCAL_FORWARDING=true \
  NB_ENABLE_LOCAL_FORWARDING=true \
  NB_LOG_LEVEL=info \
  NB_LOG_FILE=/var/log/netbird/client.log \
  netbird service run >/var/log/netbird/stdout.log 2>&1 &
sleep 3

if [ -n "${NB_SETUP_KEY:-}" ]; then
  echo "[boot] Connecting NetBird with NB_SETUP_KEY..."
  netbird up \
    --management-url "${NB_MANAGEMENT_URL:-https://api.netbird.io:443}" \
    --setup-key "${NB_SETUP_KEY}" \
    --hostname "${NB_HOSTNAME:-kernel-translation-node}" || true
else
  echo "[boot] Bringing NetBird up with persisted config (if any)..."
  timeout 10 netbird up --management-url "${NB_MANAGEMENT_URL:-https://api.netbird.io:443}" >/var/log/netbird/up.log 2>&1 || true
fi

POD_NB_IP=""
for _ in $(seq 1 15); do
  POD_NB_IP=$(netbird status 2>/dev/null | awk '/NetBird IP:/{print $3}' | cut -d/ -f1 || true)
  [ -n "${POD_NB_IP}" ] && break
  sleep 1
done
echo "[boot] Pod NetBird IP: ${POD_NB_IP:-<not connected yet — run netbird up>}"

# ---------------------------------------------------------------------------
# 3. Headless Display Server on :0 (Native NVIDIA Xorg, with Xvfb+VirtualGL fallback)
# ---------------------------------------------------------------------------
RES_W="${DISPLAY_RES%x*}"
RES_H="${DISPLAY_RES#*x}"
if find /usr/lib/xorg/modules/drivers -name "nvidia_drv.so" 2>/dev/null | grep -q nvidia_drv.so; then
  RAW_BUS=$(nvidia-smi --query-gpu=pci.bus_id --format=csv,noheader | head -n1 | tr -d ' ')
  BUS_DEC=$(python3 -c "raw='${RAW_BUS}'.split(':'); bus=int(raw[-2],16); d,f=raw[-1].split('.'); print(f'PCI:{bus}:{int(d,16)}:{int(f)}')")
  echo "[boot] Starting native NVIDIA Xorg on :0 (${BUS_DEC}, ${RES_W}x${RES_H})..."
  cat > /etc/X11/xorg.conf <<EOF
Section "ServerLayout"
    Identifier     "Layout0"
    Screen      0  "Screen0" 0 0
    Option         "AutoAddDevices" "false"
    Option         "AutoEnableDevices" "false"
EndSection
Section "ServerFlags"
    Option         "DontVTSwitch" "true"
    Option         "AllowMouseOpenFail" "true"
    Option         "AutoAddGPU" "false"
EndSection
Section "Monitor"
    Identifier     "Monitor0"
    HorizSync       28.0 - 160.0
    VertRefresh     24.0 - 144.0
EndSection
Section "Device"
    Identifier     "Device0"
    Driver         "nvidia"
    VendorName     "NVIDIA Corporation"
    BusID          "${BUS_DEC}"
    Option         "AllowEmptyInitialConfiguration" "true"
    Option         "HardDPMS" "false"
EndSection
Section "Screen"
    Identifier     "Screen0"
    Device         "Device0"
    Monitor        "Monitor0"
    DefaultDepth    24
    Option         "AllowEmptyInitialConfiguration" "true"
    SubSection     "Display"
        Depth       24
        Virtual     ${RES_W} ${RES_H}
        Modes       "${DISPLAY_RES}"
    EndSubSection
EndSection
EOF
  Xorg :0 -config /etc/X11/xorg.conf -logfile /var/log/xorg/Xorg.0.log \
    -ac -noreset -novtswitch -sharevts \
    +extension GLX +extension RANDR +extension RENDER +extension XTEST \
    >/var/log/xorg/stdout.log 2>&1 &
  sleep 2
fi

if ! DISPLAY=:0 xdpyinfo >/dev/null 2>&1; then
  echo "[boot] Host lacks nvidia_drv.so — starting Xvfb :0 (${RES_W}x${RES_H}x24) with NVIDIA EGL/Vulkan/NVENC..."
  Xvfb :0 -screen 0 "${RES_W}x${RES_H}x24" -ac \
    +extension GLX +extension RANDR +extension RENDER +extension XTEST \
    >/var/log/xorg/xvfb.log 2>&1 &
fi

for _ in $(seq 1 20); do
  DISPLAY=:0 xdpyinfo >/dev/null 2>&1 && break
  sleep 0.5
done
DISPLAY=:0 xrandr --output DVI-D-0 --mode "${DISPLAY_RES}" 2>/dev/null || true
echo "[boot] Display :0 ready."

# ---------------------------------------------------------------------------
# 4. PulseAudio virtual sink + Lightweight KDE Plasma X11 (as dev)
# ---------------------------------------------------------------------------
su - "${DEV_USER}" -c "
  export XDG_RUNTIME_DIR=/tmp/runtime-${DEV_USER}
  pulseaudio --start --exit-idle-time=-1 --disallow-exit --daemonize=yes
  sleep 1
  pactl list short sinks | grep -q sunshine_sink || \
    pactl load-module module-null-sink sink_name=sunshine_sink sink_properties=device.description=Virtual_Audio
  pactl set-default-sink sunshine_sink
"
PULSE_SOCK="/tmp/runtime-${DEV_USER}/pulse/native"
echo "[boot] PulseAudio ready (${PULSE_SOCK})."

echo "[boot] Starting KDE Plasma X11 session as ${DEV_USER}..."
su - "${DEV_USER}" -c "
  export DISPLAY=:0
  export XDG_RUNTIME_DIR=/tmp/runtime-${DEV_USER}
  export PULSE_SERVER=unix:${PULSE_SOCK}
  export QT_X11_NO_MITSHM=1
  export KWIN_COMPOSE=N
  nohup dbus-run-session startplasma-x11 </dev/null >/var/log/kde/plasma.log 2>&1 &
"
sleep 3

# ---------------------------------------------------------------------------
# 5. Restore local session state & Sunshine config/pairing, then launch Sunshine
# ---------------------------------------------------------------------------
if [ -d "${WORKSPACE}/.workstation/steam-state/config" ]; then
  mkdir -p "${DEV_HOME}/.local/share/Steam/config"
  cp -rf "${WORKSPACE}/.workstation/steam-state/config/." "${DEV_HOME}/.local/share/Steam/config/" 2>/dev/null || true
fi
if [ -d "${WORKSPACE}/.workstation/steam-state/userdata" ]; then
  mkdir -p "${DEV_HOME}/.local/share/Steam/userdata"
  cp -rf "${WORKSPACE}/.workstation/steam-state/userdata/." "${DEV_HOME}/.local/share/Steam/userdata/" 2>/dev/null || true
fi
chown -R "${DEV_USER}:${DEV_USER}" "${DEV_HOME}/.local/share/Steam"

# Restore Antigravity CLI (agy) auth & conversations if persisted
if [ -f "${WORKSPACE}/.workstation/agy-state.tar.zst" ]; then
  mkdir -p "${DEV_HOME}/.gemini"
  zstd -dc "${WORKSPACE}/.workstation/agy-state.tar.zst" | tar -C "${DEV_HOME}/.gemini" -xf - 2>/dev/null || true
  chown -R "${DEV_USER}:${DEV_USER}" "${DEV_HOME}/.gemini"
fi

# Restore Firefox profile if persisted
if [ -f "${WORKSPACE}/.workstation/firefox-profile.tar.zst" ]; then
  zstd -dc "${WORKSPACE}/.workstation/firefox-profile.tar.zst" | tar -C "${DEV_HOME}" -xf - 2>/dev/null || true
  chown -R "${DEV_USER}:${DEV_USER}" "${DEV_HOME}/.mozilla"
fi

SUNSHINE_DIR="${DEV_HOME}/.config/sunshine"
if [ -f "${WORKSPACE}/sunshine/sunshine.conf" ]; then
  cp -rf "${WORKSPACE}/sunshine/." "${SUNSHINE_DIR}/"
else
  cat > "${SUNSHINE_DIR}/sunshine.conf" <<EOF
capture = x11
encoder = nvenc
audio_sink = sunshine_sink.monitor
origin_web_ui_allowed = wan
sunshine_name = Kernel-Translation-Node
upnp = off
system_tray = disabled
min_log_level = info
EOF
fi

if [ -n "${POD_NB_IP}" ]; then
  grep -v "^csrf_allowed_origins" "${SUNSHINE_DIR}/sunshine.conf" > /tmp/sunshine.conf.tmp || true
  echo "csrf_allowed_origins = https://${POD_NB_IP}:47990" >> /tmp/sunshine.conf.tmp
  mv /tmp/sunshine.conf.tmp "${SUNSHINE_DIR}/sunshine.conf"
fi

chown -R "${DEV_USER}:${DEV_USER}" "${SUNSHINE_DIR}"
chmod 600 "${SUNSHINE_DIR}/credentials/"* 2>/dev/null || true

if [ ! -f "${SUNSHINE_DIR}/sunshine_state.json" ]; then
  su - "${DEV_USER}" -c "sunshine --creds '${SUNSHINE_USER}' '${SUNSHINE_PASS}' '${SUNSHINE_DIR}/sunshine.conf'" || true
fi

echo "[boot] Starting Sunshine as ${DEV_USER}..."
su - "${DEV_USER}" -c "
  export DISPLAY=:0
  export XDG_RUNTIME_DIR=/tmp/runtime-${DEV_USER}
  export PULSE_SERVER=unix:${PULSE_SOCK}
  nohup sunshine '${SUNSHINE_DIR}/sunshine.conf' </dev/null >/var/log/sunshine/sunshine.log 2>&1 &
"
sleep 3
echo "[boot] Workstation ready! Host: ${POD_NB_IP:-<pending NetBird>} | Web UI: https://${POD_NB_IP:-localhost}:47990"

# ---------------------------------------------------------------------------
# 6. Graceful shutdown sync + periodic backup + optional idle self-terminate
# ---------------------------------------------------------------------------
cleanup() {
  echo "[shutdown] Syncing persistent state to ${WORKSPACE}..."
  /usr/local/bin/save-state.sh || true
  exit 0
}
trap cleanup SIGTERM SIGINT

IDLE_MIN=0
while true; do
  sleep 60
  IDLE_MIN=$((IDLE_MIN + 1))
  if [ $((IDLE_MIN % 5)) -eq 0 ]; then
    /usr/local/bin/save-state.sh >/dev/null 2>&1 || true
  fi

  if [ "${IDLE_TIMEOUT_MIN:-0}" -gt 0 ] && [ -n "${RUNPOD_API_KEY:-}" ] && [ -n "${RUNPOD_POD_ID:-}" ]; then
    ACTIVE_STREAMS=$(ss -unp 2>/dev/null | grep -cE "47998|47999|48000" || true)
    ACTIVE_SSH=$(who 2>/dev/null | wc -l || true)
    if [ "${ACTIVE_STREAMS}" -gt 0 ] || [ "${ACTIVE_SSH}" -gt 0 ]; then
      IDLE_MIN=0
    elif [ "${IDLE_MIN}" -ge "${IDLE_TIMEOUT_MIN}" ]; then
      echo "[watchdog] Idle for ${IDLE_MIN} min. Saving state and terminating pod ${RUNPOD_POD_ID}..."
      /usr/local/bin/save-state.sh || true
      curl -sf -X DELETE "https://api.runpod.io/v2/pods/${RUNPOD_POD_ID}" \
        -H "Authorization: Bearer ${RUNPOD_API_KEY}" || true
      exit 0
    fi
  fi
done
