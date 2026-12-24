# Unreal maps

[Back to the manual](manual.md)

[Making a level](levels.md) describes the Level drawer. This page says what is special about Unreal Tournament
(UT99) and UT2004.

## Playing your map

Choose the game in **Level** and press **Export level**. No editor or compiler is needed.

| Game | Copy this file | To |
|---|---|---|
| UT99 | `<name>.unr` | the game's `Maps` folder |
| UT2004 | `<name>.ut2` | the game's `Maps` folder |

Start the name with `DM-` and the game lists it under deathmatch. Textures are inside the file. Start the map from
the game: **Play** and **Game!** are for the Quake games.

The export also writes a `.t3d`, a text map for UnrealEd. Open it with File > Import and press Build All. It
only names its textures, so import pictures with those names first.

## How it comes out

| | UT99 | UT2004 |
|---|---|---|
| Size of one odinray unit | 48 Unreal units | 60 Unreal units |
| Lamps | light the walls, with shadows | the same |
| Sun and sky | an even light without shadows | baked in with shadows, with one bounce |
| Glass | see-through and solid | the same |
| Metal without a pattern | a painted reflection that stays put as you walk past | the same |
| Models | cut into solid parts | the same, or as they are when that fails |
| Terrain | blocks | blocks |
| Sky picture | left out: the sky's colour shows | left out, but it lights the walls |

- Lighting a big UT2004 map takes a while; the drawer shows how far it is.
- Jump pads, teleporters, player starts and pickups work as in the Quake levels, with the game's closest pickup.
  In UT99 a railgun becomes the shock rifle, for example. The message after the export names what was left out.
- **Bots** get paths to every floor and pickup a player can reach by walking, jumping, dropping, jump pad or
  teleporter. Drops of more than 6.25 units and leaps over gaps are left out.
- A player start too close to a floor is lifted, because the game can't put a player there. The message says so.
