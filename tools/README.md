<!-- SPDX-License-Identifier: GPL-2.0-or-later -->
# Map tools

`tools/get-tools.sh` (Linux) and `tools/get-tools.ps1` (Windows) put the Quake map compilers
into `tools/bin/` or `tools\bin\` (ignored by git; the Linux script also makes `tools/lib -> bin`
so q3map2's `$ORIGIN/../lib` runpath works).

## Linux

`tools/get-tools.sh` installs:

- `qbsp`, `vis`, `light` — ericw-tools, from upstream commit
  `36eec1da2a194467e6baac2f444c2dd04b57d266`
  (<https://github.com/ericwa/ericw-tools>), with the GCC 16 include fixes in
  `tools/patches/ericw-gcc16.patch`. The pinned commit's submodules are also fetched:
  fmt `407c905e45ad75fc29bf0f9bb7c5c2fd3475976f`, jsoncpp
  `89e2973c754a9c02a49974d839779b151e95afd6`, nanobench
  `26a9c089ca54927c1658c046749ca1b8fd60422c`, pareto
  `47f491eeaead1b5a95e27ee3d6bc4c591b0e4462`.
- `q3map2` — NetRadiant-custom release `20260114`
  (<https://github.com/Garux/netradiant-custom>), version
  `2.5.17n-git-68ecbed`, commit
  `68ecbed64b7be78741878c730279b5471d978c7c` (source archive
  <https://github.com/Garux/netradiant-custom/archive/refs/tags/20260114.tar.gz>),
  minimal Linux runtime from
  `netradiant-custom-20260114-linux-x86_64.7z` (sha256
  `f48f6f1d0db2b910ef9cb5dc5d8a722852510f3c5c278dc17615c0466b8a7a3d`); the shared
  libraries it needs are copied beside it.
- `bspc` — bspc from the maintained fork
  <https://github.com/bnoordhuis/bspc>, commit
  `6c11357e6d79a89e88cda2fe0e67c99a8923e116` (source archive
  <https://github.com/bnoordhuis/bspc/archive/6c11357e6d79a89e88cda2fe0e67c99a8923e116.tar.gz>,
  sha256 `49f0a2d97a59db55f4351cdadf2f806490e3cf2ceaa22e76552c7bb31be07de2`),
  GPL-2.0-or-later. It is used for `maps/<stem>.aas` (bsp2aas). The script builds it
  from the archive with the system C compiler and `-std=gnu99 -fcommon`; it links only
  system libc/libm/libpthread. One change to the source: `deps/qcommon/md4.c` declares its
  `UINT4` as `unsigned int` instead of `unsigned long`, so the level checksum is right on
  64-bit Linux.
- Embree 4 and oneTBB are the system packages used to build ericw-tools; their shared
  libraries are copied beside the binaries. Upstream sources:
  <https://github.com/RenderKit/embree> and <https://github.com/uxlfoundation/oneTBB>.

This folder is the source offer for the binaries in `tools/bin`: build them from the pinned
upstream commits above (plus `tools/patches/ericw-gcc16.patch`) or download the pinned NetRadiant
and bspc archives whose checksums are checked by the script.

The pinned archives above are checked by sha256 when downloaded.

## Windows

`tools/get-tools.ps1` fills `tools\bin\` without admin privileges:

- `q3map2.exe` and its minimal runtime DLL set (`libassimp-6.dll`, `libbz2-1.dll`,
  `libgcc_s_seh-1.dll`, `libglib-2.0-0.dll`, `libiconv-2.dll`, `libintl-8.dll`,
  `libjpeg-8.dll`, `libminizip-1.dll`, `libpcre2-8-0.dll`, `libpng16-16.dll`,
  `libstdc++-6.dll`, `libwinpthread-1.dll`, `libxml2-16.dll`, `zlib1.dll`) from
  `netradiant-custom-20260114-windows-x86_64.zip`
  (<https://github.com/Garux/netradiant-custom/releases/download/20260114/netradiant-custom-20260114-windows-x86_64.zip>,
  sha256 `25c2e14e2b0bd7a9897b2f943c8821458873c8713973f9c3d68d49f26fe79e35`).
- `bspc.exe` — NetRadiant's standalone `mbspc.exe` from the same Windows zip, copied under
  that name for `maps/<stem>.aas` (bsp2aas); GPL-2.0-or-later, based on the Quake III Arena
  bspc source and the maintained mbspc changes (source in the NetRadiant-custom source archive,
  under its `tools/mbspc` directory).
- `qbsp.exe`, `vis.exe`, `light.exe` — ericw-tools built with MSVC from the same pinned commit
  `36eec1da2a194467e6baac2f444c2dd04b57d266`, with the include fixes from
  `tools/patches/ericw-gcc16.patch`. The script downloads and sha256-checks the pinned archives:
  ericw-tools `e547bda6434faccba13f7439e7bec9d45596bbc0638923d87e36cf592a606910`;
  submodules fmt `0470bba08d31fc470a247d03a2c278000adce19502741fdc28b39c9cad2bda57`,
  jsoncpp `02f0804596c1e18c064d890ac9497fa17d585e822fcacf07ff8a8aa0b344a7bd`,
  nanobench `6a0b66b2acf4917523fbf62657ebd164b9b3c53a8a7c32c46c98d4110d7c3ac9`,
  pareto `4e733c58a91ba8555da16a2c1ef12ed532c887a27d289fa20716ec068a48fb2b`;
  googletest `b976cf4fd57b318afdb1bdb27fc708904b3e4bed482859eb94ba2b4bdd077fe2`
  (source only, to avoid a configure-time download); Embree 4.5.0
  `06771c1463008e2fac2c9ae165902de302946f70b1b0fd21f91c55a4c88683f6`
  (<https://github.com/RenderKit/embree/releases/download/v4.5.0/embree-4.5.0.x64.windows.zip>);
  oneTBB 2022.3.0 `e1b2373f25558bf47d16b4c89cf0a31e6689aaf7221400d209e8527afc7c9eee`
  (<https://github.com/uxlfoundation/oneTBB/releases/download/v2022.3.0/oneapi-tbb-2022.3.0-win.zip>).
  `embree4.dll`, `tbb12.dll`, `tbbmalloc.dll` and the MSVC runtime DLLs are copied beside the
  tools.

The Windows script needs PowerShell 5.1 or newer, Visual Studio 2022 Build Tools with the C++
workload and CMake/Ninja components (VS is found under `C:\tools` or via vswhere; CMake and Ninja
are also looked up on PATH), and internet access for the pinned downloads. It builds inside `tools\.build.win` and removes that folder
when it finishes. Run from the repository root:

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File tools\get-tools.ps1
build.bat test
```

