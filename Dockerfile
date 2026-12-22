# syntax=docker/dockerfile:1
#
# maki TUI on minimal Alpine, running inside a tmux session styled with
# the tmux-power "coral" theme. https://github.com/tontinton/maki
#
# Build:
#   podman build -t maki .                      # latest release
#   podman build --build-arg MAKI_VERSION=v0.8.1 -t maki .
#
# The maki user's uid/gid default to 1000 (typical first Linux user); pass
# --build-arg UID=$(id -u) --build-arg GID=$(id -g) to match an odd host id.
#
# Run (map a local dir into /work; llama.cpp on the host via host.docker.internal;
# --device + keep-groups gives microVM tests access to /dev/kvm):
#   podman run -it --rm \
#     --userns=keep-id \
#     --device=/dev/kvm --group-add keep-groups \
#     -v "$PWD:/work" \
#     -e LLAMA_CPP_HOST=http://host.docker.internal:8001 \
#     -e LLAMA_CPP_API_KEY=secret \
#     --add-host=host.docker.internal:host-gateway \
#     maki

FROM alpine:3.22

# Multi-platform: linux/amd64 and linux/arm64 (v8+). With buildx the
# TARGETARCH below is set automatically; plain `podman build` builds the
# host arch and falls back to `uname -m`.
#   podman build --platform linux/amd64 ...
#   podman build --platform linux/arm64 ...   # needs qemu-user-static
#
# "latest" resolves the newest release from the GitHub API at build time;
# pin with --build-arg MAKI_VERSION=vX.Y.Z for reproducible builds.
ARG MAKI_VERSION=latest
ARG TARGETARCH

# uid/gid of the unprivileged "maki" user (default 1000).
ARG UID=1000
ARG GID=1000
ARG USER=maki

RUN apk add --no-cache \
      build-base cmake pkgconf ninja \
      clang lld llvm flex bison musl-dev \
      python3 py3-pip \
      lua5.4 \
      git \
      curl ca-certificates tar gzip unzip which rsync \
      tmux bash ncurses-terminfo \
      ripgrep fd sudo \
      bmake uuidgen binutils coreutils libarchive-tools gptfdisk socat jq lsof picocom \
      nodejs

# Low-level C / kernel development tooling (NetBSD). The compiler, linker and
# build helpers are already present above: build-base provides gcc/g++/make/
# patch, binutils provides ld/as/nm/objdump/readelf/strings/addr2line/c++filt,
# and cmake/ninja/pkgconf plus python3/py3-pip are above too; gdb (the
# debugger) is in the image-tooling block below. This adds the remaining
# pieces NetBSD's build system and a patch workflow rely on: perl (used by
# parts of the NetBSD build), GNU diffutils (diff/diff3/sdiff), and gawk (a
# full awk for build scripts, beyond busybox awk).
RUN apk add --no-cache perl diffutils gawk

# Low-level VM image manipulation, debugging & troubleshooting tooling
# (smolBSD microVM images): partition tables (sfdisk/sgdisk/fdisk/parted
# alongside gptfdisk above), loop devices, block-device inspection
# (blkid/lsblk), software RAID/LVM/LUKS, mkfs/fsck/resize for guest
# filesystems (ext2/3/4, FAT, exFAT, NTFS, XFS, Btrfs, F2FS, JFS, squashfs,
# EROFS, bcachefs, plus mtools for FAT without mounting), imaging/recovery/
# forensics (ddrescue, testdisk, sleuthkit), ISO & bootable-media helpers
# (xorriso, syslinux, cpio, zstd, xz) and debuggers (file, strace, gdb).
RUN apk add --no-cache \
      sfdisk sgdisk util-linux-misc parted losetup blkid lsblk \
      mdadm lvm2 cryptsetup \
      e2fsprogs e2fsprogs-extra dosfstools exfatprogs ntfs-3g ntfs-3g-progs \
      xfsprogs btrfs-progs f2fs-tools jfsutils squashfs-tools erofs-utils \
      bcachefs-tools mtools \
      ddrescue testdisk sleuthkit cpio zstd xz xorriso syslinux \
      file strace gdb

