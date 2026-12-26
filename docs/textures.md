# Texture suite

[Back to the manual](manual.md)

**Textures**, in the top row, opens a window of its own for making textures out of layers. It opens with the
picture of the selected thing, if it has one. Right-click a thing or a picture and choose **Edit texture** for the same.

![The Texture suite with worn bricks](textures.png)

The buttons at the top right choose what you work on: a **Texture**, an **Atlas** or a **Shader**.

## Texture

1. Press **New...** and choose a width and a height, from 16 to 1024 pixels.
2. Choose a kind of layer and press **Add layer**. **Up** and **Down** change the order.
3. Select a thing in the main window and press **Use on selected**. From then on the thing shows every change at once.

| Layer | What it draws |
|---|---|
| Flat colour | one colour, as a base |
| Noise | soft patches between two colours |
| Bricks, Tiles | rows with mortar or grout, each piece a little different |
| Grime | dirt in patches |
| Edge wear | light, worn edges on the layers below |
| Corrosion | rust that spreads from edges and gaps, with streaks |
| Details | rivets, scratches, cracks or panel lines |
| Paint | what you draw yourself |

Every layer has a **Blend** and a **Strength**, and **On** hides or shows it. **Seed** gives the same settings another
pattern. All layers repeat without a seam; the **3 x 3 preview** shows it.

**Brush**, **Eraser**, **Fill** and **Pick** work on a Paint layer, and one is made if there is none. The mouse wheel
zooms, and a middle or right drag moves the picture.

**Palette** holds colours to click. Load and save it as `.gpl`, `.pal` or plain hex. **Reduce to palette** draws the
whole texture with only those colours.

### Where a texture is kept

- On a thing, it is saved with the scene. The layers go in a `.texlab` file beside its picture, so you can go on later.
- **Save** keeps a texture as a `.texlab` file of its own.
- **Add to library** puts it in the `Textures` folder of your first [Library](library.md) folder.
- **Into package** puts it into the package that is open in [Pakdin](pakdin.md), back over the file it came from.
- **Export...** writes PNG and TGA files, in several sizes at once.

A picture that came from a file is never written over: the thing gets a copy.

## Atlas

An atlas is one sheet with many pictures on it. **Add pictures...** takes `.texlab`, PNG and TGA files and packs them
without overlap. **Atlas size** can be automatic, up to 2048, and the padding between pictures 0 to 16 pixels.
**Export atlas...** writes the sheet as PNG and TGA, and a JSON list of where each picture is.

## Shader

Opens and saves Quake III `.shader` files. The left side has the shaders in the file and their settings, the right
side the chosen stage: its picture, blending, colour, and how it moves. The middle shows the result on a square and a
turning ball; **Pause** stops it.

Choose the open texture as a stage's map to see your own work in it. Text the editor does not know stays in the file as
it was.
