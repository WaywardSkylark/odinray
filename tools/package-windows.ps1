# SPDX-License-Identifier: GPL-2.0-or-later
# Build a release odinray.exe and write dist\odinray-VERSION-windows-x64.zip: the program, SDL3.dll,
# the map tools from tools\bin (fetched by tools\get-tools.ps1 when missing), the examples, the
# licences, README.md and the manual. Needs the Odin pinned in ODIN_VERSION on PATH, as build.bat.
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$repo = Split-Path -Parent $PSScriptRoot
Set-Location -LiteralPath $repo

$m = Select-String -LiteralPath 'src\ui\splash.odin' -Pattern 'VERSION :: "([^"]+)"' | Select-Object -First 1
if (-not $m) { throw 'tools/package-windows.ps1: VERSION was not found in src\ui\splash.odin' }
$version = $m.Matches[0].Groups[1].Value
$name = "odinray-$version-windows-x64"

$bin = Join-Path $repo 'tools\bin'
foreach ($tool in @('qbsp.exe', 'vis.exe', 'light.exe', 'q3map2.exe', 'bspc.exe')) {
    if (-not (Test-Path -LiteralPath (Join-Path $bin $tool))) {
        & powershell -NoProfile -ExecutionPolicy Bypass -File (Join-Path $PSScriptRoot 'get-tools.ps1')
        if ($LASTEXITCODE -ne 0) { throw 'tools/package-windows.ps1: tools\get-tools.ps1 failed' }
        break
    }
}

# build.bat checks the Odin version and puts SDL3.dll beside the program.
& cmd.exe /c build.bat
if ($LASTEXITCODE -ne 0) { throw 'tools/package-windows.ps1: build.bat failed' }

$dist = Join-Path $repo 'dist'
$stage = Join-Path $dist $name
if (Test-Path -LiteralPath $stage) { Remove-Item -LiteralPath $stage -Recurse -Force }
New-Item -ItemType Directory -Path $stage | Out-Null

# A window program: no console window opens beside it.
& odin build src -collection:src=src -o:speed -subsystem:windows "-out:$(Join-Path $stage 'odinray.exe')"
if ($LASTEXITCODE -ne 0) { throw 'tools/package-windows.ps1: the release build failed' }
Remove-Item -Path (Join-Path $stage '*.pdb') -ErrorAction SilentlyContinue

$odinDir = Split-Path -Parent (Get-Command odin).Source
$sdlLicence = Join-Path $odinDir 'vendor\sdl3\LICENSE.txt'
if (-not (Test-Path -LiteralPath $sdlLicence)) { throw "tools/package-windows.ps1: $sdlLicence is missing" }

Copy-Item -LiteralPath 'SDL3.dll', 'LICENSE', 'README.md' -Destination $stage
New-Item -ItemType Directory -Path (Join-Path $stage 'docs'), (Join-Path $stage 'LICENSES'), (Join-Path $stage 'tools') | Out-Null
Copy-Item -Path 'docs\*.md', 'docs\odinray.png' -Destination (Join-Path $stage 'docs')   # README links every doc
Copy-Item -LiteralPath $sdlLicence -Destination (Join-Path $stage 'LICENSES\SDL3-LICENSE.txt')
Copy-Item -LiteralPath 'examples' -Destination $stage -Recurse
# The tools' licences and tools\README.md, which says where their sources are.
Copy-Item -LiteralPath $bin, 'tools\LICENSES', 'tools\README.md' -Destination (Join-Path $stage 'tools') -Recurse

$zip = Join-Path $dist "$name.zip"
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
Add-Type -AssemblyName System.IO.Compression, System.IO.Compression.FileSystem
# Entry by entry: Windows PowerShell's CreateFromDirectory names entries with \, which other unzip
# tools read as part of a file name; the zip format wants /.
$archive = [IO.Compression.ZipFile]::Open($zip, [IO.Compression.ZipArchiveMode]::Create)
try {
    foreach ($file in Get-ChildItem -LiteralPath $stage -Recurse -File) {
        $entry = $name + '/' + $file.FullName.Substring($stage.Length + 1).Replace('\', '/')
        [void][IO.Compression.ZipFileExtensions]::CreateEntryFromFile($archive, $file.FullName, $entry, [IO.Compression.CompressionLevel]::Optimal)
    }
} finally {
    $archive.Dispose()
}
Remove-Item -LiteralPath $stage -Recurse -Force
Write-Host ("tools/package-windows.ps1: wrote {0} ({1:N1} MB)" -f $zip, ((Get-Item -LiteralPath $zip).Length / 1MB))
