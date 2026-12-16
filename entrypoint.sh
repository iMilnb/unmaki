#!/bin/sh
# Attach to (or create) a tmux session named $MAKI_TMUX_SESSION running the CMD.
set -eu

# maki only sees config-dir plugins through init.lua's require(), and a MAKIHOME
# bind mount replaces the image home — install intercom into whichever home is
# current before maki starts. Idempotent; safe on a fresh or pre-existing home.
/usr/local/bin/maki-intercom-ensure.sh

session="${MAKI_TMUX_SESSION:-maki}"
# -2: force 256 colors. Podman's pty layer sets TERM=xterm on the container
# regardless of the host terminal; without this tmux would quantize the coral
# theme and maki's palette to 8 basic colors.
exec tmux -2 new-session -A -s "$session" -- "$@"
