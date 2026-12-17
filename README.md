# odinray

A small 3D modeler with a CPU raytracer, for building scenes out of simple shapes, booleans and
terrain and rendering them on an ordinary computer. No graphics card needed.

It is at the very start: a window, a sky, and the skeleton the rest will hang on.

- **Build:** install [Odin](https://odin-lang.org) (the release named in `ODIN_VERSION`) and SDL3, then run `./build.sh`.
- **Run:** `./odinray`
- **Test:** `./build.sh test`
- **Install (Linux):** after building, `tools/install-desktop.sh` adds odinray to the application menu and the `odinray` command for your user; run it again to update, or with `--remove` to take it away.
- **Windows:** use `build.bat` / `build.bat test`; run `powershell -NoProfile -ExecutionPolicy Bypass -File tools\get-tools.ps1` once to install the map compilers in `tools\bin`.

The [manual](docs/manual.md) says how to use it; [notes.md](docs/notes.md) says how it is built and why.
GPL licence, version 2 or later (GPL-2.0-or-later).
