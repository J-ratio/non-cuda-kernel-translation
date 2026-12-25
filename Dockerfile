FROM nvidia/cuda:12.8.1-devel-ubuntu24.04

LABEL org.opencontainers.image.source="https://github.com/J-ratio/non-cuda-kernel-translation"
LABEL org.opencontainers.image.description="Non-CUDA kernel translation workstation (CUDA/Vulkan/OpenCL/SPIR-V + KDE Plasma X11 + Sunshine + NetBird)"

ARG DEBIAN_FRONTEND=noninteractive
ARG SUNSHINE_VERSION=v2026.914.233613
ARG SUNSHINE_DEB_NAME=sunshine_2026.914.233613-1%2Bubuntu24.04_amd64.deb

ENV NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=all \
    DISPLAY=:0 \
    DISPLAY_RES=1920x1080 \
    DEV_USER=dev \
    NB_USE_NETSTACK_MODE=true \
    NB_ENABLE_NETSTACK_LOCAL_FORWARDING=true \
    NB_ENABLE_LOCAL_FORWARDING=true \
    NB_MANAGEMENT_URL=https://api.netbird.io:443 \
    SUNSHINE_USER=admin \
    SUNSHINE_PASS=runpod123 \
    IDLE_TIMEOUT_MIN=0

# Enable i386 for 32-bit Vulkan/GL compatibility & install kernel dev + lightweight KDE Plasma X11 stack
RUN dpkg --add-architecture i386 && \
    apt-get update && \
    apt-get install -y --no-install-recommends \
      ca-certificates curl wget gnupg sudo openssh-server git \
      build-essential cmake ninja-build pkg-config clang llvm \
      python3 python3-pip python3-venv jq zstd rsync pv netcat-openbsd iproute2 procps \
      # Non-CUDA GPU compute & shader toolchain (Vulkan, SPIR-V, GLSL, OpenCL)
      vulkan-tools libvulkan-dev glslang-tools spirv-tools \
      ocl-icd-opencl-dev opencl-headers clinfo mesa-utils \
      # Xorg & headless display utilities (native NVIDIA Xorg + Xvfb/VirtualGL universal fallback)
      xserver-xorg-core xserver-xorg-video-dummy xvfb x11-xserver-utils x11-utils xauth xdotool dbus-x11 \
      # Lightweight KDE Plasma X11 desktop (no Akonadi/PIM/office bloat)
      plasma-desktop kwin-x11 konsole dolphin plasma-pa systemsettings \
      breeze breeze-icon-theme fonts-noto-core fonts-dejavu-core \
      # Graphics & Vulkan runtimes (64-bit + 32-bit)
      libgl1 libegl1 libvulkan1 \
      libgl1:i386 libvulkan1:i386 libc6:i386 libstdc++6:i386 \
      # Audio & media
      pulseaudio pulseaudio-utils ffmpeg \
      # Desktop portal & Steam runtime dependencies
      zenity xdg-utils xdg-desktop-portal xdg-desktop-portal-kde \
      libxtst6 libxtst6:i386 libxrandr2:i386 libxi6:i386 libxinerama1:i386 \
      libgtk2.0-0t64:i386 libnss3 libasound2-plugins libasound2-plugins:i386 && \
    rm -rf /var/lib/apt/lists/*

# Install VirtualGL (GPU-accelerated OpenGL via NVIDIA EGL when host lacks nvidia_drv.so)
RUN VGL_URL=$(curl -sL https://api.github.com/repos/VirtualGL/virtualgl/releases/latest | python3 -c "import sys,json; print(next(a['browser_download_url'] for a in json.load(sys.stdin)['assets'] if a['name'].startswith('virtualgl_') and a['name'].endswith('_amd64.deb')))") && \
    curl -fL "${VGL_URL}" -o /tmp/vgl.deb && \
    apt-get update && \
    apt-get install -y --no-install-recommends /tmp/vgl.deb && \
    rm -f /tmp/vgl.deb && \
    rm -rf /var/lib/apt/lists/* && \
    echo 'export PATH=/usr/local/cuda/bin:$PATH' > /etc/profile.d/cuda.sh

# Install Steam (official .deb)
RUN curl -fL https://cdn.akamai.steamstatic.com/client/installer/steam.deb -o /tmp/steam.deb && \
    apt-get update && \
    apt-get install -y --no-install-recommends /tmp/steam.deb && \
    rm -f /tmp/steam.deb && \
    rm -rf /var/lib/apt/lists/*

# Install Sunshine (Ubuntu 24.04)
RUN curl -fL "https://github.com/SunshineStream/Sunshine/releases/download/${SUNSHINE_VERSION}/${SUNSHINE_DEB_NAME}" -o /tmp/sunshine.deb && \
    apt-get update && \
    apt-get install -y --no-install-recommends /tmp/sunshine.deb && \
    rm -f /tmp/sunshine.deb && \
    rm -rf /var/lib/apt/lists/*

# Install Firefox from Mozilla official APT repo (real .deb — Ubuntu 24.04 default package is a Snap stub)
RUN install -d -m 0755 /etc/apt/keyrings && \
    curl -fsSL https://packages.mozilla.org/apt/repo-signing-key.gpg -o /etc/apt/keyrings/packages.mozilla.org.asc && \
    echo "deb [signed-by=/etc/apt/keyrings/packages.mozilla.org.asc] https://packages.mozilla.org/apt mozilla main" \
      > /etc/apt/sources.list.d/mozilla.list && \
    printf 'Package: *\nPin: origin packages.mozilla.org\nPin-Priority: 1000\n' \
      > /etc/apt/preferences.d/mozilla && \
    apt-get update && \
    apt-get install -y --allow-downgrades --no-install-recommends firefox && \
    rm -rf /var/lib/apt/lists/*

# Install NetBird CLI/daemon (official repo)
RUN curl -sSL https://pkgs.netbird.io/debian/public.key | gpg --dearmor -o /usr/share/keyrings/netbird-archive-keyring.gpg && \
    echo 'deb [signed-by=/usr/share/keyrings/netbird-archive-keyring.gpg] https://pkgs.netbird.io/debian stable main' \
      > /etc/apt/sources.list.d/netbird.list && \
    apt-get update && \
    apt-get install -y --no-install-recommends netbird && \
    rm -rf /var/lib/apt/lists/*

# Configure SSHD for RunPod direct TCP SSH
RUN mkdir -p /var/run/sshd && \
    sed -i 's/^#*PermitRootLogin.*/PermitRootLogin yes/' /etc/ssh/sshd_config && \
    sed -i 's/^#*PubkeyAuthentication.*/PubkeyAuthentication yes/' /etc/ssh/sshd_config

