# Roadmap

What odinray can do, what is new and what may come next.

## New in 1.7.0

- The [Texture suite](textures.md): textures made of layers in a window of its own, live on the model, up to 1024 x 1024
  pixels. It also packs atlases and edits Quake III shaders.
- [Shape nodes](nodes.md): shapes made from connected nodes, with sliders, formulas and random values. A model
  remembers its nodes.
- Nodes and Textures have their own buttons in the top row.
- Before a player is exported, odinray says which parts are too big for Quake III. **Optimize** splits them without
  losing detail.

## What is there

| Part | State |
|---|---|
| Modeling | shapes, booleans, editing points, edges and faces, Build, terrain, a check for faults |
| Looks | materials, patterns, pictures, tiles, painting on models |
| Textures | layers, atlases and Quake III shaders, in the Texture suite |
| Nodes | shapes from connected nodes, formulas and random values |
| Animation | bones, weights, keys, Quake III players |
| Rendering | a raytracer on the processor with soft shadows, glass, metal, skies and a cartoon look |
| Files | OBJ, glTF, MDL, MD2 and MD3, both ways |
| Quake, Quake II, Quake III, OpenArena | opens and makes levels |
| UT99, UT2004 | opens and makes maps, ready to play |
| Safety | undo everywhere, autosave, recovery after a crash |

## Known limits

- The final render draws the glass and glowing parts of the games' pickup models as solid.
- HDR pictures can't be read.
- Quake takes only a tiled sky picture, and Unreal maps show the sky's colour in its place.
- Rings and booleans are left out of levels.
- Meshes can't be cut out of each other.
- A sun in a UT99 map lights it evenly, without shadows.

## Next

Making what is there better comes before anything new. Support for Half-Life and the Source games is an idea for
later, not a promise. FBX is not planned, because it is a closed format, and neither is a renderer that needs a
graphics card.
