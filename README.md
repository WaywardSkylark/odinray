# odinray

A small 3D modeler with its own raytracer, and a level maker for the Quake games. It runs on an
ordinary computer: no graphics card needed.

![odinray with the materials example open](docs/odinray.png)

odinray is a personal hobby tool, made by one person for their own projects and shared as it is.
It is not trying to replace Blender or a full level editor, and there is no support behind it.
If it suits what you want to make, enjoy it.

## What it is good at

- **Building with simple shapes:** spheres, boxes, tubes, cones, rings, booleans and sculpted hills,
  dropped in from a stamp tray and changed by dragging.
- **Rendering on any computer:** the raytracer runs on the processor and gets cleaner the longer it
  runs, with soft shadows, glowing lamps, glass, metal and a painted sky.
- **Models:** edit the shape of a mesh, paint straight onto it, give it bones and pose it. Opens and
  saves OBJ, glTF, and the Quake model formats (MDL, MD2, MD3).
- **Quake levels:** turns a scene into a playable level for Quake, Quake II, Quake III Arena or
  OpenArena, with player starts, weapons and pickups, curved surfaces, glass, bots for Quake III and
  OpenArena, and lighting baked by odinray's own raytracer if you want it.
- **Friendly to start with:** picture buttons, a helper that says what to do next, and a late-90s
  look of its own.

## Getting it

odinray is built from source. Install [Odin](https://odin-lang.org) (the release named in
`ODIN_VERSION`) and SDL3, then:

- **Linux:** `./build.sh`, then `./odinray`. `tools/install-desktop.sh` adds it to your application
  menu. `tools/get-tools.sh` fetches and builds the map compilers that level export uses.
- **Windows:** `build.bat`, then `odinray.exe`. Run
  `powershell -NoProfile -ExecutionPolicy Bypass -File tools\get-tools.ps1` once for the map compilers.

`./build.sh test` (or `build.bat test`) runs the self-test.
`powershell -NoProfile -ExecutionPolicy Bypass -File tools\package-windows.ps1` writes
`dist\odinray-VERSION-windows-x64.zip`: the program with SDL3.dll, the map compilers, the
examples, the licences and the manual, ready to unzip and run.

## Learning it

The [manual](docs/manual.md) explains every tool and key. [notes.md](docs/notes.md) says how
odinray is built and why, and the [roadmap](docs/roadmap.md) shows what is done and what may come
next. No game files come with odinray: you play the levels in your own copies of the games.

GPL licence, version 2 or later (GPL-2.0-or-later). The map compilers it fetches keep their own
licences, listed in `tools/LICENSES`.
