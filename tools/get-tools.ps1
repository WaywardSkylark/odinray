# SPDX-License-Identifier: GPL-2.0-or-later
# Fetch/build the Quake map compilers into tools\bin on Windows; no admin needed.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
try {
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
} catch {
}

$toolsDir = $PSScriptRoot
$binDir = Join-Path $toolsDir 'bin'
$work = Join-Path $toolsDir '.build.win'
$stage = Join-Path $work 'stage'

$ERICW_COMMIT = '36eec1da2a194467e6baac2f444c2dd04b57d266'
$ERICW_URL = "https://github.com/ericwa/ericw-tools/archive/$ERICW_COMMIT.zip"
$ERICW_SHA256 = 'e547bda6434faccba13f7439e7bec9d45596bbc0638923d87e36cf592a606910'
$FMT_COMMIT = '407c905e45ad75fc29bf0f9bb7c5c2fd3475976f'
$FMT_SHA256 = '0470bba08d31fc470a247d03a2c278000adce19502741fdc28b39c9cad2bda57'
$JSONCPP_COMMIT = '89e2973c754a9c02a49974d839779b151e95afd6'
$JSONCPP_SHA256 = '02f0804596c1e18c064d890ac9497fa17d585e822fcacf07ff8a8aa0b344a7bd'
$NANOBENCH_COMMIT = '26a9c089ca54927c1658c046749ca1b8fd60422c'
$NANOBENCH_SHA256 = '6a0b66b2acf4917523fbf62657ebd164b9b3c53a8a7c32c46c98d4110d7c3ac9'
$PARETO_COMMIT = '47f491eeaead1b5a95e27ee3d6bc4c591b0e4462'
$PARETO_SHA256 = '4e733c58a91ba8555da16a2c1ef12ed532c887a27d289fa20716ec068a48fb2b'
$GTEST_COMMIT = 'f8d7d77c06936315286eb55f8de22cd23c188571'
$GTEST_URL = "https://github.com/google/googletest/archive/$GTEST_COMMIT.zip"
$GTEST_SHA256 = 'b976cf4fd57b318afdb1bdb27fc708904b3e4bed482859eb94ba2b4bdd077fe2'
$EMBREE_URL = 'https://github.com/RenderKit/embree/releases/download/v4.5.0/embree-4.5.0.x64.windows.zip'
$EMBREE_SHA256 = '06771c1463008e2fac2c9ae165902de302946f70b1b0fd21f91c55a4c88683f6'
$TBB_URL = 'https://github.com/uxlfoundation/oneTBB/releases/download/v2022.3.0/oneapi-tbb-2022.3.0-win.zip'
$TBB_SHA256 = 'e1b2373f25558bf47d16b4c89cf0a31e6689aaf7221400d209e8527afc7c9eee'
$NETRADIANT_FILE = 'netradiant-custom-20260114-windows-x86_64.zip'
$NETRADIANT_URL = "https://github.com/Garux/netradiant-custom/releases/download/20260114/$NETRADIANT_FILE"
$NETRADIANT_SHA256 = '25c2e14e2b0bd7a9897b2f943c8821458873c8713973f9c3d68d49f26fe79e35'

$Q3MAP2_FILES = @(
    'q3map2.exe',
    'libassimp-6.dll',
    'libbz2-1.dll',
    'libgcc_s_seh-1.dll',
    'libglib-2.0-0.dll',
    'libiconv-2.dll',
    'libintl-8.dll',
    'libjpeg-8.dll',
    'libminizip-1.dll',
    'libpcre2-8-0.dll',
    'libpng16-16.dll',
    'libstdc++-6.dll',
    'libwinpthread-1.dll',
    'libxml2-16.dll',
    'zlib1.dll'
)

function Get-Pinned {
    param([string]$Url, [string]$Path, [string]$Sha256)
    if (Test-Path -LiteralPath $Path) {
        $have = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
        if ($have -eq $Sha256) { return }
        Remove-Item -LiteralPath $Path -Force
    }
    Write-Host "tools/get-tools.ps1: downloading $(Split-Path -Leaf $Path)"
    try {
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $Path
    } catch {
        throw "could not download $Url`n$($_.Exception.Message)"
    }
    $got = (Get-FileHash -Algorithm SHA256 -LiteralPath $Path).Hash.ToLowerInvariant()
    if ($got -ne $Sha256) {
        throw "checksum mismatch for $(Split-Path -Leaf $Path)`n  expected $Sha256`n  got      $got"
    }
}

