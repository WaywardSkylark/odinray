# Notes

How odinray is built and why. The roadmap is in [roadmap.md](roadmap.md).

## Scope

Scene building with primitives, booleans and terrain, and a CPU raytracer that shows a picture at
once and keeps improving it, usable on a weak computer.

Polygon editing, rigging and texture painting; OBJ, glTF and the Quake model formats; playable levels
for the Quake games, Unreal Tournament and UT2004.

**Not doing:** a GPU renderer, mesh booleans, a macro or scripting language in the scene file.

## Decisions

- **Name:** odinray. The first commits use the working title "modeler".
- **Licence:** GPL-2.0-or-later, with an `SPDX-License-Identifier: GPL-2.0-or-later` line at the top
  of every source file. GPL lets odinray use the GPL Quake map compilers (qbsp, vis, light, q3map2).
- **Compiler:** Odin `dev-2026-12`, pinned in `ODIN_VERSION`. `build.sh` stops if `odin version`
  doesn't contain that string. Upgrade on purpose, one release at a time, in a commit of its own.
  Odin's own `core/` and `vendor/` folders are the reference to read before using a library call,
  because the language still changes monthly.
- **Packages:** a folder is a package and packages can't import in a circle, so the compiler holds
  the rule that the engine never touches the interface. The order is maths and terrain, then scene, then texture, then
  raster, trace, paint, meshio, levels and scenefile, then main, which also draws the window with ui. Only
  `platform` and `sound` import SDL. Project packages are imported as `src:maths` and so on (`-collection:src=src` in `build.sh`).
- **Game support lives apart from the core.** Each game gets its own package under `src/games/`
  (`quake`, `quake2` and `quake3`, which OpenArena shares, and `unreal` for both Unreal games; `gamecore` is
  what the Library asks of each). Formats, shader scripts, entity names and unit conversions stay there;
  their results reach the rest of the program as plain settings and meshes, worked out when a file
  loads. The core packages (scene, raster, trace, texture, ui) import none of them. Level work goes in
  its own `levels` package, which hands plain meshes to the rest of the program.
- **Files stay small where they can.** A file that grows crowded is split by topic before more is
  added; `main.odin` is the exception still waiting for that.
- **One camera for both pictures:** `scene.camera_ray` is the only definition of what the camera
  sees. The viewport and the raytracer both use it, so their pictures line up.
- **Every edit goes through `scene.touch`,** which bumps `edit_count`. The raytracer compares that
  number with the one it started from and begins again when they differ.
- **Pixels** are `u32` `0x00RRGGBB`, rows from the top. Light is linear everywhere and becomes sRGB
  only in `maths.pack_rgb`.
- **No window in tests:** `--shot FILE.png` (with `--trace`, `--size`) draws without SDL, so the
  self-tests and example pictures never need a display.

## Known limits

- The viewport keeps a linear copy of each texture at 16 bytes per texel.
- An imported model gets one material; its groups keep their own pictures.
- When painting starts on a model whose texture layout reuses one area on several faces (models made before 1.0.0, or imported that way), odinray lays the texture out again so every face has its own area, and carries the picture already on it across so it looks the same. Ctrl+Z puts the old layout back. The model's file is rewritten with the new layout when the scene is saved.
- Settings (everything on the Settings page) are kept in `~/.local/share/odinray/odinray/settings.txt` on Linux and `%APPDATA%\odinray\odinray\settings.txt` on Windows. `tools/install-desktop.sh` puts the program in `~/.local/opt/odinray`.
