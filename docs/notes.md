# How odinray is built

For anyone who wants to read or change the code.

## Building

`ODIN_VERSION` names the [Odin](https://odin-lang.org/docs/install/) release to use. The build stops with a
message when it finds another one.

| | Linux | Windows |
|---|---|---|
| Needs | Odin, SDL3 | Odin (SDL3 comes with it) |
| Build | `./build.sh` | `build.bat` |
| Self-tests | `./build.sh test` | `build.bat test` |
| Level compilers | `tools/get-tools.sh` | `tools\get-tools.ps1` |
| Extra | `tools/install-desktop.sh` adds a menu entry | `tools\package-windows.ps1` makes the download zip |

Start the `.ps1` files from odinray's folder with `powershell -NoProfile -ExecutionPolicy Bypass -File`, followed by
the file. The [tools page](../tools/README.md) lists what the compilers need. The tests fail when they take longer
than ten minutes, because then one of them hangs. Tests that need the compilers or a game's files skip without them.

Building takes 10 to 15 minutes on a laptop, the tests longer: the optimiser works through the whole program on one
core. For a quick try, `odin build src -collection:src=src -o:minimal -out:odinray` takes one or two. Adding
`-use-separate-modules` to the full build uses every core and took 5 minutes instead of 15, but raytracing was 20 %
slower, so the build doesn't.

## The parts

A folder under `src` is a package, and packages can't import in a circle, so the engine never touches the interface.

| Package | Does |
|---|---|
| `maths`, `terrain` | the ground everything stands on |
| `scene` | the things, materials, lights and the camera |
| `texture`, `paint` | pictures, and drawing on them |
| `raster` | the working view |
| `trace` | the raytracer |
| `meshio`, `scenefile`, `autosave` | reading and writing files |
| `levels` | turning a scene into a level's solids, lights and pictures |
| `games` | one package for each game engine, with its formats, names and units |
| `texsuite`, `shapenodes` | the Texture suite and Shape nodes |
| `pakview`, `store` | Pakdin: game packages and how they are saved. Copied from a project of their own |
| `lib` | small packages shared with other projects, such as archives, models and formulas; `src/lib/VERSION` lists them |
| `ui`, `platform`, `sound` | the panels, the window and the sounds; only `platform` and `sound` use SDL |

## Decisions

- **One camera.** `scene.camera_ray` alone says what the camera sees, so the working view and the render line up.
- **Every edit goes through `scene.touch`.** The raytracer compares its count with the one it began with, and
  starts again when they differ.
- **A mesh has a version number.** Each renderer keeps what it built from a mesh until that number changes.
- **Faces keep their corners.** A quad stays a quad until a format wants triangles.
- **Places on a picture belong to a face's corners, not to points,** as seams and the Quake formats need.
- **Frames and poses leave the shape alone.** They are kept beside it.
- **Light is linear** everywhere and becomes sRGB at the last step.
- **Units.** odinray is Y-up. Import and export convert to and from the games' units and their Z-up.
- **Quake levels** are written as `.map` files and compiled by the GPL tools qbsp, vis, light, q3map2 and bspc.
  **Unreal maps** are written directly, light included.
- **No window in tests.** `--shot` draws without SDL.
- **No game data** in the repository or the download.
- **Not doing:** a renderer on the graphics card, booleans between meshes, a scripting language in scene files.

Every source file starts with `SPDX-License-Identifier: GPL-2.0-or-later`.
