// SPDX-License-Identifier: MIT
// The software viewport: draws the scene quickly into a small framebuffer for editing.
package raster

import "src:maths"
import "src:scene"

// Pixels are 0x00RRGGBB, row by row from the top. Depth is the distance along the view, smaller is nearer.
Target :: struct {
	w, h:  int,
	color: []u32,
	depth: []f32,
}

target_make :: proc(w, h: int) -> Target {
	return Target{w, h, make([]u32, w * h), make([]f32, w * h)}
}

target_destroy :: proc(t: ^Target) {
	delete(t.color)
	delete(t.depth)
}

// Draw the scene as its camera sees it.
// So far this only paints the sky; shapes come next (see docs/notes.md).
draw :: proc(t: ^Target, s: ^scene.Scene) {
	aspect := f32(t.w) / f32(t.h)
	for y in 0 ..< t.h {
		v := (f32(y) + 0.5) / f32(t.h)
		row := maths.pack_rgb(scene.sky_color(s.sky, scene.camera_ray(s.camera, 0.5, v, aspect).dir))
		for x in 0 ..< t.w {
			t.color[y * t.w + x] = row
			t.depth[y * t.w + x] = scene.FAR
		}
	}
}
