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
| maki-peons (fork `master` mainline) | agent-to-agent messaging + fleet orchestration plugin, installed into every home at start (`maki-peons-ensure.sh`) |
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
| `MAKI_VERSION` | `latest` | pin e.g. `v0.8.1` for reproducible builds |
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
runtime plumbing. Per-project settings live in a `.unmakienv` file in the
directory you open (the one that becomes `/work`); a real env var always
overrides it:

```ini
# ~/code/my-project/.unmakienv — KEY=VALUE lines, # comments, no $ expansion
MAKI_PEONS_NAME=peer-a
MAKI_PEONS_TIER=medium
MAKI_PEONS_DIR=/home/me/fleet/intercom
```

Then from that directory, `~/src/unmaki/run-maki.sh` picks it up — every
project carries its own preferences (add `.unmakienv` to its `.gitignore`).
`UNMAKIENV=/path` selects a different file (one per fleet role), `UNMAKIENV=`
disables loading. Variables and their defaults:

| Variable | Default | Purpose |
|---|---|---|
| `IMAGE` | `localhost/unmaki:latest` | image to run |
| `WORK_DIR` | `$PWD` | host dir mounted at `/work` |
| `LLAMA_CPP_HOST` | `http://host.docker.internal:8001` | llama.cpp endpoint for maki |
| `LLAMA_CPP_API_KEY` | *(empty)* | bearer token if your server needs one |
| `MAKIHOME` | *(off)* | host dir bind-mounted over `/home/maki` (persist config/state) |
| `MAKI_PEONS_DIR` | *(off)* | host dir for the intercom socket, bind-mounted at the **same path** inside the container — share it across containers and with host makis |
| `MAKI_PEONS_NAME` | *(off)* | intercom peer name (plugin default: cwd basename) |
| `MAKI_PEONS_ROLE` | *(empty)* | role tag in this session's intercom peer card (shown by `/intercom`) |
| `MAKI_PEONS_TIER` | *(empty)* | fleet tier announced to peers: `strong` / `medium` / `light` |
| `MAKI_PEONS_MODEL` | session model | override the model name announced to the peer registry |
| `MAKI_PEONS_CAPS` | *(empty)* | comma-separated capabilities for master routing (e.g. `build,qemu`) |
| `MAKI_MASTER` | *(off)* | maki-master mode: registers the `maki_fleet` orchestration tool in that session |
| `POD` | *(off)* | run inside a named pod (created with the right options) |
| `KVM` | `auto` | `yes`/`no` to force/skip `/dev/kvm` passthrough |
| `EXTRA_ARGS` | *(empty)* | raw podman args, e.g. `--memory=2g` |
| `MAKI_TMUX_SESSION` | `maki` | tmux session name (inside the container) |
| `UNMAKIENV` | `./.unmakienv` (current dir) | config file to load (`""` disables) |
| `MAKI_BIN` | `maki` | binary to run in local mode |

Examples:

```sh
cd ~/code/my-project
cat > .unmakienv <<'EOF'   # per-project puppet: write once, start bare
MAKI_PEONS_NAME=iq4
MAKI_PEONS_TIER=medium
MAKI_PEONS_CAPS=build,qemu
MAKI_PEONS_DIR=/home/me/fleet/intercom
EOF
~/src/unmaki/run-maki.sh   # reads ./.unmakienv, mounts . as /work
~/src/unmaki/run-maki.sh -l                       # same isolation, no container (see Local mode)
UNMAKIENV=master.env ~/src/unmaki/run-maki.sh   # a different role config
WORK_DIR=~/code ~/src/unmaki/run-maki.sh         # per-run override (wins over the file)
LLAMA_CPP_HOST=http://192.168.9.2:8001 ~/src/unmaki/run-maki.sh
MAKIHOME=$PWD/home ~/src/unmaki/run-maki.sh      # persist ~/.tmux.conf etc.
MAKI_PEONS_NAME=peer-a ~/src/unmaki/run-maki.sh  # one-off peer name
POD=maki-lab ~/src/unmaki/run-maki.sh            # share a pod with other containers
./run-maki.sh maki --version                     # any command instead of maki
./run-maki.sh bash                               # shell for poking around
./run-maki.sh --help                             # list options and env vars
```

