# The odinray manual

This page gets you started and describes the window and the keys. The rest is on pages of its own:

| Page | What it is about |
|---|---|
| [Making things](models.md) | adding shapes, editing them, Build, terrain, bones and animation |
| [Looks and light](looks.md) | materials, pictures, painting, sun, sky, lamps and rendering |
| [Texture suite](textures.md) | textures made of layers, atlases and Quake III shaders |
| [Shape nodes](nodes.md) | shapes made from connected nodes, with sliders, formulas and random values |
| [Pakdin](pakdin.md) | game packages: what is in them, what is missing, and mending them |
| [Library and importing](library.md) | your own files, the games you own, opening models and maps |
| [Making a level](levels.md) | the Level drawer, and levels for the Quake games and OpenArena |
| [Unreal maps](unreal.md) | levels for Unreal Tournament (UT99) and UT2004 |
| [Files and settings](files.md) | saving, autosave, export folders, settings, file formats, the command line |

To edit a [single-file Boxer game](pakdin.md#finished-boxer-games), open it in **Pakdin**.
**Save as...** makes a playable copy. You can change how an arena looks and keep its layout.

What is new in this version is listed in the [roadmap](roadmap.md#new-in-191).

## Your first picture

1. Start odinray. A splash shows for a moment (a click skips it), then a sphere on the ground under a sun.
2. Drag on empty space to look around. The mouse wheel moves closer or further away.
3. Click **Box** at the right to add a box. Drag it across the ground to where you want it.
4. With the box selected, choose **Surface** at the top and click a ready-made material at the lower
   right, such as **Gold**.
5. Press **R**. odinray traces the picture, with shadows and reflections. It starts rough and gets
   sharper by itself.
6. Press **F12** to save the picture, and **R** to go back to working.

**Ctrl+Z** undoes any step. The lamp at the bottom left says what you can do next.

For a first level, open **Level**, press **Level room**, choose a game and follow
[Making a level](levels.md).

## The window

**Title bar.** The scene's name, with a `*` when there are unsaved changes, the **File** menu, **Undo** and
**Redo**. On the right are **Game!** ([see the scene as the game draws it](levels.md#seeing-it-as-the-game-does)),
**Render!** (the same as R) and **Keys** (the same as F1). In the middle is the number of triangles in the scene
and in the selected thing. Type a number in **Budget** and the count turns yellow when the scene goes
over it; `off` turns that off.

**Tools**, across the top: Add, Shape, Surface, Rig, Light, Render and Level. Each opens its drawer on the
right. Click the tool that is already on to fold the drawer away, and any tool to open it again.
While you edit a shape's points only Shape can be used.

**Nodes**, **Textures** and **Pakdin**, beside the tools, open windows of their own: [Shape nodes](nodes.md), the
[Texture suite](textures.md) and [Pakdin](pakdin.md) for game packages.

**Stamps**, at the foot of the drawer: shapes in Add, materials and paint colours in Surface, quality in
Render.

**Things**, on the left: everything in the scene. Click one to select it. What a group holds is indented
under it, and the arrow folds it away. **Find** looks for a name. A small filled square marks a model
with animation, a hollow one a [Reference](models.md#shape) guide. `<` folds the shelf away and `>` brings
it back.

**Actions**, **View**, **Help** and **Settings**, under Things: the menu of the selected thing; focusing, snapping
and locking a drag to an axis; a hint for this tool; and the [settings](files.md#settings).

**The helper**, at the bottom: what you can do next, how far a render has got, where a file went or what went
wrong. **Log** shows the last eight messages. `v` folds the helper to a strip and `^` brings it back.

Rest the pointer on a button to read what it does. A slider's number is also a box: click it, type
and press Enter. A colour's swatch opens a colour picker.

### The menu of a thing

Right-click a thing on the shelf. The menu acts on it, or on everything selected with Ctrl+click.

| Item | Key | Does |
|---|---|---|
| Edit | | opens the tool for it: Edit shape, Sculpt, Rig, Lamps or Level > Things |
| Edit nodes | | opens the [nodes](nodes.md) the model was made with |
| Edit texture | | opens its picture in the [Texture suite](textures.md) |
| Rename | F2 | Enter keeps the new name, Esc the old one |
| Look at | F | turns the camera onto it |
| Cut, Copy, Paste | Ctrl+X, C, V | a copied model gets a mesh of its own. Right-click a group to paste into it |
| Duplicate | | a copy beside it, in the same group |
| Group, Ungroup | | puts things together, or takes a group apart |
| Delete | Delete | a jump pad or teleporter takes its arrival along |

### The Things tree

**Tree** on the shelf's title line also lists what things look like. Open a thing with its arrow and you
see its material, the pictures on it and, in an imported level, the game's shaders.

- Click a material or picture to open it in Surface. Right-click it for **Edit**. A picture from a file
  is copied first, so the file stays as it is. **Edit texture** opens a picture in the [Texture suite](textures.md).
- Two linked squares mark a material or picture that several things share. Change it and all of
  them change.
- Drag a material or picture onto another thing, on the shelf or in the view, to put it there too. An
  orange edge or a white ring shows what would take it. A material is then shared; a picture goes on that
  one thing.
- Materials and pictures from the [Library](library.md) can be dropped on a row too, or on empty space to
  keep them for later.
- **Not used**, at the end, holds the materials no thing has. They are saved with the scene. Right-click
  one to delete it.

## Keys and mouse

**F1** shows a shorter list over the picture. [Edit shape](models.md#editing-a-shape) adds keys of its own.

| In the view | Does |
|---|---|
| Drag on empty space | turns the camera around the scene |
| Right-drag, anywhere | turns the camera, also over a thing and while editing, painting or posing |
| Mouse wheel | moves closer or further away |
| Click | selects; a thin white ring shows what a click would pick |
| Click the ground or sky | selects nothing |
| Drag a thing | slides it across the ground |
| Shift+drag a thing | lifts or lowers it |
| Middle-drag a thing | slides it along one line, X or Z |
| Ctrl while dragging | moves in tidy steps |
| A number while dragging | moves exactly that far |

| Key | Does |
|---|---|
| R | switches between working and the raytraced picture |
| F | turns the camera onto the selection |
| Tab | starts or ends Edit shape |
| Delete | removes the selection |
| Ctrl+Z, Ctrl+Y | undo, redo (Ctrl+Shift+Z also redoes) |
| Ctrl+X, Ctrl+C, Ctrl+V | cut, copy, paste |
| F2 | renames the selection |
| Ctrl+N, Ctrl+O, Ctrl+S, Ctrl+Shift+S | new, open, save, save as |
| F12 | saves the picture |
| F1, F3 | shows the keys, or how long the picture takes |
| Esc | closes a menu, leaves Edit shape or Game!, or selects nothing |
| Ctrl+Q | closes odinray |
