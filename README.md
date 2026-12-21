# unmaki

![unmaki](https://gcdnb.pbrd.co/images/OsiOwEHcrs5t.png)

The [maki](https://github.com/tontinton/maki) coding TUI in a minimal Alpine
container, running inside a tmux session styled with the
[tmux-power](https://github.com/wfxr/tmux-power) **coral** theme. Built for
podman (works with docker too).

## What's in the image

| Component | Notes |
|---|---|
| `alpine:3.22` | base, multi-arch (amd64 / arm64) |
| `maki` | newest release pulled at build time, static musl build, sha256-verified |
| maki-intercom (fork `master` mainline) | agent-to-agent messaging + fleet orchestration plugin, installed into every home at start (`maki-intercom-ensure.sh`) |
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
| `MAKI_INTERCOM_DIR` | *(off)* | host dir for the intercom socket, bind-mounted at the **same path** inside the container — share it across containers and with host makis |
| `MAKI_INTERCOM_NAME` | *(off)* | intercom peer name (plugin default: cwd basename) |
| `MAKI_INTERCOM_ROLE` | *(empty)* | role tag in this session's intercom peer card (shown by `/intercom`) |
| `MAKI_INTERCOM_TIER` | *(empty)* | fleet tier announced to peers: `strong` / `medium` / `light` |
| `MAKI_INTERCOM_MODEL` | session model | override the model name announced to the peer registry |
| `MAKI_INTERCOM_CAPS` | *(empty)* | comma-separated capabilities for master routing (e.g. `build,qemu`) |
| `MAKI_MASTER` | *(off)* | maki-master mode: registers the `maki_fleet` orchestration tool in that session |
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
MAKI_INTERCOM_ROLE=worker ~/src/unmaki/run-maki.sh        # tag the peer card (shown by /intercom)
MAKI_MASTER=1 MAKI_INTERCOM_NAME=master MAKI_INTERCOM_TIER=strong MAKI_INTERCOM_DIR=$PWD/intercom ~/src/unmaki/run-maki.sh  # fleet master
MAKI_INTERCOM_NAME=iq4 MAKI_INTERCOM_TIER=medium MAKI_INTERCOM_CAPS=build,qemu MAKI_INTERCOM_DIR=$PWD/intercom ~/src/unmaki/run-maki.sh  # puppet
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

Any directory works; this repo used to ship one as `./home` (seeded on its first
run, later holding live maki state) — it is gone as of 2026-12-18. Keep such a
dir out of git either way (`.gitignore` covers `home/`).


## Intercom plugin

The image ships [maki-intercom](https://github.com/iMilnb/maki-intercom)
(agent-to-agent messaging between maki sessions over Unix sockets) from our
fork's default branch **`master`** (pinned sha in the Dockerfile) — the
official mainline since 2026-12-21 (upstream mounta11n/maki-intercom is
unmaintained; the former feature branches `peer-coordination`,
`session-routing` and `socket-dir-env-override` are merged into it). Beyond
the boxed protocol and the A2A task states + artifacts it carries a heartbeat
peer registry — every session announces itself as `peers/<id>.json` in the
socket dir every 10 s (title, cwd, model, role, tier, caps; older than 30 s =
dead) — session-id sockets (`s-<id>.sock`, plus a legacy `<name>.sock` alias)
so containers no longer collide on the `/work` basename, and **opt-in
maki-master fleet orchestration**. `MAKI_INTERCOM_DIR` /
`MAKI_INTERCOM_NAME` keep working (the stale upstream-mirror `main` branch
never had them). It ships in
`/usr/local/share/maki-intercom` (outside `$HOME`, so no mount hides it), and
`maki-intercom-ensure.sh` — run by the entrypoint at every container start and
once at image build — installs it into whichever home is current (and refreshes
an outdated copy): `~/.config/maki/lua/intercom.lua` + `require("intercom")` in
`~/.config/maki/init.lua` (maki only `require`s from `lua/` under its config
dir), with `fs_read`, `fs_write`, `env`, `run`, `agent`, `session_write`
granted in `~/.config/maki/lua/plugin.toml` (created when missing, never
overwriting an existing one) and the `min_maki_version = "0.7.4"` floor. No
approval prompt. A home whose `lua/plugin.toml` predates the install and lacks
`session_write` still loads intercom — incoming messages then arrive via the
notify fallback instead of prompt boxes.

Env vars configure it (all optional, unset by default):

| Variable | Default | Purpose |
|---|---|---|
| `MAKI_INTERCOM_DIR` | `~/.local/state/maki/intercom` | socket directory (announcements live under `peers/` beside the sockets); point several containers at one shared mount to let them talk |
| `MAKI_INTERCOM_NAME` | live session title, else cwd basename | pinned title; set it when peers would collide or for stable master dispatch addresses |
| `MAKI_INTERCOM_ROLE` | *(empty)* | one-line role announced in the peer registry, listed by `/intercom` |
| `MAKI_INTERCOM_TIER` | *(empty)* | `strong` / `medium` / `light` — what the master may delegate to this session |
| `MAKI_INTERCOM_MODEL` | session's own model | announce a different model name on purpose |
| `MAKI_INTERCOM_CAPS` | *(empty)* | comma-separated capabilities shown to the master for routing |
| `MAKI_MASTER` | *(off)* | any value turns this session into the fleet **master**: adds the `maki_fleet` tool |

`run-maki.sh` wires them through: `MAKI_INTERCOM_DIR=<host dir>` is resolved and bind-mounted at the **identical path** inside the container (`-v $dir:$dir`), because the registry announces absolute socket paths and artifacts travel as absolute paths — one shared path string makes host makis and every container see the same thing. Keep the dir shallow (the plugin warns past 100 bytes of socket path). The other vars are forwarded verbatim when set.

With `MAKI_MASTER=1` on the strongest model's container, `maki_fleet` gives it
`list` (live peers with tier/model/caps from the registry), `dispatch` (a
structured GOAL/STEPS/DO-NOT/REPORT brief to a puppet, optionally grouped
under a `plan`), `status` (per-plan rollup with task states and stale flags)
and `broadcast` (a ≤400-char fleet-wide notice that arrives as a 📢 box — no
task, no owed reply; work always goes through `dispatch`). Puppets are plain
intercom sessions — no extra install — but the plugin cannot *start* them, so
stale entries mean "boot that container".

`/intercom` inside maki prints the session's socket, every live announcement
(name, id, tier, model, role; `(heartbeat lost)` when one stops), task states
and owed replies, and says which rule produced the path. An exited container
leaves its `.sock` files behind in the shared dir (nothing removes them); the
announcement goes stale within 30 s and the sockets are harmless until then —
delete them by hand once a container is gone for good. Note: with `MAKIHOME`, seeding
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
