# Shape nodes

[Back to the manual](manual.md)

**Nodes**, in the top row, opens a window of its own for shapes made from connected nodes. Change one number and the
whole shape follows, so one graph can give you a family of towers, fences or crates.

![The Shape nodes window with the spiral tower](nodes.png)

## A first shape

1. Press **Nodes**. The first time it shows the spiral tower. **New** offers it again, or an empty sheet.
2. Drag the sliders under **Settings**.
3. Press **Add to scene**. The tower stands in the scene as an ordinary model.
4. Change something and press **Update object**. The model gets the new shape and keeps its place and look.

The model remembers its nodes, also after you save the scene. Right-click it and choose **Edit nodes** to go on.
Once you edit its points by hand, bend it with bones or sculpt it, it is an ordinary model and the nodes are gone.
Undo brings them back.

## Working on the sheet

| Do this | For this |
|---|---|
| Type in **Add a node** | find a node; Enter takes the first |
| Drag from a dot on the right to a dot on the left | connect two nodes |
| Click a node | see its settings; Shift+click selects more |
| Click a wire or node, then Delete | remove it |
| Drag the background, mouse wheel | move and zoom the sheet |
| Drag inside a node's picture | turn its shape; a double click puts it back |

An input without a wire has a number of its own in **Settings**. Click it to type, or drag it sideways.
With nothing selected, Settings shows all sliders of the graph, and **Texture...** puts a picture on its shapes.

## The nodes

| Group | Nodes |
|---|---|
| Numbers | Number, Slider, Time |
| Sums and choices | Maths, Noise, Random, Compare, And, Or, Not, If |
| Shapes | Box, Ball, Tube, Grid |
| Changing shapes | Move, Repeat, Join, Bend by formula |
| Result | Output |

**Time** makes a shape move while you watch. The model in the scene does not move: **Object at** says which second
it takes.

## Random values

- The **Random** node gives a number between Low and High, whole numbers only if you like. The same **Seed** always
  gives the same number. Its **Random** button picks another seed.
- **Bend by formula** has a **Random** button too: it makes up a formula. Press again for another one; Undo brings
  yours back.
- In a formula, `random(low, high, i)` gives every point its own value, and `noise(x, z)` gives soft hills.

## Formulas

**Bend by formula** moves every point of a shape. The formula gives the new place as `[x, y, z]`. This makes waves:

```
[x, y + sin(x * 3) * 0.2, z]
```

It can use `x`, `y`, `z`, the point's number `i`, the `count` of points and the time `t`; `+ - * / % ^`, comparisons and
`a ? b : c`; and functions such as `sin`, `cos`, `abs`, `floor`, `sqrt`, `min`, `max`, `clamp`, `lerp`, `smoothstep`,
`noise` and `random`.

## Files

A graph is saved in the scene with its model. **Save** also keeps it as a `.json` file, to use in another scene.
**Save shape...** writes the selected node's shape as an `.obj` file.

A shape holds at most 200,000 points.
