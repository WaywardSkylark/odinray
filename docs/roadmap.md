# Roadmap

What odinray can do, what is new and what may come next.

## Since 1.5.0

In the code now, and in the next download:

- The Library has the models and textures of UT99 and UT2004, and finds installed games by itself.
- A picture can be the sky: one wide picture, a box of six, or a tile. It lights the scene, and goes into Quake II,
  Quake III and OpenArena levels. A tile goes into Quake levels.
- Things has a tree with every thing's materials and pictures. They can be dragged from one thing to another,
  and pictures can be dropped on the ground and the sky.
- Right-click a thing for **Edit**, which opens the right tool for it.
- A pickup can be added with the game's own model of it.
- Right-drag always turns the camera. Lifting a thing is now Shift+drag.
- Metal shows its surroundings while you work, and the smoothing of a render keeps more detail.
- Quake's super shotgun and Quake II's ammo appear in the game, and open levels have headroom.

## What is there

| Part | State |
|---|---|
| Modeling | shapes, booleans, editing points, edges and faces, Build, terrain, a check for faults |
| Looks | materials, patterns, pictures, tiles, painting on models |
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
