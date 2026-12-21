#!/bin/sh
# Install maki-intercom into the maki home that is current at startup.
#
# maki loads config-dir plugins only through require() in
# ~/.config/maki/init.lua, and a container started with MAKIHOME bind-mounts
# its host dir over the image home — hiding anything the image baked into
# ~/.config/maki. So the plugin ships outside the home
# (/usr/local/share/maki-intercom) and this script puts it where maki looks,
# in whichever home is current. entrypoint.sh runs it at every start; the image
# build runs it once so the image home (and anything seeded from it) already
# carries the plugin.
#
# Idempotent and non-destructive for user-owned files: lua/plugin.toml and the
# config dir's own plugin.toml (maki only applies the lua/ manifests once it
# exists) are created only when missing — an existing manifest is never
# overwritten — and require("intercom") is appended to init.lua only when
# absent. The plugin file itself is image-owned: lua/intercom.lua is refreshed
# whenever it differs from the shipped copy, so upgraded images also upgrade
# existing homes. A home whose lua/plugin.toml lacks session_write still loads
# intercom; incoming messages then fall back to notify delivery instead of
# prompt boxes (grant session_write = true there for box delivery).
set -eu

# overridable for testing; the image ships the plugin in /usr/local/share
src="${MAKI_INTERCOM_SHARE:-/usr/local/share/maki-intercom}"
[ -n "${HOME:-}" ] || { echo "maki-intercom-ensure: HOME is not set" >&2; exit 1; }
[ -f "$src/intercom.lua" ] || { echo "maki-intercom-ensure: $src/intercom.lua missing from the image" >&2; exit 1; }

cfg="$HOME/.config/maki"
mkdir -p "$cfg/lua"

# plugin file is image-managed: replace it when it differs (upgrade path for
# homes created by an older image); manifests are user-owned and left alone.
if [ ! -f "$cfg/lua/intercom.lua" ] || ! cmp -s "$src/intercom.lua" "$cfg/lua/intercom.lua"; then
  cp "$src/intercom.lua" "$cfg/lua/intercom.lua"
fi

if [ ! -f "$cfg/lua/plugin.toml" ]; then
  cp "$src/plugin.toml" "$cfg/lua/plugin.toml"
fi

# maki applies the lua/ manifests only once the config dir's own plugin.toml
# exists (observed: with no top-level plugin.toml, even a granted module is
# denied at load). Create it empty when missing; never touch an existing one.
if [ ! -f "$cfg/plugin.toml" ]; then
  printf '%s\n' \
    '# Grants for init.lua itself (it only require()s plugins). Module grants' \
    '# come from lua/plugin.toml, next to the module files.' \
    '' \
    '[permissions]' \
    > "$cfg/plugin.toml"
fi

if [ ! -f "$cfg/init.lua" ]; then
  printf '%s\n' 'require("intercom")' > "$cfg/init.lua"
elif ! grep -qF 'require("intercom")' "$cfg/init.lua"; then
  # keep the append on its own line even if init.lua lacks a trailing newline
  if [ -s "$cfg/init.lua" ] && [ -n "$(tail -c1 "$cfg/init.lua")" ]; then
    printf '\n' >> "$cfg/init.lua"
  fi
  printf '%s\n' 'require("intercom")' >> "$cfg/init.lua"
fi
