# Making a level

[Back to the manual](manual.md)

odinray turns a scene into a level for Quake, Quake II, Quake III Arena, OpenArena, Boxer, Unreal Tournament (UT99)
or UT2004. What is special about the last two is on the [Unreal page](unreal.md).

## A first level

1. In **Level**, choose the **Game**.
2. Under **Things**, press **Level room**: a closed room with a light and a player start.
3. Add shapes, pickups or a jump pad.
4. Under **Export**, press **Folder...** and choose the game's folder: `id1` for Quake, `baseq2` for Quake II. They need
   it for their colours. Quake III Arena, OpenArena and Boxer don't need one.
5. Press **Export level**, then **Play**.

The Quake games need the level compilers. They come with the Windows download. From source, run
`tools/get-tools.sh` once, or `tools\get-tools.ps1` on Windows.

## Boxer

Choose **Level → Game → Boxer** before checking a model. A part can hold 4,096 points and
8,192 triangles. A point used with two different picture coordinates counts twice.
**Optimize** splits larger parts when writing the file. Level pictures can have up to
8,192 pixels on each side, in powers of two.

**Export level** uses the Quake III tools and writes a `.pk3` for the game's `base` folder.
New walls and models carry the look's roughness and a paint, metal, glass or glow shader.
A glowing look shows its own light only, not the room's. Glass opacity is in the colour
picture. **Play** starts Boxer with the map you exported.

For a [single-file game](pakdin.md#finished-boxer-games), choose **File...** beside **Folder...**.
You can open an arena to look around or take parts. To change its shape you need the original level
source. Exporting the imported scene can lose walls, collision and lighting. To change the finish
and keep the layout, replace the pictures or material scripts in Pakdin and save a copy.

Boxer puts baked wall lighting in 1,024 × 1,024 pictures. For a map called `hall`, the first
one is `maps/hall/lm_0000.tga`. Choose a short map name without spaces. The package includes
these pictures and their shader script. Keep them together when copying a level. **Light with
odinray** paints the same pages, and lights the grid in the map that moving things take their light from: a
point every 16 units, or further apart in a large level, which has at most 262,144 points. A thing on a thin wall can take
a little light from the other side when its middle is less than half a step from the wall. A wall made of a curve
doesn't keep light from things behind it; one made of blocks does. An open level close to the
limit, 242,109 points, took 37 seconds more for its grid on two processor cores, and about two and a half minutes with `--fine`.
Quake III and OpenArena keep their 128 × 128 pages inside the map.

When something in a Boxer level is metal, **Light with odinray** also makes `maps/hall.shine`: a
blurred picture of the room, seen from a metal thing near the middle of them all, for metal, glass
and shiny paint to mirror. There is one for the whole level, so in a level of several rooms the
others mirror that room too. Metal things up to 4 units long are left out of it. The map's name may
only have letters, digits, `_` and `-` for this.

## Things

- **Player start**: where the player begins, facing the way it is turned. Without one, the level starts where the
  camera looks, or on the nearest floor with room.
- **Jump pad** and **Teleporter**: each comes with its arrival. Move the arrival and the pad throws the player there;
  the view shows the arc.
- **Game items**: choose a group, then the pickup by the game's own name. The list beside **Add item** says what to
  add: the **Pickup**, the game's own **Model** of it, or **Both**. Model needs the game's folder. With Both, the
  model shows you where the pickup is and is left out of the level, as the game draws its own.
- **Surface** says how a wall behaves:

| Surface | Quake | Quake II | Quake III, OpenArena | UT99, UT2004 |
|---|---|---|---|---|
| Solid, No collision, Leave out | yes | yes | yes | yes |
| Water | yes | yes | yes | |
| Slick | | yes | yes | |
| Ladder | | yes | | |

## Export

- **Export level** writes the level beside the scene, or in your [odinray folder](files.md#export-folders), while
  you go on working. **Cancel** stops it. It only replaces files odinray made.
- **Play** copies the level to where the game reads it and starts the game: Quakespasm, Yamagi Quake II, ioquake3
  or OpenArena. **Engine...** picks another program. Play and Game! also work with Boxer.
- **Pakdin** opens the exported package of a Quake III, OpenArena or Boxer level and shows what is missing in it: see
  [Pakdin](pakdin.md).
- **Light with odinray** (Quake III Arena, OpenArena and Boxer) lights the level with odinray's own raytracer: soft
  shadows, sky, glowing materials and one bounce. It takes longer, and looks like odinray's own picture.
- **Pattern per shape** starts each pattern at the middle of its shape. Without it, patterns run on from wall to
  wall.
- **Game look** shows glass in the view as the game will. **Game light** shows an imported level with the light
  baked into it.

### Seeing it as the game does

**Game!** in the title bar compiles the level and shows the result in the view, without starting the game. You
can look around but not edit. **Back**, R or Esc returns. Your exported files are left alone.

## What becomes what

One odinray unit is 32 Quake units.

| In the scene | In the level |
|---|---|
| Box, ground | a solid block, a thin floor |
| Sphere, tube, cone | smooth curves in Quake III and OpenArena, many-sided blocks in the others |
| Terrain | sloped blocks, at most 8 x 8 for each terrain |
| Model | walls with its own pictures; see below |
| Ring, boolean | left out, and named in the message |
| Lamp, glowing shape | a light of the same colour. Spots stay spots, but shine all round in Quake and Quake II |
| Glass | see-through in Quake III, OpenArena and Quake II; solid in Quake |
| Pickup | the closest one the game has. Quake and Quake II have no haste, flight or hand teleporter |
| Sun | the game's sunlight |
| Sky picture | the six sides of the sky in Quake II, Quake III and OpenArena. Quake takes only a **Tiled** one |

A sky picture's own light is in a Quake level only with **Light with odinray**. A box of sky closes the level
off, so it can't leak.

**Models** need a closed skin with its faces outwards, as **Check** in Shape tests. One that bends inwards is cut
into up to 64 parts. If that doesn't work, Quake III, OpenArena and UT2004 take the model as it is, and the
other games leave it out. The message after the export says why.

**Bots** in Quake III and OpenArena find their way when `bspc` is among the compilers, as it is in the Windows
download.

## Files it writes

| Game | Files |
|---|---|
| Quake | `.map`, `.bsp`, `.wad` |
| Quake II | `.map`, `.bsp`, and its textures and sky in `textures/` and `env/`. Copy both into `baseq2` |
| Quake III Arena, OpenArena | `.map`, `.bsp` and a `.pk3` with everything in it, for `baseq3` or `baseoa` |
| Boxer | `.map`, `.bsp` and a `.pk3` with everything in it, for `base` |
| UT99 | `.unr` and `.t3d` |
| UT2004 | `.ut2` and `.t3d` |

## Picture sizes in the games

A game gets a picture at its own size when it can take it. Otherwise it is made smaller, and the message says how
many were.

| Game | Biggest | Sides | Colours |
|---|---|---|---|
| Quake, Quake II | 256 x 256 | multiples of 16 | 256 fixed ones |
| Quake III Arena, OpenArena | 1024 x 1024 | powers of two | all |
| UT99 | 256 x 256 | powers of two | 256 for each texture |
| UT2004 | 1024 x 1024 | powers of two | all |

A side under 64 becomes 64. In Quake and Quake II a side is also at most 128 times the picture's **Size**, because
finer textures make a big level more than they can load.
