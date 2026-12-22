#!/usr/bin/env bash
# Start the maki TUI container (built from the Dockerfile next to this script).
#
# Per-project settings live in .unmakienv in the CURRENT directory (the dir
# that becomes /work) — KEY=VALUE lines, no need to prefix them before the
# command:
#   cat > .unmakienv
#   MAKI_PEONS_NAME=peer-a
#   MAKI_PEONS_TIER=medium
#   ^D
#   ./run-maki.sh
# UNMAKIENV=/path picks a different file (e.g. one per fleet role).
# A real environment variable always overrides the file, so per-run prefixes
# still work:
#   WORK_DIR=~/code LLAMA_CPP_HOST=http://mybox:8001 ./run-maki.sh
#   POD=maki-lab ./run-maki.sh                 # join/create a pod
#   MAKIHOME=$PWD/home ./run-maki.sh           # persist /home/maki (config, tmux conf)
#   MAKI_PEONS_DIR=$PWD/intercom ./run-maki.sh # shared intercom socket dir (bind-mounted at the SAME path, so advertised socket/artifact paths match the host)
#   MAKI_PEONS_NAME=peer-a ./run-maki.sh       # intercom peer name (default: cwd basename)
#   MAKI_PEONS_ROLE=worker ./run-maki.sh       # role tag for the intercom peer card
#   MAKI_PEONS_TIER=medium MAKI_PEONS_CAPS=build,qemu ./run-maki.sh # fleet metadata (registry)
#   MAKI_MASTER=1 MAKI_PEONS_NAME=master ./run-maki.sh # maki-master mode (maki_fleet tool)
#   KVM=no ./run-maki.sh                       # skip /dev/kvm passthrough
#   IMAGE=myrepo/maki:v1 EXTRA_ARGS="--memory=2g" ./run-maki.sh
#   ./run-maki.sh maki --version               # override container command
#   ./run-maki.sh --help                       # show options and variables
set -euo pipefail

