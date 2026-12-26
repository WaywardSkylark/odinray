# Files and settings

[Back to the manual](manual.md)

## Scenes

A scene is an `.odinray` file. Painted pictures, sculpted terrain and models you changed are saved beside it, so
move them together. The layers of a texture are in a `.texlab` file beside its
picture. The files you imported are never written over.

Scenes from older versions open in newer ones. A scene from a newer version may be refused, with a message.

**If something goes wrong**

- **Autosave** keeps a copy of unsaved work every 5 minutes, beside the scene. It goes when you save or close.
- **After a crash** the next start offers that copy: **Bring it back**, **Delete it** or **Not now**.
- **A damaged scene** opens with everything that can still be read, and a message says what could not. Use **Save
  as...** to keep both.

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
| Games and compilers | the folder of each game, the program that Play starts, and whether the compilers were found |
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
| `--import FILE` | adds a model or map first; `pak0.pk3:maps/q3dm1.bsp` names a file in an archive |
| `--save SCENE` | writes the scene and exits |
| `--shot FILE.png` | draws a picture and exits; `--trace` raytraces it, `--size WxH` sets the size, `--panel` adds the window |
| `--draft`, `--fine` | faster and blockier, or slower and cleaner |
| `--level GAME OUT.bsp` | writes a level; the game is `q1`, `q2`, `q3`, `oa`, `ut99` or `ut2004` |
| `--game-dir DIR` | the game's folder, which Quake and Quake II need for their colours |
| `--bake` | lights a Quake III or OpenArena level with odinray's raytracer |
| `--palette NAME` | the look for this run |

`--help` lists them all, with the ones for measuring speed.
