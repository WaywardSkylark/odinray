# Making things

[Back to the manual](manual.md)

## Add

The stamps **Sphere**, **Box**, **Tube**, **Ring**, **Cone**, **Mesh** and **Hills** put a shape where the camera is
looking. Mesh is a box you can edit point by point at once; Hills is a landscape you can sculpt.

The buttons above them:

- **Import...** opens a model or a map: see [Importing](library.md#importing). After one of a Quake III
  player's three files, **Import whole player** brings in the player.
- **Lamp** adds a light. The view shows it as a wire bulb; its light is set in
  [Light > Lamps](looks.md#lamps).
- **Lathe...** spins an outline round into a model. Click on the pad to add points, drag to move them, and
  take one out with **Remove**. **Vase**, **Goblet** and **Pawn** are outlines to start from. Pick the number
  of sides and press **Done**.
- **Build...** makes copies, pipes, springs, stairs and smooth shapes: see [Build](#build).
- **Library...** shows your files and your games' files: see [Library](library.md).

Player starts, pickups, jump pads and teleporters are in [Level](levels.md).

## Shape

Moves, turns and sizes the selected thing.

- The **name** at the top can be typed over.
- **X**, **Y** and **Z**: drag on the letter, or click the number and type. **Scale**, **Turn** and **Tilt** work the
  same way. Under them are the thing's real sizes, such as width or radius.
- **Edit shape** (Tab) opens its points, edges and faces. A plain shape becomes a mesh first.
- **Combine** makes one thing of two. Choose the other in the list, then **Join**, **Cut** (the second out of the
  first) or **Overlap** (only where both are). Click the result twice to select a part inside it.
  **Take apart** frees the parts. Two models are joined with **Join into this one**, and each part keeps its look.
- **Look at it** (F) turns the camera onto it.
- **Sides** sets how many sides a round shape is drawn and exported with, or give a number of
  **Triangles** to stay under. The raytraced picture is truly round whatever this says.
- **Reference** makes the thing a guide: dimmer, not clickable in the view, and left out of renders and
  levels. Points still snap to it.
- **Frame** and **Play** show the animation of a model that has one.
- **Check** looks for faults in a model: see [below](#checking-a-model).

The ground is selected from the Things shelf. Clicking a part of a group selects the group;
**Ungroup** splits it.

## Editing a shape

Select a shape and press **Tab**. **Points**, **Edges** and **Faces** choose what a click picks. Tab, Esc or **Done**
goes back.

| Do this | To |
|---|---|
| Click, Shift+click | pick one part, add or remove one |
| Shift+drag from empty space | add everything in a rectangle |
| Double-click | pick a loop of edges or a ring of faces |
| Drag a picked part | move the picks |
| X, Y or Z while dragging | move along that axis only |
| + and - | grow or shrink the picks |
| L | pick the connected piece under the pointer |
| G, or **X-ray** | see and pick through the shape |
| F, or **Focus** | look at the picks |
| Delete | delete picked faces, dissolve picked edges |

The X, Y and Z boxes show the middle of the picks; type to move them exactly.

**With faces picked**

- **Extrude** pushes them out, with new sides. **Inset** puts a smaller face inside each.
- **Subdivide** splits each into smaller faces. **Delete** removes them. **Flip** turns them round.
- **Duplicate** copies them and keeps the copies picked. **Separate** makes them a thing of their own.
- **Smooth** shades them as one rounded surface, and **Flat** undoes that.
- The **look** list shows the look the picked faces wear. Choose another, or **New look...** for one of their own,
  which opens in Surface. Exports keep them: each look is a surface of an MD3, a material of a glTF or OBJ. A level, a
  Quake III player and a boolean still take only the look of the thing as a whole.
- **Again**, or the `.` key, repeats Extrude, Inset, Flip or Subdivide on other faces.

**With edges picked**

- **Split** puts a point in the middle. **Loop cut** cuts the whole ring of faces in two.
- **Bevel** cuts the edges off with a narrow face. **Dissolve** removes them and joins the faces beside them.
- **Fill hole** closes a hole from an edge on its rim. **Bridge** joins two holes with the same number of
  points. **Extend** grows new faces out from an open edge.

**With points picked**

- **Join** makes them one point. **Connect** cuts a face between two points.
- **Weld** joins points that lie on top of each other, as imported models often have.

**Always there**

- **Round** makes the whole shape smoother, more with each press.
- **Mirror X** builds the other half of the shape.
- **Pick all** picks everything. **Save OBJ** writes the shape for other programs.
- With no faces picked: **Triangles to quads** (Loop cut and Bevel need four-sided faces) and
  **All to triangles**.

Moving points of an animated model moves them in every frame.

## Build

**Build...**, in Add and in Shape, makes models from a few numbers that stay changeable, also after
saving and opening the scene.

New models:

- **Pipe** follows points you draw, seen from above. **Height** lifts the picked point, **Flat** makes it a
  ribbon, such as a road, and **Curved** rounds the bends.
- **Spring** is a coiled wire. **Stairs** is a spiral stair.

From the selected shape or model:

- **Row** puts copies in a line, **Circle** round a circle and **Grid** in rows. A Circle can climb (**Rise**) and
  go round more than once (**Turn**, 360 is once).
- **Smooth** rounds the shape in three levels. Each makes four times the faces.

**Keep as is** fixes the numbers, so you can build on the result: a circle, kept, then a row, is a row of
circles. Editing the model by hand fixes them too; undo brings them back. A model with bones or
animation can't be built on, and a model stops at about 200,000 faces.

For shapes with sliders and formulas of your own, use [Shape nodes](nodes.md).

## Terrain

Add **Hills**, or select a terrain, choose Shape and press **Sculpt**. Then drag on the ground.

- **Raise**, **Lower**, **Smooth** and **Flatten** choose what the brush does. Flatten goes to the height where the
  drag began. **Size**, **Strength** and **Soft** set the brush.
- Outside Sculpt, **Width**, **Depth** and **Height** set its size and **Detail** the number of samples, up to
  257 x 257. The shape stays.
- **Start over** makes it **Flat**, or new **Hills** from **Seed** and **Roughness**.

## Bones and animation

Select a model and choose **Rig**.

- **Add bone**, then click the model where the joint goes. The new bone hangs from the selected one.
- Drag on the model to turn the selected bone. Drag a hand or foot and the two bones above it follow;
  Shift+drag turns it alone. A bone at the top of a chain moves with Shift+drag.
- **Auto weights** makes the nearby points follow each bone. **Weights** shows which points follow the
  selected bone and lets you paint that: **Add**, **Subtract** and **Smooth**.
- **Reset bone** and **Reset pose** clear one bone or all of them.
- **To animate:** move **Frame** to a frame, pose the model and press **Key**. The pose blends between keys; the
  button beside Key picks **Smooth**, **Linear**, **Step** or **Flat**. **Loop** blends the last key back to the first.
  Moving Frame without pressing Key drops the pose.

### A Quake III player

**Player** exports the model as a player for Quake III Arena or OpenArena.

1. Name one bone `waist` and one above it `head`. A bone named `hand` holds the weapon.
2. Go to the frame where each move starts and mark it with **Move**: stand, walk, run, jump and so on. A
   move you leave out borrows the nearest one.
3. Set **Height**, how tall it is in the game (56 fills the box the game uses for hits), and **Front**, the way
   it faces in the scene.
4. Press **Export player** and put the `.pk3` in the game's `baseq3` or `baseoa` folder.

Quake III refuses a model with 1,000 points or 2,000 triangles in one part. OdinRay warns you before the export: press **Optimize** and the file gets those parts split into pieces the game takes. It looks the same, and your model in the scene does not change.

### A model from a single-file game

In [Pakdin](pakdin.md#finished-boxer-games), select an MD3 and press **Add to the scene**.
Reshape it, select the same file in Pakdin and choose **File > Export > Model into package**.
Keep the model's name. Parts of one model may share a picture. To recolour them, open their
`base.tga` in the Texture suite, paint it and press **Into package**. Save the game in Pakdin.

### The light on an imported model

An `.md3` says at each point which way the surface faces for the light. OdinRay keeps that, also in a saved scene and when
you join, turn or scale the model, and writes it again on export. Where you change the shape, it works it out from the faces.
The view here always works it out. Of other files, `.glb` too, it isn't kept.

### Far versions

A model that is small on the screen needs fewer triangles. Turn on **Far versions** in the **Check** box and an exported
Quake III model or player gets two more files: `NAME_1.md3` with half the triangles and `NAME_2.md3` with a quarter
(`lower_1.md3` and so on for a player). The game picks one by size. The button beside the switch shows each of them in the
view; your model in the scene does not change.

The outline may differ by 1 % for the first and 3 % for the second. A model that would lose more keeps more triangles,
and the export says so. Picture seams, sharp edges between flat faces and the borders between looks keep their lines.
A player's moves are kept, but its outline is measured only in the first one. Leave the switch off for a later export and the
old `_1` and `_2` stay where they are: delete them, or the game shows the old model from afar.

## Checking a model

**Check**, in Shape, lists what is wrong with a model. **Fix** repairs one fault, **Fix all** all of them,
**Select** shows where it is and **Leave** hides it until odinray closes.

| Fault | What Fix does |
|---|---|
| Faces that name points that aren't there | takes them out |
| Points that are nowhere | puts each in the middle of its neighbours |
| Several points at one place | joins them |
| Faces with no area | takes them out |
| Faces turned backwards | turns them round |
| Edges with three or more faces | nothing: select them and delete a face |
| Holes | closes each simple hole with a face |

Exporting a model or player with faults opens the same list first. **Export anyway** writes it as it is.
