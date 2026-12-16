# unmaki

The [maki](https://github.com/tontinton/maki) coding TUI in a minimal Alpine
container, running inside a tmux session styled with the
[tmux-power](https://github.com/wfxr/tmux-power) **coral** theme. Built for
podman (works with docker too).

## What's in the image

| Component | Notes |
|---|---|
| `alpine:3.22` | base, multi-arch (amd64 / arm64) |
| `maki` | newest release pulled at build time, static musl build, sha256-verified |
| maki-intercom (PR #1) | agent-to-agent messaging plugin, installed into every home at start (`maki-intercom-ensure.sh`) |
| tmux + tmux-power (coral) | right-side date/time sections disabled |
| build-base, cmake, pkgconf, ninja, python3/pip, git | build your code from inside |
| lua5.4 (+ `/usr/local/bin/lua` symlink) | maki plugin dev/tooling; maki itself embeds Lua |
| qemu-img + qemu-system-\* (target arch) | microVM testing, `/dev/kvm` passthrough |
| bmake, coreutils, binutils, uuidgen, gptfdisk, libarchive-tools | build / disk-image plumbing |
| jq, socat, lsof, picocom, ripgrep, fd, curl, bash, rsync | quality-of-life |
| sudo (`maki` NOPASSWD), `maki` in `kvm`/`qemu` groups | device access without root |

Runs as an unprivileged `maki` user (uid/gid configurable, default 1000).
`LANG`/`LC_CTYPE` are `C.UTF-8` (built into musl) so powerline glyphs draw.

## Build

```sh
podman build -t localhost/unmaki:latest .
```

Build args:

| Arg | Default | Purpose |
|---|---|---|
| `MAKI_VERSION` | `latest` | pin e.g. `v0.7.4` for reproducible builds |
| `UID` / `GID` | `1000` | match an unusual host uid/gid (usually not needed — `--userns=keep-id` handles mapping at runtime) |
| `TARGETARCH` | auto | only matters for manual overrides |

Cross-builds: `--platform linux/amd64` or `--platform linux/arm64`
(the latter needs `qemu-user-static` on the host).

## Export the image to a tar

```sh
podman save -o unmaki.tar localhost/unmaki:latest   # ~600 MB
podman load -i unmaki.tar                          # on the target host
```

Without `-o` the tar goes to stdout, so you can compress or stream it
(`podman load` auto-detects gzip):

```sh
podman save localhost/unmaki:latest | gzip > unmaki.tar.gz
podman save localhost/unmaki:latest | ssh other-host podman load
```

Pass `--format docker-archive` when the target runs plain Docker
(`docker load -i unmaki.tar`); the default `oci-archive` is fine for podman.
`unmaki.tar` is a build artifact — don't commit it.

## Quick start

Use `run-maki.sh` — it auto-builds the image if missing and wires up all the
runtime plumbing. Every setting is an overridable env var:

| Variable | Default | Purpose |
|---|---|---|
| `IMAGE` | `localhost/unmaki:latest` | image to run |
| `WORK_DIR` | `$PWD` | host dir mounted at `/work` |
| `LLAMA_CPP_HOST` | `http://host.docker.internal:8001` | llama.cpp endpoint for maki |
| `LLAMA_CPP_API_KEY` | *(empty)* | bearer token if your server needs one |
| `MAKIHOME` | *(off)* | host dir bind-mounted over `/home/maki` (persist config/state) |
| `MAKI_INTERCOM_DIR` | *(off)* | host dir for the intercom socket, mounted at `/intercom` — share it across containers |
| `MAKI_INTERCOM_NAME` | *(off)* | intercom peer name (plugin default: cwd basename) |
| `POD` | *(off)* | run inside a named pod (created with the right options) |
| `KVM` | `auto` | `yes`/`no` to force/skip `/dev/kvm` passthrough |
| `EXTRA_ARGS` | *(empty)* | raw podman args, e.g. `--memory=2g` |
| `MAKI_TMUX_SESSION` | `maki` | tmux session name (inside the container) |

Examples:

```sh
~/src/unmaki/run-maki.sh                          # maki in $PWD
WORK_DIR=~/code ~/src/unmaki/run-maki.sh         # maki in ~/code
LLAMA_CPP_HOST=http://192.168.9.2:8001 ~/src/unmaki/run-maki.sh
MAKIHOME=$PWD/home ~/src/unmaki/run-maki.sh      # persist ~/.tmux.conf etc.
MAKI_INTERCOM_DIR=$PWD/intercom ~/src/unmaki/run-maki.sh  # share the socket with other containers
MAKI_INTERCOM_NAME=peer-a ~/src/unmaki/run-maki.sh        # avoid peer-name collisions
POD=maki-lab ~/src/unmaki/run-maki.sh            # share a pod with other containers
./run-maki.sh maki --version                     # any command instead of maki
./run-maki.sh bash                               # shell for poking around
./run-maki.sh --help                             # list options and env vars
```

## Bare podman

`run-maki.sh` is just this (plus auto-build and pod handling):

```sh
podman run -it --rm \
  --userns=keep-id \
  --add-host=host.docker.internal:host-gateway \
  -v "$PWD:/work" \
  -e LLAMA_CPP_HOST=http://host.docker.internal:8001 \
  -e LLAMA_CPP_API_KEY=secret \
  localhost/unmaki:latest
```

`--userns=keep-id` makes container files land on the host as *you*, and host
files stay writable inside — use it whenever you bind-mount.

The image bakes `LLAMA_CPP_HOST=http://host.docker.internal:8001` and
`run-maki.sh` passes the same default explicitly with `-e`. With bare podman
and a server on another port, set it yourself.

## Networking

- Reach the **host**: use `host.containers.internal` / `host.docker.internal`
  (added automatically). A llama.cpp server on `:8001` is reachable at
  `http://host.docker.internal:8001` — verify from inside before trusting it:
  `curl -s -o /dev/null -w '%{http_code}' http://host.docker.internal:8001`.
- Reach **other LAN machines** (e.g. `192.168.9.1`, `192.168.9.2`): works
  directly, no config.
- Verified on the 192.168.9.3 host (2026-12-13): `host.docker.internal:8001`
  was unreachable (curl `000`) while `http://192.168.9.3:8001` returned 200.
  If the standard mapping fails, curl-test both and point `LLAMA_CPP_HOST`
  at whichever works.

## Persistent home (`MAKIHOME`)

`MAKIHOME=<dir>` mounts a host dir over `/home/maki`. The first run seeds the
image's home (coral `.tmux.conf` included) into it; later runs reuse what's
there, so your edits survive rebuilds:

```sh
MAKIHOME=$PWD/home ~/src/unmaki/run-maki.sh
```

`./home` in this repo is such a directory, seeded on its first run. It now holds
live maki state as well (`home/.config/maki`, `home/.local/state/maki`,
`home/.cache`, `home/.local/logs`) plus a seeded `.ash_history` — keep it out of
git.


## Intercom plugin

The image ships [maki-intercom](https://github.com/mounta11n/maki-intercom)
(agent-to-agent messaging between maki sessions over Unix sockets) with
**PR #1** applied — the `MAKI_INTERCOM_DIR` / `MAKI_INTERCOM_NAME` overrides
from our fork (`iMilnb/maki-intercom@socket-dir-env-override`), not upstream
main and not PR #2. It ships in `/usr/local/share/maki-intercom` (outside
`$HOME`, so no mount hides it), and `maki-intercom-ensure.sh` — run by the
entrypoint at every container start and once at image build — installs it into
whichever home is current: `~/.config/maki/lua/intercom.lua` +
`require("intercom")` in `~/.config/maki/init.lua` (maki only `require`s from
`lua/` under its config dir), with `fs_read`, `fs_write`, `env`, `run`, `agent`,
`session_write` granted in `~/.config/maki/lua/plugin.toml` (created when
missing, never overwriting an existing one) and the `min_maki_version = "0.7.4"`
floor. No approval prompt. A home whose `lua/plugin.toml` predates the install
and lacks `session_write` still loads intercom — incoming messages then arrive
via the notify fallback instead of prompt boxes.

Two env vars change where it listens (both optional, unset by default):

| Variable | Default | Purpose |
|---|---|---|
| `MAKI_INTERCOM_DIR` | `~/.local/state/maki/intercom` | socket directory; point several containers at one shared mount to let them talk |
| `MAKI_INTERCOM_NAME` | cwd basename (`work` here) | peer name; set it when two sessions would collide (e.g. both starting in `/work`) |

`run-maki.sh` wires both through: `MAKI_INTERCOM_DIR=<host dir>` is resolved, created, and mounted at `/intercom`, so several containers sharing that host dir talk over one socket directory.

`/intercom` inside maki prints the session's socket, its peers and its open
tasks, and says which rule produced the path. Note: with `MAKIHOME`, seeding
only runs on a fresh dir — but the entrypoint's `maki-intercom-ensure.sh`
installs intercom into any mounted home at every start, so pre-existing home
dirs get it automatically (other image-home changes still need a re-seed).

## KVM / microVMs

If `/dev/kvm` exists on the host, `run-maki.sh` passes it through
(`--device=/dev/kvm --group-add keep-groups`); the host user must be in the
`kvm` group. Quick check from inside:

```sh
qemu-system-x86_64 -machine microvm -accel kvm -m 256 -nographic \
  -kernel vmlinuz-virt -initrd initramfs-virt   # Alpine netboot kernels
```

## tmux

The container starts (or attaches to) a tmux session running `maki`:

- Detach: <kbd>C-b</kbd> <kbd>d</kbd>, then `podman stop <ctr>` or leave it.
- Re-running `run-maki.sh` with the same session name re-attaches;
  `MAKI_TMUX_SESSION` supports parallel sessions.
- Theme: coral status bar from tmux-power (set in `/home/maki/.tmux.conf`;
  the right-side clock/date are disabled — add `set -g @tmux_power_right_y ...`
  back if you want them, before the `run-shell` line).

## Notes / gotchas

- Alpine has no package named `lua`. `apk add lua5.4` gives you only
  `/usr/bin/lua5.4`; only `lua5.1` ships a bare `/usr/bin/lua`. The Dockerfile
  symlinks `lua5.4` to `/usr/local/bin/lua` so plugin tooling that calls `lua`
  works.
- tmux-power requires **bash**; without it tmux silently falls back to the
  default theme. Already baked into the image.
- Container commands need a real TTY for the TUI (`-it`); for scripted tests
  without a terminal use `script -qec "run-maki.sh ..." /dev/null`.
- Podman sets `TERM=xterm` on the container pty regardless of what your host
  shell exports; tmux would then fall back to 8 colors. `run-maki.sh` passes
  `-e TERM=...` (your host's value; unset or `dumb` becomes `xterm-256color`)
  and the
  entrypoint starts tmux with `-2` to force 256 colors. If you run bare
  `podman` yourself, add `-e "TERM=xterm-256color"`.
- Test only the amd64 path in CI if you like — arm64 is built on request.
