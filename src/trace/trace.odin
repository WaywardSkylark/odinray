// SPDX-License-Identifier: MIT
// The progressive raytracer. It reads a scene, never changes one.
package trace

import "src:maths"
import "src:scene"

Vec3 :: maths.Vec3

Renderer :: struct {
	w, h:      int,
	accum:     []Vec3,   // linear light, summed over passes; tone mapping happens in resolve
	passes:    int,      // full passes summed into accum so far
	seen_edit: u64,      // the scene's edit_count this picture was started from
	started:   bool,
}

MAX_PASSES :: 64   // it stops on its own, so an idle scene doesn't keep the CPU busy

make_renderer :: proc(w, h: int) -> Renderer {
	return Renderer{w = w, h = h, accum = make([]Vec3, w * h)}
}

destroy :: proc(r: ^Renderer) { delete(r.accum) }

done :: proc(r: ^Renderer) -> bool { return r.started && r.passes >= MAX_PASSES }

// Call once a frame. Starts again if the scene changed since the last call, then does one
// more pass unless the picture is finished. Returns true when the picture changed.
// So far a pass only paints the sky; shapes, the shadow and threads come next (see docs/notes.md).
step :: proc(r: ^Renderer, s: ^scene.Scene) -> bool {
	if !r.started || r.seen_edit != s.edit_count {
		r.started = true
		r.seen_edit = s.edit_count
		r.passes = 0
		for &p in r.accum do p = {}
	}
	if done(r) do return false
	aspect := f32(r.w) / f32(r.h)
	for y in 0 ..< r.h {
		for x in 0 ..< r.w {
			ray := scene.camera_ray(s.camera, (f32(x) + 0.5) / f32(r.w), (f32(y) + 0.5) / f32(r.h), aspect)
			r.accum[y * r.w + x] += scene.sky_color(s.sky, ray.dir)
		}
	}
	r.passes += 1
	return true
}

// Write the picture so far as 0x00RRGGBB pixels.
resolve :: proc(r: ^Renderer, out: []u32) {
	k := 1 / f32(max(r.passes, 1))
	for p, i in r.accum do out[i] = maths.pack_rgb(p * k)
}
