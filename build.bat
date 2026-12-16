@echo off
rem Builds odinray.exe, or runs the self-tests with: build.bat test
rem Stops if the installed Odin is not the release pinned in ODIN_VERSION.
setlocal EnableExtensions
cd /d "%~dp0"

if not exist "ODIN_VERSION" (
    echo build.bat: ODIN_VERSION is missing. >&2
    exit /b 1
)
set "WANT="
set /p WANT=<ODIN_VERSION
if not defined WANT (
    echo build.bat: ODIN_VERSION is empty. >&2
    exit /b 1
)

set "ODIN_EXE="
for /f "delims=" %%I in ('where odin 2^>nul') do if not defined ODIN_EXE set "ODIN_EXE=%%I"
if not defined ODIN_EXE (
    echo build.bat: odin was not found on PATH. >&2
    exit /b 1
)
set "HAVE="
for /f "delims=" %%I in ('odin version 2^>nul') do set "HAVE=%%I"
echo %HAVE%|findstr /L /C:"%WANT%" >nul
if errorlevel 1 (
    echo build.bat: need Odin %WANT%, found: %HAVE%. Upgrade on purpose, in a commit of its own. >&2
    exit /b 1
)

rem SDL3.dll first: the self-tests link SDL, and without it Windows stops them at a "not found" box.
if exist "SDL3.dll" goto :sdl_ready
for %%I in ("%ODIN_EXE%") do set "ODIN_DIR=%%~dpI"
set "SDL_SRC="
for /f "delims=" %%F in ('dir /b /s "%ODIN_DIR%vendor\sdl3\SDL3.dll" 2^>nul') do if not defined SDL_SRC set "SDL_SRC=%%F"
if not defined SDL_SRC (
    echo build.bat: SDL3.dll was not found under "%ODIN_DIR%vendor\sdl3". >&2
    exit /b 1
)
copy /y "%SDL_SRC%" "SDL3.dll" >nul
if errorlevel 1 (
    echo build.bat: could not copy SDL3.dll from "%SDL_SRC%". >&2
    exit /b 1
)

:sdl_ready

if /i "%~1"=="test" (
    odin test tests -collection:src=src -o:speed -out:odinray-tests.exe
    if errorlevel 1 exit /b 1
) else (
    odin build src -collection:src=src -o:speed -out:odinray.exe
    if errorlevel 1 exit /b 1
)

exit /b 0
