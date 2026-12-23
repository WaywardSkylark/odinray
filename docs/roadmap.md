# Roadmap: meshes, models and levels

What odinray set out to do, how far it is, and what may come next. Everything in the table is in the
current release.

## Goals

1. Polygon editing.
2. OBJ, plus the standard file types game engines take.
3. The Quake family's own model formats, id Tech 3 and earlier.
4. Painting textures straight onto the model, with a visible mark showing where the brush is.
5. A late-90s, Y2K-era interface style, with its own palette and art.
6. Playable levels for Quake, Quake II, Quake III Arena and OpenArena, modelled, lit and compiled
   in odinray.
7. Playable maps for Unreal Tournament and UT2004.

## Design choices

- **Faces keep their corner count.** A quad stays a quad. Editing tools work on faces and edges,
  and game formats want triangles only at export.
- **Texture positions sit on face corners, not points.** Seams need it, the Quake formats store
  it that way, and the paint tool needs somewhere to paint.
- **Every face has a group.** That carries OBJ groups, Quake 3 model surfaces and a material per
  group.
- **A mesh has a version number.** Each renderer caches what it builds from a mesh (triangles, a
  speed-up tree) and rebuilds only when the version changes. Moving a mesh rebuilds nothing.
- **Heavy data stays in side files.** The scene file names a model file; it does not hold the mesh.
- **Meshes take no part in booleans.**
- **Animation frames are kept.** Quake models are a list of whole-mesh poses; a mesh holds them
  as extra point lists beside `positions`, which stays the pose being edited.
- **Rigging leaves the shape alone.** `positions` is the unposed shape; a pose is drawn from it.
- **Units and axes.** Quake is Z-up in inches; odinray is Y-up. Import and export convert.

## Order of work

| Step | What | State |
|---|---|---|
| 1 | Mesh type, OBJ read and write, mesh nodes in the scene file, `--import` | Done |
| 2 | Both renderers draw meshes, measured up to 500,000 triangles | Done |
| 3 | Edit mode: select points, edges and faces; move them; undo | Done |
| 4 | First tools: extrude, inset, delete, split an edge, join points; make a mesh from a primitive | Done |
| 5 | Saving an edited mesh; OBJ export from the window | Done |
| 6 | Quake models: MDL (Quake), MD2 (Quake II), MD3 (Quake III), read and write | Done, with animation frames playable in the window |
| 7 | glTF 2.0 | Done: read and written, with textures, colours and cut-outs |
| 8 | Textures on meshes in both renderers | Done |
| 9 | Paint on the model | Done: Paint (in the Surface tab), brush mark, undo, painted pictures saved beside the scene |
| 10 | Rigging: bones, weights, posing | Done: bones, automatic weights, weight brush, posing, glTF skins and animations |
| 11 | Terrain sculpting, then levels for Quake, Quake II, Quake III and OpenArena | Done: playable export for all four, with game items, jump pads, teleporters, curved walls, glass, models and bots; light baked by odinray's own raytracer for Quake III and OpenArena; the map compilers on Linux and Windows; opening `.bsp` levels (also inside `.pak` and `.pk3` files) and `.map` files |
| 12 | The interface: a late-90s look of its own (goal 5) | Done in 1.0.0: a toy-box layout with picture tools, a stamp tray and a helper; its own pixel font, icons, pointers and sounds. In 1.5.0 the tools moved to the top, their settings to the right, and there are four looks: Pop, Plotter, Comet and Picnic |
| 13 | Unreal Tournament and UT2004 | Done: opening both games' maps (walls, textures, lights, UT2004's static meshes and terrain); `.t3d` maps both ways; `.unr` and `.ut2` maps written ready to play, lit and textured, with glass, models, jump pads, teleporters and paths for bots |
| 14 | Library and Build | Done: models, pictures, materials and scenes from your folders and from the games you own; copies, pipes, springs, stairs and smooth shapes that stay editable |
| 15 | Safety | Done: autosave, recovery after a crash, opening damaged scene files, checking a model for faults |

## Next

Making what is there better comes before anything new. Ideas for later, not promised:

- Other games: Half-Life and the Source games.

## Design notes

- **Formats.** glTF 2.0 covers Godot, Unity, Unreal and Blender. FBX is a closed format and is
  not planned.
- **Levels.** Read and write each game's `.map` and `.bsp`. A `.map` is brushes (convex
  solids from planes), which suits the boolean and mesh code. Sculpted terrain becomes brushes
  when a level is saved. odinray compiles the `.bsp` (splitting, visibility and light
  baking) by running the GPL map compilers that `tools/get-tools` fetches (qbsp, vis and light for
  Quake and Quake II, q3map2 and bspc for Quake III), so a level is playable in one step. Quake III levels also carry curved
  patches and lightmaps. Levels are tested in open-source engines.
- **Unreal maps** need no compiler: odinray writes `.unr` and `.ut2` itself, light included.
- **OpenArena** is its own target: a level made for it loads in OpenArena using only OpenArena's
  files.
- **Game data** never goes in the repo or ships with odinray; tests that need a game's files skip
  when they are missing.
