# Looks and light

[Back to the manual](manual.md)

## Surface

How the outside of the selected thing looks, in three parts: **Material**, **Picture** and **Paint**.

### Material

- **Preset...**, or a stamp at the foot of the drawer, gives a ready-made material: plastic, rubber, ceramic,
  chrome, gold, copper, glass, car paint and more.
- **Hue**, **Vivid** and **Light** set the colour.
- **Matte** goes from polished (0) to dull (1). **Metal** makes it a metal, **Clear** makes it glass and **Glow**
  makes it give off light.
- The pattern list has Plain, Checker, Stripes, Noise, Terrain and Zigzag; **Size** sets how big it is.
- **Own copy** shows when several things share the material. Press it to change this thing alone.

One model can have several looks: pick faces in [Edit shape](models.md#editing-a-shape) and give them another there.
The Things tree lists every look of a thing; click one to change it here.

A metal shows only what it mirrors. In a dark room a full metal is dark, and its own picture barely
shows; lower **Metal** to bring the picture back.

### Picture

- **Picture...** puts a picture on the material: PNG, JPEG, TGA or BMP, up to 8192 pixels a side. You can
  also drag one from the [Library](library.md) onto a thing, the ground or a row in Things.
- **Draw...** makes a new 64 by 64 picture and opens it for drawing. **None** takes the picture off.
- **Size** sets how big it shows.
- **All pictures...** lists every picture in the scene, with its size and the memory it takes. **!** marks one
  that the chosen game will show smaller. **Find...** points to a file that has gone missing.

These work on models. A plain shape needs **Make it paintable** first, which turns it into one.

- **Places...** shows the picture with the model's faces on it. Drag, turn, flip or scale the faces to choose
  which part of the picture they show.
- **Edit flat...** opens the picture large, to draw on pixel by pixel: **Pencil**, **Line**, **Fill** and **Pick
  colour**. **Repeat** shows it 3 by 3 to check the seams. **16 colours** and **256 colours** reduce it.
- **Tiles** textures the model from one small sheet. Click a tile, then the faces that get it. **Lay flat**
  spreads one tile over many faces, and **Picture...** there uses your own sheet.

### Paint

Drag on a model to paint. **Colour**, **Brush size**, **Soft** and **Opacity** set the brush. Painted pictures are saved
as PNG files beside the scene; the picture you started from is never changed.

**Colours**, at the top, paints the corners of the faces instead, and the colours blend between them.
**Prelight** fills them with the scene's own light, the way early 3D games did. Only glTF files keep these
colours.

**Finish** paints how the surface takes the light, with the same brush. Tick what a stroke changes, **Colour**,
**Rough**, **Metal**, **Glow** and **Shade** (a dark corner), and set how much. All that is ticked changes at once, so
one stroke can turn paint into bare grey steel, and one undo takes it back.

- Where a model has a painted finish, that decides, and the look's **Matte**, **Metal** and **Glow** do nothing there.
  **Remove finish** gives the look back its say.
- A painted glow shines, but lights nothing near it.
- The view shows the finish in live light only, not over baked light or in a boolean.
- It is saved as a PNG beside the scene. Of the exports only a model for Boxer takes it along.

For textures made of layers, such as bricks, rust and scratches, use the [Texture suite](textures.md).

## Light

### Sun

Drag the dome to aim it: sideways for its heading, up and down for its height. **Sun from here** puts it
behind the camera. Click the **Sun** swatch for its colour, and set **Strength**. **Sun disc** shows the sun itself
and **Glow** the light around it.

### Sky

**Overhead** and **Horizon** are the sky's colours. **Haze** fades far things into it.

**Picture...** puts a picture in the sky, and **None** takes it off. You can also drop one on the sky from the
Library, where each game's own skies have a list. It shows in the view and lights the raytraced scene.

| Kind | What it is |
|---|---|
| **Wide** | one picture all the way round, twice as wide as high |
| **6 sides** | the six pictures of a sky box. Pick one and the others are found by their names, such as `_rt _lf _ft _bk _up _dn`, `px nx py ny pz nz` or `front back left right top bottom` |
| **Tiled** | one picture repeated, as Quake does |

odinray picks the kind itself, and the buttons change it. **Turn** turns the sky, **Bright** sets how bright it
is and **Size** how big the tiles are. A sun in the picture casts no sharp shadow: aim the scene's sun at it.
HDR pictures can't be read.

### Lamps

Every lamp in the scene. Click one and set its colour with **Hue** and **Vivid** (0 is white). **Bright** is how
much light it gives. **Size** makes its shadows softer. **Spot** makes it a cone, aimed with Turn and Tilt in
Shape.

## Render

Press **R**, or **Render!**. The picture sharpens while you watch, and starts again when the camera moves.
Its grain is smoothed until it is finished.

- **Draft** is fast and blocky, **Normal** is the usual picture, and **Fine** takes about four times as long and
  cleans up lamp light.
- **Size** goes up to 3840 x 2160. Bigger pictures take longer: twice the size is four times the work.
- **Exposure** brightens or darkens the whole picture.
- **Cartoon look** draws light in 2 to 5 flat bands. **Outline** draws a dark line round every thing. Both show
  while you work as well.
- **Save picture** (F12) saves it at its full size.

Exposure, Cartoon look and Outline are saved with the scene.

The working view is a quick likeness, also of metal and glass. The raytraced picture is the exact one.
