#!/bin/sh
# Remove the fleet files this container's session left behind, after maki exits.
#
# A maki exit leaves its bound sockets and its peers/<id>.json announcement in
# the (possibly shared) socket dir — nothing else cleans them quickly: a dead
# peer's entry only goes stale after 30 s, and the plugin's own purge sweeps at
# 3 h. entrypoint.sh wraps the container command so this runs right after maki
# (or whatever command) exits.
#
# Scope — anything announcing OUR peer name:
#   - every peers/<id>.json whose "name" equals our peer name — including old
#     orphans from earlier sessions of this same name, which is the point;
#   - the s-<id>.sock files belonging to those announcements;
#   - our <name>.sock legacy alias.
# Why no "is it really mine?" gate: a live peer rewrites its announcement every
# 10 s, so a stale one is dead by definition, and with DISTINCT MAKI_PEONS_NAMES
# (the documented fleet setup) a name match can only ever be ours. The single
# risky case is two live sessions sharing one name: the surviving one loses its
# s-<id>.sock for new connections until it restarts (its json self-heals) —
# and same-name peers are already broken for title routing, which is exactly
# why the docs say to pin distinct names.
set -u

dir="${MAKI_PEONS_DIR:-$HOME/.local/state/maki/intercom}"
[ -d "$dir" ] || exit 0
name="${MAKI_PEONS_NAME:-$(basename "$PWD")}"

for f in "$dir"/peers/*.json; do
  [ -f "$f" ] || continue
  grep -qF "\"name\":\"$name\"" "$f" 2>/dev/null || continue
  id=${f##*/}; id=${id%.json}
  rm -f "$f" "$dir/s-$id.sock"
done
rm -f "$dir/$name.sock"
