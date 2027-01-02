# Library and importing

[Back to the manual](manual.md)

## Library

**Add > Library...** shows models, pictures, materials and scenes, each with a small picture.

- Drag one into the view, or click it and press **Add**. A model stands on the ground; a picture or
  material goes on the thing you drop it on, or on the ground or sky.
- Type in **Search**, or choose one folder in the list.
- **Add to library** keeps the selected thing for other scenes, and **Keep look** only its material.
- **Folders** sets where it looks: the [odinray folder](files.md#export-folders) and up to four more.

What you add is a copy in your scene. Changing it never changes the library.

## From your games

The library also shows the models and textures of games you own. When odinray finds a game, a row at the
top says **Use** and its name; press it once and the game is listed from then on. For a game kept somewhere
else, press **Add a game...** and choose its folder.

| Game | Models | Pictures |
|---|---|---|
| Quake | `.mdl` | textures in its maps and `.wad` files |
| Quake II | `.md2` | `.wal` and `.pcx` |
| Quake III Arena, OpenArena | `.md3` | `.tga`, `.jpg`, `.png` |
| UT99 | weapons, pickups, decorations, creatures, players | textures in its packages |
| UT2004 | static meshes, and the same as UT99 | textures in its packages |

- The first look through a big game can take minutes on a slow disk. You can go on working, and each game
  shows as soon as it has been read. Later it is quick.
- Searching works by name, folder and game, such as `quake ii models`.
- Models come with all their frames. Players and others with bones in UT2004 stand still in their rest pose.
- **The files stay in the game.** The scene remembers the game and the file, so someone else needs that game
  too. Without it, a box stands in the model's place. A model you edit becomes the scene's own.
- A level for the same game uses the game's own texture. For another game the picture is packed into the
  level, and the message after the export says so. Check what a game's licence allows before you share
  such a level.

## Importing

**Import...**, in Add and in the File menu, opens:

| Files | What comes in |
|---|---|
| `.obj` | the model, with its groups and pictures |
| `.gltf`, `.glb` | the model with its looks, pictures, bones and animations, in parts: see below |
| `.mdl`, `.md2`, `.md3` | Quake models with their frames |
| `.bsp` | a compiled Quake, Quake II, Quake III, OpenArena or Boxer level |
| `.map` | a Quake level's source, without curved patches |
| `.unr`, `.ut2` | a UT99 or UT2004 map |
| `.t3d` | an Unreal map as text, from UnrealEd |

Choose the game's folder first (Level > Export > **Folder...**), so a map finds its textures. Unreal maps
opened from the game's own `Maps` folder find them without it.

- A `.glb` or `.gltf` with several parts comes in as a group, a thing for each part under its own name. One with bones or
  animation, one that odinray wrote and one with more than 200 parts is one thing. Every material of the file becomes a
  [look](looks.md): colour, roughness, metal and glow, with the colour's picture on the faces. Points a file has twice
  are joined, except along an edge between two curved surfaces that the file keeps sharp.
- A `.sculta` script comes in as the model it makes: a group with its parts and looks, in metres with Y up whatever units it
  counts in. That takes the program [sculta](https://github.com/wrong-nebula/sculta), which odinray doesn't bring along: put
  it in `tools/bin` beside odinray, or on the PATH. A mistake in the script is shown with its line.
- For a [single-file Boxer game](pakdin.md#finished-boxer-games), use **File** on the Boxer row
  in **Settings > Games and compilers** to find its pictures and models.
- Maps bring their player starts, pickups and lights along. Unreal maps also bring jump pads and
  teleporters.
- UT2004 terrain comes in as terrain you can sculpt, with its layers blended into one picture. Holes in it
  are filled.
- Unreal textures show at up to 256 pixels in the view. The full size is read when you render or save, so
  keep the game's folder until then. A big UT2004 map can need several hundred megabytes to render.
- A `.t3d` holds brushes that are not cut out of each other yet: a room shows as a box seen from inside.
- Very long glTF animations are cut at 512 frames, sampled at 15 a second.
- From the command line, a file inside a game's archive can be named: `pak0.pk3:maps/q3dm1.bsp`.

If a scene from before version 1.5.0 shows an imported level's pictures upside down, import the level again.
