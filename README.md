# odinray

A small 3D modeler with its own raytracer, and a level maker for the Quake games and Unreal
Tournament. It runs on an ordinary computer: no graphics card needed.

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
- **Unreal Tournament maps:** opens Unreal Tournament and UT2004 maps to look at, light and render,
  writes a scene as a `.t3d` map for either game's editor, and as a `.unr` or `.ut2` map that
  plays as it is, lit and textured.
- **Friendly to start with:** picture buttons, a helper that says what to do next, and a late-90s
  look of its own.

## Getting it

odinray is built from source:

1. Get the code: `git clone https://github.com/WaywardSkylark/odinray` and go into the folder.
2. Install [Odin](https://odin-lang.org/docs/install/), the release named in `ODIN_VERSION`, and put
   it on your PATH. The build stops with a message if it finds a different release.
3. Build and run:
   - **Linux:** install SDL3 (the package is `sdl3` on Arch, `libsdl3-dev` on Debian and Ubuntu,
     `SDL3-devel` on Fedora), then `./build.sh` and `./odinray`. `tools/install-desktop.sh` adds
     it to your application menu.
   - **Windows:** `build.bat`, then `odinray.exe`. SDL3 comes with Odin.

Making game levels (**Export level** and **Game!**) also needs the map compilers, which are
separate programs. `tools/get-tools.sh` (Linux) or
`powershell -NoProfile -ExecutionPolicy Bypass -File tools\get-tools.ps1` (Windows, from the odinray
folder) fetches and builds them into `tools/bin`; [tools/README.md](tools/README.md) lists what
that needs. Everything else works without them.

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
