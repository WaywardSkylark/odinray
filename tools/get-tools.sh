#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-or-later
# Fetch and build the Quake map compilers into tools/bin (Linux only for now).
# Uses the system CMake, C/C++ compilers, make, tar, Embree 4 and oneTBB; never uses root.
set -eu

root=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
tools_dir=$root/tools
bin_dir=$tools_dir/bin
patch_file=$tools_dir/patches/ericw-gcc16.patch

ERICW_URL=https://github.com/ericwa/ericw-tools.git
ERICW_COMMIT=36eec1da2a194467e6baac2f444c2dd04b57d266
NETRADIANT_FILE=netradiant-custom-20260114-linux-x86_64.7z
NETRADIANT_URL=https://github.com/Garux/netradiant-custom/releases/download/20260114/$NETRADIANT_FILE
NETRADIANT_SHA256=f48f6f1d0db2b910ef9cb5dc5d8a722852510f3c5c278dc17615c0466b8a7a3d
BSPC_COMMIT=6c11357e6d79a89e88cda2fe0e67c99a8923e116
BSPC_URL=https://github.com/bnoordhuis/bspc/archive/$BSPC_COMMIT.tar.gz
BSPC_SHA256=49f0a2d97a59db55f4351cdadf2f806490e3cf2ceaa22e76552c7bb31be07de2

die() {
    echo "tools/get-tools.sh: $*" >&2
    exit 1
}

need() {
    command -v "$1" >/dev/null 2>&1 || die "$2"
}

case "$(uname -s)" in
    Linux) ;;
    *) die "this script currently supports Linux only" ;;
esac

# On disk inside tools/: a C++ build can outgrow a RAM-backed /tmp.
work=$(mktemp -d "$tools_dir/.build.XXXXXX")
trap 'rm -rf "$work"' EXIT HUP INT TERM

missing=
have_cmake=0
have_compiler=0
have_c_compiler=0
have_builder=0
have_make=0
cc_compiler=
cmake_gen=

if command -v git >/dev/null 2>&1; then :; else missing="$missing git"; fi
if command -v curl >/dev/null 2>&1; then :; else missing="$missing curl"; fi
if command -v sha256sum >/dev/null 2>&1; then :; else missing="$missing sha256sum"; fi

if command -v c++ >/dev/null 2>&1 || command -v g++ >/dev/null 2>&1 || command -v clang++ >/dev/null 2>&1; then
    have_compiler=1
else
    missing="$missing C++20-compiler-(g++-or-clang++)"
fi

if command -v make >/dev/null 2>&1; then
    have_builder=1
    have_make=1
elif command -v ninja >/dev/null 2>&1; then
    have_builder=1
    cmake_gen=-G\ Ninja
else
    missing="$missing make-or-ninja"
fi
if [ "$have_make" = 0 ] && [ "$have_builder" = 1 ]; then
    missing="$missing make"
fi

for candidate in cc gcc clang; do
    if command -v "$candidate" >/dev/null 2>&1; then
        cc_compiler=$candidate
        have_c_compiler=1
        break
    fi
done
[ "$have_c_compiler" = 1 ] || missing="$missing C-compiler-(cc,-gcc-or-clang)"

if command -v tar >/dev/null 2>&1; then :; else missing="$missing tar"; fi

extractor=
for candidate in 7z 7za 7zr bsdtar; do
    if command -v "$candidate" >/dev/null 2>&1; then
        extractor=$candidate
        break
    fi
done
[ -n "$extractor" ] || missing="$missing 7z-or-bsdtar"

if command -v cmake >/dev/null 2>&1; then
    cmake_version=$(cmake --version | sed -n '1s/.* \([0-9][0-9]*\.[0-9][0-9]*\).*/\1/p')
    case "$cmake_version" in
        ?*.*)
            cmake_major=${cmake_version%%.*}
            cmake_minor=${cmake_version#*.}
            cmake_minor=${cmake_minor%%.*}
            if [ "$cmake_major" -gt 3 ] || { [ "$cmake_major" -eq 3 ] && [ "$cmake_minor" -ge 14 ]; }; then
                have_cmake=1
            else
                missing="$missing CMake>=3.14"
            fi
            ;;
        *) missing="$missing CMake>=3.14" ;;
    esac
else
    missing="$missing CMake>=3.14"
fi

