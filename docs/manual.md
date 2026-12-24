# odinray manual

odinray is a small 3D modeler with a raytracer. You build a scene from simple shapes, paint and
pose models, and it renders a picture of it that gets sharper the longer you leave it. It can
also turn a scene into a level for Quake, Quake II, Quake III Arena, OpenArena, Unreal Tournament
(UT99) or UT2004.

## Getting started

A splash shows for a moment when odinray starts; a click or Esc skips it. Then the window opens
on the first scene: a sphere on the ground under a sun. Drag to look around it, and press R to
see it raytraced with its shadow. The render starts rough and sharpens over a few seconds, and
starts again whenever you move the camera. Until it is finished, its grain is smoothed out of what
you see (up to 1.4 million pixels, and not in the cartoon look); the finished picture is untouched.

## The window

- **Title bar** (top): odinray's name, the scene's name (a `*` after it means unsaved changes),
  the **File** menu, **Undo** and **Redo**, and on the right **Game!** (see **Seeing it as the
  game does** under Level), **Render!** (the same as R; it reads **Back** while the render shows)
  and **Keys** (the same as F1). In the middle it counts the scene's **Triangles** and the
  selected thing's; type a number in **Budget** and the count turns yellow when the scene goes over
  it (blank or `off` turns the budget off; it is saved with the scene).
- **Tool row** across the top. Choose Add, Shape, Surface, Rig, Light, Render or Level.
  While editing a shape, only Shape is available.
- **Drawer** on the right. Shape and Surface ask you to click a thing first when nothing is selected. Click the
  tool that is already on to fold the drawer away for a bigger picture; click any tool to open
  it again on that tool. Editing a shape's points, and anything else that needs the drawer,
  opens it.
