#!/usr/bin/env bash
# Copy the package views from Pakdin's last commit:   tools/take-pakview.sh PAKDIN_FOLDER
# Change them there, never here. src/pakview/VERSION keeps the commit and each file's checksum, which a test compares.
set -euo pipefail
from=$(cd "${1:?usage: take-pakview.sh PAKDIN_FOLDER}" && pwd)
cd "$(dirname "$0")/.."
[ -z "$(git status --porcelain -- src/pakview src/store)" ] || { echo "take-pakview: src/pakview or src/store has changes that are not committed" >&2; exit 1; }
git -C "$from" cat-file -e HEAD:src/pakview && git -C "$from" cat-file -e HEAD:src/store
rm -rf src/pakview src/store
git -C "$from" archive HEAD src/pakview src/store | tar -x
sums=$(sha256sum src/pakview/*.odin src/store/*.odin)
{ echo "pakdin $(git -C "$from" rev-parse HEAD)"; echo "$sums"; } > src/pakview/VERSION
head -1 src/pakview/VERSION
