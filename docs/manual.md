# odinray manual

odinray is a small 3D modeler with a CPU raytracer. You build a scene from simple shapes and it
renders a picture of it, getting sharper the longer you leave it.

## Where it is today

The window opens on the first scene: a sphere on the ground under a sun. Drag to look around it,
and press R to see it raytraced with its shadow. The render starts rough and sharpens over about
three seconds, and starts again whenever you move the camera.

## The window

- **Title bar** (top): the scene's name (a `*` after it means unsaved changes), the File menu,
  Undo and Redo, and on the right **Render!** (the same as R) and **Keys** (the same as F1).
- **Tool column** (left): a big picture button for each tool: Add, Shape, Look, Paint, Rig, Sky
  and Level.
- **Drawer** (beside the tools): the chosen tool's name, what it is for, and its controls.
- **Things shelf** (right): everything in the scene, each with a little picture; click one to
  select it. The `>` button folds the shelf away for a bigger picture, and `<` brings it back.
- **Tray** (bottom): stamps for the chosen tool (shapes in Add, ready-made materials in Look,
  render quality in Sky), and the helper, whose speech bubble says what you can do next and what
  just happened.

## Keys and mouse

| Do this | To |
| --- | --- |
| Drag on the ground or sky | turn the camera around the scene |
| Mouse wheel | move the camera in or out |
| R | switch between the fast viewport and the raytraced picture |
| Click a shape | select it: a thick yellow halo and a name tag mark it. Before you click, a thin white ring shows what the click would pick. A press that wobbles less than a few pixels is a click and moves nothing. In Paint, Rig and Sculpt a click on another thing picks that thing instead |
| Drag a shape | slide it across the ground, at the height you grabbed it |
| Click the ground or sky | select nothing |
| Esc or closing the window, with unsaved changes | asks first: Save, Don't save, or Cancel. A `*` after the scene's name in the title bar means there are unsaved changes (turning the camera does not count) |
| Ctrl+Z, or Undo in the title bar | undo the last change (Redo, or Ctrl+Y, brings it back) |
| F, or Look at it | turn the camera onto the selected shape, or in edit mode onto the picked parts (the whole shape when none are picked) |
| G, or X-ray | in edit mode: see through the shape, so hidden points, edges and faces show; Shift+drag then picks hidden parts too |
| + and - , L | in edit mode: + (or =) grows the picks by one step, - shrinks them; L picks the whole connected piece under the pointer (Shift+L adds it) |
| Ctrl+Y or Ctrl+Shift+Z | redo |
| Click a thing on the Things shelf | select it |
| Drag left or right on X, Y or Z | move the selected shape along that axis; or click the number, type a new one and press Enter (Esc keeps the old one) |
| Delete | remove the selected shape (Ctrl+Z brings it back) |
| Sphere, Box, Tube, Ring, Cone, Mesh or Hills stamp in the Add tray | add that shape (a cylinder, torus, editable mesh box or terrain for Tube, Ring, Mesh and Hills) where the camera is looking |
| Terrain | add a landscape |
| Player start | place a player start for a Quake, Quake II, Quake III Arena or OpenArena level on the ground where the camera is looking; Turn on the Shape tab is its facing |
| Game item | place a health, armor, weapon or ammo pickup for the level where the camera is looking; pick its Kind on the Shape tab |
| Level room | add a closed room (8 x 4 x 8 inside, about 256 x 128 x 256 Quake units) with a lamp and a player start, grouped so it moves as one; a quick start for a level. One undo step |
| Drag left or right on Scale | make the selected shape smaller or larger |
| Drag left or right on Turn or Tilt | spin the selected shape about the upright axis, or lean it |
| File menu in the title bar | New (Ctrl+N), Open... (Ctrl+O), Save (Ctrl+S), Save as... (Ctrl+Shift+S) and Import... use your system's file windows. Save writes to the file you opened, or asks for a name the first time. New and Open ask first when there are unsaved changes |
| File menu: Sounds: On / Sounds: Off | turn the interface sounds on or off; the setting is remembered between sessions |
| Add, Shape, Look, Paint, Rig, Sky, Level in the tool column | choose the tool: its controls show in the drawer and its stamps in the tray |
| Look tab: Preset list, or a material stamp in the tray | turn the selected shape into a ready-made material: plastic, rubber, ceramic, chrome, steel, gold, bronze, copper, glass, obsidian, car paint or lamp |
| Look tab: Hue, Vivid, Light, Matte, Metal, Clear, Glow sliders | fine-tune the material: Hue picks the colour round the rainbow, Vivid how strong it is, Light how bright; Matte runs from polished (0) to dull (1), Clear makes it see-through like glass, Glow makes it give off light (shapes that share a material change together) |
| Look tab: pattern list and Size | give the material a checker, stripes, noise, terrain or zigzag colouring; Size sets how big the pattern is (the second colour is picked for you) |
| Look tab: Own copy (shown when shapes share a material) | give the selected shape its own copy of the material, so changes stop affecting the others |
| Click a boolean that is already selected | selects the part under the pointer; click again for the whole boolean |
| Shape tab: Take apart | shown for a boolean: frees the shapes inside it, where they are |
| Rest the pointer on a button | a short hint says what it does |
| The pointer's shape | an arrow over the panel, a crosshair over the view, an open hand over a shape you can pick up, a closed hand while you drag the view or a shape, an I-beam over a box you can type in, an hourglass when a render or level export has run for more than two seconds |
| Shape tab: the name box | click it and type to rename the selected object. Enter or a click elsewhere keeps the name, Esc cancels |
| Shape tab: With, then Join, Cut or Overlap | make a boolean from the selected object and the one chosen in the list: both as one, the second cut out of the first, or only where they overlap. Ctrl+Z takes it apart |
| Shape tab, with a Game item selected | X, Y and Z set where it stands and Kind picks a health, armor, weapon or ammo pickup; Delete removes it. There is no Scale, Turn or Tilt |
| Sky tab: Sun disc, Glow, Horiz, Haze | show the sun, glow around it, brighten the horizon, fade far things |
| Sky tray: Draft, Normal, Fine | Draft is fast and blocky, Normal is the usual picture, Fine takes about four times longer and cleans up lamp light |
| Level tab: Game, Folder..., Export level | choose Quake, Quake II, Quake III Arena or OpenArena; for Quake/Quake II pick the game folder (id1 or baseq2) so texture colours use its palette, or leave it empty for a grey ramp; Q3/OpenArena need no palette. Export level writes the map and compiled BSP beside the scene file (a WAD for Quake, textures/odinray/*.wal for Quake II, or a drop-in .pk3 with textures and shader for Q3/OpenArena) while you keep working; the tab shows each compile step, and Cancel stops after the step that is running |
| Level tab: Game look | saved with the scene. Off (Artistic, the default): glass in the view bends what is behind it, takes the material's tint and reflects the sky toward its edges. On (Game): glass in the view looks as the picked game shows it: flat and see-through for Quake III Arena and OpenArena (about 30 percent opaque when fully clear) and Quake II (33 or 66 percent), solid for Quake. The raytraced render keeps real glass either way |
| Level tab: Play, Engine... | after an export, Play copies the level where the game reads it (Quake and Quake II: maps/ in the game folder; Quake III Arena and OpenArena: the .pk3 into baseq3 or baseoa in the game's home folder) and starts an engine found on the PATH or as a Flatpak (Quakespasm, Yamagi Quake II, ioquake3, OpenArena). Engine... picks another program for this session. The helper's bubble says where the level went, or what is missing |
| F1 | show or hide a list of the keys over the picture |
| F12 | save what you see as `odinray-001.png`, `-002` and so on, in the current folder |
| Tab | with a shape selected: edit its shape (the same as the Shape tab's Edit shape button); Tab again when done. A sphere, box, cylinder, cone or torus first becomes a mesh of the same form (one undo step) |
| Edit mode: Points / Edges / Faces | what a click picks. Click picks one, Shift+click adds or removes one, Shift+drag from empty space adds everything inside a rectangle, a double-click picks a whole loop (in Edges the edge loop, in Faces the ring of faces across the nearest edge; Shift adds it), a click on empty space clears; dragging a picked part moves it across the screen; press X, Y or Z while dragging to move it along that axis only (the same key again frees it); hold Ctrl while dragging to move in tidy steps, and the helper's bubble shows how far it has moved |
| Edit mode: Extrude, Inset, Delete, Flip | with faces picked: push them out with new sides, put a smaller face inside each, remove them, or turn them round to look the other way. Each is one undo step |
| Edit mode: Split, Loop cut, Subdivide, Join points | Split puts a new point in the middle of each picked edge; Loop cut cuts the ring of faces across the first picked edge in two; Subdivide splits each picked face into smaller ones. With two or more points picked: make them one point, halfway between them |
| Edit mode: Bevel, Weld | Bevel cuts the picked edges off with a narrow face (edges between two four-sided faces); edges that meet, such as all round the top of a box, are cut together with neat corners. Weld, in Points, joins points that sit on top of each other: imported models are often split at their texture seams |
| Edit mode: Fill hole, Bridge | In Edges, pick an edge on the rim of a hole (after Delete, say) and Fill hole closes it with one face. Pick one edge on each of two holes with the same number of points and Bridge joins them with a tube of faces |
| Edit mode: Dissolve, Extend | In Edges: Dissolve removes the picked edges and joins the two faces beside each into one. Extend grows new faces out from open edges (the rim of a hole), in the faces' own direction by half the edges' length; drag them on from there |
| Edit mode: Duplicate, Separate | In Faces: Duplicate copies the picked faces in place and keeps the copies picked, so a drag moves them away. Separate makes the picked faces a shape of their own ("name part" in the list), in the same place |
| Edit mode: Triangles to quads, All to triangles | In Faces with nothing picked. Triangles to quads joins flat pairs of triangles into four-sided faces (Quake models are all triangles; Loop cut and Bevel need four sides). All to triangles cuts every face into triangles, as games want them |
| Edit mode: X, Y, Z fields | with parts picked: where the middle of the picked points is. Type a number (or drag on the letter) to move them all there exactly |
| Shape tab, for a model: With, then Join into this one | makes two models one: the other's faces move into this model where they are now (they take this model's material), and the other goes from the list. Animated models need the same number of frames |
| Edit mode: Round | round the whole shape off: corners soften and each face becomes four, with smooth shading. Press it again to round more |
| Edit mode: Connect | with exactly two points picked that lie across one face: split that face along a new edge between them |
| Edit mode: Mirror X | build the other half of the shape across its own middle (x = 0) and join the halves there. Model one half, then mirror it |
| Edit mode: Smooth, Flat, Pick all | Smooth shades the picked faces as one rounded surface, Flat shows each face; Pick all picks every point, edge or face |
| Add tab: Import... | choose an .obj, .gltf or .glb (glTF, what Blender, Godot, Unity and Unreal use), .md3 (Quake III), .md2 (Quake II) or .mdl (Quake) model, a compiled Quake, Quake II or Quake III/OpenArena `.bsp` level, or a `.map` source file. Models stand on the ground where the camera looks; Quake models are scaled from Quake units (about 32 to a metre). glTF brings in shapes, materials, textures and cut-outs, morph targets and skinned rigs with their animations. A `.bsp` level is brought in where it was built: one mesh per entity model, one group per texture, and its player starts as Player start items; the Level tab's game folder is used to find its texture images, otherwise each texture gets a flat colour. A `.map` file is turned into meshes the same way, with its player starts and its lights as glowing spheres; Quake III brush primitives and patches are skipped and the helper's bubble says so. One undo step |
| Add tab: Import whole player | shown when the path is a Quake III player's lower.md3, upper.md3 or head.md3: brings in all three joined at their tags, so playing the legs carries the body and head. One undo step |
| Paint tab | the "Painting on" card names the selected thing. A plain shape (sphere, box, tube...) needs one press of **Make it paintable** first: it becomes a model in one undo step. Things that can't take paint (planes, the player start, lights) say so. Choose a colour in the drawer or one of the ten big swatches in the tray, pick a brush size (8, 16, 32 or 64), and drag on the model to paint; the round brush shows its size and colour under the pointer. Soft and Opacity shape the brush. Each stroke is one undo step. A model with no picture gets a white one; saving writes painted pictures as PNG beside the scene and never changes the original picture file |
| Shape tab: Frame, Play (animated models) | for a model with animation frames (a Quake model): drag Frame to look at one, or Play to run them at 10 a second. Looking changes nothing in the model. Edit mode shows frame 0, and moving points moves them by the same amount in every frame |
| Edit mode: Save OBJ | write the shape to `<its name>.obj` in the folder odinray was started from, for other programs. If that file exists, the first press only warns; press again to replace it |
| Esc | leave edit mode; otherwise quit |

## Sculpting terrain

- Select a terrain on the Things shelf (or add one with the Add tray's Hills stamp), then open the Shape tab and press Sculpt.
- Outside Sculpt, X, Y and Z move the terrain; Width, Depth and Height set its overall size; Detail picks a grid of 33, 65, 129 or 257 samples per side.
- Seed and Roughness are used by the Hills generator: changing them keeps the current heights until you press Start over's Hills button.
- Start over has Flat, which clears all heights to level ground, and Hills, which makes new hills from the current Seed and Roughness.
- Raise builds the terrain up under the brush, Lower digs it down, Smooth evens out bumps and Flatten pulls the ground toward the height where the stroke started.
- Size sets the brush circle's width in screen pixels, Strength how much each pass changes the height, and Soft how quickly the edge of the brush fades.
- Drag on the terrain to sculpt; drag on empty space to turn the camera, and use the mouse wheel to zoom. Click Sculpt again when you are done to go back to the normal Shape controls.
- Each drag is one stroke and one undo step: Ctrl+Z undoes the whole stroke. Terrain settings changes can also be undone with Ctrl+Z.
- Saving the scene keeps the sculpted heights beside the scene, so they are there when you open it again.

## Quake levels

- Add a Player start from the Add tab; without one, the camera target is used. Its Turn is the facing in the level.
- Game items placed in the scene become real pickups in every exported level: Quake, Quake II, Quake III Arena and OpenArena use the closest pickup for each health, armor, weapon and ammo kind.
- The Level tab's Game picker chooses Quake, Quake II, Quake III Arena or OpenArena; Export level, or `./odinray scene.odinray --level q1|q2|q3|oa out.bsp` from a terminal, writes `<name>.map` and runs the compilers to put `<name>.bsp` in the chosen folder. On Windows, run `powershell -NoProfile -ExecutionPolicy Bypass -File tools\get-tools.ps1` once to fill `tools\bin` with `qbsp`, `vis`, `light`, `q3map2` and `bspc`. Quake also writes `<name>.wad`; Quake II writes one 64 x 64 `.wal` per material under `textures/odinray/` beside the map. Quake III Arena and OpenArena write true-colour `.tga` images under `textures/odinray/`, a `scripts/odinray.shader` with the sky shader, skybox images under `env/`, and pack the compiled map and all assets as a drop-in `<name>.pk3` (with `maps/`, `textures/`, `scripts/` and `env/`) for `baseq3` or `baseoa`; the `.map` stays beside the `.bsp`. When `bspc` is installed, it makes `<name>.aas` for bots beside the `.bsp` and packs it into the `.pk3`; without `bspc` the level still exports with a plain message. OpenArena uses q3map2's `baseoa` game folder.
- For Quake III Arena and OpenArena, the Level tab's **Light with odinray** (or `--bake` with `--level q3|oa`) lights the level's lightmaps with odinray's own raytracer instead of q3map2: the sun with soft shadows, the sky, glowing materials and one bounce, as in the Fine render, so the level looks like odinray's picture. q3map2 still places the lightmaps and lights the light grid for models. It takes longer; the helper's bubble shows how far it has got.
- Glass (any material with Clear above 0) is exported as each game can show it, whatever the Game look: Quake III Arena and OpenArena get a translucent shader (`surfaceparm trans`, no lightmap, `blendFunc blend` with the material's colour and an opacity of 1 - 0.7 x Clear, at least 0.3) that casts no lightmap shadow; Quake II faces are marked window contents and translucent (33 percent opaque when Clear is 0.5 or more, 66 percent below); Quake has no see-through walls, so glass stays a solid brush.
- One odinray unit is 32 Quake units, and odinray (x, y, z) becomes Quake (x, -z, y). Boxes become one six-plane brush; a Plane becomes one six-plane floor slab with its top at the plane's local y = 0 and 0.25 units of thickness below, covering the other level content projected into the plane space plus a 2-unit margin (a 4 x 4 square around the plane origin when the level has no other content) and using the plane node's material; in Quake and Quake II maps spheres become faceted convex brushes (12 around by 6 rings; a glowing sphere is a lamp and gets only its light, while glowing boxes, cylinders and cones keep their brushes and move their point light 0.1 units outside the nearest face, or below a ceiling lamp) and cylinders and cones become 16-sided convex brushes (Quake III/OpenArena use curved patches, below); terrain becomes two triangular prisms per cell, sampled down to at most 8 x 8 cells per terrain so a 129 x 129 grid stays under the Quake BSP limits. A glowing shape's light entity is as bright as its emission times its glowing area (light = emission x area x 300 / 20π, whole numbers from 50 to 1000), so a lamp lights the level about as it lights odinray's own render; the Level room's lamp (radius 0.5, emission 40) is 600. Planes, terrain, tori and meshes give emission x 300.
- Quake III Arena and OpenArena emit spheres, cylinders and cones as curved `patchDef2` patch meshes instead of faceted brushes, with a simple inset clip brush inside each so players cannot slip through patch seams. Tori, booleans and meshes are left out in all four games, with one message listing them.
- Material patterns are baked into the exported textures (Checker, Stripes and Zigzag as repeating 2D tiles; Noise uses a 2D slice and Terrain a vertical height slice); patterned brush faces carry matching texture scale/offset in the `.map`, and Quake III/OpenArena patch curves repeat the same tiles at the same world size. A hollow seal of sky brushes surrounds the level so qbsp/q3map2 does not leak. For Quake/Quake II the first sun becomes `_sunlight`, `_sunlight_mangle` and `_sunlight_color`; for Quake III/OpenArena it becomes the sky shader's `q3map_sun`. Each emissive material makes a light entity. Quake II's worldspawn also names its sky and has no `wad` key; Quake III/OpenArena spawn both `info_player_deathmatch` and `info_player_start`.
- Palette data is read from the game folder when given (`gfx/palette.lmp` for Quake, `pics/colormap.pcx` for Quake II); Quake III/OpenArena textures need no palette. Game data is never part of odinray or its repository.
- Compiled levels can be opened again: use Add tab Import with a `.bsp` file, or `./odinray --import level.bsp [--save scene.odinray]`. A level inside an archive can be named as `pak0.pak:maps/e1m1.bsp` or `pak0.pk3:maps/q3dm1.bsp` (`.pak`, `.pk3` and `.zip`). Quake BSP29, Quake II IBSP 38 and Quake III/OpenArena IBSP 46 files become one mesh per entity model with one group per texture, plus Player start items for `info_player_start`/`info_player_deathmatch`. Quake III patch surfaces (surface type 2) are tessellated from their control grids into triangles on import. When `--game-dir DIR` or the Sky tab's Game folder is set, texture images are looked up there (Quake miptex with the game palette, Quake II WALs loose or in PAKs, Quake III TGA/JPG/PNG loose or in PK3s); without a folder each texture gets a flat colour derived from its name.

## Rigging a model

The Rig tab poses a polygon mesh with bones.

- Select a model on the Things shelf, then open the Rig tab. The bone list shows each bone indented under its parent; click a bone in the list or a joint dot on the model to select it.
- Drag on the model to turn the selected bone around its joint. Shift+drag moves a root bone.
- Add bone: click the button, then click the model where the new joint should sit. The new bone becomes a child of the selected bone, or a root when none is selected.
- Auto weights makes the nearby points follow each bone. Rename a bone in the text field above the buttons, then press Enter or click elsewhere to keep the name.
- Keep pose as frame stores the current pose as a new animation frame. Reset bone and Reset pose clear one bone's pose or every bone's pose, and Delete removes the selected bone. Every change can be undone.
- Weights shows the selected bone's weights as a colour map on the model. Select a bone, then drag on the model to paint its weights; the pose updates as you paint. Turn Weights off to go back to the pose buttons.
- In the Weights view, Add, Subtract and Smooth choose what the brush does, while Size sets the brush circle's width in screen pixels, Strength how fast the weights change and Soft how quickly the edge fades. X-ray lets the brush reach points on the far side of the model.
- Each brush drag is one stroke and one undo step: Ctrl+Z undoes the whole stroke.

The line at the bottom left says what you are looking at: the viewport and how long a frame took,
or how the render is getting on. It is not part of a saved picture.

## glTF models

- Import keeps up to four bone weights per point and normalises them; invalid joints and
  non-numeric weights are dropped. Skinned animations are sampled at 15 frames per second and
  named `<animation> <n>`. Baking is capped at 512 frames and 8,000,000 stored points in total.
- Export writes the unposed rest shape with a skin: joint nodes, inverse bind matrices, and one
  `JOINTS_0` / `WEIGHTS_0` set per point. A rigged mesh is saved as `<scene>-meshN.glb` beside
  the scene; a user's own glTF or OBJ file is never overwritten.

## From the command line

- `./odinray myscene.odinray` opens a scene file; `--save other.odinray` writes the scene to a file and exits.
- Add `--panel` to `--shot` to include the interface in the picture.
- `./odinray --shot picture.png` draws the scene to a PNG without opening a window.
- Add `--trace` to raytrace it, and `--size 1280x720` to choose the size (640x360 if you don't say).
- Add `--draft` to raytrace at half size (fast, blocky, for slow computers) or `--fine` for a longer, cleaner render. Both work with or without `--shot`, and match the Draft, Normal and Fine stamps in the Sky tray.
- Add `--import FILE` to bring a model, a compiled `.bsp` level, a `.map` file or an archive entry (`archive.pk3:maps/x.bsp`) into the scene before saving or drawing it.
- Add `--level q1 out.bsp`, `--level q2 out.bsp`, `--level q3 out.bsp` or `--level oa out.bsp` to export a level and exit; `--quake DIR` (or `--game-dir DIR`) points at the game folder for the Quake/Quake II palette and for finding imported level textures. Add `--bake` to a Quake III or OpenArena export to light it with odinray's raytracer.