- **Things shelf** (left): everything in the scene, each with a little picture (shapes
  in their own colour); click one to select it, and use the mouse wheel when the list is long. The `<`
  button folds the shelf away for a bigger picture, and `>` brings it back. The shelf is a tree:
  what a group or boolean holds sits indented under it, and the arrow at a row's left folds it
  away or opens it. A small filled square marks a model that has animation, a hollow one a
  **Reference** guide. **Find** shows the things whose name holds what you type, under their
  parents. A long name keeps its beginning and end. Rest the pointer on it to read the whole name below.
  **Tree** on its title line shows more: see [The Things tree](#the-things-tree). Right-click a thing
  for its menu; **Edit** there opens the tool for it: Edit shape for a shape or model, Sculpt for a
  terrain, Rig for a model with bones, Light > Lamps for a lamp, and Level > Things for player starts,
  items, jump pads and teleporters.

  **Actions** opens the selection menu. **View** can focus the selection, snap moves,
  add to a selection on the shelf or in Edit shape, or lock the next edit drags to an axis.
  Click a choice again to turn it off, or use **Reset controls**. **Help** shows a hint
  for this tool and the key list. **Settings** opens the same page as File > Settings.

  Right-click a thing on the shelf for its menu; it acts on that thing, or on all of a Ctrl+click
  selection when you right-click one of them. Each item shows its key, and items that do not
  apply are grey. Esc or a click outside closes the menu.

  | Item | Key | Does |
  | --- | --- | --- |
  | Rename | F2 | turns the thing's name into a box to type in: Enter keeps the new name, Esc puts the old one back |
  | Look at | F | turns the camera onto it |
  | Cut | Ctrl+X | copies it and removes it |
  | Copy | Ctrl+C | copies it, with everything inside it; a model's copy gets a mesh of its own, so the two edit apart |
  | Paste | Ctrl+V | puts in a fresh copy of what was cut or copied: a cut thing where it was, a copied one a little aside so both show. Right-click a group to paste into it; right-click empty shelf space to paste on its own |
  | Duplicate | | copies it, set a little to the side so both show, in the same group |
  | Group / Ungroup | | puts two or more things in a group, or takes a group apart |
  | Delete | Delete | removes it |

  Each is one step for Ctrl+Z. The keys act on the selection whenever you are not typing in a box
  or editing a shape's points. A jump pad or teleporter copied, cut or deleted takes its arrival
  along.
- **Shortcuts** at the foot of the right panel include shapes in Add, material stamps and paint
  colours in Surface, and render quality in Render. They show while the tray is open. On a short screen, hover a material chip for its name.
- **Tray** at the bottom holds the helper, a little lamp whose speech
  bubble says what you can do next and what just happened: how far a render has got, where a
  file was saved, or what went wrong. The `v` button at its right end folds it to a thin strip,
  and `^` on the strip brings it back. Hints still show on that strip.
- **Log** beside the helper opens the last eight notices in place of the helper. Use **Older**
  and **Newer** to move through them, including the last hover hint at the newest end. The
  page buttons show the rest of a long message. **Done** brings the helper back.
- The picture grows into the room a folded panel leaves. odinray remembers which panels were
  folded and starts that way next time.
- Rest the pointer on a button to read its hint at the bottom of the window.
- Every slider's number is a box too: click it, type a value and press Enter (Esc keeps the old one).
  A colour's swatch opens a picker: drag in the square or the rainbow, or click a ready colour.

The pointer changes with what it is over: an arrow over the panels, a crosshair over the view, an
open hand over a shape you can pick up, a closed hand while you drag the view, a shape or a
point, an I-beam over a box you can type in, and an hourglass when a render or a level export
has been running for more than two seconds.

## Keys and mouse

F1, or **Keys** in the title bar, shows a shorter list of these keys over the picture.

| Do this | To |
| --- | --- |
| Drag on empty space | turn the camera around the scene |
| Mouse wheel | move the camera in or out |
| Click a shape | select it: a thick yellow halo and a name tag mark it. Before you click, a thin white ring shows what the click would pick. A press that wobbles less than a few pixels is a click and moves nothing |
| Drag a shape | slide it across the ground, at the height you grabbed it |
| Right-drag anywhere in the view | turn the camera around the scene, also over a shape or in Edit mode, Sculpt, Paint, Rig, Library or Build |
| Shift+drag a shape | lift or lower it, straight up and down |
| Middle-drag a shape | slide it along one floor line (X or Z, whichever you move along first) |
| Hold Ctrl while dragging | snap the move to tidy steps |
| Type a number while dragging | move exactly that far; let go to keep it |
| Click the ground or sky | select nothing |
| R | switch between the fast view and the raytraced picture; back from Game! |
| F | turn the camera onto the selection (in edit mode, onto the picked parts) |
| Delete | remove the selection, as the drawer's **Delete** does (Ctrl+Z brings it back). Not while you are typing in a field |
| F2 | rename the selection on the Things shelf |
| Ctrl+X, Ctrl+C, Ctrl+V | cut, copy and paste the selection (see the shelf's menu above) |
| Tab | edit the selected shape's points, edges and faces; Tab again when done |
| Ctrl+Z / Ctrl+Y (or Ctrl+Shift+Z) | undo / redo |
| Ctrl+N, Ctrl+O, Ctrl+S, Ctrl+Shift+S | new scene, open, save, save as |
| F12 | save what you see as `odinray-001.png`, `-002` and so on (the next number not taken), beside the scene file or in the **Pictures** folder (see **Export folders**); a render is saved at its full size (Render > **Size**) |
| F3 | show or hide how long the picture takes (see **Speed** under Settings) |
| F1 | show or hide the list of keys |
| Esc | close an open list or menu; leave edit mode; back from Game! (or stop its compile); otherwise close the keys list or deselect |
| Ctrl+Q | quit (as the window's close button) |

Edit mode adds its own keys; they are listed under **Editing a shape** below.

Closing the window or pressing Ctrl+Q with unsaved changes asks first: **Save**, **Don't save** or
**Cancel**. Turning the camera does not count as a change.

## File menu

**New** (Ctrl+N), **Open...** (Ctrl+O), **Save** (Ctrl+S), **Save as...** (Ctrl+Shift+S),
**Import...**, **Export** and **Settings...**. Open, Save as and Import use your system's file
windows. Save writes to the file you opened, or asks for a name the first time. New and Open ask
first when there are unsaved changes. Esc or a click outside closes the menu.

### If something goes wrong

- **Autosave**: while a scene has unsaved changes, odinray keeps a copy of it, made every 5 minutes
  (Settings: every 1, 5 or 10 minutes, or off). The copy is beside your scene as
  `<name>.autosave.odinray`, or in odinray's own folder for a scene with no file yet. Your scene's
  own file is not touched, and the copy goes when you save, choose **Don't save** or close.
- **After a crash** or a power cut, the next start offers the copy: **Bring it back** opens it as
  unsaved work on your scene, so save it to keep it; **Delete it** lets it go; **Not now** asks
  again next time.
- **A damaged scene file** opens with everything that can still be read. The status line names what
  could not be, by its line in the file (the terminal gets the whole list). Saving over such a file asks
  first; use **Save as...** to keep both. `--shot`, `--level` and `--save` stop at a damaged file
  instead.
- Scenes saved by an older odinray open in a newer one. One from a newer odinray may be refused,
  with a message that says so.

**Export** opens a second menu beside it:

| Row | Writes |
|-----|--------|
| Model as OBJ | the selected model or plain shape as `<name>.obj` (as Save OBJ in edit mode) |
| Model as glTF | the same as `<name>.glb`, with the thing's colour, metal and roughness |
| Player | the selected rigged model as a Quake III or OpenArena player, as **Export player** in Rig |
| Picture | what the picture shows, as F12 does |
| Level | the level for the Level drawer's game, as **Export level** does |

A row that can't apply to what is selected is greyed (a lamp is no model; a model with no waist
and head bones is no player). Replacing a model file that is already there takes a second pick;
the status line says where each file went.

### Settings

**Settings...** opens a page over the picture with all of the program's own settings. They are
remembered between sessions on this computer, not in the scene. What belongs to the scene, such as
its exposure or which game it is for, stays in the drawers.

Type in **Search** to find a setting by its name or by what it is for; the list beside it shows one
group. **Default** at the end of a row puts that setting back as it was at first; it can be pressed
only when the setting has been changed.

- **Display and render**: the panels' **Look** (Pop by default, Plotter, Comet or Picnic), and the
  **Render quality** and **Render size**, which are also in the Render drawer.
- **View and controls**: whether the **Tool drawer**, the **Tray** and the **Things shelf** show,
  the [Things tree](#the-things-tree), and the interface's **Sounds**.
- **Files and export folders**: the **Pictures folder** and the **odinray folder**, see below.
- **Library folders**: up to four folders for the [Library](#library), besides the odinray folder.
- **Games and compilers**: the Level drawer's **Game folder**, the **Game engine** that Play starts, a
  folder for each game whose files the [Library](#from-a-game) shows (**Use it** takes the one odinray
  found), and whether the level compilers were found.
- **Autosave**: a copy of unsaved work every 1, 5 or 10 minutes, or off; see **If something goes
  wrong** above.
- **Speed**: the **Speed box** (or F3) shows how long the last picture took, in milliseconds: the sky,
  preparing the triangles, copying their pictures, filling them, shapes cut by others, haze, and
  marks such as the outline; how many triangles were drawn of all there are; the memory the pictures
  take; and the time for the panels and the window. A lower number is faster.

### Export folders

Exports go beside the scene file unless you choose folders for them. Under **Export level**,
**Export player**, **Save OBJ** and **Save picture** a line says where the file goes (`To: beside the scene`, or
the folder; rest the pointer on it for the whole path). Click it, or File > Settings..., for the two
folders, each with **Choose...** and **Default**, which goes back to beside the scene file:

- **Pictures**: where F12 saves pictures.
- **odinray folder**: everything else, sorted inside it. Levels go in `Games/<game>/Maps` and
  player models in `Games/<game>/Models` (`Games/Quake III Arena/Maps`, for example), and OBJ
  files in `Models`. odinray makes these folders the first time it writes into them.

Both are remembered between sessions on this computer, not
in the scene. If a chosen folder is gone, the export stops and says so rather than writing
somewhere else. An export still only replaces files odinray made, in whichever folder it
writes. Play finds the level where it was written, and the command line still takes its own
output path.

## Add

The **Sphere**, **Box**, **Tube**, **Ring**, **Cone**, **Mesh** and **Hills** stamps in the right panel
add that shape where the camera is looking: a ball, a box, a cylinder, a torus, a cone, a box of
faces you can edit point by point, or a landscape of hills you can sculpt.

The drawer has:

- **Import...**: bring in a model or a level. See **Importing** below.
- **Import whole player**: shown when the file chosen last is a Quake III player's lower.md3,
  upper.md3 or head.md3: brings in all three joined, so playing the legs carries the body and
  head. Choosing one of those files in Import... already does this.
- **Lamp**: a light two units above where the camera is looking, shown in the view as a wire bulb
  in its colour. It lights the render with soft shadows and the view too, and becomes a light in
  exported levels. Click the bulb to select it and drag to move it; set its light in Light > Lamps.
- **Lathe...**: draw half an outline and spin it round into a model. The drawer becomes a pad, a
  flat side view with the spin axis as a dotted line down its left edge. **Vase**, **Goblet** and
  **Pawn** start you off; click the pad to add a point at the end of the outline, drag a point to
  move it (dropped by the axis, it sits on it), and **Remove** (or Backspace) takes the picked
  point out. The picture shows the spun shape as an orange wire where it will land; pick how
  many sides it has. **Done** (or Enter) makes it an editable mesh, closed at both ends, as one
  undo step; **Cancel** or Esc leaves without making anything.
- **Build...**: copies, smooth shapes, pipes, springs and stairs. See [Build](#build).
- **Library...**: your folders of models, materials, pictures and scenes. See [Library](#library).

Player starts, game items, the level room, jump pads and teleporters are in the **Level** drawer.

## The Things tree

**Tree** at the top of the Things shelf (also in **File > Settings...**, and remembered) lists what
things look like as well. Open a shape or model with the arrow at its left: under it are its material,
the pictures on it, and in an imported level the game's shaders with the picture each shows. Find
still looks for things only.

- Two small linked squares mark a material or picture that is on several things. Each has its own row
  for it, but it is the same one: change it and all of them change.
- Click a row to select its thing and open the material or picture in the Surface drawer. Right-click
  it for **Edit**: a material opens in Surface > Material, a picture in **Edit flat**. A picture from a
  file is copied first, so the file stays as it is.
- Drag a material or picture row onto another thing's row, or onto a thing in the view, to put it on
  that too. An orange edge shows which row would take it, and in the view a white ring and
  its name. Groups, lamps and markers take none.
- A material put on another thing is the same one on both. A picture goes on that thing alone: when
  its material is on other things too, it gets its own copy.
- **Not used**, at the end, holds the materials no thing has. They are saved with the scene. Click one
  to change it, drag it onto a thing to use it, or right-click it for **Delete**.

A material or picture from the [Library](#library) can be dropped on a thing's row as well. On empty
space in the list it is only kept, under Not used; a picture is kept on a plain white material. Each
drop is one undo step.

## Library

**Library...** in the Add drawer shows what is in your library folders, each with a small picture:
models (.obj, .gltf, .glb, .md2, .md3, .mdl), pictures, scenes, things and materials (.odinmat).

- **Folders** opens the settings, where you choose where it looks: the odinray folder and up to four more.
- Type in **Search** to narrow the list by name or folder; the list under it shows one folder at a time.
- Drag one into the view, or click it and press **Add**. A model or scene stands on the ground
  there, a scene's things as one group. A material or picture goes on the thing you drop it on (the
  ground too), or on the picked one. The games' own skies are in lists of their own, as Quake III
  Arena skies, and go in the sky, as any picture does that you let go there. One undo takes it back. A scene's sky and sun stay behind, and so does its
  ground when yours has one.
- **Add to library** saves the picked thing in the folder Things of your first library folder, and
  **Keep look** saves only its material, in Materials. A file already there is never written over.

What you add is a copy, saved with your scene: editing it never changes the library, and it stays
whole when the library file goes. It remembers which file it came from; when that is gone the drawer
says so, and **Find...** points to where it is now.

### From a game

The library lists the pictures and models in a game's files too, once it knows where the game is.
When you open it, odinray looks in the usual places: Steam's libraries, GOG's folders, OldUnreal's
folder, `C:/Games`, Program Files, the folders Linux engines such as ioquake3 and Yamagi Quake II keep
their files in, and the like, never through a whole disk. For a game it finds, a
row at the top says **Use** and its name: one press and it is listed, now and the next time. The
**x** beside it means not now. Nothing is set without that press.

For a game kept somewhere else press **Add a game...**, the first thing in the list while one is
missing: it opens **File > Settings...** at Games and compilers, where each game has its own folder.
The Level drawer's game folder counts as well.

| Game | Pictures | Models |
|---|---|---|
| Quake | textures in its maps and .wad files | .mdl |
| Quake II | .wal textures, .pcx pictures | .md2 |
| Quake III Arena, OpenArena | .tga, .jpg, .png | .md3 |
| UT99 | textures in its packages | weapons, pickups, decorations, creatures and players |
| UT2004 | textures in its packages | static meshes, and the same as UT99 |

- Search finds them by name, by folder and by game: "quake ii models", "utx".
- The first look through a big game can take minutes on a slow disk. odinray keeps what it found in
  `lists`, beside its settings file, and after that reads only files that are new or changed.
- UT99's models, and UT2004's vertex meshes, come with every frame. Skeletal ones, as UT2004's players
  are, stand in their rest pose. A player has the first of the skins the game has for it. The weapons
  a player sees in their own hands are tiny, as the game keeps them; the ones lying about are not.
- They stay in the game's files. A saved scene names the game and the file, so whoever opens it needs
  the game as well. Where it isn't there, odinray says which file is missing and shows a box in a
  model's place; saving keeps the name.
- A model you edit becomes the scene's own and is saved with it. Its pictures still stay in the game.
- A level for the same game uses the game's own texture by name (Quake's levels hold their textures,
  so there it is packed). For another game the picture is packed into the level at that game's size
  and colours, and the export says which pictures come from which game.

The small pictures are drawn when they first come into view and kept beside odinray's settings
file. A changed file gets a new one. Files over 32 MB get none.

## Build

**Build...** in the Add drawer, or in the Shape drawer beside **Look at it**, makes models from a few
numbers that stay with the model: open Build again, even after the scene was saved and opened, and
change them. Every change, or a whole drag, is one undo step.

Make a new one:

- **Pipe**: a pipe along points you draw. The pad looks straight down on it, a line for every unit:
  click to add a point at the end, drag a point to move it. **Height** lifts the picked point (or the
  last one) and **Remove** takes it out. **Flat** makes it a ribbon, like a road or a belt; without
  **Curved** it goes straight from point to point.
- **Spring**: a coiled wire: how many turns, how wide, how tall, how thick.
- **Stairs**: a spiral stair. It is one step in a **Circle**, so its numbers are the circle's.

Or build on the selected shape or model:

- **Row**: copies in a line; X, Y and Z say how far each is from the last (Y above 0 climbs).
- **Circle**: copies round a circle, all facing outwards. **Rise** lifts each above the last and **Turn**
  says how far round they go: 360 is once round, less is an arc, more goes round again.
- **Grid**: copies in rows, side to side and front to back.
- **Smooth**: rounds the shape off, in three levels; each makes four times the faces.

Row, Circle and Grid take each other's place on the one thing that is copied. Smooth starts from the
model as it is, and so does everything after **Keep as is**, which fixes the numbers: a circle, kept,
then a row gives a row of circles.

Editing the model by hand (**Edit shape**, painting light on it, joining another to it) also fixes the
numbers, and Build says so; undoing the edit brings them back. Changing a model's file in another
program does too: the file's own faces are what odinray shows. A model with animation or bones can't
be built on, and a model stops at about 200,000 faces.

Built models are ordinary models: they save to OBJ and glTF and to the games' model files (MD2, MD3,
MDL) as they look, and go into exported levels like every model (see Level).

## Shape

The Shape drawer moves, sizes and turns the selected thing.

- The **name box** at the top: click it and type to rename. Enter or a click elsewhere keeps the
  name, Esc cancels.
- The ground is selected from the Things shelf, not by clicking it in the view, and has no Scale,
  Turn or Tilt. Player starts, jump pads, teleporters and arrivals have X, Y, Z and Turn only.
- Clicking one part of a group, such as the Level room, selects the whole group. **Ungroup**
  splits it into its parts.
- **X**, **Y**, **Z**: drag left or right on the letter to move the thing along that axis; or click
  the letter or the number, type a new one and press Enter (Esc keeps the old one).
- **Scale**: drag on the word to make it smaller or larger. **Turn** and **Tilt**: spin it about the upright
  axis, or lean it.
- Under Scale, the size as it shows: **W**, **H**, **D** for a box, **Radius** and **Height** for a
  tube or cone, **Radius** for a sphere.
- **Delete**: remove it (Ctrl+Z brings it back).
- **Edit shape** (or Tab): edit its points, edges and faces. A sphere, box, tube, cone or
  torus first becomes a mesh of the same form (one undo step).
- **Combine**: choose another thing in its list, then **Join**, **Cut** or **Overlap** make a boolean from the selected thing and the
  one chosen in the list: both as one, the second cut out of the first, or only where they
  overlap. Ctrl+Z takes it apart. Clicking a boolean that is already selected selects the part
  under the pointer; click again for the whole boolean. **Take apart** frees the shapes inside a
  boolean, where they are.
- For a model: **Combine**, then **Join into this one** makes two models one: the other's faces move
  into this model where they are now (they take this model's material), and the other goes from
  the shelf.
- For a model with animation frames (a Quake model, say): drag **Frame** to look at one, or turn
  on **Play** to run them at 10 a second. Looking changes nothing in the model.
- For a Game item: X, Y and Z set where it stands and **Kind** picks a health, armor, weapon or
  ammo pickup. There is no Scale, Turn or Tilt.
- For a Lamp: **X**, **Height** and **Z** place it, and **Turn** and **Tilt** aim a spot (a spot
  points straight down until turned; the view draws its cone). Drag the bulb in the view to move
  it sideways. Its light (colour, brightness, size and spot) is set in **Light**, under **Lamps**.
- **Look at it** (or F): turn the camera onto the selected thing.
- For a sphere, tube, cone or ring: **Sides** (beside Reference) sets how many sides it is drawn
  and exported with (24 to start with), and **Triangles** takes a number of triangles and picks
  the most sides that stay at or under it. The raytraced render keeps truly round shapes whatever Sides says. Levels
  exported from a scene that never changed Sides come out as before.
- For a model: **Check** (beside Reference) looks for faults in it: see **Checking a model**.
- **Reference** turns the thing into a guide: it is drawn dimmer, points still snap to it, clicks
  in the picture pass through it (select it from the shelf), and it is left out of the render,
  the triangle count and exported levels. What it holds is not affected.

### Checking a model

**Check** opens a box that lists what is wrong with the model, how much of it and why it matters:

| Problem | What **Fix** does |
|---------|-------------------|
| Broken faces (they name points that aren't there) | takes them out |
| Points that are nowhere (their place is no number) | puts each in the middle of its neighbours |
| Doubled points (several at one place) | joins them; pictures stay as they were |
| Faces with no area | takes them out, without opening a crack |
| Faces turned backwards | turns them to agree with the faces around them |
| Edges with three or more faces | nothing: **Select** them and delete the face too many |
| Open edges (holes) | closes each simple hole with one face |

**Select** opens Edit shape with the places picked. **Leave** drops a problem from the list for this
model until odinray closes: an open pipe is meant to be open. **Fix all** makes every repair listed.
Each press is one undo step.

Open edges only count on a surface that nearly closes on itself, so a flag or a leaf isn't
reported. A model whose faces all look inwards isn't either: it may be a room.

Exporting a model or a player with any of these opens the same box first (doubled points alone
don't: games don't mind them). **Export anyway** writes it as it is, and **Close** leaves it
unwritten. Exporting a level asks nothing: it leaves such a model out and says why.

## Editing a shape

Press Tab, or **Edit shape** in the Shape drawer, with a shape selected. **Done**, Tab or Esc
goes back.

**Points**, **Edges** and **Faces** at the top choose what a click picks.

| Do this | To |
| --- | --- |
| Click | pick one part; a click on empty space clears the picks |
| Shift+click | add or remove one |
| Shift+drag from empty space | add everything inside a rectangle |
| Double-click | pick a whole loop: in Edges the edge loop, in Faces the ring of faces across the nearest edge (Shift adds it) |
| Drag a picked part | move the picks across the screen; the helper's bubble shows how far |
| X, Y or Z while dragging | move along that axis only (the same key again frees it) |
| Ctrl while dragging | move in tidy steps |
| + (or =) and - | grow the picks by one step, or shrink them |
| L | pick the whole connected piece under the pointer (Shift+L adds it) |
| G, or **X-ray** | see through the shape, so hidden parts show; Shift+drag then picks hidden parts too |
| F, or **Focus** | turn the camera onto the picked parts (the whole shape when none are picked) |
| Delete | picked faces: as **Delete**; picked edges: as **Dissolve**; picked points: nothing |

With parts picked, the **X**, **Y**, **Z** fields show where the middle of the picked points is:
type a number, or drag on the letter, to move them all there exactly.

The buttons change with what is picked:

- **Faces**, with faces picked: **Extrude** pushes them out with new sides, **Inset** puts a
  smaller face inside each, **Delete** removes them, **Flip** turns them round to face the other
  way, **Subdivide** splits each into smaller faces, **Duplicate** copies them in place and keeps
  the copies picked (so a drag moves them away), **Separate** makes them a shape of their own
  ("name part" on the shelf), in the same place. **Smooth** shades them as one rounded surface;
  when they already are, the button reads **Flat** and shows each face again.
- **Faces**, with nothing picked: **Triangles to quads** joins flat pairs of triangles into
  four-sided faces (Quake models are all triangles; Loop cut and Bevel need four sides), and
  **All to triangles** cuts every face into triangles, as games want them.
- **Edges**: **Split** puts a new point in the middle of each picked edge. **Loop cut** cuts the
  ring of faces across the first picked edge in two. **Bevel** cuts the picked edges off with a
  narrow face (edges between two four-sided faces); edges that meet, such as all round the top
  of a box, are cut together with neat corners. **Dissolve** removes the picked edges and joins
  the faces beside each into one. **Fill hole**: pick an edge on the rim of a hole and it closes
  it with one face. **Bridge**: pick one edge on each of two holes with the same number of points
  and it joins them with a tube of faces. **Extend** grows new faces out from open edges (the rim
  of a hole), by half the edges' length; drag them on from there.
- **Points**: **Join** makes two or more picked points one point, halfway between them.
  **Connect**, with exactly two points picked that lie across one face, splits that face along a
  new edge between them. **Weld** joins points that sit on top of each other: imported models are
  often split at their texture seams.
- Always there: **Round** rounds the whole shape off (corners soften, each face becomes four, with
  smooth shading; press again to round more). **Mirror X** builds the other half of the shape
  across its own middle and joins the halves: model one half, then mirror it. **Pick all** picks
  every point, edge or face. **Save OBJ** writes the shape to `<its name>.obj` beside the scene
  file (in the folder odinray was started from for a scene not saved yet, or in `Models` inside the
  odinray folder: see **Export folders**), for other programs; if that file exists, the first press only warns
  and a second press replaces it.

Each change is one undo step. An animated model shows frame 0 while you edit it, and moving
points moves them by the same amount in every frame.

After **Extrude**, **Inset**, **Flip** or **Subdivide** on faces, pick other faces and press
**Again** (or the `.` key) to do the same to them; an extrude goes as far as the last one.

## Sculpting terrain

- Select a terrain (or add one with the Hills stamp), choose the Shape tool and press **Sculpt**.
- Outside Sculpt, **X**, **Y** and **Z** move the terrain; **Width**, **Depth** and **Height** set
  its size; **Detail** picks a grid of 33x33, 65x65, 129x129 or 257x257 samples, keeping the
  shape it has.
- **Seed** and **Roughness** are used by the Hills generator: changing them keeps the current
  heights until you press Start over's **Hills** button.
- **Start over** has **Flat**, which clears all heights to level ground, and **Hills**, which makes
  new hills from the current Seed and Roughness.
- In Sculpt, **Raise** builds the ground up under the brush, **Lower** digs it down, **Smooth**
  evens out bumps and **Flatten** pulls it toward the height where the stroke started. **Size**
  sets the brush circle's width in screen pixels, **Strength** how much each pass changes the
  height, and **Soft** how quickly the edge of the brush fades.
- Drag on the terrain to sculpt; drag on empty space to turn the camera, and use the mouse wheel
  to zoom. Press Sculpt again, or select something else, to go back to the normal controls.
- Each drag is one stroke and one undo step. Changes to the terrain's settings can be undone too.
- Saving the scene keeps the sculpted heights beside the scene file, so they are there when you
  open it again.

## Surface

The Surface tool sets how the selected thing's outside looks. Its top line chooses one of three
parts: **Material** (colour, shine and pattern), **Picture** (a picture on it, drawn or from a
file, and tiles) and **Paint** (a brush on a model). The foot of the right panel shows ready-made
materials on Material, and the paint colours on Picture and Paint.

### Material

- **Preset...**, or a stamp in the right panel, makes it a ready-made material. The list has plastic,
  rubber, ceramic, chrome, steel, gold, bronze, copper, glass, obsidian, car paint and lamp; the
  stamps are Plastic, Rubber, Ceramic, Chrome, Gold, Copper, Glass, Car and Lamp.
- **Hue** picks the colour round the rainbow, **Vivid** how strong it is,
  **Light** how bright.
- **Matte** runs from polished (0) to dull (1), **Metal** makes it a metal, **Clear** makes it
  see-through like glass, and **Glow** makes it give off light.
  A metal shows only what it mirrors, in its own colour or picture: in a dark room it is dark.
  **Metal** in between mixes the two, so a model keeps that much of its picture as it is.
- The pattern list (**Plain**, **Checker**, **Stripes**, **Noise**, **Terrain**, **Zigzag**) gives
  it a pattern; **Size** sets how big the pattern is (the second colour is picked for you).
- A picture can take the pattern's place, in the **Picture** part. While it has one, the pattern
  list gives way to **Pattern: a picture...**, which opens that part.
- Things that share a material change together. **Own copy** (shown when they share one) gives
  the selected thing its own copy, so changes stop affecting the others.

### Paint

- The card names the selected thing. A sphere, box, tube, ring or cone needs one
  press of **Make it paintable** first: it becomes a model, in one undo step. Things that can't
  take paint say so.
- Choose a colour with **Colour** (Hue, Vivid and Light) in the drawer or one of the big swatches in the right panel (a narrow
  window shows fewer), and a **Brush size** from the four dots (8, 16, 32 or 64 pixels across).
  **Soft** fades the brush's edge (0 is a hard edge) and **Opacity** sets how strongly each stroke
  covers.
- Drag on the model to paint; a ring shows the brush's size, with its colour in the middle. Each
  stroke is one undo step.
- A model with no picture gets a white one. Saving the scene writes painted pictures as PNG files
  beside it and never changes the original picture file.

The card's top line chooses what a drag paints: **Picture** (the brush above) or **Colours**.
On Picture, **Edit flat, Places...** opens the **Picture** part, where those are.

- **Colours** paints a colour at each corner of the model's faces; the colours blend across each
  face. The drawer has the colour, the brush size and **Strength**. **Prelight** on the card
  fills these colours with the scene's own light (sun, lamps, shadows), so the model looks lit
  without any live light, the way early 3D games did it; **Clear** takes the colours away.
  **Shadows** and **Grey** choose whether Prelight casts shadows and whether it keeps the light's
  colour. To prelight only some faces, pick them in edit mode, leave it, and the button reads
  **Prelight picked**. glTF files keep the colours; OBJ, Quake models and levels do not.

### Picture

The Picture part holds the pictures on things. Its card names the selected thing; its top line
chooses **One picture** or **Tiles**. A sphere, box, tube, ring or cone needs **Make it paintable**
before Places, Edit flat or Tiles (a picture on its material needs nothing).

- **Picture...** puts a picture from a file on the thing's material, in place of its pattern;
  **Draw...** makes a new 64 by 64 picture in the material's colour and opens it in **Edit flat**,
  and opens it again later; **None** takes the picture off. **Size** sets how big it shows: the
  picture is laid across each face the way it looks (floors from above, walls upright), one copy
  every two units at Size 1, and repeats across bigger faces. Things that share a material change
  together (**Own copy** in Material gives one its own). The picture shows in the view and in
  **Render!**, a drawn picture is saved as a PNG beside the scene, and level exports use it for
  the material's game texture. Under Size are the picture's own size and the size the Level drawer's
  game gets it at (see **Picture sizes in the games**). A picture can be up to 8192 pixels a side.
  Each change or Size drag is one undo step.
- **All pictures...** lists every picture in the scene, the biggest first: what each takes in memory
  (with the view's own copy of it), its size, and how many things show it. The same picture in several files is
  held once. **!** marks one that the Level drawer's game will show smaller; click it to see why. The line at the
  bottom is everything held, also for undo and for scenes opened before, and warns past half of this machine's
  memory. A picture that can't be read is **MISSING**; the box opens by itself when a scene has one.
  **Find...** points at where it is now, and takes the other missing ones from the same folder too (one undo step).
- **Places...** (on a model) shows the model's picture with the outlines of its faces on it:
  the faces picked in edit mode, or all of them; **Done** closes it. Drag to move them, in steps of the **Grid**;
  **Turn**, **Flip H**, **Flip V**, **Bigger** and **Smaller** do the rest.
- **Edit flat...** (on a model) lays the model's picture flat in a big box over the view, to
  draw on it pixel by pixel. Turn the wheel to zoom and drag with the middle button to move it;
  **Fit** shows all of it again. **Pencil** draws with the brush, **Line** draws a straight line
  from where you press to where you let go, **Fill** fills an area of one colour, and **Pick
  colour** takes a pixel's colour for the paint. They use the colour, brush size, **Soft** and **Opacity**
  that the drawer shows while it is open (the same as the Paint part's), and the paint colours at the foot of the right panel. Every stroke shows on the model at once and is one undo step.
  **Repeat** shows the picture 3 by 3, to check that its edges meet without a seam;
  **Outlines** shows where the faces sit; **16 colours** and **256 colours** bring the picture
  down to that many. **Done** closes it.
- **Tiles** textures a model from one small sheet of square tiles. Click a tile on the sheet,
  then click faces of the model (or drag across several): each face shows the whole tile.
  **Turn** and **Mirror** change the faces just done and the next ones; **Size** sets the tile to
  8, 16 or 32 pixels. Drag on the big tile to draw its pixels in the paint colour (the swatches at the foot of the right panel pick it). **Lay flat**
  spreads one tile over a stretch of faces: click where its top left, top right and bottom left
  corners go. **Load tile picture...** uses your own picture (8 to 256 pixels a side) as the
  sheet, and **16 colours** / **256 colours** bring the sheet down to that many.

## Rig

The Rig tool poses a model with bones.

- Select a model, then choose the Rig tool. The bone list shows each bone indented under its
  parent; click a bone in the list, or a joint dot on the model, to select it.
- Drag on the model to turn the selected bone around its joint. Shift+drag on a bone
  with no parent moves it, and with it everything that hangs from it.
- **Add bone**: press it, then click the model where the new joint should sit. The new bone
  becomes a child of the selected bone; with none selected it starts a new chain of its own.
- Rename a bone in the text box above the buttons; Enter or a click elsewhere keeps the name.
- **Delete**, beside Add bone, removes the selected bone. **Reset bone** and **Reset pose**, side
  by side, clear one bone's pose or every bone's pose. **Auto weights** makes the nearby points follow each bone. Every change can
  be undone.
- **Weights** shows the selected bone's weights as a colour map on the model; drag on the model to
  paint them, and the pose follows as you paint. **Add**, **Subtract** and **Smooth** choose what
  the brush does; **Size** sets the brush circle's width in screen pixels, **Strength** how fast
  the weights change and **Soft** how quickly the edge fades. Turn Weights off to go back to
  posing. Each brush drag is one undo step.
- **X-ray** lets the weight brush reach points on the far side of the model.
- Dragging a hand or foot (a bone at the end of a chain with two bones above it) pulls it toward
  the pointer and the two bones above bend to follow. Shift+drag turns it instead.
- Animation: move the **Frame** slider to a frame, pose the model, and press **Key** to keep that
  pose there. Between keys the pose blends; the button beside Key chooses how the stretch after a
  key runs: **Smooth**, **Linear**, **Step** (hold, then jump) or **Flat** (ease out and in).
  **Del key** forgets the keys at the frame shown. **Play** runs the frames at 10 a second, and
  **Loop** makes the last key blend back to the first. Moving the slider drops a pose you have
  not keyed. Quake model files get one frame per frame of the animation; glTF files get it as an
  animation on the bones.
- **Player** exports the model as a Quake III Arena player. Name a bone `waist` and a bone `head`
  above it (a bone named `hand` holds the weapon); mark where each move starts with **Move** at
  the frame shown (stand, walk, run, jump and so on; a move you leave out borrows the nearest
  one); then **Export player** writes `NAME.pk3` beside the scene (or in `Games/Quake III Arena/Models`, or
  OpenArena's, inside the odinray folder). Put it in the
  game's `baseq3` folder. **Height** is how tall the player is in the game, whatever size the model
  is here: 56 units fills the box the game uses for hits, which stays the same size. **Front** is the way the
  model looks in the scene, +Z unless you change it. File > Export > Player uses both too.

## Light

The Light drawer has three parts, chosen with the buttons at its top: **Sun**, **Sky** and
**Lamps**. Each drag or change is one undo step, and all of it is saved with the scene.

- **Sun**: drag the sky dome to aim the sun: left and right set its heading, and up and down set
  its height above the horizon. **Sun from here** puts the sun behind the camera, where you are
  looking. **Sun disc** shows the sun and **Glow** the glow around it. **Sun** picks its colour
  and **Strength** (0 to 2) how bright it is.
- **Sky**: **Overhead** is the sky's colour straight up and **Horizon** its colour low down,
  each with Hue, Vivid and Light and a swatch that opens the colour picker. **Horiz** brightens
  the horizon on the sun's side and **Haze** fades far things into the sky.
  **Picture...** puts a picture in the sky, and **None** takes it off. odinray sees what it is, and
  the three buttons change that:
  - **Wide**: one picture all the way round, twice as wide as high (equirectangular). Its middle is
    straight ahead of a new camera.
  - **6 sides**: a box of six pictures. Pick any one of them and the other five are found beside
    it, by the names Quake II and III use (`hills_rt`, `_lf`, `_ft`, `_bk`, `_up`, `_dn`), or `px`
    `nx` `py` `ny` `pz` `nz`, `posx`..., or `front` `right` `back` `left` with `top` `bottom` or
    `up` `down`. A side that is missing is named, and the sky's colours show in its place.
  - **Tiled**: one picture repeated over the sky, as Quake draws its own; **Size** sets how big.

  **Turn** turns the picture round you and **Bright** sets how bright it is. It looks the same in the
  view and in a raytraced picture, where it also lights the scene. These controls stand where
  **Overhead** was; **None** brings that back. A sun painted in the picture casts
  no shadow of its own: aim the scene's sun at it. HDR pictures can't be read.
- **Lamps**: every lamp in the scene, by name. Click one to select it (as clicking it in the
  picture or on the Things shelf does), and set its colour as **Hue** and **Vivid** (0 is white
  light), with a swatch; **Bright**, how much light it gives (it falls off with the square of the
  distance); **Size**, how big the light source is (bigger gives softer shadows; the lamp itself
  doesn't show in the render); and **Spot**, 0 to shine all round or the angle from the middle of
  its cone to the edge. Where it stands and where a spot points are in **Shape**.

## Render

How Render! makes the picture. **Render!** in the title bar (or R) traces it; Back, R or Esc stops
a render at any point.

- **Draft**, **Normal** and **Fine** choose the quality (they are stamps at the foot of the right panel too): Draft
  is fast and blocky, Normal is the usual picture, Fine takes about four times longer and cleans
  up lamp light.
- **Size** chooses how big the render is: the same as the view, 2x or 4x the view, or 1280 x 720,
  1920 x 1080 or 3840 x 2160. Bigger takes longer: 2x the view is about four times the work. The
  window shows a bigger picture shrunk to fit (with black bars if its shape differs), the status
  line shows its size and how far it is, and Save picture saves it at full size. The choice is
  not saved with the scene.
- **Exposure** (-3 to +5 stops) brightens or darkens the whole picture: 0 is as it was, +1 twice
  as bright. It is saved with the scene.
- **Cartoon look** draws light in a few flat bands instead of a smooth fall-off, in the working
  view and in the render. **Bands** picks **2 to 5 bands**: fewer is bolder. Choosing a number
  turns the look on. It is saved with the scene and is one undo step. Models with Prelight colours
  keep them in the working view; game lightmaps and Prelight stay smooth. The working view's band
  edges are a little soft on round shapes; the render's are sharp.
- **Outline** draws a dark line round every thing, in the working view and in the render, with
  or without the Cartoon look. The line follows the edge between one thing and the next (or the
  sky), not the folds inside a thing. It is saved with the scene, is one undo step, and is left
  out of game lightmaps and Prelight.
- **Save picture** saves what the picture shows, as F12 does: a finished or running render at its
  full size, otherwise the view. The line under it says where it goes.

## Level

The Level drawer exports the scene as a game level. See **Quake levels** and **Unreal maps**
below for what goes in it.

- **Game** chooses Quake, Quake II, Quake III Arena, OpenArena, UT99 (Unreal Tournament) or UT2004. The game, **Light with odinray** and **Pattern per shape** are saved with the scene.
- Under it, **Things** and **Export** switch between the drawer's two parts.

**Things**:

- **Player start**: where the player begins in an exported level, placed on the ground where the
  camera is looking. Its Turn in the Shape drawer is the way it faces.
  Without one, a level starts where the camera looks, or when something stands there, on the nearest
  floor with room for a player.
- **Level room**: a closed room (8 x 4 x 8 inside, about 256 x 128 x 256 Quake units) with a glowing
  ball for light and a player start, grouped so it moves as one: a quick start for a level. One undo step.
- **Jump pad** and **Teleporter**: placed on the floor where the camera is looking, each with
  its arrival a few steps ahead (**Landing** for a jump pad, **Destination** for a teleporter).
  Move the arrival anywhere: the jump pad throws the player in an arc that lands there, shown in
  the view, and the teleporter sends the player there, facing the way the arrival is turned.
  Deleting a pad or teleporter takes its arrival with it. Exported for every game.
- **Game items**: first a group (Health, Armour, Weapons, Ammo or Power-ups), then one of the
  chosen game's own pickups in it, under the game's own name (the Flak Cannon in UT99, the
  Thunderbolt in Quake, the 50 Health in Quake III Arena). **Add item** puts it where the camera
  is looking, named so. A game lists each pickup it has once, and none it lacks. The item keeps
  its kind if you change the game later, and each game exports its closest pickup.
  The list beside **Add item** says what it adds: **Pickup**, **Model** (the game's own model of it,
  from the game's folder) or **Both**. With both, the model stands where the pickup is and moves with
  it, as one group, and its Surface is **Leave out**: the game draws its own in the level. The model
  stays in the game's files, as one from the [Library](#from-a-game) does. Without the game's folder,
  or where a model can't be read, the pickup is added alone, and odinray says why. A model has the size
  the game draws it at.
- **Surface**, for a selected shape or model: **Solid**, **No collision** (seen, but walked
  through), **Ladder**, **Water**, **Slick** or **Leave out** (not in exported levels at all).
  Every game has no collision. Quake also has water; Quake II ladder, water and slick; Quake III
  Arena and OpenArena water and slick. The export says which it left out.
- **Models** go into every game's level as walls. Each loose piece of a model has to be closed (no
  holes in its skin), with its faces looking outwards. A piece that bends inwards is cut into convex
  parts, up to 64, and a model has up to 256 parts of up to 64 sides each. Quake III Arena,
  OpenArena and UT2004 (its `.ut2`, not its `.t3d`) take a model that doesn't fit as it is, with its
  triangles stopping players; the other games leave it out, and the export names it and says why. A model
  shows its own pictures in every game, as walls or taken as it is; one that can't be read is named and
  the material is there instead, as it is on a side the picture bends over.

**Export**:

- **Game look** (under Game, saved with the scene) changes how glass looks in the view. Off, the
  default: glass bends what is behind it, takes the material's tint and reflects the sky toward
  its edges. On: glass looks as the chosen game shows it: flat and see-through for Quake III Arena
  and OpenArena (about 30 percent opaque when fully clear) and Quake II (33 or 66 percent), solid
  for Quake. The raytraced render keeps real glass either way.
- **Game light** (under Game look, saved with the scene; the two are either-or) shows imported
  compiled levels lit by the light baked into them, as the game draws it: texture times light,
  doubled (Quake III Arena and OpenArena keep the colour's hue when that would pass full). The
  scene's sun and lamps play no part, and the editing markers (player starts, items, jump pads,
  lamps) are hidden. Quake's fullbright colours show unlit, and Quake III surfaces that glow or
  have no lightmap (`surfaceparm nolightmap`) show at full light. Models without baked light keep
  the usual view. A level keeps its baked light when saved with the scene (in its `.glb`).
- **Folder...** chooses the game's folder (id1 for Quake, baseq2 for Quake II), shown beside the
  button. Quake and Quake II use it for their texture colours, or a grey ramp without it; Quake
  III Arena and OpenArena need none. It is also where imported levels find their texture
  pictures. The folder is remembered on this computer.
- **Pattern per shape**: patterns and pictures in the exported level start at each shape's own middle. Off,
  they start at the scene's middle and go on from one wall to the next. A curved wall in Quake III Arena
  and OpenArena, and a model's own pictures, lie the same either way.
- **Light with odinray** (Quake III Arena and OpenArena): see below.
- **Export level** writes the level beside the scene file (or as `level.bsp` in the current
  folder for a scene that has not been saved, or in `Games/<game>/Maps` inside the odinray folder:
  see **Export folders**) while you keep working. The drawer shows each step;
  **Cancel** stops it: a compiler is stopped at once, and odinray's own lighting step finishes
  first.
  - Export only replaces files it made. If a `.map`, `.bsp`, `.wad`, `.aas`, `.pk3`, `.t3d`, `.unr` or `.ut2` with the
    scene's name is already there and odinray did not write it, the export stops and says so:
    save the scene under another name, or move that file. Levels exported by odinray 1.0 count as
    not its own once; delete or move their old `.map`.
- **Play**, after an export, copies the level where the game reads it and starts the game. It
  uses the game chosen in the list now, so export again after changing it. It never replaces a
  file in the game's folders that is not an odinray level:
  - Quake and Quake II: into maps/ in the game folder (Quake II also copies its textures). Play
    needs the game folder for these two.
  - Quake III Arena and OpenArena: the .pk3 into baseq3 or baseoa in the game's home folder
    (`~/.q3a` or `~/.openarena` on Linux, the Flatpak's own folder under `~/.var/app/`, or
    `%APPDATA%\Quake3` and `%APPDATA%\OpenArena` on Windows).
  - It looks for Quakespasm, Yamagi Quake II, ioquake3 or OpenArena on your PATH or installed as a
    Flatpak. **Engine...** picks another program, remembered on this computer. The drawer says when no engine
    was found.

### Seeing it as the game does

**Game!** in the title bar compiles the scene for the game chosen in the Level drawer, then
shows the compiled level in the view, from the same camera, in place of your scene. It is the
same compile as **Export level** (with **Light with odinray** if that is on), but into a private
temporary folder: the level beside your scene file is left alone, and the folder is removed when
odinray closes.

- While it compiles you can keep working. The helper shows each step, and the button reads
  **Cancel** (Esc does the same). If preview fails, open **Log** for the compiler report. The short warning clears after four seconds or when you change tools.
- While the compiled level shows, you can turn and zoom the camera, but editing waits: the
  drawer, the shelf, the stamps, File, Undo and Redo do nothing, and a click in the picture picks
  nothing.
  **Back**, R or Esc return to your scene.
- Press **Game!** again without changing anything and the same level shows at once. After any
  change it compiles again. If you changed the scene while it compiled, the helper says the level
  shown is from before your last change.
- Game! and Export level can't run at once: while one is compiling, the other shows a short notice;
  press it again when the first has finished.
- The compiled level is drawn in **Game light**: with the light the compilers baked into it, and
  glass as the game shows it.

### Picture sizes in the games

odinray draws a picture at its own size, whatever that is. A game gets a material's picture at that size too,
when it can: a side the game can't take becomes the next smaller one it can, each pixel the average of what
it covers, and the export's message says how many pictures were scaled down. A side under 64 becomes 64. The
picture covers the same part of the wall at any size; a bigger one is only finer. A pattern without a picture
is a 64 x 64 texture.

In Quake and Quake II a side is also at most 128 times the picture's **Size** (128 at 1, 256 from 2 up),
because these games cut their walls and store their light by the texel: finer ones make a big level more than they can load.

| Game | Its own textures | What it takes | The most odinray writes |
|---|---|---|---|
| Quake | 256 fixed colours | Sides that are multiples of 16 | 256 x 256 |
| Quake II | 256 fixed colours | Sides that are multiples of 16; its OpenGL renderer shows no more than 256 a side | 256 x 256 |
| Quake III Arena, OpenArena | Full colour | Powers of two (64, 128, 256 and so on); others are resized, and so is one bigger than the graphics card takes | 1024 x 1024 |
| UT99 | 256 colours chosen for each texture; most are 64 to 256 a side, the biggest 2048 | Powers of two | 256 x 256 |
| UT2004 | Mostly compressed full colour; most are 256 to 1024 a side, the biggest 2048 | Powers of two | 1024 x 1024 |

A UT2004 `.ut2` carries its textures. Its `.t3d` only names them: to use that one, import the pictures
in UnrealEd at the size the Picture part shows for the game, or they come out bigger or smaller on the wall.

Levels opened from UT99 and UT2004 show their textures at up to 256 a side in the view. The full
size is read from the game's files when you render, and when you save, which puts it in the scene's
files. Until then keep the game's folder where it is: without it a render or a save has only the smaller size. A
render of a UT2004 map can need several hundred megabytes.

## Importing

**Import...** in the Add drawer or the File menu brings in:

- Models: .obj, .gltf or .glb (glTF, what Blender, Godot, Unity and Unreal use), .md3 (Quake
  III), .md2 (Quake II) or .mdl (Quake). They stand on the ground where the camera looks; Quake
  models are scaled from Quake units (about 32 to a metre). glTF brings in shapes, materials,
  textures and cut-outs, morph targets, and skinned rigs with their animations.
  A Quake model's frame groups (several poses the game plays round by itself, such as a torch's flame) come
  in as one frame a pose, and saving the model as `.mdl` writes them back as groups with their timing.
- A compiled Quake, Quake II or Quake III/OpenArena `.bsp` level, brought in where it was built:
  one mesh per part of the level, one group per texture, its player starts and pickups as
  Player start and Game item things, and its lights as Lamps (a light aimed at a target becomes a
  spot). With the Level drawer's game folder set, its texture pictures are found there;
  otherwise each texture gets a flat colour. Quake III surfaces whose shader gives off light
  (`q3map_surfacelight`, such as lava and light panels) glow in the raytracer.
- A `.map` source file, turned into meshes the same way, with its player starts, its pickups and
  its lights as Lamps. Quake III curved patches and brush primitives are skipped, and
  the helper's bubble says so.
- An Unreal `.t3d` map (UT99 or UT2004, from UnrealEd's File > Export): see **Unreal maps**.
- An Unreal Tournament map (`.unr`) or an Unreal Tournament 2004 map (`.ut2`). Its walls come in
  as one mesh called `world`, each door or lift as a mesh of its own, and its player starts,
  pickups and lights as with the Quake levels. Its jump pads (Kickers, UT2004's jump pads) and
  teleporter pairs come in as Jump pads and Teleporters with their landings and destinations. UT2004's ready-made models (static meshes) come
  in as one mesh for each kind of model, holding every place it stands. Texture pictures are
  found without any setting when the map is opened from the game's own Maps folder; otherwise
  set the Level drawer's game folder to the game's folder (the one that holds Maps and
  Textures). UT2004 terrain comes in as a terrain you can sculpt. Its
  texture layers are blended into one picture laid from above, each in the place, size and turn
  the game gives it; on a big map that picture is softer up close than in the game. Holes in the
  terrain are filled, and the helper's bubble says how many.

Each import is one undo step.

## Quake levels

- Add a Player start from the Level drawer's Things; without one, the level starts where the camera
  looks, or on the nearest floor with room for a player.
  Its Turn is the way the player faces.
- Jump pads and teleporters are exported for every game, each with the arrival it points at. A
  Quake level you import does not bring its pads and teleporters back (an Unreal map does).
- Game items become real pickups in every game. The list has every Quake III Arena pickup: the
  four healths (5, 25, 50 and mega), armor shards and both armors, the weapons with the BFG, each
  weapon's ammo, the powerups (quad damage, haste, regeneration, invisibility, battle suit,
  flight) and the two carried items (medkit and hand teleporter, which Quake III calls the personal
  teleporter). Quake and Quake II get the
  closest pickup they have; haste, flight and the hand teleporter have none there and are
  left out.
- **Export level**, or `./odinray scene.odinray --level q1|q2|q3|oa out.bsp` from a terminal,
  writes `<name>.map` and runs the level compilers to make `<name>.bsp`. To get the compilers
  (`qbsp`, `vis`, `light`, `q3map2` and `bspc`) into `tools/bin`, run `tools/get-tools.sh` once on
  Linux, or `powershell -NoProfile -ExecutionPolicy Bypass -File tools\get-tools.ps1` on Windows.
- Quake also writes `<name>.wad`. Quake II writes one `.wal` picture per material, and
  one for the sky, under `textures/odinray_<name>/` beside the map. A sky with a picture also gets
  its six sides, in `env/` there: put that folder in `baseq2` too.
- Quake III Arena and OpenArena write true-colour textures, a shader file with the sky, and
  skybox pictures, and pack them with the compiled map into a ready-to-use `<name>.pk3` for
  baseq3 or baseoa; the `.map` stays beside the `.bsp`. When `bspc` is installed it also makes the
  `<name>.aas` file bots need; without it the level still exports and the helper says so.
- **Light with odinray** in the Level drawer (or `--bake` with `--level q3` or `--level oa`)
  lights a Quake III Arena or OpenArena level with odinray's own raytracer instead of q3map2's:
  the sun with soft shadows, the sky, glowing materials, Lamps and one bounce, as in the Fine render,
  so the level looks like odinray's picture. It takes longer; the helper's bubble shows how far
  it has got.
- Glass (any material with Clear above 0) is exported as each game can show it, whatever Game
  look says: see-through in Quake III Arena and OpenArena (opacity 1 - 0.7 x Clear, at least 0.3,
  casting no shadow), a window at 33 percent opacity (Clear 0.5 or more) or 66 percent in
  Quake II, and a solid wall in Quake, which has no see-through walls.
- Sizes: one odinray unit is 32 Quake units. Boxes become boxes. A Plane becomes a thin floor slab
  under the rest of the level, with a small margin round it. In Quake and Quake II, spheres
  become many-sided solids (12 around by 6 rings) and cylinders and cones 16-sided ones; Quake
  III Arena and OpenArena make them smooth curved surfaces instead, with a solid core so players
  can't slip through. Terrain becomes sloped blocks, at most 8 x 8 per terrain so the level stays
  inside the games' limits. Models go in as walls (see **Models** under Level). Rings (tori), booleans,
  and jump pads or teleporters with no arrival are left out, with one message naming them.
- Lights: a glowing shape becomes a light about as strong as it is in odinray's own render
  (the Level room's lamp comes out at 600). A glowing sphere becomes only its light; glowing
  boxes, cylinders and cones stay solid and put their light just outside. A Lamp becomes a light
  of its colour (Bright 20 comes out at 382); in Quake III Arena and OpenArena a spot stays a
  spot, aimed at a target, while Quake and Quake II light all round. The first sun becomes the
  game's sunlight.
- Material patterns are painted into the exported textures, at the same size as in odinray.
- A picture in the sky goes into Quake II, Quake III Arena and OpenArena levels as their six-sided
  sky, whichever kind it is, with its Turn and Bright in it. Quake's sky is one small tiled texture, in
  the game's 256 colours: a **Tiled** picture becomes that, always at the game's own size and heading,
  and a Wide or 6-sided one is left out. Unreal levels leave the picture out and show the sky's colour.
  The message after the export says so. A picture's light is in the level only with **Light with
  odinray**, and in a `.ut2`.
- A sealed box of sky surrounds the level so the compilers don't report a leak.
- Game data is never part of odinray: the palette is read from your own game folder when you
  choose one.
- Compiled levels can be opened again: use Import... with a `.bsp` file, or
  `./odinray --import level.bsp`. A level inside a game archive can be named like
  `pak0.pak:maps/e1m1.bsp` or `pak0.pk3:maps/q3dm1.bsp` (`.pak`, `.pk3` and `.zip`).
- Older versions of odinray opened compiled levels, `.unr` and `.ut2` maps and UT2004 meshes with
  their pictures upside down. A scene saved then keeps them so: import the level or mesh again.

## Unreal maps

UT99 (Unreal Tournament) and UT2004 levels go both ways as `.t3d` text maps, the kind UnrealEd
exports and imports. odinray also writes the map itself, ready to play: `.unr` for UT99, `.ut2` for
UT2004. odinray does not play them: that happens in the game.

- **Export level** with UT99 or UT2004 chosen, or `./odinray scene.odinray --level ut99 out.bsp`
  (or `ut2004`), writes `<name>.t3d` beside the scene. In UnrealEd, open it with File > Import,
  then Build All, add path nodes for bots if you like, and save the map. **Play** and **Game!**
  are for the Quake games only.
- For UT99 the export also writes `<name>.unr`, a map the game plays as it is, without UnrealEd:
  its walls are lit by the level's lamps, with their shadows worked out by odinray, and each
  material's picture, pattern or colour is a texture kept inside the map, so it needs no other
  file. The textures have the names, size and placing the `.t3d` gives its walls. Patterns go
  on from one wall to the next, unless **Pattern per shape** is on. Glass is seen
  through and lets lamp light pass, but is solid to players and shots. Metal without a pattern
  shines: UT99 can't make walls reflect cheaply, so its texture is a painted reflection, which
  stays put as you walk past.
- For UT2004 the export also writes `<name>.ut2`, to put in the game's `Maps` folder. Its walls
  carry light baked by odinray's own raytracer: lamps, sun, sky, glowing materials and one bounce,
  with their shadows. That takes a while for a big level; the Level tab shows how far it is. The
  lamps and the sun are also lights of the map, for players and pickups. The
  room round the level shows the sky's colour, unlit. Glass is seen through and solid, lit like
  the walls. Its textures are kept inside the map as in the `.unr`. Name it `DM-` and
  something for the game to list it under deathmatch.
- Both maps have paths for bots: they reach every floor and pickup a player can walk, jump or drop
  to from a player start and come back from, and take jump pads and teleporters. A drop of more
  than 6.25 odinray units, or a leap over a gap, is left out.
- A player start or a teleporter's arrival less than standing height over a floor is lifted to it, for
  a player doesn't fit there and the game would put nobody in it; the message after the export says so.
- An Unreal level starts as solid rock. The export first carves a room around the whole level,
  with a margin of 2 odinray units, then adds each odinray solid back into it as a brush, the
  same solids the Quake games get. The builder brush (UnrealEd's red brush) comes first, as
  UnrealEd expects.
- Player starts become PlayerStarts facing the same way, and Lamps become lights of their colour
  (a spot stays a spot). Game items become the game's closest pickup. In UT99, for example, the
  shotgun is the flak cannon, the railgun the shock rifle and the BFG the redeemer. In UT2004 the
  link gun stands for lightning and plasma, and adrenaline for regeneration and invisibility.
  Haste, the hand teleporter (and flight in UT2004) have none and are left out; the helper says
  so. In the UT99 `.unr` the sun becomes an even light over the whole map (with some of the
  sky's colour), so a sunlit scene is not black, but it casts no shadows; in the UT2004 `.ut2` it
  is baked into the walls with its shadows. The `.t3d` leaves the sun out.
- A jump pad becomes a Kicker in UT99 and a UTJumpPad aimed at a JumpSpot in UT2004. Either way it throws
  the player on the same arc the Quake games use, to land at the pad's landing. A teleporter
  becomes a pair of Teleporters: the one on the pad sends the player to the one at the
  destination, which faces the way the destination is turned.
- Sizes: one odinray unit is 48 Unreal units in UT99 and 60 in UT2004, whose maps are 1.25 times
  bigger.
- In the `.t3d`, textures are named, not written: `odinray_<name>_m0`, `_m1` and so on in UT99, and
  `odinray_<name>.m0` (a package and a texture) in UT2004. Import textures with those names in
  UnrealEd, or replace them there.
- Import... with a `.t3d` file brings the map in: each brush as a mesh, with its lights, player
  starts and pickups. A `.t3d` has no built level in it, so brushes are not carved into each other:
  a subtract brush shows as a room seen from inside, an add brush as a solid, and where brushes
  overlap you see both. Kickers and jump pads come back as Jump pads with their landing (where
  the pad aims, or where its throw comes down), and Teleporter pairs as Teleporters with their
  destination; one leading to another level is left out. The builder brush is left out. Textures get flat colours, and anything
  else (path nodes, zones and so on) is named in the helper's bubble.

## glTF models

- Import keeps up to four bone weights per point. Skinned animations are sampled at 15 frames a
  second and named `<animation> <n>`; very long ones are cut short (at most 512 frames and
  8,000,000 stored points in all).
- A rigged model is saved as `<scene>-meshN.glb` beside the scene, in its rest pose with its
  bones and weights.
- A model you imported and then changed (OBJ, glTF, MD2, MD3 or MDL) is also saved as
  `<scene>-meshN.glb` beside the scene. The file you imported is never written over.

## What each format keeps

A model written to a file and opened again, checked by `tests/round_trip_tests.odin`. "Kept" means it
comes back as it was.

| | OBJ | glTF | MD2 | MD3 | MDL |
|---|---|---|---|---|---|
| Points | kept | kept | on a grid of 255 steps across the model | to 1/64 of a unit | on a grid of 255 steps across the model |
| Faces of four or more corners | kept | cut into triangles | cut into triangles | cut into triangles | cut into triangles |
| Places on the picture | kept | kept | to 1/64 of the picture | kept | to 1/64 of the picture |
| Groups and their names | kept | kept | one group | kept (63 letters) | one group |
| Pictures | named in the `.mtl` | inside the file | the first group's name only | one name a group (63 letters) | none |
| Smooth and flat faces | kept | kept | all smooth | all smooth | all smooth |
| Animation frames and names | the first frame, no name | kept | kept (names of 15 letters) | kept (names of 15 letters) | kept (names of 15 letters) |
| Frames that play by themselves (a torch) | lost | kept | lost | lost | kept |
| Attachment points | lost | kept | lost | kept | lost |
| Bones and keys | lost | kept | turned into frames | turned into frames | turned into frames |
| Prelight's colours | lost | kept | lost | lost | lost |
| Cut-outs and glowing groups | lost | kept | lost | lost | lost |
| [Build](#build)'s numbers | kept | kept | lost | lost | lost |

- glTF is what a changed model is saved as with its scene. Attachment points, playing frames, glowing
  groups, inside-out cut-outs and Build's numbers are odinray's own notes in the file, which other programs skip.
- A model file holds the model alone: where it stands in the scene, its turn and its size stay in the
  scene.
- MD2 and MDL have no normals for the game's lighting: odinray writes the same one for every point.

A level written as a map and imported again:

| | Quake and Quake II `.map` | Quake III `.map` | `.t3d` | `.unr` and `.ut2` |
|---|---|---|---|---|
| Boxes, and which material is where | kept | kept | kept | kept |
| Round shapes | many-sided | not read back | many-sided | many-sided |
| Player starts and pickups | kept | kept | kept | kept |
| Lamps | place, colour, strength | place, colour, strength | place and colour | place, about the colour |
| Spots | shine all round | kept | kept | kept |
| Jump pads and teleporters | not read back | not read back | kept | kept |
| The sun, how shiny materials are, and models | lost | lost | lost | lost |

A pickup a game doesn't have comes back as the one it was swapped for.

## From the command line

- `./odinray myscene.odinray` opens a scene file.
- `--save other.odinray` writes the scene to a file and exits (with `--shot` or `--level` it does
  those too, then exits).
- `--import FILE` brings a model, a `.bsp` level, a `.map`, `.t3d`, `.unr` or `.ut2` file or an archive entry
  (`archive.pk3:maps/x.bsp`) into the scene first.
- `--shot picture.png` draws the scene to a PNG without opening a window. Add `--trace` to
  raytrace it, `--size 1280x720` to choose the size (640x360 if you don't say), `--panel` to
  include the interface, and `--splash` to draw the splash.
- `--profile` draws the scene along a fixed path (the first picture, one turn of the camera round it,
  and its first thing being moved), prints the same figures as the **Speed** box for each, and exits.
  `--size` chooses the picture size.
- `--trace-bench` measures the raytracer: eight fixed scenes (or the ones you name), five runs of 30
  seconds each. For each it prints the time to build, the time a pass takes, millions of rays a
  second, and how far the picture is from a finished one after 1, 2, 5, 10 and 30 seconds, then the
  same as JSON. The number to compare is the error at the same time. The first run makes the finished
  pictures, about four minutes a scene, and keeps them in `trace-refs`; delete that folder when
  scenes or the light change. `--runs 1 --seconds 5` is a quick look. Run it from odinray's own
  folder, with nothing else going on: the last column is how many cores other programs used
  (Linux only).
- `--draft` raytraces at half size (fast and blocky, for slow computers) and `--fine` takes longer
  for a cleaner picture. Both work with or without `--shot`, and match the Draft and Fine stamps.
- `--palette pop`, `plotter`, `comet` or `picnic` chooses the look for this run. Old Sky and Mint settings open as Pop.
- `./odinray scene.odinray --level q1 out.bsp` (or `q2`, `q3`, `oa`, `ut99` or `ut2004`, which
  write the Unreal files named under **Unreal maps** beside `out`) exports a level and exits; the
  scene file comes first. `--quake DIR` (or `--game-dir DIR`) points at the game folder
  (Quake and Quake II levels need it for their colours), and
  `--bake` lights a Quake III Arena or OpenArena level with odinray's raytracer.
- `--version` prints the version, and `--help` the list of all options.
