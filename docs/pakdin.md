# Pakdin

[Back to the manual](manual.md)

**Pakdin**, in the top row, opens a window of its own for game packages: the pk3 files of Quake III and OpenArena, and
the pak files of Quake and Quake II. It shows what is in them, which files are missing and who asks for them, and it
mends them.

![The Pakdin window with a missing picture](pakdin.png)

## Mending a package

1. Press **Pakdin**, then **Open...** and choose a package or a whole game folder. You can also drag it onto the window.
2. **Missing** above the tree lists the files that are asked for but in no open package. Open the game's own packages
   too, or everything the game brings along counts as missing.
3. Click a missing file. **Why is this needed?** at the right shows the way to it: a map, its shader, its picture.
4. Drag the right file onto the window. It gets the name that was asked for.
5. **Save** writes the package. Until then nothing on the disk changes, and **Undo** takes back one change at a time.

The game's own packages are read only. A change to one of their files goes into a package of yours.

## Levels, both ways

**From the scene into a package.** After an export for Quake III or OpenArena, press **Pakdin** beside **Play** in the
[Level drawer](levels.md). The new package opens with its map chosen. The game's own packages open too if odinray knows
the game's folder. Export again as often as you like: the window shows the new file by itself. An export writes the
whole package anew. If you changed it since the last export, odinray asks before it replaces it, and **Play** asks
the same about its copy in the game's folder. Files you add are best kept in a package of their own.
While the package has changes you haven't saved, nothing is exported.

**From a package into the scene.** Choose a map and press **Open in the scene**. odinray asks about unsaved work, then
the level takes the scene's place, with the pictures from the packages that are open. It comes as plain shapes: the
objects it was made from are only in its .odinray file. Save changes in the packages first.

## Pictures, both ways

**Into a package.** Select a thing with a picture and press **Into package** under Surface > Picture, or press it in
the [Texture suite](textures.md). The picture becomes a .tga file in the package you chose in the Pakdin window:

- If you chose a **missing picture** there, it gets exactly that name, so it is no longer missing.
- Otherwise it is a new file in `textures/`, and you can type its name at once.

**Out of a package.** Choose a picture and press **Open in the Texture suite**. Paint on it, then press **Into
package** there: it goes back over the same file. A .jpg becomes a .tga of the same name; the game takes either. A
picture from the game's own packages goes into your own package above them.

Like every change in Pakdin, this can be undone there, and nothing is written before you press Save. The suite's own
Save keeps the layers, not the package.

## Good to know

- Ctrl+Z, Ctrl+S and Ctrl+O count for the window that has the keyboard. The scene's undo and the packages' undo have
  nothing to do with each other.
- When you close odinray, it asks about package changes that are not saved too.
- **Keys** in the window lists its keys.
- Sounds can't be played in this window yet, and Ogg sounds can't be opened.
