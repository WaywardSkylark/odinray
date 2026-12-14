# Item 6: polygon editing or sculpting

A design note for the user to choose from. Written 2026-12-13. Nothing here is built yet.

## The choice

| | A. Terrain sculpting | B. Polygon editing | C. Clay sculpting of any object |
|---|---|---|---|
| What you do | Push terrain up and down with a brush | Move points, edges and faces of a mesh; extrude | Push and pull a dense mesh like clay |
| Easy for beginners | Yes: one brush, instant result | No: the hardest kind of 3D modeling to learn | Fairly |
| Weak computer | Fine | Fine for small meshes | Poor: needs very dense meshes |
| New renderer work | Small: refresh part of the terrain speed-up tables | Large: triangle meshes and a per-mesh speed-up tree | Large, same as B and more |
| New interface work | A brush with size and strength | Point, edge and face selection modes, and tools for each | A brush, plus mesh density controls |
| Scene file | Save the heights of a sculpted terrain | Save mesh points and faces | Same as B, much bigger files |
| Works with booleans | Terrain is already outside booleans | No (mesh booleans are on the "not doing" list) | No |
| Brings OBJ import | No | Nearly free once meshes render | Nearly free |
| Size of the job | Small to medium | Large | Very large |

## Recommendation: A, terrain sculpting

- It is the smallest job and builds on what exists: terrain already draws in the viewport and the
  raytracer, with colour by height and steepness.
- It fits "easy for beginners" and the scope (scenes from primitives, booleans and terrain).
- It keeps the base strong instead of opening a second kind of geometry.

C is not recommended on a weak computer.

B is the route to OBJ. If that matters later, a smaller first step is "a mesh as an object": load
an OBJ, place it, render it, with no editing. That needs the same renderer work as B but none of
the selection modes and tools.

## How A would be built

1. **Heights that can change.** A sculpted terrain saves its heights in the scene file; an
   untouched one keeps the short seed form it has now. A brush stroke is one undo step that keeps
   only the patch it changed.
2. **The brush.** With a terrain selected, the Shape tab shows Raise, Lower, Smooth and Flatten,
   with Size and Strength sliders. Dragging on the terrain applies the brush under the pointer;
   dragging elsewhere still turns the camera. A ring on the terrain shows the brush size.
3. **Renderers.** The viewport already notices changed heights. The raytracer rebuilds only the
   speed-up blocks the stroke touched, and restarts its picture as it does for any edit.
4. **Checks.** Tests for stroke undo, save and reload, and that a raised hill shows in both
   pictures; one new example scene.

Who does what: the lead owns the scene, file and panel parts; knob the viewport ring and brush
maths; lanturn the raytracer's partial rebuild.

## Questions for the user

1. A, B, or A now and the "mesh as an object" step later?
2. For A: is a terrain of 129 by 129 heights fine enough to sculpt, or should it go finer
   (257 by 257 costs four times the memory and file size)?