function Expand-Zip {
    param([string]$Zip, [string]$Dest)
    if (Test-Path -LiteralPath $Dest) { Remove-Item -LiteralPath $Dest -Recurse -Force }
    New-Item -ItemType Directory -Path $Dest | Out-Null
    Expand-Archive -LiteralPath $Zip -DestinationPath $Dest -Force
}

function Get-SingleSubdir {
    param([string]$Dir)
    $dirs = @(Get-ChildItem -LiteralPath $Dir -Directory)
    if ($dirs.Count -ne 1) { throw "expected one folder in $Dir" }
    return $dirs[0].FullName
}

function Find-RelativeRoot {
    param([string]$Dir, [string]$RelativeFile)
    if (Test-Path -LiteralPath (Join-Path $Dir $RelativeFile)) { return $Dir }
    $found = @(Get-ChildItem -LiteralPath $Dir -Directory | Where-Object {
        Test-Path -LiteralPath (Join-Path $_.FullName $RelativeFile)
    } | Select-Object -First 1)
    if ($found.Count -eq 1) { return $found[0].FullName }
    throw "could not find $RelativeFile under $Dir"
}

function Find-ToolPath {
    param([string]$Name, [string[]]$Candidates = @())
    $cmd = Get-Command $Name -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($cmd) { return $cmd.Source }
    foreach ($candidate in $Candidates) {
        if ($candidate -and (Test-Path -LiteralPath $candidate -PathType Leaf)) { return $candidate }
    }
    return $null
}

function Find-VsRoot {
    $candidates = New-Object System.Collections.Generic.List[string]
    $knownTools = @(
        'C:\tools\Microsoft Visual Studio\2022\BuildTools',
        'C:\tools\Microsoft Visual Studio\2022\Community',
        'C:\tools\Microsoft Visual Studio\2022\Professional',
        'C:\tools\Microsoft Visual Studio\2022\Enterprise'
    )
    foreach ($path in $knownTools) { $candidates.Add($path) }
    if ($env:VSINSTALLDIR) { $candidates.Add($env:VSINSTALLDIR) }
    $pf86 = ${env:ProgramFiles(x86)}
    if ($pf86) {
        $vswhere = Join-Path $pf86 'Microsoft Visual Studio\Installer\vswhere.exe'
        if (Test-Path -LiteralPath $vswhere) {
            try {
                $out = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath 2>$null
                foreach ($line in @($out)) {
                    if ($line -and $line.Trim()) { $candidates.Add($line.Trim()) }
                }
            } catch {
            }
        }
    }
    $knownPrograms = @(
        'C:\Program Files\Microsoft Visual Studio\2022\BuildTools',
        'C:\Program Files\Microsoft Visual Studio\2022\Community',
        'C:\Program Files\Microsoft Visual Studio\2022\Professional',
        'C:\Program Files\Microsoft Visual Studio\2022\Enterprise',
        'C:\Program Files (x86)\Microsoft Visual Studio\2022\BuildTools'
    )
    foreach ($path in $knownPrograms) { $candidates.Add($path) }
    foreach ($candidate in $candidates) {
        if ($candidate -and (Test-Path -LiteralPath (Join-Path $candidate 'VC\Auxiliary\Build\vcvars64.bat'))) { return $candidate }
    }
    $searchBases = @('C:\tools', 'C:\Program Files\Microsoft Visual Studio', 'C:\Program Files (x86)\Microsoft Visual Studio')
    foreach ($base in $searchBases) {
        if (Test-Path -LiteralPath $base) {
            $found = Get-ChildItem -LiteralPath $base -Filter 'vcvars64.bat' -Recurse -ErrorAction SilentlyContinue | Select-Object -First 1
            if ($found) {
                return (Split-Path (Split-Path (Split-Path (Split-Path $found.FullName -Parent) -Parent) -Parent) -Parent)
            }
        }
    }
    throw 'Visual Studio 2022 Build Tools with the C++ workload were not found; looked via vswhere and C:\tools'
}