have_embree=0
have_tbb=0
probe_done=0
if [ "$have_cmake" = 1 ] && [ "$have_compiler" = 1 ] && [ "$have_builder" = 1 ]; then
    mkdir -p "$work/depscheck"
    cat > "$work/depscheck/CMakeLists.txt" <<'EOF_CMAKE'
cmake_minimum_required(VERSION 3.14)
project(odinray_tools_deps CXX)
set(CMAKE_CXX_STANDARD 20)
find_package(embree 4 QUIET)
find_package(TBB QUIET)
if(NOT embree_FOUND)
    message(STATUS "MISSING: Embree 4")
endif()
if(NOT TBB_FOUND)
    message(STATUS "MISSING: oneTBB")
endif()
EOF_CMAKE
    if cmake $cmake_gen -S "$work/depscheck" -B "$work/depscheck/build" > "$work/depscheck.log" 2>&1; then
        probe_done=1
        if ! grep -q "MISSING: Embree 4" "$work/depscheck.log"; then have_embree=1; fi
        if ! grep -q "MISSING: oneTBB" "$work/depscheck.log"; then have_tbb=1; fi
    fi
fi
if [ "$probe_done" = 0 ]; then
    if { command -v pkg-config >/dev/null 2>&1 && { pkg-config --exists embree4 2>/dev/null || pkg-config --exists embree 2>/dev/null; }; } || \
       { command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -q 'libembree4\.so\.4'; }; then
        have_embree=1
    fi
    if { command -v pkg-config >/dev/null 2>&1 && pkg-config --exists tbb 2>/dev/null; } || \
       { command -v ldconfig >/dev/null 2>&1 && ldconfig -p 2>/dev/null | grep -q 'libtbb\.so'; }; then
        have_tbb=1
    fi
fi
[ "$have_embree" = 1 ] || missing="$missing Embree-4"
[ "$have_tbb" = 1 ] || missing="$missing oneTBB"

if [ -n "$missing" ]; then
    echo "tools/get-tools.sh: missing requirements:$missing" >&2
    echo "Needs CMake >= 3.14, Embree 4, oneTBB, C and C++20 compilers, make, tar," >&2
    echo "plus git, curl, sha256sum and 7z or bsdtar. This script never uses root." >&2
    echo "Install the system packages with your package manager." >&2
    echo "Examples: Arch: cmake embree onetbb gcc make git curl p7zip." >&2
    echo "          Debian/Ubuntu: cmake libembree-dev libtbb-dev g++ make git curl p7zip-full." >&2
    if [ -s "$work/depscheck.log" ] && [ "$probe_done" = 0 ]; then
        tail -n 10 "$work/depscheck.log" >&2
    fi
    exit 1
fi

echo "tools/get-tools.sh: fetching ericw-tools $ERICW_COMMIT"
mkdir -p "$work/ericw"
git -C "$work/ericw" init -q
git -C "$work/ericw" remote add origin "$ERICW_URL"
if ! git -C "$work/ericw" fetch -q --depth 1 origin "$ERICW_COMMIT" > "$work/ericw-fetch.log" 2>&1; then
    echo "tools/get-tools.sh: could not fetch ericw-tools commit $ERICW_COMMIT" >&2
    tail -n 20 "$work/ericw-fetch.log" >&2
    exit 1
fi
git -C "$work/ericw" -c advice.detachedHead=false checkout -q FETCH_HEAD
fetched_commit=$(git -C "$work/ericw" rev-parse HEAD)
[ "$fetched_commit" = "$ERICW_COMMIT" ] || die "fetched ericw-tools commit $fetched_commit, expected $ERICW_COMMIT"
if ! git -C "$work/ericw" submodule update --init --depth 1 --recursive > "$work/ericw-submodules.log" 2>&1; then
    echo "tools/get-tools.sh: could not fetch the ericw-tools submodules" >&2
    tail -n 20 "$work/ericw-submodules.log" >&2
    exit 1
fi
if ! git -C "$work/ericw" apply "$patch_file" > "$work/ericw-patch.log" 2>&1; then
    echo "tools/get-tools.sh: could not apply tools/patches/ericw-gcc16.patch" >&2
    tail -n 20 "$work/ericw-patch.log" >&2
    exit 1
fi

