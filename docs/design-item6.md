# Roadmap: meshes, models and levels

Polygon editing comes first, terrain second. Each part starts small and is built to carry more.

## Goals

1. Polygon editing.
2. OBJ, plus the standard file types game engines take.
3. The Quake family's own model formats, id Tech 3 and earlier.
4. Painting textures straight onto the model, with a visible mark showing where the brush is.
5. A late-90s, Y2K-era interface style, with its own palette and art.
6. Playable levels for Quake, Quake II, Quake III Arena and OpenArena, modelled, lit and compiled
   in odinray.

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
| 2 | Both renderers draw meshes, measured up to 500,000 triangles | Done (viewport timing at 50,000 still to come) |
| 3 | Edit mode: select points, edges and faces; move them; undo | Done |
| 4 | First tools: extrude, inset, delete, split an edge, join points; make a mesh from a primitive | Done |
| 5 | Saving an edited mesh; OBJ export from the window | Done |
| 6 | Quake models: MDL (Quake), MD2 (Quake II), MD3 (Quake III), read and write | Done, with animation frames playable in the window |
| 7 | glTF 2.0 | Done: read and written, with textures, colours and cut-outs |
| 8 | Textures on meshes in both renderers | Done |
| 9 | Paint on the model | Done: Paint tab, brush mark, undo, painted pictures saved beside the scene |
| 10 | Rigging: bones, weights, posing | Done: bones, automatic weights, weight brush, posing, glTF skins and animations |
| 11 | Terrain sculpting, then Quake levels: Quake, Quake II, then Quake III and OpenArena | Mostly done: terrain sculpting and settings; playable level export for all four games and opening compiled .bsp levels; still to come: bots for Quake III and OpenArena, opening .map files, curved patches, the map compilers on Windows |

## Still to settle

- **Undo for mesh edits.** A step should hold only the points and faces it changed, not a copy of
  the mesh, or large meshes will make undo slow and heavy.
- **Formats.** glTF 2.0 covers Godot, Unity, Unreal and Blender. FBX is a closed format and is
  not planned.
- **Levels (step 11).** Read and write each game's `.map` and `.bsp`. A `.map` is brushes (convex
  solids from planes), which suits the boolean and mesh code. Sculpted terrain becomes brushes
  when a level is saved. odinray compiles the `.bsp` itself (splitting, visibility and light
  baking) with the GPL map compilers built in (qbsp, vis and light for Quake and Quake II, q3map2
  for Quake III), so a level is playable without outside tools. Quake III levels also carry curved
  patches and lightmaps. Levels are tested in open-source engines.
- **OpenArena** is its own target: a level made for it loads in OpenArena using only OpenArena's
  files.
- **Game data** never goes in the repo or ships with odinray; tests that need a game's files skip
  when they are missing.
- **Later, maybe:** the Unreal Tournament series.
