# odinray

A small 3D modeler with its own raytracer, and a level maker for the Quake games and Unreal
Tournament. It runs on an ordinary computer: no graphics card needed.

![odinray with the materials example open](docs/odinray.png)

odinray is a personal hobby tool, made by one person for their own projects and shared as it is.
It is not trying to replace Blender or a full level editor, and there is no support behind it.
If it suits what you want to make, enjoy it.

## What it is good at

- **Building with simple shapes:** spheres, boxes, tubes, rings, cones, booleans and sculpted hills,
  dropped in with a click and changed by dragging. **Build** makes rows and circles of copies, pipes,
  springs and stairs from a few numbers you can change later.
- **Rendering on any computer:** the raytracer runs on the processor and gets cleaner the longer it
  runs, with soft shadows, lamps, glass, metal and a painted sky, or a cartoon look.
- **Models:** edit the shape of a mesh, paint straight onto it, give it bones, pose and animate it.
  Opens and saves OBJ, glTF and the Quake model formats (MDL, MD2, MD3), and exports a rigged model
  as a Quake III or OpenArena player.
- **Quake levels:** turns a scene into a playable level for Quake, Quake II, Quake III Arena or
  OpenArena, with pickups, jump pads, teleporters, glass and your own models in it. Quake III and
  OpenArena levels get bots, and odinray's own raytracer can light them.
- **Unreal Tournament maps:** writes maps that play as they are for Unreal Tournament (`.unr`) and
  UT2004 (`.ut2`), lit, textured and with paths for bots, and a `.t3d` for either game's editor.
- **What you already have:** opens compiled levels and maps from all six games to look at, light and
  render, and its **Library** finds models and pictures in your own folders and in the games you own.
- **Friendly to start with:** picture buttons, a helper that says what to do next, autosave, and a
  late-90s look of its own with four colour schemes.

## Getting it

**Windows:** download `odinray-VERSION-windows-x64.zip` from the
[latest release](https://github.com/WaywardSkylark/odinray/releases/latest), unzip it anywhere and
run `odinray.exe`. The programs that compile Quake levels come with it.

**Linux:** build it from source. There is no ready-made download.

## Building from source

1. Get the code: `git clone https://github.com/WaywardSkylark/odinray` and go into the folder.
2. Install [Odin](https://odin-lang.org/docs/install/), the release named in `ODIN_VERSION`, and put
   it on your PATH. The build stops with a message if it finds a different release.
3. Build and run:
   - **Linux:** install SDL3 (the package is `sdl3` on Arch, `libsdl3-dev` on Debian and Ubuntu,
     `SDL3-devel` on Fedora), then `./build.sh` and `./odinray`. `tools/install-desktop.sh` adds
     it to your application menu.
   - **Windows:** `build.bat`, then `odinray.exe`. SDL3 comes with Odin.

Making levels for the Quake games (**Export level** and **Game!**) also needs the map compilers, which
are separate programs. `tools/get-tools.sh` (Linux) or
`powershell -NoProfile -ExecutionPolicy Bypass -File tools\get-tools.ps1` (Windows, from the odinray
folder) fetches and builds them into `tools/bin`; [tools/README.md](tools/README.md) lists what
that needs. Everything else works without them, Unreal maps too.

`./build.sh test` (or `build.bat test`) runs the self-test. It fails if the tests take over ten minutes: one of them hangs.
`powershell -NoProfile -ExecutionPolicy Bypass -File tools\package-windows.ps1` writes
`dist\odinray-VERSION-windows-x64.zip`: the program with SDL3.dll, the map compilers, the
examples, the licences and the docs, ready to unzip and run.

## Learning it

The [manual](docs/manual.md) explains every tool and key. [notes.md](docs/notes.md) says how
odinray is built and why, and the [roadmap](docs/roadmap.md) shows what is done and what may come
next. No game files come with odinray: you play the levels in your own copies of the games.

GPL licence, version 2 or later (GPL-2.0-or-later). The map compilers it fetches keep their own
licences, listed in `tools/LICENSES`.