## Local mode — `run-maki.sh -l`, no container

Same launcher, same per-project config — but the host's maki binary instead of
podman. Its point is running many separated instances (different configs,
memories, `LLAMA_CPP_HOST`) without building or mounting anything:

```sh
cd ~/code/other-project
MAKIHOME=$PWD/home ./run-maki.sh -l     # this instance's home stays here
```

What it does:

- loads the same `./.unmakienv` (same precedence: real env > file);
- with `MAKIHOME` set, redirects maki's dirs into it via `XDG_CONFIG_HOME`,
  `XDG_STATE_HOME`, `XDG_DATA_HOME`, `XDG_CACHE_HOME` — maki follows XDG
  ([directory layout](https://maki.sh/docs/configuration/#directory-layout)),
  so config, sessions, **memories**, cache all land under `MAKIHOME` while
  `$HOME` itself is untouched. The layout matches a container's `MAKIHOME`
  mount (`$MAKIHOME` ends up holding `.config/maki/` + `.local/state/maki/`
  in both modes); without `MAKIHOME`, your real environment is used as-is;
- `LLAMA_CPP_HOST` defaults to `http://localhost:8001` (there is no
  container network — the host is the host);
- session headers (`"cwd"` in the first line of `state/maki/sessions/*.jsonl`)
  are re-keyed at every start — `-l` re-keys `/work` → the current host path,
  the container launcher re-keys host path → `/work`. Your sessions therefore
  show up in BOTH modes and are never lost to a path change. Only MAKIHOME
  state roots are ever touched, only that exact path pair is flipped
  (unrelated cwds are left alone), and a one-line notice prints when
  something changed. One maki at a time per state root.
- runs in the foreground — **no tmux wrap**: local instances share the one
  host tmux server and their sessions would collide;
- trailing arguments (`-l -- maki-args…` or just `-l maki-args…`) go to maki;
- `IMAGE`, `POD`, `KVM`, `EXTRA_ARGS`, `MAKI_TMUX_SESSION` are ignored;
  `MAKI_BIN` picks a different binary.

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


## Peons plugin (maki-peons)

The image ships [maki-peons](https://github.com/iMilnb/maki-peons)
(agent-to-agent messaging between maki sessions over Unix sockets; formerly
maki-intercom — the repo, image plumbing and `MAKI_PEONS_*` env prefix all
carry the new name, while the tool stays `intercom` and the command stays
`/intercom`) from our fork's default branch **`master`** (pinned sha in the
Dockerfile) — the official mainline since 2026-12-21 (upstream
mounta11n/maki-intercom is unmaintained; the former feature branches
`peer-coordination`, `session-routing` and `socket-dir-env-override` are
merged into it). Beyond the boxed protocol and the A2A task states +
artifacts it carries a heartbeat peer registry — every session announces
itself as `peers/<id>.json` in the socket dir every 10 s (title, cwd, model,
role, tier, caps; older than 30 s = dead) — session-id sockets
(`s-<id>.sock`, plus a legacy `<name>.sock` alias) so containers no longer
collide on the `/work` basename, fleet broadcast, and **opt-in maki-master
fleet orchestration**. It ships in
`/usr/local/share/maki-peons` (outside `$HOME`, so no mount hides it), and
`maki-peons-ensure.sh` — run by the entrypoint at every container start and
once at image build — installs it into whichever home is current (and refreshes
an outdated copy): `~/.config/maki/lua/intercom.lua` + `require("intercom")` in
`~/.config/maki/init.lua` (maki only `require`s from `lua/` under its config
dir), with `fs_read`, `fs_write`, `env`, `run`, `agent`, `session_write`
granted in `~/.config/maki/lua/plugin.toml` (created when missing, never
overwriting an existing one) and the `min_maki_version = "0.8.1"` floor. No
approval prompt. A home whose `lua/plugin.toml` predates the install and lacks
`session_write` still loads the plugin — incoming messages then arrive via the
notify fallback instead of prompt boxes.

*Migrating from the old names:* containers still running a pre-rename image
keep working — the plugin honors `MAKI_INTERCOM_*` with a one-time
deprecation warning. New setups should use `MAKI_PEONS_*` (below); it takes
precedence when both are set.

Env vars configure it (all optional, unset by default):

| Variable | Default | Purpose |
|---|---|---|
| `MAKI_PEONS_DIR` | `~/.local/state/maki/intercom` | socket directory; announcements live under `peers/` inside it (the shared mount needs write access for that subdir). Point several containers at one shared mount to let them talk |
| `MAKI_PEONS_NAME` | live session title, else cwd basename | pinned title; set it when peers would collide or for stable master dispatch addresses |
| `MAKI_PEONS_ROLE` | *(empty)* | one-line role announced in the peer registry, listed by `/intercom` |
| `MAKI_PEONS_TIER` | *(empty)* | `strong` / `medium` / `light` — what the master may delegate to this session |
| `MAKI_PEONS_MODEL` | session's own model | announce a different model name on purpose |
| `MAKI_PEONS_CAPS` | *(empty)* | comma-separated capabilities shown to the master for routing |
| `MAKI_MASTER` | *(off)* | any value turns this session into the fleet **master**: adds the `maki_fleet` tool |

`run-maki.sh` wires them through: `MAKI_PEONS_DIR=<host dir>` is resolved and bind-mounted at the **identical path** inside the container (`-v $dir:$dir`), because the registry announces absolute socket paths and artifacts travel as absolute paths — one shared path string makes host makis and every container see the same thing. Keep the dir shallow (the plugin warns past 100 bytes of socket path). The other vars are forwarded verbatim when set.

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
and owed replies, and says which rule produced the path. Peers are addressed
by title (`/rename` moves the address live; `MAKI_PEONS_NAME` pins it).
Cleanup is automatic: when a container's session command exits, the entrypoint
wrapper runs `maki-peons-cleanup.sh`, which removes everything announcing your
peer name — all your `peers/<id>.json` (including orphans from earlier
sessions), the `s-<id>.sock` files belonging to them, and your `<name>.sock`
alias — so nothing stacks up in the shared dir. Other peers are untouched, as
their announcements carry their own names; with the documented distinct
`MAKI_PEONS_NAME`s, name-matching is exactly ownership-scoped. Note: with `MAKIHOME`, seeding
only runs on a fresh dir — but the entrypoint's `maki-peons-ensure.sh`
installs the plugin into any mounted home at every start, so pre-existing home
dirs get it automatically (other image-home changes still need a re-seed).

### Verifying a fleet end-to-end

1. Rebuild the image (pin = the mainline sha the Dockerfile names):
   `podman build -t localhost/unmaki:latest .`
2. Start two containers on one shared socket dir (prefix form; the same
   settings fit in `.unmakienv` — two files + `UNMAKIENV=` per role):
   ```sh
   MAKI_PEONS_DIR=$PWD/intercom MAKI_PEONS_NAME=orchestrator ./run-maki.sh
   MAKI_PEONS_DIR=$PWD/intercom MAKI_PEONS_NAME=worker MAKI_PEONS_TIER=medium \
     MAKI_PEONS_CAPS=build,grep ./run-maki.sh
   ```
3. In either session run `/intercom`: the peer must show up
   (`worker (id …) … [medium] model: … caps: build,grep`).
4. From the host shell, `cat intercom/peers/<id>.json` — the heartbeat
   announcement must exist and update every ~10 s.
5. With `MAKI_MASTER=1` on the orchestrator, `maki_fleet` `action="list"`
   shows both tiers and the live/stale flags.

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