echo "tools/get-tools.sh: building qbsp, vis and light"
if ! cmake $cmake_gen -S "$work/ericw" -B "$work/build" \
        -DCMAKE_BUILD_TYPE=Release \
        -DDISABLE_TESTS=ON -DDISABLE_DOCS=ON -DENABLE_LIGHTPREVIEW=OFF \
        > "$work/ericw-configure.log" 2>&1; then
    echo "tools/get-tools.sh: ericw-tools CMake configure failed" >&2
    tail -n 20 "$work/ericw-configure.log" >&2
    exit 1
fi
jobs=$(nproc 2>/dev/null || getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)
if ! cmake --build "$work/build" --target qbsp vis light --parallel "$jobs" > "$work/ericw-build.log" 2>&1; then
    echo "tools/get-tools.sh: building ericw-tools failed" >&2
    tail -n 20 "$work/ericw-build.log" >&2
    exit 1
fi

stage=$work/stage
mkdir -p "$stage"
for tool in qbsp vis light; do
    [ -f "$work/build/$tool/$tool" ] || die "the build did not produce $tool"
    cp "$work/build/$tool/$tool" "$stage/$tool"
done
for tool in qbsp vis light; do
    for lib in "$work/build/$tool"/*.so*; do
        [ -e "$lib" ] || continue
        cp -L "$lib" "$stage/${lib##*/}"
    done
done
# Embree and TBB from system packages are not copied by the build: take them from where the
# binaries load them, so tools/bin works on its own.
for lib in libembree4.so.4 libtbb.so.12 libtbbmalloc.so.2; do
    [ -e "$stage/$lib" ] && continue
    found=$(LC_ALL=C ldd "$stage/light" "$stage/qbsp" 2>/dev/null | awk -v want="$lib" '$1 == want && $3 ~ /^\// { print $3; exit }')
    if [ -z "$found" ] && [ "$lib" = libtbbmalloc.so.2 ]; then
        found=$(ldconfig -p 2>/dev/null | awk -v want="$lib" '$1 == want { print $NF; exit }')
    fi
    [ -n "$found" ] || die "could not find $lib for the ericw-tools binaries"
    cp -L "$found" "$stage/$lib"
done

echo "tools/get-tools.sh: downloading NetRadiant-custom $NETRADIANT_FILE"
if ! curl -fsSL --retry 3 -o "$work/$NETRADIANT_FILE" "$NETRADIANT_URL" > "$work/curl.log" 2>&1; then
    echo "tools/get-tools.sh: could not download $NETRADIANT_URL" >&2
    tail -n 20 "$work/curl.log" >&2
    exit 1
fi
got_sha=$(sha256sum "$work/$NETRADIANT_FILE" | awk '{ print $1 }')
if [ "$got_sha" != "$NETRADIANT_SHA256" ]; then
    echo "tools/get-tools.sh: checksum mismatch for $NETRADIANT_FILE" >&2
    echo "  expected $NETRADIANT_SHA256" >&2
    echo "  got      $got_sha" >&2
    exit 1
fi

mkdir -p "$work/radiant"
case "$extractor" in
    7z|7za|7zr)
        if ! "$extractor" x -y -o"$work/radiant" "$work/$NETRADIANT_FILE" > "$work/extract.log" 2>&1; then
            echo "tools/get-tools.sh: could not unpack $NETRADIANT_FILE" >&2
            tail -n 20 "$work/extract.log" >&2
            exit 1
        fi
        ;;
    bsdtar)
        if ! bsdtar -xf "$work/$NETRADIANT_FILE" -C "$work/radiant" > "$work/extract.log" 2>&1; then
            echo "tools/get-tools.sh: could not unpack $NETRADIANT_FILE" >&2
            tail -n 20 "$work/extract.log" >&2
            exit 1
        fi
        ;;
esac

app=
for candidate in "$work/radiant"/*.AppImage; do
    if [ -f "$candidate" ]; then
        app=$candidate
        break
    fi
done
[ -n "$app" ] || die "the NetRadiant archive did not contain an AppImage"
chmod +x "$app"
if ! (cd "$work/radiant" && "./${app##*/}" --appimage-extract) > "$work/appimage.log" 2>&1; then
    echo "tools/get-tools.sh: could not unpack the NetRadiant AppImage" >&2
    tail -n 20 "$work/appimage.log" >&2
    exit 1
fi
qroot=$work/radiant/squashfs-root
qbin=$qroot/usr/bin/q3map2.x86_64
[ -f "$qbin" ] || die "the NetRadiant AppImage did not contain q3map2"
cp "$qbin" "$stage/q3map2"

