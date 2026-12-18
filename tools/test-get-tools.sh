#!/bin/sh
# Checks that tools/get-tools.sh accepts ninja without make.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tmp=$(mktemp -d "${TMPDIR:-/tmp}/get-tools-test.XXXXXX")
trap 'rm -rf "$tmp"' EXIT HUP INT TERM

fakebin=$tmp/bin
mkdir -p "$fakebin"
for tool in sh dirname uname mktemp sed grep awk tail cat rm mkdir cp chmod ln; do
    path=$(command -v "$tool" 2>/dev/null || true)
    if [ -n "$path" ]; then
        ln -s "$path" "$fakebin/$tool"
    fi
done

cat > "$fakebin/cmake" <<'STUB'
#!/bin/sh
if [ "$1" = "--version" ]; then
    echo "cmake version 3.20.0"
    exit 0
fi
printf '%s\n' "$*" >> "$CMAKE_ARG_LOG"
exit 0
STUB
cat > "$fakebin/git" <<'STUB'
#!/bin/sh
case " $* " in
    *" fetch "*) echo "stub git fetch" >&2; exit 1 ;;
    *) exit 0 ;;
esac
STUB
cat > "$fakebin/ninja" <<'STUB'
#!/bin/sh
exit 0
STUB
cat > "$fakebin/c++" <<'STUB'
#!/bin/sh
exit 0
STUB
cat > "$fakebin/cc" <<'STUB'
#!/bin/sh
exit 0
STUB
for tool in curl sha256sum 7z; do
    cat > "$fakebin/$tool" <<'STUB'
#!/bin/sh
exit 0
STUB
done
chmod +x "$fakebin/cmake" "$fakebin/git" "$fakebin/ninja" "$fakebin/c++" "$fakebin/cc" "$fakebin/curl" "$fakebin/sha256sum" "$fakebin/7z"
[ -e "$fakebin/make" ] && { echo "test setup unexpectedly has make" >&2; exit 1; }

rm -f "$tmp/cmake-ok.log"
if env PATH="$fakebin" CMAKE_ARG_LOG="$tmp/cmake-ok.log" "$root/tools/get-tools.sh" > "$tmp/out" 2> "$tmp/err"; then
    echo "get-tools.sh should stop at the stubbed git fetch" >&2
    exit 1
fi
if grep -q "missing requirements" "$tmp/out" "$tmp/err"; then
    cat "$tmp/out" "$tmp/err" >&2
    echo "get-tools.sh demanded make even though ninja is present" >&2
    exit 1
fi
if ! grep -q "Ninja" "$tmp/cmake-ok.log"; then
    cat "$tmp/cmake-ok.log" >&2
    echo "get-tools.sh did not configure CMake with Ninja" >&2
    exit 1
fi

# Without either make or ninja, the check still reports the missing builder.
mv "$fakebin/ninja" "$tmp/ninja.hidden"
if env PATH="$fakebin" CMAKE_ARG_LOG="$tmp/cmake-no.log" "$root/tools/get-tools.sh" > "$tmp/out" 2> "$tmp/err"; then
    echo "get-tools.sh should fail without a builder" >&2
    exit 1
fi
if ! grep -q "make-or-ninja" "$tmp/out" "$tmp/err"; then
    cat "$tmp/out" "$tmp/err" >&2
    echo "get-tools.sh did not report make-or-ninja" >&2
    exit 1
fi
