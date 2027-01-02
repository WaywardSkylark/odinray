# Roadmap

What odinray can do, what is new and what may come next.

## New in 1.9.5

- A [glTF model with several parts](library.md) comes in with each part under its own name and every look.
- `--sheet` draws a scene from the front, the side, above and at a slant in [one picture](files.md), with its measures.
- A [script](files.md#scripts) says what it changed, and warns about pieces that hang loose or run into each other.
- [Sculta](https://github.com/wrong-nebula/sculta) scripts open as models, if you have that program.
- In Boxer levels the raytracer now also works out the light for things that move.

## New in 1.9.1

- Open a [single-file Boxer game](pakdin.md#finished-boxer-games) in Pakdin and save a playable copy.
- Reshape a model, paint its picture or replace a sound. Change an arena's pictures and materials while keeping its layout.
- If a level export leaves out a model, the window warns you before you play.

## New in 1.9.0

- [Scripts](files.md#scripts): make, check and export a scene without a window.
- One model can have [several looks](looks.md), and a brush paints its finish: roughness, metal, glow and shade.
- [Far versions](models.md#far-versions): simpler copies of a model for when it is small on the screen, made by odinray.
- A Quake III model you open and export unchanged keeps the light it came with.
- [Boxer](https://github.com/WaywardSkylark/boxer) is a game to choose: levels with fine baked light and a picture of
  the room for metal to mirror, and models with their finish.
- Pakdin's tools for packages also work [without a window](pakdin.md), as `odinray pak`.

## What is there

| Part | State |
|---|---|
| Modeling | shapes, booleans, editing points, edges and faces, Build, terrain, a check for faults |
| Looks | materials, several on one model, patterns, pictures, tiles, painting colour and finish on models |
| Textures | layers, atlases and Quake III shaders, in the Texture suite |
| Nodes | shapes from connected nodes, formulas and random values |
| Game packages | single-file Boxer games, pk3 and pak files: looking inside, finding what is missing, adding and mending, in Pakdin |
| Animation | bones, weights, keys, Quake III players |
| Rendering | a raytracer on the processor with soft shadows, glass, metal, skies and a cartoon look |
| Files | OBJ, glTF, MDL, MD2 and MD3, both ways |
| Quake, Quake II, Quake III, OpenArena | opens and makes levels |
| UT99, UT2004 | opens and makes maps, ready to play |
| Boxer | makes levels and models |
| Scripts | making, checking and exporting scenes without a window |
| Safety | undo everywhere, autosave, recovery after a crash |

## Known limits

- The final render draws the glass and glowing parts of the games' pickup models as solid.
- HDR pictures can't be read.
- Quake takes only a tiled sky picture, and Unreal maps show the sky's colour in its place.
- Rings and booleans are left out of levels.
- Meshes can't be cut out of each other.
- A model put into a package is drawn solid by the game: see-through and shining parts would need a shader.
- Only a model for Boxer takes a painted finish along.
- A Boxer level has one room picture, so metal in its other rooms mirrors that room too.
- Pakdin can't play sounds yet.
- A sun in a UT99 map lights it evenly, without shadows.

## Next

Making what is there better comes before anything new. Support for Half-Life and the Source games is an idea for
later, not a promise. FBX is not planned, because it is a closed format, and neither is a renderer that needs a
graphics card.
