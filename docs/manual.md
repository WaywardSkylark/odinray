# odinray manual

odinray is a small 3D modeler with a CPU raytracer. You build a scene from simple shapes and it
renders a picture of it, getting sharper the longer you leave it.

## Where it is today

The window opens on the first scene: a sphere on the ground under a sun. Drag to look around it,
and press R to see it raytraced with its shadow. The render starts rough and sharpens over about
three seconds, and starts again whenever you move the camera. There is no editing yet.

## Keys and mouse

| Do this | To |
| --- | --- |
| Drag with the left button | turn the camera around the scene |
| Mouse wheel | move the camera in or out |
| R | switch between the fast viewport and the raytraced picture |
| click a shape | select it: its name shows in the status line and a yellow square marks it |
| drag a selected shape | slide it across the ground, at the height you grabbed it |
| click the ground or sky | select nothing |
| Ctrl+Z | undo a move |
| Ctrl+Y or Ctrl+Shift+Z | redo |
| F12 | save what you see as `odinray-001.png`, `-002` and so on, in the current folder |
| Esc | quit |

The line at the bottom left says what you are looking at: the viewport and how long a frame took,
or how the render is getting on. It is not part of a saved picture.

## From the command line

- `./odinray myscene.odinray` opens a scene file; `--save other.odinray` writes the scene to a file and exits.
- `./odinray --shot picture.png` draws the scene to a PNG without opening a window.
- Add `--trace` to raytrace it, and `--size 1280x720` to choose the size (640x360 if you don't say).
