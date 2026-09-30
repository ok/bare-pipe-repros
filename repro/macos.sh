#!/usr/bin/env bash
# Runs on a macOS host as one user: what the server can learn about its peer, and what mode the
# socket gets under a permissive umask. A second account needs sudo, so the cross-user half is
# covered by linux.sh; on macOS connect() needs write permission on the socket the same way.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
bare_pipe=$(cd "${BARE_PIPE:-$here/../bare-pipe}" && pwd)
cd "$here"
[ -d node_modules/bare-pipe ] || npm i --silent --no-save bare-runtime@1.33.4 bare-fs bare-pipe@4.3.1 >/dev/null
[ -e node_modules/.bin/bare ] || ln -s ../bare-runtime/bin/bare node_modules/.bin/bare
export PATH=$here/node_modules/.bin:$PATH
[ -f "$bare_pipe/prebuilds/darwin-$(uname -m)/bare-pipe.bare" ] || (cd "$bare_pipe" && npx bare-make generate && npx bare-make build && npx bare-make install) >/dev/null

echo "bare $(bare --version), $(sw_vers -productName) $(sw_vers -productVersion) $(uname -m)"
echo "release = bare-pipe@4.3.1 (npm)"
echo "fix     = $(git -C "$bare_pipe" log -1 --format='%h %s')"

run() { # <label> <bare-pipe path> <plain|owner-only>
  local sock=/tmp/repro-$RANDOM.sock
  echo
  echo "=== $1 (umask 000, server mode $3)"
  (umask 000 && bare repro/server.js "$sock" "$3" "$2") &
  local server=$!
  for _ in $(seq 50); do [ -S "$sock" ] && break; sleep 0.1; done
  echo "-- $(stat -f '%Sp %Su' "$sock")"
  bare repro/client.js "$sock" "$2" || true
  wait $server || true
}

run "release" "$here/node_modules/bare-pipe" plain
run "release, ownerOnly asked for" "$here/node_modules/bare-pipe" owner-only
run "fix" "$bare_pipe" plain
run "fix, ownerOnly" "$bare_pipe" owner-only
