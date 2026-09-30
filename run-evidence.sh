#!/usr/bin/env bash
# Reproduces the evidence in evidence/. Needs Docker, and a bare-pipe checkout with the
# `remote-credentials-owner-only` branch at $BARE_PIPE (default ../bare-pipe).
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
bare_pipe=$(cd "${BARE_PIPE:-$here/../bare-pipe}" && pwd)

# One run per architecture; a foreign one runs under emulation and takes several minutes.
for platform in ${PLATFORMS:-linux/arm64 linux/amd64}; do
  docker run --rm --platform "$platform" -v "$here":/repros:ro -v "$bare_pipe":/bare-pipe:ro node:22 \
    bash /repros/repro/linux.sh > "$here/evidence/linux-${platform#linux/}.txt"
  echo "$platform: evidence/linux-${platform#linux/}.txt"
done
