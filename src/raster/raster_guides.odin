// SPDX-License-Identifier: GPL-2.0-or-later
// Viewport-only guides: a faint ground grid around where the camera looks. Never in renders.
package raster

import "core:math"
import "src:maths"
import "src:scene"

GRID_REACH :: 12   // grid lines run this many units out from the point the camera looks at
GRID_LIFT :: 0.01   // just above y = 0, so a ground plane there does not hide it in specks

// One-unit squares on the ground (y = 0), fading with distance from the camera's target; the
// lines through x = 0 and z = 0 are a little stronger. Objects in front hide the grid.
draw_ground_grid :: proc(t: ^Target, s: ^scene.Scene) {
	vp := viewport_matrix(s, f32(t.w) / f32(t.h))
	cx := math.round(s.camera.target.x)
	cz := math.round(s.camera.target.z)
	for i in -GRID_REACH ..= GRID_REACH {
		for j in -GRID_REACH ..< GRID_REACH {
			for along_x in ([2]bool{false, true}) {
				a := maths.Vec3{cx + f32(i), GRID_LIFT, cz + f32(j)}
				b := a + maths.Vec3{0, 0, 1}
				if along_x {
					a = {cx + f32(j), GRID_LIFT, cz + f32(i)}
					b = a + maths.Vec3{1, 0, 0}
				}
				mid := (a + b) * 0.5
				d := math.sqrt((mid.x - s.camera.target.x) * (mid.x - s.camera.target.x) + (mid.z - s.camera.target.z) * (mid.z - s.camera.target.z))
				fade := clamp(1 - d / GRID_REACH, 0, 1)
				if fade <= 0 do continue
				on_axis := (along_x && a.z == 0) || (!along_x && a.x == 0)
				blend_line_3d(t, vp, a, b, 0x00000000, (0.32 if on_axis else 0.16) * fade)
			}
		}
	}
}

// draw_line_3d, but mixing `color` into what is there by `amount`, so the line stays faint.
@(private)
blend_line_3d :: proc(t: ^Target, vp: maths.Mat4, a, b: maths.Vec3, color: u32, amount: f32) {
	pa, wa, oka := project(vp, a, t.w, t.h)
	pb, wb, okb := project(vp, b, t.w, t.h)
	if !oka || !okb || wa <= 1e-4 || wb <= 1e-4 do return
	dx := pb.x - pa.x
	dy := pb.y - pa.y
	steps := clamp(int(max(abs(dx), abs(dy))) + 1, 1, 2000)
	k := u32(clamp(amount, 0, 1) * 256)
	for step in 0 ..= steps {
		f := f32(step) / f32(steps)
		x := int(math.floor(pa.x + dx * f + 0.5))
		y := int(math.floor(pa.y + dy * f + 0.5))
		if x < 0 || x >= t.w || y < 0 || y >= t.h do continue
		w := wa + (wb - wa) * f
		i := y * t.w + x
		// A ground seen at a low angle changes depth a lot within one pixel: allow 1% either way.
		if 1 / max(w, 1e-4) < t.depth[i] * 0.99 do continue
		p := t.color[i]
		mix :: proc(p, c, k: u32) -> u32 { return (p * (256 - k) + c * k) >> 8 }
		t.color[i] = mix((p >> 16) & 0xff, (color >> 16) & 0xff, k) << 16 | mix((p >> 8) & 0xff, (color >> 8) & 0xff, k) << 8 | mix(p & 0xff, color & 0xff, k)
	}
}
