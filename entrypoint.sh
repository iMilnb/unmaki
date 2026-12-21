#!/bin/sh
# Attach to (or create) a tmux session named $MAKI_TMUX_SESSION running the CMD.
set -eu

# maki only sees config-dir plugins through init.lua's require(), and a MAKIHOME
# bind mount replaces the image home — install maki-peons into whichever home is
# current before maki starts. Idempotent; safe on a fresh or pre-existing home.
/usr/local/bin/maki-peons-ensure.sh

session="${MAKI_TMUX_SESSION:-maki}"
# -2: force 256 colors. Podman's pty layer sets TERM=xterm on the container
# regardless of the host terminal; without this tmux would quantize the coral
# theme and maki's palette to 8 basic colors.
# The wrapper runs maki-peons-cleanup.sh when the session command exits, so a
# dead session stops squatting sockets and peer announcements; the command's
# exit status is preserved.
exec tmux -2 new-session -A -s "$session" -- \
  sh -c '"$@"; rc=$?; /usr/local/bin/maki-peons-cleanup.sh; exit $rc' _ "$@"