function Add-IncludeLine {
    param([string]$Path, [string]$Anchor, [string]$Line, [bool]$Prepend = $false)
    $text = [System.IO.File]::ReadAllText($Path)
    if ($text.Contains($Line)) { return }
    if ($Prepend) {
        $text = $Line + "`n" + $text
    } else {
        $idx = $text.IndexOf($Anchor, [System.StringComparison]::Ordinal)
        if ($idx -lt 0) { throw "pinned ericw-tools source does not match tools/patches/ericw-gcc16.patch at $Path" }
        $after = $text.IndexOf("`n", $idx)
        if ($after -lt 0) {
            $text = $text + "`n" + $Line + "`n"
        } else {
            $text = $text.Substring(0, $after + 1) + $Line + "`n" + $text.Substring($after + 1)
        }
    }
    $utf8 = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText($Path, $text, $utf8)
}

$failed = $false
try {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
    New-Item -ItemType Directory -Path $work | Out-Null
    New-Item -ItemType Directory -Path $stage | Out-Null

    $vsRoot = Find-VsRoot
    $vcvars = Join-Path $vsRoot 'VC\Auxiliary\Build\vcvars64.bat'
    Write-Host "tools/get-tools.ps1: loading Visual Studio x64 environment from $vsRoot"
    $envBatch = Join-Path $work 'load-vcvars.cmd'
    $batchText = "@echo off`r`ncall `"$vcvars`" >nul`r`nif errorlevel 1 exit /b 1`r`nset`r`n"
    [System.IO.File]::WriteAllText($envBatch, $batchText, [System.Text.Encoding]::ASCII)
    $envLines = & $envBatch
    if ($LASTEXITCODE -ne 0) { throw "could not load the Visual Studio environment from $vcvars" }
    foreach ($line in @($envLines)) {
        if (-not $line) { continue }
        $eq = $line.IndexOf('=')
        if ($eq -gt 0) {
            [Environment]::SetEnvironmentVariable($line.Substring(0, $eq), $line.Substring($eq + 1), 'Process')
        }
    }
    if (-not (Get-Command cl.exe -ErrorAction SilentlyContinue)) { throw "cl.exe was not found after loading $vcvars" }

    $cmakeCandidates = @(
        (Join-Path $vsRoot 'Common7\IDE\CommonExtensions\Microsoft\CMake\CMake\bin\cmake.exe'),
        (Join-Path $vsRoot 'Common7\IDE\CommonExtensions\Microsoft\CMake\cmake\bin\cmake.exe'),
        'C:\tools\cmake\bin\cmake.exe',
        'C:\tools\cmake\cmake.exe',
        'C:\Program Files\CMake\bin\cmake.exe'
    )
    $ninjaCandidates = @(
        (Join-Path $vsRoot 'Common7\IDE\CommonExtensions\Microsoft\CMake\Ninja\ninja.exe'),
        'C:\tools\ninja\ninja.exe',
        'C:\tools\ninja.exe',
        'C:\tools\ninja\ninja\ninja.exe'
    )
    $cmake = Find-ToolPath 'cmake.exe' $cmakeCandidates
    $ninja = Find-ToolPath 'ninja.exe' $ninjaCandidates
    if (-not $cmake) { throw 'CMake was not found; install the VS CMake component or put cmake.exe on PATH' }
    if (-not $ninja) { throw 'Ninja was not found; install the VS CMake/Ninja component or put ninja.exe on PATH' }
    $env:PATH = (Split-Path $ninja -Parent) + ';' + $env:PATH

    Write-Host "tools/get-tools.ps1: downloading NetRadiant-custom $NETRADIANT_FILE"
    $radiantZip = Join-Path $work $NETRADIANT_FILE
    Get-Pinned $NETRADIANT_URL $radiantZip $NETRADIANT_SHA256
    $radiantDir = Join-Path $work 'radiant'
    Expand-Zip $radiantZip $radiantDir
    foreach ($file in $Q3MAP2_FILES) {
        $src = Join-Path $radiantDir $file
        if (-not (Test-Path -LiteralPath $src)) { throw "the NetRadiant archive did not contain $file" }
        Copy-Item -LiteralPath $src -Destination (Join-Path $stage $file) -Force
    }
    $mbspc = Join-Path $radiantDir 'mbspc.exe'
    if (-not (Test-Path -LiteralPath $mbspc)) { throw 'the NetRadiant archive did not contain mbspc.exe' }
    Copy-Item -LiteralPath $mbspc -Destination (Join-Path $stage 'bspc.exe') -Force

    Write-Host "tools/get-tools.ps1: fetching ericw-tools $ERICW_COMMIT"
    $ericwZip = Join-Path $work 'ericw-tools.zip'
    Get-Pinned $ERICW_URL $ericwZip $ERICW_SHA256
    $ericwExtract = Join-Path $work 'ericw-extract'
    Expand-Zip $ericwZip $ericwExtract
    $ericwSrc = Get-SingleSubdir $ericwExtract
    Add-IncludeLine (Join-Path $ericwSrc 'include\common\aligned_allocator.hh') '#include <vector>' '#include <stdexcept>'
    Add-IncludeLine (Join-Path $ericwSrc 'include\light\bounce.hh') '' '#include <cstddef>' $true

    $submodules = @(
        @{ Name = 'fmt'; Url = "https://github.com/fmtlib/fmt/archive/$FMT_COMMIT.zip"; Sha = $FMT_SHA256 },
        @{ Name = 'jsoncpp'; Url = "https://github.com/open-source-parsers/jsoncpp/archive/$JSONCPP_COMMIT.zip"; Sha = $JSONCPP_SHA256 },
        @{ Name = 'nanobench'; Url = "https://github.com/martinus/nanobench/archive/$NANOBENCH_COMMIT.zip"; Sha = $NANOBENCH_SHA256 },
        @{ Name = 'pareto'; Url = "https://github.com/alandefreitas/pareto/archive/$PARETO_COMMIT.zip"; Sha = $PARETO_SHA256 }
    )
    foreach ($sub in $submodules) {
        $zip = Join-Path $work ("sub-" + $sub.Name + '.zip')
        Get-Pinned $sub.Url $zip $sub.Sha
        $extract = Join-Path $work ("sub-" + $sub.Name)
        Expand-Zip $zip $extract
        $src = Get-SingleSubdir $extract
        $dest = Join-Path (Join-Path $ericwSrc '3rdparty') $sub.Name
        if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
        New-Item -ItemType Directory -Path $dest | Out-Null
        Copy-Item -Path (Join-Path $src '*') -Destination $dest -Recurse -Force
    }

    $gtestZip = Join-Path $work 'googletest.zip'
    Get-Pinned $GTEST_URL $gtestZip $GTEST_SHA256
    $gtestExtract = Join-Path $work 'googletest-extract'
    Expand-Zip $gtestZip $gtestExtract
    $gtestSrc = Get-SingleSubdir $gtestExtract

    Write-Host 'tools/get-tools.ps1: fetching Embree 4.5.0 and oneTBB 2022.3.0'
    $embreeZip = Join-Path $work 'embree-4.5.0.zip'
    Get-Pinned $EMBREE_URL $embreeZip $EMBREE_SHA256
    $embreeExtract = Join-Path $work 'embree'
    Expand-Zip $embreeZip $embreeExtract
    $embreeRoot = Find-RelativeRoot $embreeExtract 'lib\cmake\embree-4.5.0\embree-config.cmake'

    $tbbZip = Join-Path $work 'oneapi-tbb-2022.3.0.zip'
    Get-Pinned $TBB_URL $tbbZip $TBB_SHA256
    $tbbExtract = Join-Path $work 'tbb'
    Expand-Zip $tbbZip $tbbExtract
    $tbbRoot = Find-RelativeRoot $tbbExtract 'lib\cmake\tbb\TBBConfig.cmake'

    $buildDir = Join-Path $work 'ericw-build'
    Write-Host 'tools/get-tools.ps1: building qbsp, vis and light'
    $embreeCmake = ($embreeRoot -replace '\\', '/') + '/lib/cmake/embree-4.5.0'
    $tbbCmake = ($tbbRoot -replace '\\', '/') + '/lib/cmake/tbb'
    $gtestCmake = $gtestSrc -replace '\\', '/'
    $configureArgs = @(
        '-S', $ericwSrc,
        '-B', $buildDir,
        '-G', 'Ninja',
        '-DCMAKE_BUILD_TYPE=Release',
        "-Dembree_DIR=$embreeCmake",
        "-DTBB_DIR=$tbbCmake",
        '-DDISABLE_TESTS=ON',
        '-DDISABLE_DOCS=ON',
        '-DENABLE_LIGHTPREVIEW=OFF',
        "-DFETCHCONTENT_SOURCE_DIR_GOOGLETEST=$gtestCmake",
        '-DCMAKE_INTERPROCEDURAL_OPTIMIZATION=OFF',
        '-DCMAKE_CXX_FLAGS:STRING=/DWIN32 /D_WINDOWS /W3 /GR /EHsc /FImalloc.h'
    )
    & $cmake @configureArgs
    if ($LASTEXITCODE -ne 0) { throw 'ericw-tools CMake configure failed' }
    & $cmake --build $buildDir --target qbsp vis light --parallel
    if ($LASTEXITCODE -ne 0) { throw 'building ericw-tools failed' }

    foreach ($target in @('qbsp', 'vis', 'light')) {
        $exe = Join-Path (Join-Path $buildDir $target) ($target + '.exe')
        if (-not (Test-Path -LiteralPath $exe)) { throw "the build did not produce $target.exe" }
        Copy-Item -LiteralPath $exe -Destination (Join-Path $stage ($target + '.exe')) -Force
    }

    $embreeDll = Join-Path (Join-Path $embreeRoot 'bin') 'embree4.dll'
    if (-not (Test-Path -LiteralPath $embreeDll)) { throw 'could not find embree4.dll in the Embree package' }
    Copy-Item -LiteralPath $embreeDll -Destination (Join-Path $stage 'embree4.dll') -Force
    foreach ($dll in @('tbb12.dll', 'tbbmalloc.dll')) {
        $src = Join-Path (Join-Path (Join-Path (Join-Path $tbbRoot 'redist') 'intel64') 'vc14') $dll
        if (-not (Test-Path -LiteralPath $src)) { $src = Join-Path (Join-Path $embreeRoot 'bin') $dll }
        if (-not (Test-Path -LiteralPath $src)) { throw "could not find $dll in the oneTBB or Embree package" }
        Copy-Item -LiteralPath $src -Destination (Join-Path $stage $dll) -Force
    }

    $crtDir = $null
    $redistBase = Join-Path $vsRoot 'VC\Redist\MSVC'
    if (Test-Path -LiteralPath $redistBase) {
        $versions = @(Get-ChildItem -LiteralPath $redistBase -Directory -ErrorAction SilentlyContinue | Sort-Object Name -Descending)
        foreach ($version in $versions) {
            $files = @(Get-ChildItem -LiteralPath $version.FullName -Directory -Recurse -ErrorAction SilentlyContinue | Where-Object {
                $_.Name -like 'Microsoft.VC*.CRT' -and (Split-Path (Split-Path $_.FullName -Parent) -Leaf) -eq 'x64'
            } | Select-Object -First 1)
            if ($files.Count -eq 1) { $crtDir = $files[0].FullName; break }
        }
    }
    if ($crtDir) {
        foreach ($pattern in @('msvcp140*.dll', 'vcruntime140*.dll')) {
            $found = @(Get-ChildItem -LiteralPath $crtDir -Filter $pattern -ErrorAction SilentlyContinue)
            foreach ($file in $found) { Copy-Item -LiteralPath $file.FullName -Destination (Join-Path $stage $file.Name) -Force }
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $stage 'msvcp140.dll')) -or -not (Test-Path -LiteralPath (Join-Path $stage 'vcruntime140.dll'))) {
        $sys = Join-Path $env:SystemRoot 'System32'
        foreach ($name in @('msvcp140.dll', 'vcruntime140.dll', 'vcruntime140_1.dll')) {
            $src = Join-Path $sys $name
            if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination (Join-Path $stage $name) -Force }
        }
    }
    if (-not (Test-Path -LiteralPath (Join-Path $stage 'msvcp140.dll'))) {
        Write-Warning 'MSVC runtime DLLs were not found; the tools may rely on the system Visual C++ runtime'
    }

    foreach ($required in @('q3map2.exe', 'qbsp.exe', 'vis.exe', 'light.exe', 'bspc.exe')) {
        if (-not (Test-Path -LiteralPath (Join-Path $stage $required))) { throw "tools/get-tools.ps1: missing $required after build" }
    }
    if (Test-Path -LiteralPath $binDir) { Remove-Item -LiteralPath $binDir -Recurse -Force }
    New-Item -ItemType Directory -Path $binDir | Out-Null
    Copy-Item -Path (Join-Path $stage '*') -Destination $binDir -Recurse -Force
    Write-Host 'tools/get-tools.ps1: qbsp, vis, light, q3map2 and bspc are in tools\bin'
} catch {
    $failed = $true
    [Console]::Error.WriteLine("tools/get-tools.ps1: " + $_.Exception.Message)
} finally {
    if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue }
}
if ($failed) { exit 1 }