# Per-project settings: .unmakienv in the current directory (plain KEY=VALUE
# lines; comments with #, optional `export ` and surrounding quotes tolerated,
# leading ~ expanded; values otherwise literal — no $ expansion, use absolute
# paths). Each line is applied only when the variable is NOT already in the
# environment: real env wins over the file.
if [ -n "${UNMAKIENV+set}" ]; then unmakienv="$UNMAKIENV"   # UNMAKIENV= disables
else unmakienv="$PWD/.unmakienv"; fi
if [ -f "$unmakienv" ]; then
  while IFS= read -r line || [ -n "$line" ]; do
    line="${line#"${line%%[![:space:]]*}"}"        # strip leading whitespace
    case "$line" in ''|'#'*) continue ;; esac
    case "$line" in 'export '*) line="${line#export }" ;; esac
    key="${line%%=*}"; value="${line#*=}"
    [ "$key" != "$line" ] || continue              # no '=' -> not a setting
    case "$key" in ''|*[!A-Za-z0-9_]*|[0-9]*) continue ;; esac
    value="${value%"${value##*[![:space:]]}"}"    # strip trailing whitespace
    case "$value" in
      \"*\") value="${value#\"}"; value="${value%\"}" ;;
      \'*\') value="${value#\'}"; value="${value%\'}" ;;
    esac
    value="${value/#\~/$HOME}"
    if [ -n "${!key+set}" ]; then continue; fi
    export "$key=$value"
  done < "$unmakienv"
fi

IMAGE="${IMAGE:-localhost/unmaki:latest}"
WORK_DIR="${WORK_DIR:-$PWD}"
# LLAMA_CPP_HOST default must match the image ENV (Dockerfile); the launcher
# always passes it explicitly with -e, so bare-image and launcher agree.
LLAMA_CPP_HOST="${LLAMA_CPP_HOST:-http://host.docker.internal:8001}"
LLAMA_CPP_API_KEY="${LLAMA_CPP_API_KEY:-}"
POD="${POD:-}"            # optional pod name to attach to
MAKIHOME="${MAKIHOME:-}"  # host dir bind-mounted over /home/maki (persisted state)
MAKI_PEONS_DIR="${MAKI_PEONS_DIR:-}"    # host dir for the intercom socket; mounted at the identical in-container path
MAKI_PEONS_NAME="${MAKI_PEONS_NAME:-}"  # intercom peer name; unset -> plugin default (cwd basename)
MAKI_PEONS_ROLE="${MAKI_PEONS_ROLE:-}"  # role tag in the intercom peer card; unset -> untagged
MAKI_PEONS_TIER="${MAKI_PEONS_TIER:-}"   # fleet capability tier: strong|medium|light (announced)
MAKI_PEONS_MODEL="${MAKI_PEONS_MODEL:-}" # override the announced model; unset -> session's own model
MAKI_PEONS_CAPS="${MAKI_PEONS_CAPS:-}"   # comma-separated capabilities for master routing
MAKI_MASTER="${MAKI_MASTER:-}"                 # set -> maki-master mode: registers the maki_fleet tool
MAKI_TMUX_SESSION="${MAKI_TMUX_SESSION:-}"    # tmux session name inside the container
KVM="${KVM:-auto}"        # auto|yes|no -> /dev/kvm passthrough for microVMs
EXTRA_ARGS="${EXTRA_ARGS:-}"

usage() {
  cat <<'EOF'
run-maki.sh — start the maki TUI container (auto-builds the image if missing)

Usage:
  run-maki.sh                 maki TUI in $PWD (inside tmux)
  run-maki.sh CMD [ARGS...]   run CMD inside the container instead (e.g. bash, maki --version)
  run-maki.sh -h | --help     show this help

Configuration file:
  .unmakienv in the CURRENT directory (the dir mounted at /work) holds the
  settings below as KEY=VALUE lines, so you can run ./run-maki.sh without
  prefixes — preferences are per project. UNMAKIENV=/path selects a different
  file. Variables set in the real environment always win over the file, so
  per-run overrides still work. Add .unmakienv to your project's .gitignore.

Environment variables (all optional; defaults in brackets; all also accepted
in .unmakienv):
  IMAGE                [localhost/unmaki:latest]        image to run
  WORK_DIR             [$PWD]                           host dir mounted at /work
  LLAMA_CPP_HOST       [http://host.docker.internal:8001]  llama.cpp endpoint for maki
  LLAMA_CPP_API_KEY    [empty]                          bearer token if the server needs one
  MAKIHOME             [off]                            host dir mounted at /home/maki; seeded
                       from the image home on first run, reused afterwards (persist config/state)
  MAKI_PEONS_DIR    [off]                            host dir for the intercom socket, bind-mounted
                       at the SAME path in the container (announced socket + artifact paths then mean
                       the same thing on the host and in every container); share the dir to let them talk
  MAKI_PEONS_NAME   [cwd basename]                   intercom peer name; set when sessions collide
  MAKI_PEONS_ROLE   [empty]                           role tag shown in the peer card (/intercom)
  MAKI_PEONS_TIER   [empty]                           fleet tier for master routing: strong|medium|light
  MAKI_PEONS_MODEL  [session model]                   override the model announced to the peer registry
  MAKI_PEONS_CAPS   [empty]                           comma-separated capabilities for master routing
  MAKI_MASTER          [off]                             maki-master mode: adds the maki_fleet tool to
                       that session (strong model, the one the user talks to)
  POD                  [off]                            run inside a named pod (created with
                       --userns=keep-id + host-gateway mapping if missing)
  KVM                  [auto]                           /dev/kvm passthrough: yes|no|auto
  EXTRA_ARGS           [empty]                          raw podman args, word-split (e.g. --memory=2g)
  MAKI_TMUX_SESSION    [maki]                           tmux session name inside the container
  UNMAKIENV            [.unmakienv in the current dir]   config file to load ("" disables it)

Examples:
  ./run-maki.sh                             settings from ./.unmakienv
  POD=maki-lab run-maki.sh                  per-run override wins over the file
  WORK_DIR=~/code run-maki.sh                 maki in ~/code
  MAKIHOME=$PWD/home run-maki.sh              persist ~/.tmux.conf, maki state across rebuilds
  MAKI_PEONS_DIR=$PWD/intercom run-maki.sh share the intercom socket dir with other containers
  MAKI_PEONS_NAME=peer-a run-maki.sh       unique peer name (avoids cwd-basename collisions)
  POD=maki-lab run-maki.sh                    join/create a pod
  run-maki.sh bash                            shell for poking around
  run-maki.sh maki --version                  any command instead of the TUI

Notes:
  -it is added only when stdin/stdout are TTYs; --userns=keep-id maps your uid/gid.
  Detach from tmux with C-b d; re-running with the same session name re-attaches.
EOF
}

case "${1:-}" in
  -h|--help) usage; exit 0 ;;
esac

command -v podman >/dev/null || { echo "podman not found" >&2; exit 1; }
script_dir="$(dirname "$0")"
WORK_DIR="$(realpath "$WORK_DIR")" || { echo "WORK_DIR missing: $WORK_DIR" >&2; exit 1; }

if ! podman image exists "$IMAGE"; then
  echo "image $IMAGE not found, building from $script_dir ..." >&2
  podman build -t "$IMAGE" "$script_dir"
fi

args=(run --rm)
[ -t 0 ] && [ -t 1 ] && args+=(-it)   # TUI needs a pty when interactive
# podman's own pty layer sets TERM=xterm unless told otherwise; forward the
# real client TERM so tmux/apps inside don't fall back to 8 colors. A
# script(1)-style dumb terminal is meaningless for this TUI image.
client_term=${TERM:-xterm-256color}
[ "$client_term" = dumb ] && client_term=xterm-256color
args+=(
  -v "$WORK_DIR:/work"
  -e "TERM=$client_term"
  -e "LLAMA_CPP_HOST=$LLAMA_CPP_HOST"
  -e "LLAMA_CPP_API_KEY=$LLAMA_CPP_API_KEY"
)

if [ -n "$MAKIHOME" ]; then
  MAKIHOME="$(realpath -m "$MAKIHOME")"
  mkdir -p "$MAKIHOME"
  # seed image home (.tmux.conf etc.) into a fresh host dir, keeping host ownership
  if [ ! -f "$MAKIHOME/.tmux.conf" ]; then
    podman run --rm --userns=keep-id --entrypoint sh -v "$MAKIHOME:/h" "$IMAGE" \
      -c 'cp -a /home/maki/. /h/'
    echo "seeded $MAKIHOME from image home" >&2
  fi
  args+=(-v "$MAKIHOME:/home/maki")
fi

if [ -n "$MAKI_PEONS_DIR" ]; then
  MAKI_PEONS_DIR="$(realpath -m "$MAKI_PEONS_DIR")"
  mkdir -p "$MAKI_PEONS_DIR"
  # Same path inside and out: the registry announces absolute socket paths and
  # artifacts are absolute paths too, so host makis and containers must see one
  # identical path string. (sockaddr_un caps around 107 bytes — the plugin
  # warns above 100; keep the dir reasonably shallow.)
  args+=(-v "$MAKI_PEONS_DIR:$MAKI_PEONS_DIR" -e "MAKI_PEONS_DIR=$MAKI_PEONS_DIR")
fi
# intercom identity + fleet metadata: forwarded only when set
for var in MAKI_PEONS_NAME MAKI_PEONS_ROLE MAKI_PEONS_TIER \
           MAKI_PEONS_MODEL MAKI_PEONS_CAPS MAKI_MASTER; do
  if [ -n "${!var}" ]; then args+=(-e "$var=${!var}"); fi
done
if [ -n "$MAKI_TMUX_SESSION" ]; then
  args+=(-e "MAKI_TMUX_SESSION=$MAKI_TMUX_SESSION")
fi

case "$KVM" in
  auto) [ -e /dev/kvm ] && KVM=yes ;;
esac
if [ "$KVM" = yes ]; then
  if [ -e /dev/kvm ]; then
    args+=(--device=/dev/kvm --group-add keep-groups)
  else
    echo "warning: KVM=$KVM but /dev/kvm missing, skipping" >&2
  fi
fi

if [ -n "$POD" ]; then
  # userns and network options belong to the pod, not its containers
  podman pod exists "$POD" 2>/dev/null ||
    podman pod create --userns=keep-id \
      --add-host=host.docker.internal:host-gateway \
      --name "$POD" >/dev/null
  args+=(--pod "$POD")
else
  args+=(--userns=keep-id --add-host=host.docker.internal:host-gateway)
fi

# shellcheck disable=SC2206  # deliberate word-splitting of EXTRA_ARGS
[ -n "$EXTRA_ARGS" ] && args+=($EXTRA_ARGS)

exec podman "${args[@]}" "$IMAGE" ${@:+"$@"}
