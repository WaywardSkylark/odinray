# Pakdin

[Back to the manual](manual.md)

**Pakdin**, in the top row, opens a window of its own for game packages: the pk3 files of Quake III and OpenArena, and
the pak files of Quake and Quake II. It shows what is in them, which files are missing and who asks for them, and it
mends them.

![The Pakdin window with a missing picture](pakdin.png)

## Finished Boxer games

Drop a single-file game on the window or choose **Open...** in Pakdin. To use its models and pictures in the library,
choose **File** on the Boxer row in **Settings > Games and compilers**. You can also import a part directly,
for example `odinray --import game:models/lamp/body.md3`.

**Save as...** keeps the original. Choose an unused name. To overwrite the game, close it first and choose **Replace original**.
Updates from the makers may refuse a changed game. The program and `licenses.txt` stay intact.
Other programs with an attached ZIP open for inspection only.

Where parts share a `base.tga`, paint that picture in the Texture suite and put it back.
Changing a single face's colour does not repaint this picture. To put a reshaped part back, keep its name
and select its original MD3 in Pakdin. The smaller versions are separate files.
Open a finished arena to look around or take parts. To keep the playable layout, change the pictures
and material scripts in the game. Exporting the scene again can leave out the whole arena mesh.

For a command-line edit, use `odinray pak replace game menu/move.wav new.wav --as my-game`.
Omitting `--as` changes the game in place.

## Without a window

Run `odinray pak` for help. Work on copies outside the game folder. These commands leave window settings alone.

```sh
odinray pak list room.pk3
odinray pak check room.pk3 --json
odinray pak extract room.pk3 tree
odinray pak pack rebuilt.pk3 tree
odinray pak compare room.pk3 rebuilt.pk3
odinray pak needs base.pk3 room.pk3 --from maps/room.bsp
odinray pak hidden base.pk3 room.pk3
```

To extract one file, put its name after the destination folder. Extraction skips unsafe or unsupported entries,
reports them and returns 1. It refuses links below the destination. Use `--force` to replace existing files.
Choose a new `.pak` or `.pk3` name for `pack`. The commands `add`, `replace`, `remove` and `rename` edit a package in place.
Pakdin verifies the new package before publishing it.

Give `needs` and `hidden` packages or game folders in order of increasing priority. Both accept `--json`, as do
`list` and `check`. The exit code is 0 on success, 1 for a problem or a difference, and 2 for incorrect arguments.

## Mending a package

1. Press **Pakdin**, then **Open...** and choose a package or a whole game folder. You can also drag it onto the window.
2. **Missing** above the tree lists the files that are asked for but in no open package. Open the game's own packages
   too, or everything the game brings along counts as missing.
3. Click a missing file. **Why is this needed?** at the right shows the way to it: a map, its shader, its picture.
4. Drag the right file onto the window. It gets the name that was asked for.
5. **Save** writes the package. Until then nothing on the disk changes, and **Undo** takes back one change at a time.

Packages opened automatically from a game's folder are read only. A change to one of their files goes into a package of yours.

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

## Models, both ways

**Into a package.** Select a thing and choose **File > Export > Model into package**. It goes into the package you chose
in the Pakdin window as `models/PACKAGE/NAME.md3`, with a .tga for each picture it wears, all as one change:

- In a finished game, select the original MD3 and keep its name to replace it in its own folder.
- If you chose a **missing model** there, it gets exactly that name.
- It is as big as in the scene, but not turned or moved: the map or the game places it.
- Its animation frames go along. Moves made with bones become frames.
- The same name again replaces the files, and odinray says which. **Undo** in Pakdin brings them back.
- If a part is too big for the game, the Check box says so first, and **Optimize** splits it.

The game draws every picture solid: see-through and shining parts would need a shader, which odinray doesn't write here.
A whole player goes through **Export > Player** instead.

**Out of a package.** Choose an .md3 and press **Add to the scene**. It is added to what is there, as one undo step,
with the pictures you see in Pakdin. Changes you haven't saved there count too. Model and pictures are copies: the
scene doesn't need the package afterwards. A player's three models come one at a time.

## Good to know

- Ctrl+Z, Ctrl+S and Ctrl+O count for the window that has the keyboard. The scene's undo and the packages' undo have
  nothing to do with each other.
- When you close odinray, it asks about package changes that are not saved too.
- **Keys** in the window lists its keys.
- Sounds can't be played in this window yet, and Ogg sounds can't be opened.