# Alpine has no `lua` package name, and `lua5.4` ships only /usr/bin/lua5.4.
# maki embeds its own Lua (mlua) for the plugin runtime, but plugin scripts and
# tooling call a bare `lua`, so expose it.
RUN ln -sf /usr/bin/lua5.4 /usr/local/bin/lua

# Install the latest prebuilt maki (static musl builds, run on Alpine as-is)
# and the QEMU system emulator for microVM testing (host-native accel needs
# --device=/dev/kvm at run). Only the target-arch emulator is installed;
# Alpine also ships qemu-system-<other> packages for cross-arch emulation.
RUN set -eux; \
    arch="${TARGETARCH:-$(uname -m)}"; \
    case "$arch" in \
      amd64|x86_64)  target="x86_64-unknown-linux-musl"  qemu_sys="qemu-system-x86_64"  ;; \
      arm64|aarch64) target="aarch64-unknown-linux-musl" qemu_sys="qemu-system-aarch64" ;; \
      *) echo "unsupported arch: $arch (only amd64/arm64)" >&2; exit 1 ;; \
    esac; \
    version="$MAKI_VERSION"; \
    if [ "$version" = "latest" ]; then \
      version="$(curl -fsSL https://api.github.com/repos/tontinton/maki/releases/latest | jq -r .tag_name)"; \
    fi; \
    [ -n "$version" ] && [ "$version" != "null" ] || \
      { echo "could not resolve latest maki release" >&2; exit 1; }; \
    base="https://github.com/tontinton/maki/releases/download/${version}"; \
    file="maki-${version}-${target}.tar.gz"; \
    cd /tmp; \
    curl -fsSL -O "$base/$file" -O "$base/sha256sums.txt"; \
    grep " ${file}\$" sha256sums.txt | sha256sum -c -; \
    tar -xzf "$file" -C /usr/local/bin maki; \
    chmod +x /usr/local/bin/maki; \
    apk add --no-cache qemu-img "$qemu_sys"; \
    rm -rf /tmp/*; \
    maki --version

# tmux-power statusline theme (Coral). Options must be set before sourcing.
RUN git clone --depth 1 https://github.com/wfxr/tmux-power /opt/tmux-power

# Unprivileged user that owns HOME, /work and the tmux config.
RUN addgroup -g "$GID" "$USER" && \
    adduser -D -u "$UID" -G "$USER" -h "/home/$USER" -s /bin/sh "$USER" && \
    mkdir -p /work "/home/$USER" && \
    printf '%s\n' \
      "set -g @tmux_power_theme 'coral'" \
      "set -g @tmux_power_right_y ''" \
      "set -g @tmux_power_right_z ''" \
      "run-shell '/opt/tmux-power/tmux-power.tmux'" \
      > "/home/$USER/.tmux.conf" && \
    chown -R "$USER" "/home/$USER" /work && \
    addgroup "$USER" kvm && \
    addgroup "$USER" qemu && \
    mkdir -p /etc/sudoers.d && \
    printf '%s ALL=(ALL:ALL) NOPASSWD:ALL\n' "${USER}" > "/etc/sudoers.d/${USER}" && \
    chmod 0440 "/etc/sudoers.d/${USER}"

# maki-peons: agent-to-agent messaging between maki sessions over Unix
# sockets (the `intercom` tool, the `maki_fleet` tool in master mode, the
# /intercom command, a prompt hint). Source is the default branch `master`
# of iMilnb/maki-peons (pinned sha below) — the official mainline since
# 2026-12-21 (the project was renamed from maki-intercom, old URLs redirect;
# upstream mounta11n is unmaintained, the fork's old `main` is a stale
# mirror without the env overrides, and the former feature branches are all
# merged). Beyond the boxed protocol it carries: A2A-inspired task states
# (working, input_required, completed, failed, cancelled), artifacts by
# path, a heartbeat peer registry (peers/<id>.json: title, cwd, model,
# role, tier, caps), session-id sockets with title routing, fleet
# broadcast, and opt-in maki-master fleet orchestration via MAKI_MASTER=1 —
# all while keeping the shared-socket-dir overrides, now under the
# MAKI_PEONS_ prefix (the old MAKI_INTERCOM_ names are still honored with a
# deprecation warning): https://github.com/iMilnb/maki-peons/tree/master
# The plugin ships outside $HOME (/usr/local/share/maki-peons) because a
# container started with MAKIHOME bind-mounts its host dir over the image home,
# hiding anything baked into ~/.config/maki. maki-peons-ensure.sh (copied
# below) installs it into whichever home is current — maki only loads
# config-dir plugins through require() in ~/.config/maki/init.lua, and grants
# come from ~/.config/maki/lua/plugin.toml (created when missing, an existing
# one is never overwritten). entrypoint.sh runs it at every start; the build
# runs it once so the image home — and anything seeded from it — already
# carries the plugin.
RUN set -eux; \
    git clone --branch master \
      https://github.com/iMilnb/maki-peons /tmp/maki-peons; \
    git -C /tmp/maki-peons checkout --detach \
      4febae4c54cfb88e4566045b6bbf0fb08aee8225; \
    share="/usr/local/share/maki-peons"; \
    mkdir -p "$share"; \
    cp /tmp/maki-peons/plugin/intercom.lua "$share/intercom.lua"; \
    printf '%s\n' \
      'min_maki_version = "0.8.1"' \
      '' \
      '# Grants for the Lua files in this lua/ directory (intercom.lua).' \
      '# intercom uses:' \
      '#   fs_read       - locate the home dir, read peer announcements, probe artifact paths' \
      '#   fs_write      - create the folder, remove stale sockets, write announcement/heartbeat' \
      '#   env           - MAKI_PEONS_DIR/NAME/ROLE/TIER/MODEL/CAPS, MAKI_MASTER' \
      '#   run           - bind and connect Unix sockets (maki.net)' \
      '#   agent         - start a turn in the receiving session' \
      '#   session_write - inject an incoming message as a prompt' \
      '# If lua/plugin.toml already exists in the home (grants belonging to' \
      '# another plugin), it is left untouched - add these keys there yourself.' \
      '' \
      '[permissions]' \
      'fs_read = true' \
      'fs_write = true' \
      'env = true' \
      'run = true' \
      'agent = true' \
      'session_write = true' \
      > "$share/plugin.toml"; \
    rm -rf /tmp/maki-peons

COPY --chmod=755 maki-peons-ensure.sh /usr/local/bin/maki-peons-ensure.sh
COPY --chmod=755 maki-peons-cleanup.sh /usr/local/bin/maki-peons-cleanup.sh

# Bake the install into the image home (fresh containers and the MAKIHOME seed
# both start from it); entrypoint.sh re-runs it at every start for mounted homes.
RUN set -eux; \
    env HOME="/home/$USER" /usr/local/bin/maki-peons-ensure.sh; \
    chown -R "$USER" "/home/$USER"

# UTF-8 so tmux/maki draw powerline glyphs and box characters. C.UTF-8 is
# built into musl; no extra locale packages needed on Alpine.
ENV LANG="C.UTF-8" \
    LC_CTYPE="C.UTF-8" \
    HOME=/home/${USER}

# Provider config for maki's llama.cpp endpoint (OpenAI-compatible /v1).
# Keep this default in sync with run-maki.sh (:8001).
ENV LLAMA_CPP_HOST="http://host.docker.internal:8001" \
    LLAMA_CPP_API_KEY=""

USER ${USER}
WORKDIR /work
COPY --chmod=755 entrypoint.sh /usr/local/bin/entrypoint.sh
ENTRYPOINT ["entrypoint.sh"]
CMD ["maki"]