`build.bat test` runs the compile tests once `tools\bin\` is filled.

## Requirements

Linux (x86_64). The script never uses root; it checks these system packages/tools and stops with
a plain message if they are missing:

- CMake 3.14 or newer, a C++20 compiler (`g++` or `clang++`), `make` or `ninja`
- a C compiler (`cc`, `gcc` or `clang`), `make`, and `tar` to build bspc
- Embree 4 development files (CMake package `embree` 4) and oneTBB (`TBB`)
- `git`, `curl`, `sha256sum`, and `7z` (p7zip) or `bsdtar` (libarchive) to unpack the NetRadiant
  release archive

CMake finds Embree 4 and oneTBB in the system prefixes or through `CMAKE_PREFIX_PATH` (colon-separated).
Typical package names: Arch `cmake embree onetbb gcc make git curl p7zip`; Debian/Ubuntu
`cmake libembree-dev libtbb-dev g++ make git curl p7zip-full`.

Run it from the repository root:

```sh
tools/get-tools.sh
./build.sh test
```

The self-tests that compile sample maps skip when `tools/bin/` is empty.

## Licences

All binaries are GPL-compatible: ericw-tools is GPL-2.0-or-later, shipped as GPL-3.0-or-later
when combined with the Apache-2.0 Embree 4 and oneTBB libraries (see the ericw-tools README);
q3map2 is GPL-2.0-or-later; bspc is GPL-2.0-or-later (both the bnoordhuis fork and NetRadiant's
mbspc used on Windows, covered by `GPL-2.0.txt` and `NetRadiant-LICENSE.txt`). The licence
texts are in `tools/LICENSES/`:

- `GPL-2.0.txt`, `GPL-3.0.txt`, `LGPL-2.1.txt`, `NetRadiant-LICENSE.txt` — tool and source
  licences (NetRadiant notes its per-file GPL/LGPL/BSD split; q3map2 is GPL-2.0-or-later)
- `Embree-LICENSE.txt`, `Embree-third-party-programs.txt`, `oneTBB-LICENSE.txt`,
  `oneTBB-third-party-programs.txt` — Apache-2.0 Embree/oneTBB and their notices; `etclib-NOTICE.txt`
  and Draco use Apache-2.0 as well
- `fmt-LICENSE.txt`, `jsoncpp-LICENSE.txt`, `pareto-LICENSE.txt`, `nanobench-LICENSE.txt`,
  `googletest-LICENSE.txt`, `stb_image-LICENSE.txt`, `stb_image_write-LICENSE.txt`,
  `libxml2-Copyright.txt`, `pugixml-LICENSE.txt`, `miniz-LICENSE.txt`, `minizip-LICENSE.txt`,
  `zlib-LICENSE.txt` — MIT, BSD-style, public-domain/MIT or zlib-style third-party notices
- `assimp-LICENSE.txt`, `ddslib-LICENSE.txt`, `pcre2-BSD-3-Clause.txt`,
  `pcre2-PCRE2-exception.txt` — BSD-style notices
- `libpng-LICENSE.txt`, `libjpeg-LICENSE.md`, `libjpeg-README.ijg`, `icu-LICENSE.txt`,
  `xz-COPYING.txt`, `bzip2-LICENSE.txt` — permissive runtime library licences

q3map2 also contains GPL-2.0-or-later `crnlib` and `webplib` code; that licence is covered by
`GPL-2.0.txt`.
