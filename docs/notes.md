# Notes

How odinray is built and why. Newest first under each heading. The plan this follows is the
outline "3D modeler in Odin" (12 Dec 2026).

## Scope

Scene building with primitives, booleans and terrain, plus a progressive CPU renderer that stays
usable on a weak computer.

**Direction set by the user on 2026-12-13:** polygon editing comes first and terrain tools
second. Build it to scale: start small, but able to carry complexity. File formats wanted: OBJ,
the standard formats game engines take, and the Quake family's own model formats (id Tech 3 and
earlier). Later: painting textures straight onto the model. The interface is to be styled after
the game "Nubby's Number Factory" and what inspired it. See `design-item6.md`.

**Not doing:** a GPU renderer, mesh booleans, a node editor, a macro or scripting
language in the scene file. (Rigging was on this list until 14 Dec; it is now step 10 of
the plan in `design-item6.md`, after textures and painting.)

## Decisions

- **Name:** odinray, chosen by the user on 2026-12-12. Until then the working title was
  "modeler"; the first commits and log entries use it.
- **Licence:** MIT, with an `SPDX-License-Identifier: MIT` line at the top of every source file.
- **Compiler:** Odin `dev-2026-12`, pinned in `ODIN_VERSION`. `build.sh` stops if `odin version`
  doesn't contain that string. Upgrade on purpose, one release at a time, in a commit of its own.
  On this machine Odin lives in `~/.local/opt/odin` (the release tarball, linked into `~/.local/bin`);
  its `core/` and `vendor/` folders are the reference to read before using a library call, because
  the language still changes monthly.
- **Packages:** a folder is a package and packages can't import in a circle, so the compiler holds
  the rule that the engine never touches the interface. The order is maths, then scene, then raster,
  trace and scenefile, then ui, then main. Only `platform` and `main` import SDL. Project packages
  are imported as `src:maths` and so on (`-collection:src=src` in `build.sh`).
- **One camera for both pictures:** `scene.camera_ray` is the only definition of what the camera
  sees. The viewport and the raytracer both use it, so their pictures line up.
- **Every edit goes through `scene.touch`,** which bumps `edit_count`. The raytracer compares that
  number with the one it started from and begins again when they differ.
- **Pixels** are `u32` `0x00RRGGBB`, rows from the top. Light is linear everywhere and becomes sRGB
  only in `maths.pack_rgb`.
- **No window in tests:** `--shot FILE.png` (with `--trace`, `--size`) draws without SDL, so the
  self-tests and example pictures never need a display.

## Log

### 2026-12-15: brush size on screen (knob's paintui2)

- Size is now screen pixels, the same on every model; slider labels get room (Opacity overlapped).
- Review: knob measured the brush with a second pick Size pixels away; across a uv seam on the
  same part (the Duck) that read a huge distance and one stroke painted the whole model. Now the
  neighbouring pixels' rays are met with the hit triangle's own plane, so the scale is local and
  never crosses a seam (test with a seam and an outline). Size is the brush's width, not radius.
- Tried by hand on the Duck: strokes are brush-wide bands.

### 2026-12-15: Paint tab (knob's paintui)

- Paint tab: colour, five swatches, Size, Soft, Opacity; drag on the selected model paints
  (raster uv pick, then paint_prepare/stroke/stamp); Ctrl+Z undoes a stroke; the status line
  says what to do. Paint mode never selects, grabs or orbits from a press on the model.
- Review: the uv pick used frame 0, so a posed model (Sarge at 171) painted in the wrong place;
  it now uses the frame on show (tested). Stamps were only placed where the pointer was each
  frame, leaving dots on a quick drag; they are now spaced every 3 pixels along the path.
- Tried by hand in the hidden session on the Khronos Duck: a quick stroke paints a band, Undo
  takes it off. Found: Size is in picture pixels, so on the Duck's small packed picture "32" is
  half the body and bleeds onto the head's patch; the Opacity label overlaps its slider.

### 2026-12-15: Quake shader cutouts; raytracer drops stale pictures (lanturn's tidy1)

- Quake cutouts now come from `scripts/*.shader` under the game root (alphaFunc GE128, GT0,
  LT128); no script means opaque. The pixel guess and its shortcut are gone.
- The raytracer, like the viewport, rebuilds geometry holding pictures when the picture cache is
  cleared; render workers stop on their own token rather than the edit count.
- Noted: the scripts are re-read whenever a mesh geometry is rebuilt (every paint stroke in the
  raytraced view); cache the answer if painting a Quake model there feels slow.
- HP and Windows: 380 tests pass. Sarge still raytraces with his skin.

### 2026-12-15: glTF export keeps colour and cutouts; backslash paths (lanturn's gltf3)

- Saving a scene writes a glTF with the node's material colour (`baseColorFactor`) and each
  part's cutout (`alphaMode MASK`). Every path in meshio, texture and paint is turned to the
  system's separator first, so an OBJ written on Windows (`textures\wood.png`) loads on Linux.
- Windows: all 378 tests pass; one of my tests compared paths with mixed separators and now
  compares them as the same file.

### 2026-12-15: painting core (lanturn's paint1)

- `src/paint`: `paint_prepare` gives a part a paintable picture (white 1024x1024, unwrapping first
  if the model has no uvs; an existing picture is copied, never changed); `paint_stamp` is a soft
  round brush blended in linear light; a stroke is one undo step holding only the 64x64 tiles it
  touched; saving writes painted pictures as PNG beside the scene with a marker, never over a file
  odinray did not write. Stamps bump `Texture.version` and the mesh version.
- Noted, not changed: a painted Texture keeps a raw pointer to its scene; raytracer threads may
  read pixels mid-stroke (a frame may mix old and new pixels, nothing worse). No UI yet (knob).

### 2026-12-15: the viewport draws textures (knob's tex3r)

- Mesh faces: shaded colour x picture, perspective-correct uv (clipped at the near plane too);
  pictures load once per mesh version, kept as a padded linear-light copy for fast bilinear.
  50k-triangle sphere at 960x540: untextured +8.7%, textured +24.7% against before.
- Review: the copy was keyed by picture only, so painted pixels would never show; `Texture.version`
  now marks changes and the copy refills (tested). Checked by hand: Duck and Sarge match the raytracer.
- Not done: the linear copy is 16 bytes a texel (64 MB for a 2048 picture), never pruned.

### 2026-12-15: automatic texture layout (lanturn's uv1)

- `scene.mesh_unwrap`: faces grouped into charts by box direction (split where neighbours turn
  more than ~45 degrees), flattened, shelf-packed into [0,1] at one shared scale with a margin.
  50k triangles in about 14 ms. `mesh_unwrap_step` is one undo step. Not yet on a button: it is
  for painting (step 9).
- Review: charts were flattened along their average normal, which a lopsided chart could fold
  over; now along their box axis, which every face in the chart is within 55 degrees of.

### 2026-12-15: glTF colours and cutouts (lanturn's pbr1)

- glTF `baseColorFactor` becomes the imported material's colour; `alphaMode: MASK` cuts out
  pixels below `alphaCutoff` in the raytracer (camera and shadow rays). Quake skins with
  transparent pixels are cut at 0.5 (guessed from pixels, not `.shader` scripts: a shortcut).
- Checked by hand: Khronos AlphaBlendModeTest, all three cutoff panels cut at their markers.
  OpenArena's 12 TGA player skins have no transparent pixels, so the guess holes nothing there.
