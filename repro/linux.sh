#!/usr/bin/env bash
# Runs inside `node:22` (see run-evidence.sh). Two local users: alice owns the server, bob is
# another account on the same machine. Three builds of bare-pipe: the npm release, upstream main
# and the fix branch, the last two compiled from source here.
set -euo pipefail

apt-get update -qq >/dev/null && apt-get install -y -qq clang lld >/dev/null
git config --global --add safe.directory "*"
useradd -m alice && useradd -m bob
work=/opt/repro && mkdir -p $work && cp -r /repros/repro $work/ && cd $work
npm init -y >/dev/null
npm i --silent bare-runtime@1.33.4 bare-fs bare-pipe@4.3.1 bare-make >/dev/null
[ -e node_modules/.bin/bare ] || ln -s ../bare-runtime/bin/bare node_modules/.bin/bare
export PATH=$work/node_modules/.bin:$PATH

build() { # <name> <git ref>
  git clone -q /bare-pipe $work/$1 && git -C $work/$1 checkout -q "$2"
  (cd $work/$1 && npm i --silent >/dev/null && bare-make generate >/dev/null && bare-make build >/dev/null && bare-make install >/dev/null)
}
build main main
build fix remote-credentials-owner-only
chmod -R a+rX $work

echo "bare $(bare --version), $(uname -srm)"
echo "release = bare-pipe@$(node -p "require('$work/node_modules/bare-pipe/package.json').version") (npm)"
echo "main    = $(git -C $work/main log -1 --format='%h %s')"
echo "fix     = $(git -C $work/fix log -1 --format='%h %s')"

as() { su "$1" -s /bin/bash -c "cd $work && export PATH=$work/node_modules/.bin:\$PATH && $2"; }

run() { # <label> <umask> <bare-pipe path> <plain|owner-only>
  local sock=/tmp/repro-$RANDOM.sock
  echo
  echo "=== $1 (umask $2, server mode $4)"
  as alice "umask $2 && bare repro/server.js $sock $4 $3" &
  local server=$!
  for _ in $(seq 50); do [ -S $sock ] && break; sleep 0.1; done
  echo "-- $(stat -c '%A %U' $sock)"
  echo "-- bob connects:"
  as bob "bare repro/client.js $sock $3" || true
  echo "-- alice connects:"
  as alice "bare repro/client.js $sock $3" || true
  wait $server || true
}

release=$work/node_modules/bare-pipe
run "release" 022 $release plain
run "release" 000 $release plain
run "release, ownerOnly asked for" 000 $release owner-only
run "main" 000 $work/main plain
run "fix" 000 $work/fix plain
run "fix, ownerOnly" 000 $work/fix owner-only
run "fix, ownerOnly" 022 $work/fix owner-only

echo
echo "=== upstream test suite on the fix branch"
(cd $work/fix && ./node_modules/.bin/brittle-bare test.js > /tmp/suite.txt 2>&1; echo "exit $?"; grep -E '^not ok|^# (tests|asserts)' /tmp/suite.txt || true)
