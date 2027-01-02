# Files and settings

[Back to the manual](manual.md)

## Scenes

A scene is an `.odinray` file. Painted pictures, sculpted terrain and models you changed are saved beside it, so
move them together. The layers of a texture are in a `.texlab` file beside its
picture. The files you imported are never written over.

Scenes from older versions open in newer ones. A scene from a newer version may be refused, with a message.
A version from before models had several looks opens such a scene, says it skipped lines, and shows the whole model in
its first look; saving it there loses the others.
The same goes for a painted finish: the older version leaves it out.

**If something goes wrong**

- **Autosave** keeps a copy of unsaved work every 5 minutes, beside the scene. It goes when you save or close.
- **After a crash** the next start offers that copy: **Bring it back**, **Delete it** or **Not now**.
- **A damaged scene** opens with everything that can still be read, and a message says what could not. Use **Save
  as...** to keep both.

## Single-file games

Open a finished Boxer game in [Pakdin](pakdin.md#finished-boxer-games) or drop it on the window.
**File > Open scene** is for `.odinray` files. After editing, press **Save** in Pakdin and choose
**Save as...** with a new name. **Replace original** writes over the game you opened. Close it first.

## Exporting

**File > Export**:

| Row | Writes |
|---|---|
| Model as OBJ, Model as glTF | the selected model or shape |
| Player | the selected rigged model as a [Quake III player](models.md#a-quake-iii-player) |
| Picture | what you see, as F12 does |
| Level | the [level](levels.md) for the chosen game |
| Model into package | the selected model or shape as an MD3, [into a game package](pakdin.md#models-both-ways) |

## Export folders

Files go beside the scene unless you choose folders for them, in **Settings > Files and export folders**:

- **Pictures folder**: where F12 saves.
- **odinray folder**: everything else, sorted into `Games/<game>/Maps`, `Games/<game>/Models` and `Models`.

If a chosen folder is gone, the export stops and says so. An export only replaces a level that odinray made.

## Settings

**File > Settings...** holds what belongs to the program and not to the scene. **Search** finds a setting, and
**Default** puts one back.

| Group | What is in it |
|---|---|
| Display and render | the look (Pop, Plotter, Comet or Picnic), render quality and size |
| View and controls | which panels show, the Things tree, sounds |
| Files and export folders | see above |
| Library folders | up to four folders for the [Library](library.md) |
| Games and compilers | the folder of each game or a single Boxer file, the program that Play starts, and whether the compilers were found |
| Autosave | every 1, 5 or 10 minutes, or off |
| Speed | a box that shows how long each part of the picture takes (F3) |

They are kept in `~/.local/share/odinray/odinray/settings.txt` on Linux and
`%APPDATA%\odinray\odinray\settings.txt` on Windows.

## What each format keeps

glTF keeps the most, and is what changed models are saved as.

| | OBJ | glTF | MD2 | MD3 | MDL |
|---|---|---|---|---|---|
| Points | exact | exact | rounded | nearly exact | rounded |
| Faces with four or more corners | yes | triangles | triangles | triangles | triangles |
| Groups | yes | yes | one | yes | one |
| Pictures | named | inside | one name | a name for each group | no |
| Flat and smooth faces | yes | yes | all smooth | all smooth | all smooth |
| Animation | first frame | yes | yes | yes | yes |
| Bones | no | yes | as frames | as frames | as frames |
| Attachment points | no | yes | no | yes | no |
| Prelight colours, cut-outs, glow | no | yes | no | no | no |

A level that is exported and opened again:

| | Quake, Quake II `.map` | Quake III `.map` | `.t3d` | `.unr`, `.ut2` |
|---|---|---|---|---|
| Boxes and their materials | yes | yes | yes | yes |
| Round shapes | many-sided | no | many-sided | many-sided |
| Player starts and pickups | yes | yes | yes | yes |
| Lamps | yes | yes | place and colour | place, about the colour |
| Spots | shine all round | yes | yes | yes |
| Jump pads and teleporters | no | no | yes | yes |
| Sun and models | no | no | no | no |

Keep the `.odinray` scene: it is the only file with everything in it.

## The command line

```sh
./odinray scene.odinray                                            # open a scene
./odinray scene.odinray --shot out.png --trace --size 1920x1080    # raytrace a picture without a window
./odinray scene.odinray --level q3 out.bsp                         # write a level
./odinray --import model.glb --save scene.odinray                  # turn a model into a scene
```

| Option | Does |
|---|---|
| `--import FILE` | adds a model or map first, without the starter's ground and ball when no scene is named; `pak0.pk3:maps/q3dm1.bsp` names a level in an archive, `my.pk3:models/x.md3` a model with its pictures |
| `--do SCRIPT` | changes, checks and exports the scene without a window: see [Scripts](#scripts) |
| `--json` | with `--do`: `list`, `check` and `fix` answer in JSON, one document a line |
| `--save SCENE` | writes the scene and exits |
| `--shot FILE.png` | draws a picture and exits; `--trace` raytraces it, `--size WxH` sets the size, `--panel` adds the window |
| `--sheet FILE.png` | draws the front, the right side, the top and a slanted view in one picture, 1280x720 unless `--size` says otherwise, and exits. The front is the side toward +Z, with X to the right. The first three are flat, at one scale and with their measures. It fits everything, or the thing of a script's last `view`; an endless ground is only in the slanted view |
| `--draft`, `--fine` | faster and blockier, or slower and cleaner |
| `--level GAME OUT.bsp` | writes a level; the game is `q1`, `q2`, `q3`, `oa`, `boxer`, `ut99` or `ut2004` |
| `--game-dir DIR` | the game's folder, which Quake and Quake II need for their colours |
| `--bake` | lights a Quake III, OpenArena or Boxer level with odinray's raytracer; `--fine` takes 256 rays a point for 64, for dark rooms without speckles: about four times as long |
| `--palette NAME` | the look for this run |

`--help` lists them all, with the ones for measuring speed.

## Scripts

```sh
./odinray --do crate.txt --save crate.odinray --shot crate.png     # from an empty scene (the script says new)
./odinray crate.odinray --do - --json <<< "check"                   # the commands from standard input
```

A script is a text file with one command a line. It uses the same tools as the window.

```
new
add box Crate 1 1 1 at 0 0.5 0       # width, height, depth
look Crate 0.6 0.4 0.2 rough 0.8     # red, green, blue from 0 to 1
pick Crate edges sharp 60
bevel 0.05
check
export Crate crate.md3
```

`#` starts a comment, and a name with spaces goes in quotes. Lengths are the scene's units with Y up, angles are degrees.
Things are chosen by name, so a name has to be the only one of its kind. Faces, edges and points are picked by where they
are and how they lie, because their numbers change with every edit.

It says one line for each thing it changed: its name, size, triangles, and whether it is closed, with its volume then.
A warning follows when a piece of a thing or group touches nothing else, or runs into another piece: with the gap, or how
deep. Both are harmless and often meant. Things that stand by themselves are not compared. With `--json` only `check` has
the warnings. Large models use up what a script may look at: its later lines then give size and triangles only, and it says so.

A mistake stops the script and says which line it is in; no file is written then, not even by an `export` before it.
The exit code is 0 when all went well, 1 when `check` found something an export would wait for, 2 for a mistake.

| Look | |
|---|---|
| `list [THING]` | things with their kind, place, size, triangles and look |
| `game CODE` | choose the Level drawer game for checks and exports, for example `game boxer`. The codes are the same as for `--level` |
| `check [THING...]` | what the Check box says, for each thing in it when it is a group, including parts too big for the chosen MD3 target |
| `view YAW PITCH [THING]` | turns the camera for `--shot` and fits everything, or one thing, into the picture |

| Make | |
|---|---|
| `new` | takes everything away |
| `add box NAME W H D` | also `sphere NAME R`, `cylinder NAME R H`, `cone NAME R H`, `torus NAME R THICKNESS` |
| `lathe NAME SIDES R,H R,H ...` | an outline from bottom to top, spun round |
| `import FILE [NAME]` | a model, as `--import` takes it, `.sculta` too, but no level. Only `at` and `turn` may follow; without `at` it stands on the ground in the middle |

After these, in any order: `at X Y Z`, `turn TURN [TILT [ROLL]]`, `sides N`, `wear THING`. A new thing's middle is at 0 0 0;
a lathe's axis and height 0 are.

| Things | |
|---|---|
| `move THING X Y Z`, `move THING by X Y Z` | |
| `turn THING TURN [TILT [ROLL]]` | round Y, then X, then Z |
| `scale THING S`, `scale THING X Y Z` | |
| `sides THING N` | of a round shape that is no mesh yet |
| `rename THING NAME`, `copy THING NAME`, `remove THING` | |
| `join THING OTHER...` | makes them one mesh; each part keeps its look |
| `look THING R G B [rough N] [metal N] [glow R G B] [picture FILE SIZE]` | a look of its own |
| `wear THING OTHER` | the look of another thing |
| `look faces R G B ...`, `wear faces OTHER` | the same for the picked faces only |

The mesh tools make a mesh of a plain shape first, as Edit shape does.

| Mesh | |
|---|---|
| `pick THING faces\|edges\|points` | `all`, or `within X Y Z X Y Z` (a box in the scene); faces `facing X Y Z [DEGREES]`; edges `open`, or `sharp DEGREES` |
| `grow`, `shrink`, `shift X Y Z` | what is picked |
| Faces | `extrude [LENGTH]`, `inset`, `flip`, `delete`, `smooth`, `flat`, `subdivide`, `duplicate`, `separate NAME` |
| Edges | `bevel [WIDTH]`, `split`, `loopcut`, `dissolve`, `fill`, `bridge`, `extend [LENGTH]` |
| Points | `merge`, `connect` |
| The whole thing | `weld THING`, `quads THING`, `triangles THING`, `mirror THING` (across its own X), `round THING`, `unwrap THING`, `simplify THING SHARE` (0.5 leaves half the triangles) |

| Finish | |
|---|---|
| `fix THING` | every safe repair, as Fix all; says how many faults it took out and how many are left |
| `optimize THING` | splits parts that are too big for the game when they are written |
| `far THING` | its `.md3` gets two far versions beside it, as [the Far versions switch](models.md#far-versions) does |
| `export THING FILE [anyway]` | `.md3` with its pictures beside it, `.glb` or `.obj`, as File > Export writes them. A group becomes one model, each part in its looks. A faulty model isn't written unless you say `anyway` |

The names in an `.md3` begin at the folder `models`, when its path has one: `mypack/models/props/crate.md3` looks for
`models/props/crate.tga`.

For Boxer, run `game boxer` before `export`. New looks also write a shader file in
`mypack/scripts`. Keep that folder beside `models` when packing the game. Glow uses the pigment colour.
A separate emission colour does not carry over to Boxer.
A painted finish goes with a model as `NAME_mask.tga`, 32 bits, named at the end of the shader's `q3map_material`
line: shade, roughness, metal and glow in red, green, blue and alpha. A pattern under it is left out, with a
message. Levels don't take a painted finish along yet.

An imported MD3 surface keeps its original shader name even when its picture is missing.
Keep the original shader script and its pictures, including any mask, installed in the game.
Changing the look on a surface writes a replacement and names the surface in the export message.