- Not done: BLEND (draws solid), one colour per imported model (the first material's), cutouts
  in the viewport, MASK kept on glTF export.

### 2026-12-15: the raytracer draws textures (lanturn's tex3t)

- Base colour = material colour x the part's picture at the hit's uv. Pictures load once per
  geometry build (never per ray); a triangle carries only a u16 group. Untextured renders no slower.
- Review: OBJ counts v from the bottom, glTF/Quake/the sampler from the top; OBJ read and write
  now flip it (OBJ textures would have been upside down). Imported models whose pictures are found
  start with a white material, so the picture isn't darkened by the old 0.7 grey.
- Checked by hand: Khronos Duck (embedded PNG) and OpenArena Sarge (TGA skin via
  lower_default.skin, which points into models/players/grism) raytrace with their pictures.

### 2026-12-15: parts attach at tags (knob's tag1)

- `Node.tag`: a child sits at a tag of its parent's shown mesh, so playing a Quake player's legs
  carries body and head. Scene files write `tag NAME`. Shape tab: Attach at. Add tab: Import
  whole player (lower > upper at tag_torso > head at tag_head, 1/32). Every renderer, pick and
  edit placement now goes through one `scene.node_world_xform`. MD3 tag axes are converted to
  Y-up properly (they were left in Quake's axis order).
- Checked by hand: OpenArena Sarge at leg frames 171, 140 and 100, body and head follow.
- Merge: the mesh scaling tests now take the best of 15 runs, not 5; the heavier new tests
  running alongside pushed split edges past its limit (it passes alone).

### 2026-12-15: textures, part 1: loading and finding them (lanturn's tex1)

- `src/texture`: PNG/TGA/JPEG/BMP to RGBA8 through `core:image`, cached, capped at 2048x2048;
  `sample` is bilinear, repeating, sRGB to linear. No renderer uses it yet.
- Imports record each part's picture: OBJ `mtllib`/`map_Kd`, glTF `baseColorTexture` (side file,
  or embedded kept as a data URI), Quake shader names under the folder holding `models/`.
- Review: Quake 3 skins are `lower_default.skin`, not `lower.skin` (Sarge's own shader name is
  junk without it); both are tried now.
- tex2: saved OBJs write `usemtl` and their own `<stem>.odinray.mtl` (never over a `.mtl` odinray
  did not write); `.glb` export embeds each part's picture as a material. Review: glTF takes only
  PNG or JPEG, so TGA/BMP pictures (Quake skins) are converted to PNG; an edited glTF saved
  beside the scene pins its side-file pictures to full paths first, or they'd be lost.

### 2026-12-14: glTF import and export (lanturn's gltf1)

- `.gltf` (base64 or side `.bin`) and `.glb` in; `.glb`/`.gltf` out. Triangles, node transforms
  baked, UVs, groups, morph targets as frames. Own reader on `core:encoding/json` (vendor cgltf
  has no Linux library). Every buffer range checked; fuzzed.
- Review: an edited glTF would have been saved over the user's file, dropping its materials,
  skins and animations; it now goes beside the scene (`scene-meshN.glb`). Primitives with
  normals import smooth. Checked by hand on Khronos samples (Duck, AnimatedMorphCube, CesiumMan).
- gltf2: export writes normals (smooth faces averaged, flat faces their own, split where they
  meet), so engines shade it as odinray does; import reads smooth/flat per triangle from them;
  `%20`-style `.bin` names decode. Review: a face with no area got a zero normal; now (0,1,0).
- Not done: materials, textures, skins, sparse accessors.

### 2026-12-14: tools keep animation frames in step (lanturn's edit16)

- A property test gives a model two frames that are frame 0 shifted along x, runs every tool,
  and checks the frames are still the new frame 0 shifted. Mirror X is left out: it can't keep
  that shift by definition.
- It found one bug: Weld freed the frame list and then appended to the freed list (bad frees,
  wrong frame count on animated models).

### 2026-12-14: scene files keep a model's frame

- A model node writes `frame N` when it shows a frame other than the first, and reading it
  shows that frame, so a posed Quake model opens posed (made for a Sarge demo from OpenArena:
  legs at LEGS_IDLE, frame 171 of lower.md3; body at TORSO_STAND, 151 of upper.md3).
- Not done: parts are not yet attached by their tags (tag_torso, tag_head); the demo placed
  them from the tags at those frames by hand.

### 2026-12-14: grow, shrink, connected picks (knob's ui13pick)

- + / = grows the picks, - shrinks them, L picks the connected piece (Shift+L adds). Walks are
  linear (adjacency built once). Review: adding picks (Shift+L, Shift+double-click) searched the
  existing picks for each new one; now one flag table (`edit_add_picks`).

### 2026-12-14: double-click picks a loop (knob's ui12loop)

- In Edges, a double-click picks the edge loop (across points with four edges, stopping at
  other points); in Faces, the ring a Loop cut would cut, across the edge nearest the click.
  Checked live: the ring round a loop-cut box, 4 edges.

### 2026-12-14: every tool timed at 50,000 triangles (lanturn's edit15)

- All 25 tools timed with big selections (Pick all, or 1,000 picks): all now under 100 ms on
  the Lenovo. Fixed: Bevel on separate edges 5,655 -> 89 ms (every bevel now takes the
  shared-table path; the old one-edge-at-a-time `mesh_bevel_one` is removed), Split 1,556 ->
  5.5 ms (`mesh_split_edges`, one rebuild), Loop cut 183 -> 34 ms, Smooth 174 -> 58 ms, Join
  118 -> 3.5 ms. Slowest left: Bridge 92, Tris to quads 89, Bevel 73-89 ms.
- Each fix has a test comparing two sizes (4x apart). Changed in review: the limit is 12x, not
  8.5x (a 0.3 ms run flaked at 10.6x on the HP; quadratic would be about 16x), and the arena
  helper was removed: it set `context.allocator` inside its own procedure, which in Odin ends
  when that returns, so it did nothing but reserve 64 MB per test.
- lanturn now builds and tests on the Lenovo (`lenovo-build`), knob and I on the HP.

### 2026-12-14: faces with a notch draw right (lanturn's edit14)

- Everything that cut faces into triangles fanned them from the first corner, which is wrong
  for concave faces (an L left by Dissolve, Fill hole on a concave hole, OBJ n-gons): both
  renderers, picking, the tint and X-ray overlays and the Quake writers. Now one shared
  `mesh_face_triangles`: triangles and convex quads take fast paths, other faces a cheap
  fan-orientation test, and only concave ones are ear-clipped (fan fallback as before).
- Cost: `mesh_triangles` at 50,000 triangles went from 0.41 to about 3 ms, paid when the mesh
  changes (each frame of a drag). Checked live: an L-shaped OBJ face in both renderers.

### 2026-12-14: type exact positions (knob's ui11numeric)

- Number fields take typing: click the number, type, Enter (Esc cancels); dragging is on the
  label. In edit mode with parts picked, X / Y / Z fields show the middle of the picked points
  and move them all, one undo step per edit.
- Fixed in review: a line meant to drop the edit panel's field focus when leaving edit mode
  dropped every number field's focus outside edit mode, so the Shape tab's fields could not be
  typed into. It now applies only to the edit panel's fields (ids 170-172).

### 2026-12-14: triangles to quads and back (lanturn's edit13)

- `mesh_tris_to_quads` (flat within 10 degrees, convex, flattest then squarest first) and
  `mesh_triangulate` (ear clipping). Faces panel with nothing picked: Triangles to quads, All to
  triangles. On OpenArena's ntrl_base.md3, 114 pairs became quads.
- The fuzz found a touching bevel opening a closed torus; the bevel now checks its trial copy
  and refuses if a closed mesh would open.
- Changed in review: Triangulate gave up on the whole model at one face with no area or
  blocked ears; such a face is now cut as a fan (triangles with a repeated point dropped).

### 2026-12-14: ask before losing unsaved work (knob's ui10quit)

- Esc and closing the window used to quit at once. With unsaved changes a box now asks Save /
  Don't save / Cancel (Save quits only if saving worked), and "Scene *" shows unsaved changes.
- Changed in review: knob compared `edit_count` and mesh versions, which turning the camera or
  playing an animation also bump, so just looking round asked to save. Now it is the undo
  history (every change to what the file holds is a step): `History.serial` counts new steps
  (in `drop_undone`, which every new step passes) and the mark keeps it with `at`.

### 2026-12-14: join two models (lanturn's edit12)

- `mesh_attach(dst, src, xf)`: src's points through xf (mirrors reverse the winding), faces,
  groups merged by name, frames when the counts match. The Shape tab of a model that is not
  animated shows "With [model] / Join into this one": the other model moves in where it stands
  (inverse of this node's transform times the other's) and is removed, as one undo step. Two
  nodes sharing one mesh are refused (src and dst would be the same memory).
- Models are also left out of the boolean list for ordinary shapes: the raytracer skips meshes
  inside booleans, so such a boolean would quietly lose the model.

### 2026-12-14: X-ray in edit mode (knob's ui9xray)

- G or the X-ray button: faces drawn see-through, wire and points without the depth test, and
  Shift+drag boxes pick hidden parts too. Off when edit mode starts.
- Changed in review: knob made a face click in X-ray pick the farthest face, which left front
  faces unclickable; a click picks the nearest face either way (Shift+drag reaches the hidden
  ones). The bottom row's widths were rebalanced so "Look at it" is not clipped.

### 2026-12-14: Duplicate and Separate faces (lanturn's edit11)

- Faces panel: Smooth and Flat are now one button (it offers whichever applies), which frees a
  row for Duplicate | Separate. Separate adds the part as a new shape with the same parent,
  placing and material, and the whole thing is one undo step.
- Fixed in review: the separated part copied the original's file name, so saving the scene
  would have written the part over the original model's file. It now starts with none.
- Found live: right after Duplicate, a click on the copy picked the original (an exact tie went
  to the earlier face), so the drag moved the original. Ties now go to the later face.

### 2026-12-14: hover in cyan with a dark outline (knob's ui8)

- The pale-yellow hover was hard to see on light shapes; it is now cyan over a dark outline.
  Review: the line brush now grows round the line, not right and down from it, so the outline
  shows on both sides.

### 2026-12-14: F looks at the selection (knob's ui7focus)

- F, or Look at it (Shape tab; edit panel beside Done), eases the camera over 0.3 s onto the
  selected shape or the picked parts, filling about two thirds of the view, yaw and pitch kept.
- ui8: it now frames the shape in the part of the window not under the panel.

### 2026-12-14: Dissolve and Extend edges (lanturn's edit10)

- `mesh_dissolve_edges` joins the two faces beside each picked edge; `mesh_extrude_edges` grows
  quads from open edges. Edges panel: Dissolve | Extend (named so it is not mistaken for the
  face tool Extrude).
- Review: both rescanned every face per picked edge, and Dissolve removed from the middle of
  the face list; now an edge table built once, merged faces followed instead of removed, and
  `mesh_corner_face` / `mesh_element_points` search by `first` (faces keep their corners in
  order; a scan stays as the fallback). Dissolving 6,146 edges of an 18k-face mesh: 71 ms.
- The fuzz test became flaky with the new ops: Odin seeds map hashes from addresses, so map
  iteration order changes per run, and the touching bevel's patches and the hole walk followed
  it. Both now run in a fixed order, which made the failure repeatable: a single-edge bevel on
  a quad folded back on itself (`[1, 2, 0, 2]`) tore the mesh. The bevel now refuses an edge
  with the same face on both sides or a quad that repeats a point (test added).

### 2026-12-14: Ctrl snaps drags (knob's ui6snap)

- Holding Ctrl while dragging picked parts snaps the move to a tidy step (about a tenth of the
  shape's size: 0.01, 0.05, 0.1, 0.25, 0.5, 1...); the status line shows "moved x, y, z".
- Fixed in review: the move stayed on the status line after letting go; Ctrl+Y mid-drag was
  Redo (Ctrl+Z Undo), so with a button held Ctrl+X/Y/Z now picks the axis.

### 2026-12-14: Undo and Redo buttons (knob's ui5undo)

- In the panel's title bar in every mode, greyed when there is nothing to undo or redo
  (`ui.button` gained `enabled`). Layout in `src/panellayout` with a test.

### 2026-12-14: fuzzing the new tools (lanturn's edit9)

- The fuzz test now runs bevel on touching edges, Fill hole and Bridge, and checks that a closed
  mesh stays closed with a sane volume. It found: a leak when a hole walk failed part-way, Join
  leaving a face with two distinct points, and some touching bevels making such a face (now
  refused, leaving the mesh as it was).

### 2026-12-14: hover highlight in edit mode (knob's ui4hover)

- The point, edge or face under the pointer shows in a pale yellow before clicking. Picking
  projects each point once (0.4-0.5 ms a pick at 6,144 faces on the HP).
- Kept from before, in review: a picked edge is named by its earliest corner (knob dropped that
  pass, trusting both faces to give the same depth; rounding can differ). Test added.

### 2026-12-14: undo memory capped

- A face-changing step keeps the whole mesh before and after (about 6 MB a step at 50k
  triangles), and History had no limit. Now `history_trim` forgets the oldest actions once those
  copies pass 256 MB (`UNDO_MESH_BUDGET`); the newest action is always kept.

### 2026-12-14: scenes find their models beside them

- Saving writes a model's path relative to the scene's folder when the model is inside it (with
  `/`, so it reads on every system), otherwise absolute. Loading looks beside the scene first,
  then from the current folder, so older scene files still load. Before, a scene opened from
  another folder (say, double-clicked on Windows) could not find its models.

### 2026-12-14: panel rows clear of the hints; build.bat (knob's ui3fix)

- Edit-mode rows now come from `src/editlayout` (a package of its own so a test can check that
  rows never touch the hint lines or each other). Fill hole and Bridge moved onto row 3.
- `build.bat` for Windows: checks ODIN_VERSION, builds `odinray.exe` or runs the tests
  (`build.bat test`), copies SDL3.dll from Odin's vendor folder.

### 2026-12-14: bevel edges that meet, Fill hole, Bridge (lanturn's edit8)

- Fixed in review: a corner with both its edges picked moved `width` along the diagonal instead
  of along each edge, so the cut was uneven (test now checks the exact volume, 7.7708 for the
  top ring); the end of a picked chain left a gap where the side face kept the old corner (seen
  live as dark triangles; the face now takes in the new points, tests for chain ends and for a
  line across a flat grid); Bridge took two edges of the same hole; the hole walk stopped after
  `faces + 4` steps, too few for the rim of one big face.
- Speed: the touching bevel rescanned every face per edge and per corner (0.35 s at 3,458 faces,
  growing with the square); maps make it 0.12 s at 13,826 faces.
- Moving points now moves every animation frame by the same offset, undo included.
- Edges panel: Fill hole, and Bridge with two edges picked.

### 2026-12-14: first Windows build (Lenovo)

- Odin dev-2026-12 plus the VS 2022 C++ Build Tools in `C:\tools`; `build.sh` is sh-only, so on
  Windows: `odin build src -collection:src=src -o:speed -out:odinray.exe`, with `SDL3.dll` from
  `odin\dist\vendor\sdl3` beside it. Builds in 36 s; all 268 tests pass.
- Fixed: a scene's `mesh "..."` path was written escaped but read back raw, so Windows
  backslashes came back doubled and the mesh failed to load (also: two spaces in a row were lost).
- Fixed: `height_cache_is_bounded_when_terrains_change` counted before the render threads had let
  go of old snapshots; it now lets them finish before the last edit.
- Red room, traced at 640x360: 26 s on the Lenovo (Ryzen 7 2700U, 8 threads), 52 s on the HP.

### 2026-12-14: picked points and edges easier to see (knob's ui2)

- Picked points get a yellow ring around the normal handle (`draw_mesh_points` takes the
  picked list); picked edges draw 2 px wide (`width` on `mesh_edit_world_line`).
- Dropped knob's `draw_mesh_edges_picked`: it searched every face for each picked edge, which
  is slow after Pick all on a big mesh, and `edit_overlay` already knows the edge's points.

### 2026-12-14: Connect (lanturn's edit7)

- `mesh_connect_points(m, a, b)`: splits the face holding both points along a new edge between
  them; both halves keep group, shading and texture positions. Lead fix on merge: where the two
  points share an edge it looks on to the next face instead of giving up (tested).
- Edit mode, Points with exactly two picked: Join | Connect. Checked live: a diagonal across the
  box's top. 266 tests.

### 2026-12-14: picked faces tinted, mesh insides visible (knob's raster17)

- `draw_mesh_faces_tint`: picked faces get a see-through fill (45%) under the wire, with the
  wire's depth rule. Edit mode uses it in Faces.
- Meshes are drawn two-sided in the viewport: a face seen from behind is shaded at 42% instead
  of culled, so a flipped face or the inside of an open shape stays visible. Plain shapes still
  cull. Checked live: faces box-picked on the sphere show tinted; deleted, the hole shows the
  dark inside. knob stopped without reporting; the lead found both commits and merged them.
  261 tests.

### 2026-12-14: Round: Catmull-Clark smoothing (lanturn's edit6)

- `mesh_smooth`: one Catmull-Clark step over the whole mesh; boundaries kept (open corners fixed),
  every frame smoothed together, texture positions interpolated, all quads after. Tests: a box
  becomes 24 closed quads with a smaller volume; twice gives a near-round shape; an open grid
  keeps straight sides. 144 ms at 50,000 triangles (load 3.1).
- Edit mode: Round (with Save OBJ on its row) smooths the whole shape and turns its faces to
  smooth shading, since a rounded shape is meant to look round. Checked live: an extruded box
  rounded twice and raytraced. 258 tests.

### 2026-12-14: subdivide and delete many faces in one pass (lanturn's edit5)

- `mesh_subdivide_faces` and `mesh_delete_faces` rebuild the mesh once for all picked faces
  (same result as the single calls, tested; in the stress test). At 50,000 triangles, load 2.1:
  Pick all + Subdivide 38 ms (85,548 faces after), Pick all + Delete 0.35 ms. Edit mode's
  Subdivide and Delete use them. 255 tests.

### 2026-12-14: tool timings at 50,000 triangles; weld kept on a grid

- lanturn timed every tool once on a 50,000-triangle sphere (load 2.2): extrude 1.5 ms, inset
  1.7, split 1.3, join 2.9, loop cut 3.3, subdivide 3.6, bevel 5.5, mirror 10.6, delete 1.4,
  flip 0.0, weld 96. Its weld fix (points sorted along x) was not merged: on a flat wall facing
  x every point shares an x and it compares all pairs again. The lead kept the grid but made it
  one sort plus cell ranges; tested on a round and a flat model.
- Found while testing: subdividing many faces at once rebuilds the mesh once per face, so Pick
  all then Subdivide grows with faces squared (minutes on a large model). Deleting many faces
  has the same shape. Sent to lanturn as batch versions.

### 2026-12-14: mirror (lanturn's edit3)

- `mesh_mirror(m, axis)`: copies every face across x, y or z = 0 in the mesh's own space with
  reversed winding; points on the plane are shared; all frames mirrored together.
- Lead fix on merge: faces lying wholly on the plane (the cut side of a closed half) are dropped,
  so none ends up inside the whole twice; corners and points they alone used go too. Tested.
- Edit mode: Mirror X shares a row with Pick all. Meant for a model built as one half; on a
  whole model the copy overlaps it. Checked live. 252 tests.

### 2026-12-14: weld and bevel (lanturn's edit2, bevel rewritten by the lead)

- `mesh_weld(m, distance)`: joins points close in every animation frame, keeps each corner's
  texture position, drops collapsed faces. Lead change: a grid lookup instead of comparing every
  pair (40,000 points in well under 2 s, tested). Checked live: an imported OpenArena model,
  split at its texture seams, lost 129 of 273 points to one Weld.
- `mesh_bevel_edges`: lanturn's version left the end faces untouched and laid triangles over
  them, so a bevelled box was not closed (a volume test gave 6.58 for 7.75). Rewritten by the
  lead: the faces round each end take the new points along their edges; at a three-face corner
  the old point is replaced, elsewhere it stays and one triangle closes the gap. Edges that meet
  are refused (shortcut noted). Tests: every box edge gives volume 7.75; a bevel at a four-face
  point keeps the box closed.
- Edit mode: Bevel (edges; a tenth of the first edge's length) and Weld (points; whole mesh,
  a thousandth of its size). Checked live. 249 tests.

### 2026-12-14: loop cut and subdivide (lanturn's edit1), and a face-direction bug

- `mesh_loop_cut` cuts a ring of quads through the middle, from a picked edge; `mesh_subdivide_face`
  splits a face into one quad per corner with a middle point. Both keep every animation frame in
  step, give new corners sensible texture positions, insert edge points into neighbours so
  nothing tears, and are in the stress test.
- Lead fix on merge: the loop cut walked only one way from the picked edge, so on an open strip
  half was left and the face across the picked edge got five corners; it now walks both ways
  (tested on a three-quad strip).
- Bug found live: a face whose first three corners lie on one line (any face next to a split or
  subdivided edge) had no direction, so the viewport skipped it and a hole showed. Face
  directions now come from all corners (Newell's sum, `scene.mesh_face_direction`) in the
  scene tools, the viewport and the raytracer's smooth normals. Tested.
- Edit mode: Split | Loop cut with edges picked; Subdivide with faces picked; the lower buttons
  moved down a row. Checked live on the box. 239 tests.

### 2026-12-14: renaming can be undone

- `scene.rename_step`: a rename is one undo step (the panel's name field uses it); a field drag
  never merges into a rename step. Tested. 233 tests.

### 2026-12-14: Quake II MD2 and Quake I MDL (lanturn's quake1)

- `src/meshio/md2.odin`, `mdl.odin`: read and write, every frame and frame name, the same axis
  and winding rules as MD3, bounds-checked readers, limits checked before allocating. The format
  is picked by file ending everywhere (`load_mesh`, `save_mesh`, Import, scene files); Quake
  models import at 1/32.
- No id data copied: written normals are index 0 (so the game's own lighting of a model written
  here is flat-ish) and an MDL gets a blank skin picture. An MD2 skin is only a path, so it is kept.
- Lead fixes on merge: MDL seam points take the back half of the skin on back-facing triangles
  (as Quake I does); MDL frame groups are refused with a message instead of misread (shortcut
  noted); MD2 texture positions are shared, so models past ~21,800 triangles no longer overflow
  the 16-bit numbers; the MD2 skin path is written back. Tests for each. 232 tests.
- Not checked against real Quake I or II files (none are free to download); MD3 was checked
  against OpenArena's.

### 2026-12-14: the interface restyle (knob's ui1)

- In the spirit of late-90s / Y2K edutainment software the user named (our own palette, nothing
  taken from any game): a teal panel, purple-to-magenta title bars with a lime seam, chunky
  yellow buttons with 2 px Win98 bevels (raised, reversed when pressed), sunken cream fields and
  lists, orange selection, lime hover, pink pressed, yellow tooltips.
- Sizes and layout unchanged; a contrast test checks text against its background; slider names
  and values no longer touch the track. First pass was too pale and was sent back once.
- 226 tests.

### 2026-12-14: polygon editing refinements: rectangle picking, Flip

- Edit mode: Shift+drag from empty space draws a rectangle; on release every visible point,
  edge or face whose middle is inside is added (checked against the viewport's depth, so the
  far side of a shape is not picked: 34 faces on the sphere where 68 were taken before).
- Edit mode follows parents: the edited mesh is placed with its groups' moves, turns and sizes
  (a placed copy of the node goes to the pickers and wire drawing), so the shortcut is gone.
  Checked live: a box in a moved, turned group; wire and face pick line up.
- X, Y or Z during an edit-mode drag keeps the move on that world axis (nearest point of the
  axis line to the pointer's ray); the same key again frees it; the status line says "along Y".
  Checked live: the box's top face rises straight up. The status line takes the panel colours.
- Flip turns picked faces round (`scene.mesh_flip_face`, tested). Delete and Flip share a row.
- Checked live: Play on a generated eight-frame bouncing MD3 cycles and loops; rectangle
  picking on the sphere. 225 tests.

### 2026-12-14: animation frames on show

- `Mesh.shown` and `scene.mesh_points`: the frame the renderers draw (both renderers changed by
  the lead, a few lines each; tested in the raytracer). `mesh_show_frame` is not an undo step.
- Shape tab, for a mesh with frames: Frame slider, Play (10 frames a second) and the frame's
  number and name, in place of the boolean rows (meshes take no part in booleans). Edit mode
  shows frame 0, the one it edits. 224 tests.

### 2026-12-14: Import in the window

- The Add tab has a Model file field and an Import button (OBJ or MD3 by ending), one undo step;
  `--import` uses the same routine. Checked live with an OpenArena flag base: imported, undone.

### 2026-12-14: mesh tool stress test (lanturn, trace26) and the bug it found

- `tests/mesh_fuzz_tests.odin`: 3,200 random tool steps (4 seeds x 5 shapes x 160) checking that
  corners name real points, faces have 3+ distinct points, no NaN, undo and redo restore the
  mesh exactly, OBJ round trips keep counts, and the raytracer takes every state.
- It found a real bug: deleting a face left its corners in the list and the clean-up counted
  them, so a dropped point could still be named by a stale corner. Fixed in `mesh_delete_face`
  (its corners go too) and `mesh_drop_unused` (counts face corners only), with a regression test.
- Lead change on merge: a failing case now fails the test (it only printed SKIP). 223 tests.

### 2026-12-14: Quake III models (MD3), and animation frames in meshes

- `Mesh` now keeps animation: `positions` is frame 0, `frames` holds the rest (each as long),
  plus frame names, a texture path per part (`group_images`) and tags (named attachment points
  per frame). Extrude, inset, split, join and point clean-up change every frame alike (tested).
  Shortcut: dragging points moves frame 0 only (noted in `edits.odin`).
- `src/meshio/md3.odin`: read and write MD3 from the published format description: all frames,
  tags, one part per surface with its shader path, texture positions, packed normals. Quake's
  Z-up becomes Y-up and its clockwise faces counter-clockwise. The reader is bounds-checked;
  damaged and over-limit files are refused with a message (tested by cutting a file at many
  lengths). The writer refuses what Quake III cannot load (over 4096 points or 8192 triangles
  in a part, 32 parts, 16 tags, 1024 frames, points past 511 units).
- Checked against two real OpenArena models (GPL, from Debian's openarena-088-data, kept in
  scratch only, not in the repo): both store their triangles clockwise, as the reader assumes,
  and render.
- `meshio.load_mesh` / `save_mesh` pick the format by file ending, so a scene can name an .md3,
  `--import` takes one (scaled 1/32: Quake units to metres), and an edited MD3 is saved as MD3.
- 221 tests.

### 2026-12-13: faster edge clicks, solid wire, 50k timing (knob's raster16); Smooth/Flat, Pick all

- Edge picking finds the nearest edge in one pass and names only the winner: 11 ms per click on
  a 51,200-triangle mesh at 960x540 (load 5.8), from growing with faces squared.
- The wire lies solid on its own faces (depth allowance 1e-4 -> 0.005) and stays hidden behind
  other surfaces; tested.
- Viewport with a 51,200-triangle smooth mesh at 960x540: 29 ms a frame, 28 of it filling
  (load 5.8-6.0).
- Lead: edit mode's Smooth / Flat set the shading of picked faces (one undo step); Pick all picks
  every point, edge (each shared edge once) or face. Checked live on the sphere: 288 faces picked,
  solid yellow wire. 218 tests.

### 2026-12-13: lamp shadows through the speed-up tree (lanturn, trace25)

- Lamp shadow rays tested every shape in turn; they now ask the scene's tree for the nearest hit
  and ignore it when it is the lamp itself. Red room, Normal, 640x360: lanturn 135 s -> 58 s
  (load 2-3); lead re-run 71 s at load 4-6 (181 s before). The lead's picture before and after
  is identical to the pixel.
- A mesh inside a boolean is now left out (not drawn uncut); meshes are not boolean operands.
- 216 tests.

### 2026-12-13: split edges, join points

- `mesh_split_edge` puts a point in the middle of an edge, in both faces that share it.
  `mesh_join_points` makes picked points one at their middle; faces that collapse go.
  `mesh_drop_unused` renumbers after join and delete so no stray points are left (seen live as a
  dot floating where a joined point had been). Tested.
- Edit mode: "Split edges" with edges picked, "Join points" with two or more points picked;
  one undo step each. Checked live on a box: split a top edge, joined two top corners.

### 2026-12-13: any plain shape can be edited

- `scene.mesh_from_shape`: box, sphere (24 x 12), cylinder and cone (24 sides, flat caps, smooth
  sides) and torus (24 x 12) as meshes of the same size and placement. Tested: each is closed,
  faces outwards (positive volume) and is within 7% of the true volume.
- Tab or "Edit shape" on such a shape turns it into that mesh (one undo step, via the node's kind)
  and opens edit mode. After an undo the mesh stays in the list unused; unused meshes are not saved.
- Checked live on the default sphere: point dragged out, face extruded, three undos back to the
  plain sphere, and edit mode closes itself when its node stops being a mesh.

### 2026-12-13: edit mode in the window (plan step 3)

- Tab or the Shape tab's "Edit shape" (on a mesh) opens edit mode; Tab, Esc or Done leaves it.
  Picking another node in the list leaves it too.
- Points / Edges / Faces tabs choose what a click picks (knob's pickers). Shift+click adds or
  removes; a click on nothing clears; a drag on a picked part moves its points on a plane
  through the grabbed point that faces the camera, one undo step per drag.
- Face tools: Extrude (out by half the face's average edge), Inset (a quarter of the way in),
  Delete faces. Each is one undo step for all picked faces.
- Overlay: knob's wire and point drawing, picked parts in the panel's yellow.
- `scene.mesh_element_points` / `mesh_element_count` (tested): what an element moves with, and
  dropping picks an undo made stale.
- Shortcut: edit mode uses the mesh node's own transform only (noted in `src/editmode.odin`).
- Edit mode's "Save as OBJ" writes `<node name>.obj` in the current folder, with the scene's
  two-press guard before replacing a file (checked live: warned, file unchanged; second press
  wrote it). It does not change which file the scene loads the mesh from.
- Esc no longer quits straight away in edit mode: it leaves edit mode first.
- Checked live in the hidden test session: pick, extrude, drag the new face up, undo twice back to
  the plain box, Esc out, Esc quits. Seen: the wire is drawn dashed where it lies on a surface
  (depth fighting), sent to knob.

### 2026-12-13: the viewport draws meshes (knob's raster15)

- Mesh nodes drawn with flat or smooth normals; their triangles count toward the budget and a
  mesh's version is part of the viewport's change check.
- Edit overlays: `draw_mesh_wire` (real face edges, not fan diagonals) and `draw_mesh_points`,
  depth-tested against the viewport. `mesh_edit_world_line` is public for highlights.
- Picking: `pick_mesh_face`, `pick_mesh_edge` (an edge is named by its first corner, shared
  edges by the earliest one), `pick_mesh_point`. They use the node's own transform only, not
  its parents'.
- Known: edge picking checks each edge against all earlier faces, so it grows with the square of
  the face count; sent back to knob. The every-example test's bad free is fixed. 212 tests.
- Lead merged before knob's report (commits complete); 50k-triangle timing still to come.

### 2026-12-13: meshes show in every scene; clicks reuse the render copy (lanturn, trace24)

- A mesh is drawn, shadowed and picked in scenes with booleans or groups (checked by picture:
  lamp example plus an imported OBJ). A mesh that is a child of a boolean is drawn as its own
  object, not cut; meshes stay out of boolean maths.
- `pick_part(s, ray, &renderer)`: when the window's render copy is current, a click uses its
  boolean picture and mesh trees and builds nothing. The lead merged this with the earlier
  picking code (plain meshes fall back to a per-click tree only when there is no current copy).
- Lead also added `mesh_inset_face` (with extrude: raised panels, windows) and checked the
  Add tab's Mesh box in a live window: added, undone, redone. 201 tests.

### 2026-12-13: groups take the fast path; no child is dropped (lanturn, trace23 items 4-5)

- The plain path now places shapes by their parents, so a group no longer sends the whole scene
  down the boolean path (the lead's shortcut is gone).
- A boolean or group keeps every child (the list was fixed at eight); tested with forty.
- Red room, Normal, 640x360: lanturn measured 180 s before, 135 s after at load 2. The lead's
  re-run took 181 s at load 13, so not comparable; the picture is unchanged.
- Picking: a plain mesh is hit through its own tree without building the render copy.
- Still open: a mesh does not show in a scene with a boolean (checked: lamp example plus an
  imported OBJ shows no mesh). 198 tests.

### 2026-12-13: first mesh tools, and edited meshes are saved

- **Tools (scene side only, no window controls yet):** `mesh_extrude_face` pushes a face out
  along its normal and walls the gap with quads; `mesh_delete_face` leaves a hole.
- **Undo for tools that change faces:** `mesh_edit_begin` takes a copy, the tool changes the mesh
  in place, `mesh_edit_commit` makes one undo step. That step keeps the whole mesh before and
  after (shortcut noted in `edits.odin`); moving points still keeps only the points.
- **Saving:** `meshio.save_scene_meshes` writes every changed or never-saved mesh before the
  scene file is written. A mesh with no file gets one beside the scene, e.g.
  `room-mesh2.obj`. `Mesh.saved` remembers which version is in the file. Points that no face
  uses are left out of the OBJ.
- **Add tab: "Mesh box"** adds an editable box mesh. Only the raytracer shows it until knob's
  viewport round lands. 196 tests.

### 2026-12-13: the raytracer draws meshes (lanturn's trace23)

- Ray-triangle hits with a speed-up tree per mesh, built once per mesh version and kept across
  render copies like the terrain tables. The ray is moved into the mesh's own space, so moving
  a mesh rebuilds nothing. Flat normals for flat faces, blended point normals for smooth ones;
  the hit carries the texture position. Shadows, glass, lamps and picking work.
- **Scale (lanturn, 640x360, one pass, load 3-4):** 1,000 triangles 227 ms; 50,000 triangles
  330 ms after a 30 ms build; 500,000 triangles 400 ms after a 0.5 s build, 96 MB.
- **Open, serious:** a mesh does not show at all in a scene that has a boolean (and now a
  group), because that path leaves meshes out. Lanturn's next item.
- **Picking:** the lead merged this with the earlier picking fix. The render copy is built per
  click only when the scene has a boolean or a mesh; with a big mesh that rebuilds its tree on
  every click (shortcut noted in `pick.odin`).
- Checked by picture: an imported smooth OBJ renders with shadows. 195 tests.

### 2026-12-13: the red room example, a zigzag pattern, groups in the raytracer

- **`examples/red-room.odinray`** (asked for by the user): curtain walls made of about a hundred
  upright cylinders of varying width in two reds, a zigzag floor, three armchairs, a floor lamp,
  a side table with a ringed lamp, a pale statue. 143 nodes. Generated by a script, then kept as
  a plain scene file.
- **Zigzag pattern:** chevron bands across x running along z, in the scene, the file format
  (`zigzag`), the panel's pattern list and both renderers.
- **Bug found by the example:** the raytracer ignored a group's position unless the scene also
  had a boolean, so grouped furniture piled up at the centre. A scene with a group now takes the
  boolean path, which places children properly. That path is slow here: about 180 s for the
  normal picture at 640x360 under load. Flattening groups in the fast path is lanturn's.
- **Bug still open:** a group or boolean keeps only a fixed number of children and silently
  drops the rest (34 grouped curtain folds drew as a handful). The example avoids it by leaving
  the folds ungrouped. Lanturn's to fix.
- 190 tests.

### 2026-12-13: picking a boolean by its real surface (lanturn's trace22, repaired by the lead)

- A click on a boolean is tested against the real result, so a click in a hole goes through it
  and the part returned is the one whose surface shows.
- **Repaired before merging:** as delivered, any scene with a boolean picked only booleans, so a
  plain shape could not be clicked, and every click built a render copy of the whole scene
  (terrain tables included). Now plain shapes are tested one by one as before, the render copy
  is built only when the scene has a boolean, and the nearer of the two hits wins. Test added.
- A rotated, unevenly scaled boolean renders and picks the same as the same shapes placed
  directly in the world.
- **Fine uses two lamp samples, not four:** lanturn measured every example at all three presets
  (640x360, load 3.7-5.9). Fine on the lamp example took 204 s for 2.6 times less noise than
  Normal's 35 s. Draft runs 1-3 s, Normal 13-45 s. 189 tests.

### 2026-12-13: mesh editing groundwork

- `scene.mesh_box` makes a box of six quads to start editing from.
- `scene.move_mesh_points` moves points with undo. A mesh undo step holds only the points it
  moved (their numbers, and where they were before and after), never a copy of the mesh; a drag
  folds into one step. The history now frees what its steps own.
- Not yet: any way to do this from the window. 184 tests.

### 2026-12-13: cut faces, faster cut pass, nested booleans in the viewport (knob's raster14)

- A face left by a Cut takes the first child's material and is lit with the cutter's normal
  flipped. Boolean ancestry is worked out once per node per frame; triangles are binned into
  32-pixel tiles. A cut inside a join draws correctly; the selection outline follows the result.
- **Cost (knob, load 3.2, 960x540 lamp example):** about 11 ms extra a frame, down from 26 ms;
  the 8 ms target was missed by a little. Accepted.
- The lead freed the new per-target cache in `target_destroy`. 183 tests.

### 2026-12-13: polygon meshes, step one: the mesh type and OBJ

- **`scene.Mesh`** (`src/scene/mesh.odin`): points; faces of three or more corners (a quad stays
  a quad, because editing works on faces); a texture position on every corner, not every point,
  so seams work and painting has somewhere to go; a group per face (an OBJ group, a Quake model
  surface); a smooth flag per face; a version number renderers can watch.
  `mesh_triangles` gives renderers a fan of triangles. A mesh refuses a face it cannot draw.
- **Meshes live in `Scene.meshes`**; a node's shape is `Mesh_Ref{mesh}`. The scene file writes
  `node "Name" mesh "file.obj"` and loading reads that file: heavy data stays in a side file, as
  the outline planned.
- **`src/meshio/obj.odin`:** reads and writes OBJ (points, texture positions, n-gons, groups,
  smoothing, negative indices). Normals and materials in the file are ignored.
- **`--import FILE.obj`** adds the mesh to the scene, standing on the ground.
- **Not yet:** neither renderer draws a mesh (the agents' next rounds); no editing; a mesh is
  only ever read, so nothing writes the side file back yet. 180 tests.
- A "bad free" warning in the every-example test is older than this change (knob to fix).

### 2026-12-13: sampler audit; click again to reach a part (lanturn's trace21 and the lead)

- **Audit (lanturn):** sphere and torus lamps, the sun, and white metal and glass under a white
  sky all match exact values in new tests. Nothing else had the lamp-area bug.
- **Sky light is dim on purpose:** `SKY_GAIN` is 0.22, so a white matte surface under a white
  sky returns 0.22, not 1. It is a look setting, not a slip; making it 1 would brighten every
  picture about 4.5 times. Left alone.
- **Box and cone lamps** sample only the faces that can see the point. The lead narrowed the
  cone shortcut: below the base but out to the side the slope is visible too, so the base-only
  path is used only inside the cone's slope carried on downwards.
- **Second click selects the part:** `trace.pick_part` also returns the leaf that was hit. A
  click without a drag on a boolean that is already selected selects the part under the
  pointer; another click goes back to the boolean. Dragging always moves the boolean.
- **Picking ignored a parent's position** (found live): a shape inside a moved boolean could
  not be clicked. `pick_part` now places shapes by their parents. Picking still tests each
  part as a solid, so a click in a hole selects the boolean through the cutter.
- 177 tests.

### 2026-12-13: the viewport shows real cuts and overlaps (knob's raster13)

- **Cut and Overlap are drawn for real:** for the pixels a Difference or Intersection covers, a
  ray is tested against the triangles of its children and the first point inside the result is
  drawn. Union is unchanged. At 640 wide or more this runs at half resolution.
- **Cost (knob, load 5.0, 960x540 lamp example):** 94 ms a frame against 68 ms before, so about
  26 ms extra where 6 ms was the budget. Accepted for now because a ghost told a beginner
  nothing; speed is knob's next item. The lead removed a needless 8 KB clear per pixel.
- **Known wrong:** the faces left by a cut take the cutter's colour and its outward lighting, so
  a hole in a dark sphere can look bright. Only a boolean's direct children count, so a boolean
  inside a boolean may draw wrongly.
- **Lamp tint** now matches the traced table within 3% (strength 0.07, falloff 0.55), and
  surfaces lit by a lamp get no flat ambient.
- **Text field:** tests for a full buffer, an empty submit and Esc. 171 tests.

### 2026-12-13: lamp brightness was wrong for boxes, cylinders and cones (trace20 and a fix)

- **The bug (old, found while reviewing trace20):** a lamp point is picked on one part of the
  shape (a face, the side, a cap) in proportion to area, so the chance of any point is one over
  the whole surface. The code used the area of the picked part instead, which made these lamps
  too dark by a different factor per part: straight under a cylinder lamp the floor was 6 times
  too dark. Sphere and torus lamps were right.
- **The fix:** `emitter_surface` returns the area of everything it can pick. A new test checks
  the floor under a cylinder, a box and a cone lamp against the exact value, within 7%.
  The lamp example is brighter around the lamp base; the other examples use sphere lamps.
- **Why it was missed:** the earlier lamp tests only compared "lit" with "dark". A test against
  an exact number is the kind that catches a wrong factor.
- **trace20 (lanturn):** a point above or below a cylinder lamp samples only the cap and the half
  of the side that face it. Lanturn measured 73% less noise on the lamp example's table for
  22-32% more time per pass (load 4.6), which missed the 10% time target but is still a good
  trade: the same noise would need about four times the passes. I removed its stratifying by
  pass number, which assumed exactly 64 passes and broke single-sample callers.
- **Also trace20:** `bvh = false` now also switches off the boolean tree (50 booleans: 16%
  faster with it, pixel-identical); a click on a shape inside a boolean selects the boolean.
  Its parts are still selectable from the list.

### 2026-12-13: sky undo, Take apart, hover hints

- **Sky edits are undo steps** (`scene.set_sky`; a slider drag is one step).
- **Take apart:** a selected boolean or group has a button beside Delete that frees its shapes
  where they are and removes the node, as one undo step (`scene.take_apart`, `scene.compose`).
- **Hover hints** on Join, Cut, Overlap, Take apart, Sun disc, Haze and Render quality. The
  window only redraws on change, so the main loop asks for one more frame when a hint is due.
  A hint now goes away when its control stops being drawn (found live: Take apart removes its
  own button).
- Still not undoable: renaming.

### 2026-12-13: rename, save as, and a first hands-on pass in a real window

- **Typing:** `platform.poll(w, typing)` collects typed text, Backspace, Enter and Esc while a text
  field has the keyboard; plain-key shortcuts (R, Esc to quit) are off then, Ctrl keys still work.
- **Name:** a field at the top of the Shape tab. Enter or a click elsewhere keeps the text, Esc
  puts the old name back. `scene.rename_node`; a rename is not an undo step yet.
- **Save as:** the Sky tab has a File field and a Save button; Ctrl+S saves to the same file.
  `.odinray` is added if missing. A file that exists and is not the one the scene came from is
  only replaced when asked twice (the button turns to "Replace file").
- **Hands-on testing:** the window was driven for real (clicks, drags, typing) in a hidden sway
  session with Xwayland and xdotool, so nothing touched the user's desktop. It found three bugs
  that pictures and unit tests had not:
  - The Shape tab's new rows fell off the bottom of the default 360-pixel-high window. Rows are
    now 19 pixels apart and the "With" label shares the list's row.
  - Cut removed the wrong shape when the other one came earlier in the scene. A boolean's first
    child in node order is the one cut, so `scene.combine` now places a copy of the cutter after
    the selected shape and removes the original, all in the one undo step.
  - A boolean made in the window lost its parts on save: the file needs a parent before its
    children and the writer dropped the link. `scene.without_removed` now writes parents first.
- **Second pass, all clean:** Look sliders, dragging a number, undo, Delete and its undo, list
  scroll and row click, F1, Sky sliders, switching quality while rendering, adding terrain, Esc.
  One fix: a drag on the F1 keys box no longer turns the camera.
- **Harness note:** in that hidden session the first pointer move lags; wait a second before the
  first click or it lands at the screen centre.
- 165 tests.

### 2026-12-13: booleans from the panel; one action can be several undo steps

- **Combine:** the Shape tab has "Combine with" (a list of the other free-standing objects) and
  Join, Cut, Overlap. `scene.combine` makes the boolean node where the selected object was and
  moves both inside it without moving them in the world. Ground planes, terrain and objects
  already inside a boolean are not offered.
- **Undo groups:** `Edit.with_prev` ties a step to the one before; `scene.one_action(h, from)`
  marks a run of steps. Combine and removing a boolean are each one undo.
- **A node's parent is now part of `Node_Values`,** so moving in or out of a boolean is undoable.
- **Removing a boolean removes its parts.** Before, the parts vanished from the picture but
  stayed in the list and came back as loose shapes on save.
- **Delete stays hide-until-save.** It is undoable and saving leaves the node out, which is all
  a user sees of deletion; real removal would only save memory.
- **Not done:** taking a boolean apart again (other than undo).

### 2026-12-13: quality presets; lamps tint the viewport; every example tested (trace19, tests2)

- **Quality presets (lanturn, wired in by the lead):** `trace.Quality` is Draft (half size, 16
  passes), Normal (full size, 64 passes, early stop) or Fine (128 passes, two lamp samples per
  hit; four until later the same day). The Sky tab has the switch; `--draft` and `--fine` pick one on the command line. Changing
  it throws the renderer away and makes a new one, so the picture starts again.
  Lamp example at 640x360, load about 2.5: Draft 0.8 s, Normal 12.5 s, Fine 47 s.
- **Changed:** `--draft` in the window used to sharpen to the full picture afterwards. It now
  stays a draft; choose Normal for the full picture.
- **Four lamp samples are not the default** (lanturn's trace18 offered that): 2.3 times slower per
  pass is too much on a weak computer. Bounced light also stays off by default.
- **Viewport (knob):** up to four glowing shapes tint nearby surfaces, so the lamp example reads
  as lamp-lit before raytracing. The tint is stronger than the raytraced result; to tune.
  A selected boolean is outlined around its result, with no seams between its children.
- **Tests (knob):** one test loads every file in `examples/`, draws it, traces two passes, saves
  and reloads it. 162 tests.

### 2026-12-13: patterns and lamps in boolean scenes; F1 help (trace17, ui6)

lanturn: `csg_hit` built its hit without pattern or local point, so any scene with a boolean
lost every pattern in the raytracer; direct lamp sampling also skipped boolean scenes. Both
fixed with tests. The lamp example is now lit by its lamp (sky and sun dimmed to about a third,
lamp emission times six, chosen by the lead by picture from lanturn's measured table).
knob: a progress bar, tooltips and a help panel in the kit. The lead wired the help panel to F1
(and `--keys` for screenshots).

Not done: tooltips and the progress bar are not used yet. Tooltips need the window to redraw
after the pointer has rested, and the window only redraws on change. The mouse still orbits
the camera through the help panel.

### 2026-12-13: cones (the lead's scene side, knob's viewport, lanturn's raytracer)

`scene.Cone{radius, height}` (base at -height/2, apex at +height/2), saved as
`cone radius R height H`, drawn in the viewport, raytraced with spans for booleans and area
sampling as a lamp, and added from a Cone button. Reviewed by picture: upright, tipped, glowing
and with a sphere cut out of it.

Found while testing: in the raytracer, a scene that contains any boolean loses all its
patterns (ground checker, stripes, noise); the viewport shows them. Older than the cone work
(the lamp example's noise table is plain for the same reason). With lanturn.

### 2026-12-13: early stop, progress, three new examples

lanturn's trace15: a render stops once the picture four passes earlier is the same on a sparse
grid (hills stops at 41 of 64 passes, 35% sooner; the lead found 311 of 230400 pixels more than
2 levels from the full render). `progress(r)` feeds a percentage in the status line.
knob's examples2: `hall` (checker floor, columns, glass and metal, low sun), `lamp` (a striped
boolean mug and a glowing lamp) and `islands` (three terrains over water). Reviewed by picture
and merged without changes. Trace times at 480x270 here: 10.9 s, 5.3 s, 9.0 s.

Not done: the lamp scene is lit mostly by the sky, not the lamp.

### 2026-12-13: short drafts; hazy scenes are fast again (lanturn's trace13 and trace14)

With refine on, every edit restarts at draft scale, the draft stops after `draft_passes` (4) and
stays on screen until the first full-size pass lands. lanturn's table at 640x360 under load 3.7:
hills finishes in 29.3 s plain, 29.7 s with a half-size draft; first complete draft at 0.15 s,
first complete full pass at 0.93 s (0.44 s plain). So the draft buys a picture a few tenths of
a second sooner, at about 1-2% of the total.

The lead's haze fix had pushed every hazy scene onto the recursive path; haze-free and hazy
hills now take the same time (22.0 s and 22.4 s, lanturn's measurement). A hazy test scene
renders pixel-identical before and after (checked by the lead).

knob's raster11 was taken only in part: the viewport triangle cache hashes terrain heights. Its
linear colour buffer for haze was declined (picture change, more memory, haze still 8 ms).
Viewport speed is parked until it can be measured on a quiet machine.

### 2026-12-13: the viewport keeps its triangles across camera moves (knob's raster10)

World triangles are cached under a signature of nodes, materials, lights and sky colours, so
orbiting skips tessellation; sky and haze run on three threads; `raster.draw_profile` reports
the phases. Four example pictures are byte-identical before and after.

Measured by the lead on hills at 640x360 over 50 camera moves, machine under load (3.7):
sky 5.7, tessellate 0.7, fill 15.0, haze 9.7, total 31 ms. The 16 ms target is not met; fill and
haze are the cost, and the numbers need a quiet machine to mean much.

Limits: the signature does not hash terrain heights (seed and roughness only), so a future
sculpting edit must bump it; scenes with metal are not cached; threads are created per frame.

### 2026-12-13: drafts are smooth and can sharpen; viewport terrain colours match (trace12, raster9)

lanturn: a draft resolves with bilinear filtering (7.3 ms a resolve at 640x360 against 6.5 ms
nearest, lanturn's measurement) and `make_renderer(..., refine = true)` follows a finished draft
with a fresh full-size render. `--draft` in the window refines; with `--shot` it stays a draft.
knob: terrain in the viewport takes a sky-tinted ambient, within about 10 levels of the trace at
five island pixels (knob's measurement). The lead also added "Own copy" on the Look tab.

Not done: after the first refinement an edit restarts at full size, not at draft, so `--draft`
only helps the first picture; upgrade when the window gets a draft switch. The refine path has
only been run by its test, not in the window. Hills in the viewport is still above 16 ms.

### 2026-12-13: draft rendering, a text field, a bounded terrain cache

lanturn's trace11: `make_renderer(..., scale = 1|2|4)` traces at a fraction of the size and
resolves by nearest pixel; the terrain block cache now counts users and drops unused entries.
The lead added `--draft` (scale 2): materials at 640x360 took 4.7 s instead of 17.3 s here.
knob's ui5: a text field (the caller passes typed bytes in; no SDL in the kit) and every widget
ignores input while a dropdown is open.

Not done: no key or button switches draft mode inside the window; the text field is not used
by the panel yet; the bright pixel on the hills rim was not addressed in this commit.

### 2026-12-13: clean terrain, cached block tables, a second block level (lanturn, reviewed by picture)

The specks on the hills came from the block skip measuring from the ray's start instead of its
current position; fixed, with a test that renders hills at 64x64 and counts isolated pixels
(22 before, 3 after at 640x360, the same 3 as with no skipping; lanturn's count). Block tables
are cached per terrain, so a camera move no longer rebuilds them, and a 64x64 level sits above
the 8x8 one (lanturn: 26.7 s to 21.6 s for hills at 640x360). The "bad free" warnings in the
terrain tests are gone.

Here hills took 25 s, on a machine busy with other builds and with haze now applied to the
whole picture, so it is not a like-for-like number.

Not done: the cache keeps one entry per distinct terrain until the renderer is destroyed, so it
will grow once terrain can be edited live. One bright pixel remains on the island rim.

### 2026-12-13: sun disc in the viewport; the raytracer's haze was missing on matte surfaces

knob's raster7: the viewport draws the sun disc where the raytracer does, a test checks the
viewport checker against the raytracer's pattern at three pixels, and haze uses a lookup table.
Hills is still 21 ms a frame at 640x360 (target of 16 ms missed; haze costs about 8 ms).

Comparing the two pictures showed the viewport was right and the raytracer wrong: the diffuse
branch of `trace_path` returned without haze, so haze only touched glass, metal and lamps. Fixed
by the lead with a test (`haze_fades_a_plain_diffuse_hit`). Hills renders hazier now.

### 2026-12-13: the renderer reads its look from the scene; faster terrain (lanturn, reviewed by picture)

The raytracer's snapshot now takes sun, glow, haze and patterns straight from the scene, so an
edit to any of them restarts the picture. `apply_look` in main and the two setter procedures are
deleted. Terrain rays skip 8x8 blocks of cells they pass above: hills at 640x360 went from about
40 s to 23 s here (lanturn measured 46.7 s to 24.1 s). The 128-byte leak in `build_csg_bvh` is
fixed. Sun glow now falls off within a few degrees of the disc instead of whitening the sky.

Not done: one block level only, rebuilt on every snapshot (about 1 ms at res 257). Several
heightfield tests hand the scene stack memory and print a "bad free" warning on destroy; the
tests pass, the warning is owed a fix.

### 2026-12-13: patterns, terrain colours and haze in the viewport (knob, reviewed by picture)

The viewport now shows what the raytracer shows: terrain is coloured grass, rock and snow per
vertex; checker, stripes and noise are worked out per pixel; haze fades far things to the horizon
colour using the depth buffer. Hills costs 21 ms a frame at 640x360, up from 13 ms (knob's
measurement); the other examples are unchanged.

The lead fixed one fault on review: the ground checker came out as noise because the pattern
position was blended straight across the screen. It is now divided by depth at each corner
(perspective-correct), and it follows the same corner swap as the colours.

Not done: the sun disc and glow are not drawn in the viewport. Far checker edges on the endless
ground are slightly ragged (f32 on a very large quad).

### 2026-12-13: atmosphere and patterns (lanturn's renderer side, the lead's scene side)

- trace8 (lanturn, reviewed): a sun disc with glow, a brighter horizon on the sun's side, distance
  haze toward the horizon colour, and per-material patterns (checker, stripes, noise, and terrain
  colouring by height and steepness), all off by default so old pictures are unchanged.
- Scene: `Sky` has `sun_disc`, `sun_glow`, `horizon_glow`, `haze`; `Material` has a `Pattern`.
  Files: `atmosphere sun 1 glow G horizon H haze D`, and after the materials
  `pattern M checker|stripes|noise color R G B scale S` or
  `pattern M terrain rock R G B snow R G B low L high H slope S`. Both lines are written only when
  used, and older builds skip them as unknown keywords.
- Shortcut: main hands these to the renderer once at start (`apply_look`), so they cannot be edited
  live yet. The renderer should read them from the scene in its snapshot. With lanturn.
- `examples/hills.odinray` is now a snow-capped island in water with haze. Tuning by eye: glow
  above about 0.3 whites out the whole sky when the camera faces the sun; `slope` is 1 minus the
  normal's upward part, so 0.2 means rock on anything steeper than about 37 degrees.
- Slow: that example takes about 40 s at 640x360 (10.3 s at 320x180), with or without atmosphere.
  The cost is the terrain walk at a low camera angle: a grazing ray crosses many cells. With lanturn.
- A 128-byte leak is reported from `build_csg_bvh` in one test. With lanturn.
- The viewport ignores patterns, haze and the sun disc.

### 2026-12-13: reflections in glass, any shape as a lamp (lanturn, reviewed by picture)

- Glass traces both its reflected and its refracted path, so it reflects the scene, not only sky.
- Boxes, cylinders and tori that glow are sampled directly by surface area, like the sphere lamp.
- One optional diffuse bounce (colour bleeding): `make_renderer(..., diffuse_bounce := false)`.
  Off by default: lanturn measured about double the time and far more noise at 64 passes
  (seed-to-seed difference 0.05 to 0.8 on the shapes example). Not offered in the window.
- Booleans under a rotated, non-uniformly scaled op node, and with a rotated child, are tested.
- `src/trace` passes `odin check -target:windows_amd64`; nobody has built or run it on Windows.
- Times here: materials 11.3 s, the odinray example 9.3 s (640x360, 64 passes, machine under load).

### 2026-12-13: the viewport hints at booleans and materials (knob, reviewed by picture)

- Parent transforms are composed, so children of a moved boolean are drawn where they are.
- A difference draws its first child solid and the rest as checkerboard ghosts over it; an
  intersection draws every child as a ghost. It is a hint, not a cut: press R for the real shape.
- Emissive materials draw unshaded at full brightness, transmissive ones as a see-through
  checkerboard, metal with a highlight band. Selecting an op outlines all its children.
- knob's times at 640x360: 4 to 12 ms across the examples (hills slowest).

### 2026-12-13: tabs and a material editor in the panel

- ui3 (knob, reviewed from the branch): `slider`, `swatch`, `color_field` (linear values, shown
  through the sRGB curve) and `tabs`, in `src/ui/fields.odin`.
- The panel's lower half has three tabs: Shape (position, scale, turn, tilt, delete), Look (colour,
  roughness, metal, glass, glow) and Add. Glow sets emission to colour times the slider; turning
  Glass up gives the material an ior of 1.5 if it had none.
- Material edits are undo steps since `scene.set_material` (one slider drag, one step). Shapes sharing a material
  still change together; a "make unique" button is owed.
- `--panel --tab1` / `--tab2` picture the other tabs headlessly.

### 2026-12-13: clean lamps and glass (lanturn, reviewed by picture)

- Lamps are sampled by solid angle (a cone that always hits the sphere), so nothing blows up near
  the lamp and no clamp is needed; lanturn counted 41 outlier pixels around the lamp before, 0 after.
- Glass splits reflection and refraction by Fresnel on every hit instead of choosing one at random.
  Its reflected part sees only the sky, not other objects. Shadow rays pass through glass, tinted.
- A diffuse hit ends its path after sampling sun, sky and lamps: there is no diffuse-to-diffuse
  colour bleeding. That is a choice for speed and clean pictures; revisit if scenes look flat.
- Eight or more boolean roots get a BVH: lanturn measured 200 bowls at 48 s before and 11.7 s after.
- Times here are about as before (5.5 to 13.4 s for the examples at 640x360, 64 passes); the
  materials example is slower (8.7 s to 9.9 s) because lamp and glass now do more work.

### 2026-12-13: booleans, terrain and lamps in the raytracer (lanturn, reviewed by picture)

- Booleans: a node whose kind is a `CSG_Op` combines the nodes that name it as `parent`, in scene
  order (difference: the first minus the rest); ops nest; the op's transform applies to its
  children. Evaluated on spans (`src/trace/csg.odin`): half-open, shared faces to the left operand,
  a cut face takes the subtracted child's material with its normal flipped. Planes are half-spaces.
  `examples/booleans.odinray`: a bowl, a rounded cube, a pipe.
- The interim version cast no shadows and took 16.9 s for that scene; the merged one shadows
  correctly and takes 9.3 s (measured here, 640x360, 64 passes). Each CSG root has a box test but
  roots are not in the BVH yet, so many boolean objects will be slow.
- Terrain: a 2D walk over the grid cells along the ray, two triangles per cell, normals matching
  the viewport's. `examples/hills.odinray` takes 13.2 s.
- Lamps: each diffuse hit also samples one emissive sphere directly. The ground near the lamp in
  the materials example is lit now, with bright speckles close to it at 64 passes.
- Not done: booleans in the viewport (it draws the children whole), in the panel, or with terrain
  as an operand; emitters other than spheres are only found by chance bounces.

### 2026-12-13: materials (lanturn, reviewed by picture; its report had not arrived)

- The renderer is a small path tracer: diffuse bounces, metal blurred by roughness, glass with
  Fresnel (ior and transmission), emission, the sky as a light instead of a fixed ambient term,
  and a soft sun. `make_renderer(w, h, coarse, bvh, max_passes, seed)`.
- `examples/materials.odinray` shows matte, mirror, brass, glass and a lamp.
- Cost, measured by me at 640x360 and 64 passes: the one-sphere scene 2.9 s to 5.9 s, the shapes
  example 6.5 s to 9.4 s. Bounces are the price; the first rough picture is as fast as before.
- Weak spots seen: a small lamp barely lights the ground around it (it is only found by chance
  bounces) and the view through glass is grainy at 64 passes.
- `tests/ref/shapes-traced.png` was replaced after looking at the new picture.

### 2026-12-13: terrain, first half

- `src/terrain` (knob): `generate(res, seed, roughness)` gives res*res heights in 0..1 from layered
  value noise, the same on every machine for a seed. knob measured 7 ms at 129, 28 ms at 257 and
  111 ms at 513.
- The viewport tessellates `scene.Heightfield` with smooth normals, sampling every Nth point so a
  terrain never exceeds about 15000 triangles (knob: 16 ms for a 257 terrain at 640x360).
- `scene.Heightfield` carries `seed` and `roughness`; the scene owns and frees its samples, and the
  saved copy clones them. Scene files say `terrain res N seed S roughness R size X Y Z` and the
  heights are made again on load (res capped at 1025). `examples/hills.odinray`; a Terrain button.
- Bug found on the way: `n.kind.(Shape).(Heightfield)` with `ok` still crashes when the node is a
  group, because only the last assertion is the checked one. Use `scene.as_heightfield`, or two steps.
- Follow-up (terrain2, knob): quintic-smoothed noise in 5 octaves and a round island falloff; the
  99th percentile slope between samples fell from 0.149 to 0.023 (res 257, roughness 0.5).
  Triangles with all three heights at 0 are not drawn. A flat terrain is pixel-identical to the plane.
  The pale colour was correct: 0.47 linear is about 0.71 on screen.
- The raytracer draws terrain since trace5 (below).

### 2026-12-13: Turn and Tilt

- Two drag fields rotate the selection about the world's upright axis (Turn) and the world's X
  axis (Tilt). Each drag multiplies a small rotation onto the node's quaternion; the numbers shown
  come from Euler angles and can jump near straight-up, but the shape does not.
- Not checked by hand. No field for the third axis and no rotate handle in the viewport.

### 2026-12-13: example models; smooth shading in the viewport

- `examples/tinydaw.odinray` and `examples/pingpong.odinray` (knob), `examples/odinray.odinray`
  (lanturn). The agents cannot see pictures and frame by bounding box, so the lead rendered each
  one; both of knob's needed their cameras raised and pulled back.
- raster4 (knob, reviewed): curved surfaces (sphere, cylinder side, torus) are shaded at their
  vertices and interpolated; flat faces keep one shade per face and are pixel-identical to before.
  Back faces of closed shapes are culled before clipping (knob: 1454 triangles submitted, 674 drawn
  for the shapes example; 50 shapes 13.8 to 11.9 ms, 500 shapes 111 to 85 ms at 640x360; fill is
  about two thirds of the time). Its first version shaded every box face alike; sent back once.
- `tests/ref/shapes-viewport.png` was replaced after looking at the new picture.

### 2026-12-13: cylinder, torus and the BVH (lanturn, reviewed)

- Cylinder (side and caps) and torus hits and spans. The torus solves its quartic in f64 with two
  Newton steps per root: in f32 the roots were off by up to 0.018, which put hit points inside the
  tube and speckled the surface with self-shadow. A torus span can be two pieces (`Torus_Span`).
- BVH: a flat node array over the bounded shapes, built on the calling thread when the render copy
  is made, only for 4 or more bounded shapes; planes stay in a short list. Traversal uses an
  explicit stack. lanturn measured the build at 0.8 ms for 1000 spheres and 21 ms for 20000, and
  2.3 passes a second at 640x360 with 1000 spheres against 0.1 without (not re-measured by me).
- A render with and without the BVH is identical for 200 random spheres (test).
- Shadow and bounce offsets scale with the hit point's distance from the origin (`surface_offset`).
- Cost: the one-sphere scene takes about 12% more CPU than before (7.6 s to 8.5 s of CPU for 64
  passes at 640x360, old and new binaries run in alternation). The five-way shape dispatch is the
  suspect. Sent back as a lower priority.
- `tests/ref/shapes-traced.png` is the raytraced reference for the shapes example (160x90).

### 2026-12-13: saving from the window

- Ctrl+S writes the scene to the path it was opened from, or `untitled.odinray`. The status line
  says "saved NAME" (or "COULD NOT SAVE") for three seconds.
- `scene.without_removed` builds the copy that is saved: hidden (removed) nodes are left out and
  ids and parents renumbered, so the hide-instead-of-delete shortcut never reaches a file.
- The panel has a Scale field: one number that multiplies all three axes.
- Not checked: Ctrl+S itself has not been pressed by anyone; the copy and the writer are tested.
- Missing: no "save as", no warning before quitting with unsaved changes, no rotation field.

### 2026-12-13: the panel

- `draw_panel` in main: node list, X/Y/Z fields for the selection, Delete, and four Add buttons.
  It is drawn on the `screen` copy every presented frame; any pointer movement presents a frame.
- The pointer over the panel (x < PANEL_W) never picks, orbits or zooms; a drag that starts on the
  panel stays the panel's.
- `scene.add_node_step` and `scene.remove_node`: both are undo steps. Shortcut: a removed node is
  only hidden (ids stay array positions), so removed nodes are still written to scene files as
  hidden nodes. Real deletion is owed before the window can save.
- Each added shape gets a new material from a five-colour palette.
- Kit follow-up (ui2, knob): lists take the caller's scroll offset; text is clipped in one call
  (`draw_text_clipped`); `drag_number` changes a value by dragging sideways. X/Y/Z use it, and one
  drag of a field is one undo step.
- `--shot X.png --panel` draws the panel into a headless picture, for checking the layout.

### 2026-12-13: interface kit (knob, reviewed)

- `src/ui/kit.odin`: immediate-mode widgets drawn straight into the framebuffer: `panel`, `label`,
  `button`, `toggle`, `list`, `number_field`, with one `COLORS` table. The caller fills a `Pointer`
  each frame; `Context.over` says the pointer is on the interface (so main must not orbit or pick)
  and `Context.changed` asks for a redraw. `ui` still imports nothing from the project or SDL.
- Limits: one scroll offset shared by all lists; text is drawn a glyph at a time through a scratch
  cell (slow, fine for a panel); no keyboard, no text input. Nothing in the window uses it yet.
- Known flaky test: `a_moved_camera_restarts_the_render` failed once in seven runs (it expects zero
  passes right after a restart, and a 64x64 pass can finish inside the same `step`). With lanturn.

### 2026-12-12: reference pictures

- `tests/reference_tests.odin` draws `examples/shapes.odinray` in the viewport at 320x180 and
  compares it with `tests/ref/shapes-viewport.png`: at most 0.2% of pixels may differ by more than
  2 per channel. Checked that it fails when a sphere's radius changes (1512 pixels).
- When a picture changes on purpose, look at it and regenerate the file (the command is at the top
  of the test file).

### 2026-12-12: every shape in the viewport (knob, reviewed)

- Box, cylinder (24 sides, caps) and torus (24x12) are tessellated like the sphere. Against the
  raytracer a box differs only within 2 pixels of its outline (knob's count: 110 pixels at 320x180).
- knob measured 9 to 13 ms a frame for 50 mixed shapes at 640x360; triangle fill dominates.
- Follow-up (raster3): normals respect non-uniform scale; the triangle buffer lives in `Target` and
  grows to fit; `raster.draw(t, s, selected)` outlines the selected node from a per-pixel id buffer
  (knob: about 2 ms extra at 640x360); the ground is drawn 100000 wide, which removed the horizon step.

### 2026-12-12: select and move in the window

- A press on a shape selects it (`trace.pick`, the raytracer's own hit code, planes excluded) and
  starts a move; a press anywhere else orbits as before. The grabbed point stays under the pointer,
  sliding on the horizontal plane at the height it was grabbed (`scene.ray_at_height`).
- One drag is one undo step. Ctrl+Z, Ctrl+Y / Ctrl+Shift+Z. Moving while rendering restarts the render.
- Mouse events are converted to framebuffer pixels in `platform.poll`, so orbit speed no longer
  depends on the window's size.
- Not checked: nobody has dragged anything by hand yet. Tests cover picking, the drag plane and undo.
- Missing: no way to move up and down, rotate or scale; the marker is a square at the node's centre.

### 2026-12-12: scene files (knob, reviewed)

- `src/scenefile`: `write`, `read`, `save`, `load`. Plain text, one thing per line, first line
  `odinray scene 1`. Indented lines belong to the node above. Blank lines and `#` lines are ignored.
- An unknown keyword or node kind is skipped and counted (so a newer file still opens); a known
  line with a bad number, a wrong sub-keyword or extra fields is an error naming its line.
  Sizes must be positive, scale non-zero, rotation and light direction non-zero (stored normalised).
- Floats are written in the shortest form that reads back exactly. `read` fills a temporary scene
  and only replaces yours when the whole file is good.
- The caller owns the message `read` returns. Heightfield and Mesh_Ref nodes are not written yet.
- `odinray SCENE` opens a file; `--save SCENE` writes one and exits.
- Shape lines carry their keywords: `sphere radius 1`, `box size 1 2 3`,
  `cylinder radius 1 height 2`, `torus major 2 minor 0.5`. `examples/shapes.odinray` has one of each.

### 2026-12-12: edits with undo

- `src/scene/edits.odin`: `set_node` changes a node's transform, kind, material or hidden flag and
  records one `Edit` (the node's values before and after). `undo` and `redo` walk the `History`.
- While dragging, edits to the same node fold into the last step, so one drag is one undo.
- Setting the values a node already has is not an edit and does not restart the render.
- Not covered yet: renaming, adding, deleting or re-parenting a node. Node ids are positions in
  the array until deletion exists. Nothing in the window uses this yet.

### 2026-12-12: the raytracer renders (lanturn, reviewed)

- `trace.step` never traces on the calling thread. On a restart it makes a read-only copy of the
  scene (`Snapshot`: flattened shapes, sun, sky, camera) and hands one task per worker to a
  `thread.Pool` of cores minus one. Workers pull 32x32 tiles from an atomic counter and stop at the
  next tile or row when the edit count has moved on.
- A pass is written into `partial` (a copy of the finished picture plus this pass) and published
  by swapping buffers when its last tile is done, so `resolve` only ever shows whole passes.
- Old copies and pass jobs are reference-counted and freed by `step` once their last worker has
  left; one copy is kept as a spare so dragging does not allocate.
- Random numbers are seeded from (pass, pixel), so the picture is the same whatever order the
  workers run in: two 640x360 renders gave the same file.
- Hits: sphere and plane, with position, rotation and scale. One sun with a shadow ray offset by
  `0.0005 * (1 + t)`, Lambert shading, and the sky colour along the normal times 0.22 as ambient.
- Reported by lanturn at 640x360 on 4 cores: first coarse picture 0.04 to 0.05 s, full size 0.16
  to 0.20 s, then 20 to 24 passes a second; `step` about 0.001 ms, 1.3 ms at worst.
  Measured by the lead: `--shot --trace` (64 passes) takes 2.5 s.
- The rough first looks (blocks of 5, 4 and 2 pixels at 640x360) are for display only: each
  replaces the picture, traces one ray per block, and is thrown away when the first full pass
  lands. `passes` is what `resolve` divides by; `full_samples` counts toward the 64-pass limit.
- Box hits (slab test in the node's own space), and every shape can report the span where a ray
  is inside it (`span_sphere`, `span_box`; `span_plane` is a half-space). Hits are thin wrappers
  over spans. Booleans will combine spans; nothing combines them yet.
- Proposed tie rule for booleans (lanturn): spans are half-open `[t0, t1)`; a shared boundary
  belongs to the left operand for union and intersection, and to the subtracted one for difference.

### 2026-12-12: the viewport draws (knob, reviewed)

- `raster.draw` tessellates Sphere (24x16) and Plane (a 1000-unit quad) nodes each frame, clips
  triangles at the near plane, and fills them by scanline with a depth buffer of 1 / view distance (linear on screen, larger is nearer).
  Flat shading: the first light plus 0.16 ambient. Triangles facing away are skipped, except the ground, which shows from both sides.
- The sky is sampled every fourth column through a lookup table and kept in `Target.sky`; it is
  reused while the camera and sky are unchanged (for when objects move but the camera doesn't).
- Reported by knob, one thread, 640x360, camera moving every frame: 5.2 to 7.0 ms a frame.
  Not re-measured by the lead.
- Known limits: the sRGB and sky tables are package globals built on first use, so `draw` is not
  yet safe to call from two threads; a scene with more than 4096 triangles is cut short.

### 2026-12-12: status line

- `src/ui/text.odin`: a 5x7 font drawn for this project (95 glyphs as a constant table), `draw_text`,
  `text_width`, `fill_rect`, all clipped to the buffer. It imports nothing.
- `main` draws the status on a copy of the picture (`screen`), so F12 saves the picture without it.
- The window redraws only when the scene or the status changed, and rests 8 ms otherwise.

### 2026-12-12: the skeleton

- Version pin, build script, licence, the package layout, the scene types from the outline, an
  orbit camera, an SDL3 window showing a streaming-texture framebuffer at 640x360 scaled 2x,
  F12 to PNG, `--shot`, and five self-tests.
- The viewport (`raster.draw`) and the raytracer (`trace.step`) started as stubs that painted the
  sky. Their signatures are the contract `main` is written against.
- **Odin gotcha:** `image.pixels_to_image` in this release doesn't compile (a mismatch inside
  `core:image`). `save_png` in `main.odin` fills an `image.Image` by hand instead.
