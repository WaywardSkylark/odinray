# Roadmap

What odinray can do, what is new and what may come next.

## New in 1.8.0

- [Pakdin](pakdin.md): a window of its own for the packages of Quake, Quake II, Quake III and OpenArena. It shows what
  is in them, which files are missing and who asks for them.
- Levels, pictures and models go from the scene into a package and back.
- Before an export or **Play** replaces a package you changed, odinray asks.
- When several packages hold the same file, the Library and imported levels take the one the game itself would use.

## What is there

| Part | State |
|---|---|
| Modeling | shapes, booleans, editing points, edges and faces, Build, terrain, a check for faults |
| Looks | materials, patterns, pictures, tiles, painting on models |
| Textures | layers, atlases and Quake III shaders, in the Texture suite |
| Nodes | shapes from connected nodes, formulas and random values |
| Game packages | pk3 and pak files: looking inside, finding what is missing, adding and mending, in Pakdin |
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
- A model put into a package is drawn solid by the game: see-through and shining parts would need a shader.
- Pakdin can't play sounds yet.
- A sun in a UT99 map lights it evenly, without shadows.

## Next

Making what is there better comes before anything new. Support for Half-Life and the Source games is an idea for
later, not a promise. FBX is not planned, because it is a closed format, and neither is a renderer that needs a
graphics card.
