#!/bin/sh
# Builds ./odinray, or runs the self-tests with: ./build.sh test
# Stops if the installed Odin is not the release pinned in ODIN_VERSION.
set -e
cd "$(dirname "$0")"
want=$(cat ODIN_VERSION)
have=$(odin version 2>/dev/null || true)
case "$have" in
    *"$want"*) ;;
    *) echo "build.sh: need Odin $want, found: ${have:-none}. Upgrade on purpose, in a commit of its own." >&2; exit 1 ;;
esac
if [ "$1" = test ]; then
    exec odin test tests -collection:src=src -o:speed -out:odinray-tests
fi
exec odin build src -collection:src=src -o:speed -out:odinray