if ! ( unset LD_LIBRARY_PATH; LC_ALL=C ldd "$qbin" ) > "$work/q3map2.ldd" 2>&1; then
    echo "tools/get-tools.sh: could not read q3map2's shared library list" >&2
    tail -n 20 "$work/q3map2.ldd" >&2
    exit 1
fi
awk '/=>/ { print $3 } /^[[:space:]]*\// { print $1 }' "$work/q3map2.ldd" > "$work/q3map2.libs"
while IFS= read -r lib; do
    case "$lib" in
        "$qroot"/*)
            if [ -f "$lib" ]; then
                cp -L "$lib" "$stage/${lib##*/}"
            fi
            ;;
    esac
done < "$work/q3map2.libs"
[ -e "$stage/libxml2.so.2" ] || die "could not collect q3map2's shared libraries"

echo "tools/get-tools.sh: building bspc $BSPC_COMMIT"
bspc_archive=$work/bspc-$BSPC_COMMIT.tar.gz
if ! curl -fsSL --retry 3 -o "$bspc_archive" "$BSPC_URL" > "$work/bspc-curl.log" 2>&1; then
    echo "tools/get-tools.sh: could not download $BSPC_URL" >&2
    tail -n 20 "$work/bspc-curl.log" >&2
    exit 1
fi
got_sha=$(sha256sum "$bspc_archive" | awk '{ print $1 }')
if [ "$got_sha" != "$BSPC_SHA256" ]; then
    echo "tools/get-tools.sh: checksum mismatch for bspc-$BSPC_COMMIT.tar.gz" >&2
    echo "  expected $BSPC_SHA256" >&2
    echo "  got      $got_sha" >&2
    exit 1
fi
if ! tar -xzf "$bspc_archive" -C "$work" > "$work/bspc-extract.log" 2>&1; then
    echo "tools/get-tools.sh: could not unpack bspc-$BSPC_COMMIT.tar.gz" >&2
    tail -n 20 "$work/bspc-extract.log" >&2
    exit 1
fi
[ -f "$work/bspc-$BSPC_COMMIT/Makefile" ] || die "the bspc archive did not contain bspc-$BSPC_COMMIT/Makefile"
# Its MD4 takes `unsigned long` as four bytes; on 64-bit Linux that gives the wrong level checksum
# and the games call the bot file out of date. Make it a 32-bit word.
md4=$work/bspc-$BSPC_COMMIT/deps/qcommon/md4.c
sed -i 's/^typedef unsigned long int UINT4;/typedef unsigned int UINT4;/' "$md4"
grep -q '^typedef unsigned int UINT4;' "$md4" || die "could not fix bspc's MD4 word size"
# Old C: newer GCC turns these warnings into errors, so keep them as warnings.
if ! make -C "$work/bspc-$BSPC_COMMIT" -j"$jobs" CC="$cc_compiler" \
        CFLAGS='-Dstricmp=strcasecmp -DCom_Memcpy=memcpy -DCom_Memset=memset -DMAC_STATIC= -DQDECL= -DLINUX -DBSPC -D_FORTIFY_SOURCE=2 -I. -Ideps -std=gnu99 -fcommon -O2 -ffast-math -Wno-error=implicit-function-declaration -Wno-error=incompatible-pointer-types -Wno-error=int-conversion' \
        > "$work/bspc-build.log" 2>&1; then
    echo "tools/get-tools.sh: building bspc failed" >&2
    tail -n 20 "$work/bspc-build.log" >&2
    exit 1
fi
[ -f "$work/bspc-$BSPC_COMMIT/bspc" ] || die "the build did not produce bspc"
cp "$work/bspc-$BSPC_COMMIT/bspc" "$stage/bspc"
chmod +x "$stage/bspc"

rm -rf "$bin_dir"
mkdir -p "$bin_dir"
cp -a "$stage/." "$bin_dir/"
chmod +x "$bin_dir/qbsp" "$bin_dir/vis" "$bin_dir/light" "$bin_dir/q3map2" "$bin_dir/bspc"
# q3map2 has RUNPATH $ORIGIN/../lib; point tools/lib at the flat tools/bin folder.
ln -sfn bin "$tools_dir/lib"
echo "tools/get-tools.sh: qbsp, vis, light, q3map2 and bspc are in tools/bin"