# Create non-root dev user (required for clean KDE/PulseAudio/Steam/Sunshine)
RUN id -u ubuntu >/dev/null 2>&1 && userdel -r ubuntu || true && \
    useradd -m -s /bin/bash -u 1000 -G sudo,audio,video "${DEV_USER}" && \
    echo "${DEV_USER} ALL=(ALL) NOPASSWD:ALL" > "/etc/sudoers.d/${DEV_USER}" && \
    chmod 0440 "/etc/sudoers.d/${DEV_USER}" && \
    mkdir -p /opt/local-data && chown -R "${DEV_USER}:${DEV_USER}" /opt/local-data

# Install Google Antigravity CLI (agy) for dev user & symlink globally
RUN su - "${DEV_USER}" -c "curl -fsSL https://antigravity.google/cli/install.sh | bash" && \
    ln -sf "/home/${DEV_USER}/.local/bin/agy" /usr/local/bin/agy

# Pre-configure KDE Plasma for low-latency remote desktop (disable screen lock, sleep, heavy compositor)
RUN mkdir -p "/home/${DEV_USER}/.config" && \
    printf '[Compositing]\nEnabled=false\nUnredirectFullscreen=true\n' > "/home/${DEV_USER}/.config/kwinrc" && \
    printf '[Daemon]\nAutolock=false\nLockOnResume=false\n' > "/home/${DEV_USER}/.config/kscreenlockerrc" && \
    printf '[AC][SuspendSession]\nidleTime=0\n' > "/home/${DEV_USER}/.config/powermanagementprofilesrc" && \
    chown -R "${DEV_USER}:${DEV_USER}" "/home/${DEV_USER}/.config"

COPY scripts/entrypoint.sh /usr/local/bin/entrypoint.sh
COPY scripts/save-state.sh /usr/local/bin/save-state.sh
COPY scripts/workspace-sync.sh /usr/local/bin/workspace-sync.sh
RUN chmod +x /usr/local/bin/entrypoint.sh /usr/local/bin/save-state.sh /usr/local/bin/workspace-sync.sh

EXPOSE 22 47984 47989 47990 48010

ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
