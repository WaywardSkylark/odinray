# odinray

A small 3D modeler with its own raytracer, and a level maker for the Quake games and Unreal
Tournament. It runs on an ordinary computer: no graphics card needed.

![The odinray window with the hall example open](docs/odinray.png)

![The same scene, raytraced](docs/render.png)

## What you can do with it

- **Model:** start from simple shapes, cut and join them, edit points, edges and faces, sculpt hills,
  or let **Build** make rows, pipes, springs and stairs.
- **Paint and pose:** draw straight onto a model, give it bones and animate it.
- **Make textures:** stack bricks, rust, scratches and your own painting in layers, and see them on the model at
  once.
- **Build with nodes:** connect shapes, sliders and formulas, then change one number to get another tower.
- **Render:** soft shadows, lamps, glass, metal and skies, or a cartoon look. The picture shows at once
  and gets cleaner the longer it runs.
- **Make levels:** play your scene in Quake, Quake II, Quake III Arena, OpenArena, Unreal Tournament or
  UT2004, with pickups, jump pads, teleporters and your own models in it. The Quake III, OpenArena and
  Unreal levels have paths for bots.
- **Use what you have:** open OBJ, glTF and Quake models and maps from all six games. The **Library**
  shows the models and textures of the games you own.

No game files come with odinray; you play the levels in your own copies of the games.

## Get it

**Windows:** download the zip from the
[latest release](https://github.com/WaywardSkylark/odinray/releases/latest), unzip it anywhere and
run `odinray.exe`. The programs that compile Quake levels are in it.

**Linux:** build it from source.

```sh
git clone https://github.com/WaywardSkylark/odinray
cd odinray
./build.sh
./odinray
```

You need [Odin](https://odin-lang.org/docs/install/), the release named in `ODIN_VERSION`, and SDL3
(`sdl3` on Arch, `libsdl3-dev` on Debian and Ubuntu, `SDL3-devel` on Fedora). For Quake levels also run
`tools/get-tools.sh` once: it builds the level compilers, and
[tools/README.md](tools/README.md) lists what that takes. `tools/install-desktop.sh` adds odinray to
your application menu. Building on Windows is in the [notes](docs/notes.md#building).

## Learn it

The [manual](docs/manual.md) starts with a first picture in five minutes and has a page for each part of
the program. The [roadmap](docs/roadmap.md) says what is new since the last release and what may come
next. The [notes](docs/notes.md) say how odinray is built.

## About

odinray is a hobby project, shared as it is, without support. It is not trying to replace Blender or a
full level editor.

GPL-2.0-or-later. The map compilers keep their own licences, listed in `tools/LICENSES`.
