# Item 6: polygon editing

Decided by the user on 2026-12-13: polygon editing first, terrain tools second. Target
scalability: start small, with the ability to support complexity. This note is the plan; the log
in `notes.md` records what has landed.

## What was asked for

1. Polygon editing.
2. OBJ, plus the standard file types game engines take.
3. The Quake family's own model formats, id Tech 3 and earlier.
4. Later: paint textures straight onto the model, or onto planes on it, with a visible mark
   showing where the brush is.
5. An interface styled after "Nubby's Number Factory" and what inspired it.

## Choices made so far, and why

- **Faces keep their corner count.** A quad stays a quad. Editing tools work on faces and edges,
  and game formats want triangles only at export.
- **Texture positions sit on face corners, not points.** Seams need it, the Quake formats store
  it that way, and the paint tool needs somewhere to paint.
- **Every face has a group.** That carries OBJ groups, Quake 3 model surfaces and, later, a
  material per group.
- **A mesh has a version number.** Each renderer caches what it builds from a mesh (triangles, a
  speed-up tree) and rebuilds only when the version changes. Moving a mesh rebuilds nothing.
- **Heavy data stays in side files.** The scene file names an OBJ; it does not hold the mesh.
- **Meshes take no part in booleans.** Mesh booleans stay on the "not doing" list.

## Order of work

| Step | What | State |
|---|---|---|
| 1 | Mesh type, OBJ read and write, mesh nodes in the scene file, `--import` | Done |
| 2 | Both renderers draw meshes, measured up to 500,000 triangles | Done (viewport timing at 50,000 still to come) |
| 3 | Edit mode: select points, edges and faces; move them; undo | Done |
| 4 | First tools: extrude, inset, delete, split an edge, join points; make a mesh from a primitive | Extrude, inset, delete, Mesh box, any plain shape to a mesh, split edges, join points: done |
| 5 | Saving an edited mesh; OBJ export from the window | Done: meshes saved beside the scene; Save as OBJ in edit mode |
| 6 | Quake models: MDL (Quake), MD2 (Quake II), MD3 (Quake III), read then write | Done: all three read and written, frames kept, frames playable in the window |
| 7 | glTF 2.0, the format current engines take | Done: read and written, with textures, colours and cut-outs |
| 8 | Textures on meshes in both renderers | Done |
| 9 | Paint on the model | Done: Paint tab, brush mark, undo, painted pictures saved beside the scene |
| 10 | Rigging: bones, weights, posing (decided 14 Dec, after textures and painting) | Under way: bone and weight data in `src/scene/rig.odin` |
| 11 | Terrain sculpting, with Quake maps (`.map`): model, light and bake levels and models in the program (user, 2026-12-15) | |

The interface restyle runs alongside, because it touches only `src/ui`.

## Things to settle when their step arrives

- **Animation frames: keep them** (user, 2026-12-13). Quake models are a list of whole-mesh
  poses. A mesh will hold its poses as extra point lists beside `positions`, which stays "the
  pose being shown", so renderers and tools written before step 6 need no change.
- **Undo for mesh edits.** A step should hold only the points and faces it changed, not a copy of
  the mesh, or large meshes will make undo slow and heavy.
- **Which "standard engine formats".** glTF 2.0 covers Godot, Unity, Unreal and Blender. FBX is a
  closed format and is not planned unless asked for.
- **Quake levels** (`.map`, `.bsp`) are wanted (user, 2026-12-13): odinray is to be a
  multifunction tool for the user's own projects. `.map` comes with the terrain step (user,
  2026-12-15); a `.map` is brushes (convex solids from planes), which suits the boolean and mesh
  code, and a `.bsp` is a compiled level that would be read as meshes with textures.
- **Model, light and bake in one program** (user, 2026-12-15): levels and models are built, lit
  and baked in odinray itself, and the result is a **playable level**: odinray compiles its own
  `.bsp` (the work of the games' qbsp, vis and light tools, or q3map2), not only lightmaps.
- **Which games** (user, 2026-12-15): Quake, Quake II and Quake III Arena, reading and writing
  each one's `.map` and `.bsp`. OpenArena is its own target: a level made for it must load in
  OpenArena directly, using only OpenArena's own files, never Quake III's. Later, maybe the
  Unreal Tournament series.
- **Reference copies** of the three Quake games are installed through Steam on the HP
  (`~/.local/share/Steam/steamapps/common/`). They are for checking our files against the real
  games only: no game data goes in the repo or ships with odinray, and tests that need it skip
  when it is missing.
- **Units and axes.** Quake is Z-up in inches; odinray is Y-up. Import and export convert.
