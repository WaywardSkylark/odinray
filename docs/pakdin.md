# Pakdin

[Back to the manual](manual.md)

**Pakdin**, in the top row, opens a window of its own for game packages: the pk3 files of Quake III and OpenArena, and
the pak files of Quake and Quake II. It shows what is in them, which files are missing and who asks for them, and it
mends them. Pakdin is also a program of its own; this window is the same thing beside your scene.

![The Pakdin window with a missing picture](pakdin.png)

## Mending a package

1. Press **Pakdin**, then **Open...** and choose a package or a whole game folder. You can also drag it onto the window.
2. **Missing** above the tree lists the files that are asked for but in no open package. Open the game's own packages
   too, or everything the game brings along counts as missing.
3. Click a missing file. **Why is this needed?** at the right shows the way to it: a map, its shader, its picture.
4. Drag the right file onto the window. It gets the name that was asked for.
5. **Save** writes the package. Until then nothing on the disk changes, and **Undo** takes back one change at a time.

The game's own packages are read only. A change to one of their files goes into a package of yours.

## Good to know

- Ctrl+Z, Ctrl+S and Ctrl+O count for the window that has the keyboard. The scene's undo and the packages' undo have
  nothing to do with each other.
- When you close odinray, it asks about package changes that are not saved too.
- **Keys** in the window lists its keys.
- Sounds can't be played here yet, and Ogg sounds can't be opened. Pakdin itself does both.
