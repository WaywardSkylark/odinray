// SPDX-License-Identifier: GPL-2.0-or-later
// Software rasterizer for shaded shape previews (z-buffer, flat faces, orthographic fit).
package shapewindow

import "core:math"
import "core:strings"
import "src:shapenodes"
import "src:ui"

SHAPE_BASE_R :: u32(0x4a)
SHAPE_BASE_G :: u32(0x9a)
SHAPE_BASE_B :: u32(0xb4)

@(private = "file")
Shape_Rot :: struct {
	x, y, z: f64,
	valid:   bool,
}

@(private = "file")
shape_finite :: proc(v: f64) -> bool {
	return !math.is_nan(v) && !math.is_inf(v, 0)
}

@(private = "file")
shape_edge :: proc(ax, ay, bx, by, px, py: f32) -> f32 {
	return (bx - ax) * (py - ay) - (by - ay) * (px - ax)
}

// Public entry point: fills rect with the preview background and draws the shape clipped to rect.
// Angles yaw and pitch are in degrees. Returns false when the shape has no points or no faces
// (the rect is still left filled with the background).
render_shape_preview :: proc(
	fb: []u32, fb_w, fb_h: int, rect: ui.Rect, shape: shapenodes.Shape,
	yaw, pitch: f64, allocator := context.temp_allocator, texture := shapenodes.Texture{}, background := u32(0xffffff),
) -> bool {
	return render_shape_preview_clipped(fb, fb_w, fb_h, rect, rect, shape, yaw, pitch, allocator, texture, background)
}

// A node's preview as it was last drawn: with many faces that takes long, and most frames change none of it.
Preview :: struct {
	key:    Preview_Key,
	pixels: []u32,
}

Preview_Key :: struct {
	made, texture: u64,
	w, h:          int,
	yaw, pitch:    f64,
	background:    u32,
}

clear_previews :: proc(s: ^State) {
	for id, p in s.previews {
		delete(p.pixels)
		delete(id)
	}
	clear(&s.previews)
}

@(private)
draw_shape_preview :: proc(s: ^State, c: ^ui.Context, rect, clip: ui.Rect, id: string, shape: shapenodes.Shape, yaw, pitch: f64, background: u32) {
	r := ui.intersect(ui.intersect(rect, clip), {0, 0, c.w, c.h})
	if r.w <= 0 || r.h <= 0 do return
	key := Preview_Key{s.engine.cache[id].made, s.texture_number, rect.w, rect.h, yaw, pitch, background}
	if len(s.previews) > len(s.graph.nodes) do clear_previews(s) // of nodes that are gone
	p := s.previews[id]
	if p.key != key {
		if len(p.pixels) != rect.w * rect.h {
			delete(p.pixels)
			p.pixels = make([]u32, rect.w * rect.h)
		}
		p.key = key
		render_shape_preview(p.pixels, rect.w, rect.h, {0, 0, rect.w, rect.h}, shape, yaw, pitch, texture = s.texture, background = background)
		if id not_in s.previews do s.previews[strings.clone(id)] = p
		else do s.previews[id] = p
	}
	for y in r.y ..< r.y + r.h {
		from := (y - rect.y) * rect.w + r.x - rect.x
		copy(c.framebuffer[y * c.w + r.x:][:r.w], p.pixels[from:][:r.w])
	}
}

// Shared implementation used by both the public helper and the frame drawing code, which also
// clips previews to the visible canvas area.
render_shape_preview_clipped :: proc(
	fb: []u32, fb_w, fb_h: int, rect, clip: ui.Rect, shape: shapenodes.Shape,
	yaw, pitch: f64, allocator := context.temp_allocator, texture := shapenodes.Texture{}, background := u32(0xffffff),
) -> bool {
	if fb_w <= 0 || fb_h <= 0 || rect.w <= 0 || rect.h <= 0 do return false
	if len(fb) < fb_w * fb_h do return false

	// Fill the preview box background first, clipped to clip and the framebuffer.
	fill := ui.intersect(rect, clip)
	fx0 := max(fill.x, 0)
	fy0 := max(fill.y, 0)
	fx1 := min(fill.x + fill.w, fb_w)
	fy1 := min(fill.y + fill.h, fb_h)
	if fx0 < fx1 && fy0 < fy1 {
		for y in fy0 ..< fy1 {
			row := y * fb_w
			for x in fx0 ..< fx1 do fb[row + x] = background
		}
	}

	if len(shape.points) == 0 || len(shape.faces) == 0 do return false

	vr := ui.intersect(rect, clip)
	vx0 := max(vr.x, 0)
	vy0 := max(vr.y, 0)
	vx1 := min(vr.x + vr.w, fb_w)
	vy1 := min(vr.y + vr.h, fb_h)
	if vx1 <= vx0 || vy1 <= vy0 do return true
	vw := vx1 - vx0
	vh := vy1 - vy0

	npts := len(shape.points)
	rot := make([]Shape_Rot, npts, allocator)
	defer delete(rot, allocator)

	yaw_rad := yaw * math.PI / 180.0
	pitch_rad := pitch * math.PI / 180.0
	cyaw, syaw := math.cos(yaw_rad), math.sin(yaw_rad)
	cpitch, spitch := math.cos(pitch_rad), math.sin(pitch_rad)

	min_x, min_y := f64(1e300), f64(1e300)
	max_x, max_y := f64(-1e300), f64(-1e300)
	any_finite := false
	for i in 0 ..< npts {
		p := shape.points[i]
		if !shape_finite(p.x) || !shape_finite(p.y) || !shape_finite(p.z) {
			rot[i] = Shape_Rot{}
			continue
		}
		x1 := p.x * cyaw + p.z * syaw
		z1 := -p.x * syaw + p.z * cyaw
		y2 := p.y * cpitch - z1 * spitch
		z2 := p.y * spitch + z1 * cpitch
		rot[i] = Shape_Rot{x = x1, y = y2, z = z2, valid = true}
		if x1 < min_x do min_x = x1
		if x1 > max_x do max_x = x1
		if y2 < min_y do min_y = y2
		if y2 > max_y do max_y = y2
		any_finite = true
	}
	if !any_finite do return true

	span_x := max_x - min_x
	span_y := max_y - min_y
	margin := max(2.0, math.min(f64(rect.w), f64(rect.h)) * 0.06)
	avail_w := max(1.0, f64(rect.w) - 2.0 * margin)
	avail_h := max(1.0, f64(rect.h) - 2.0 * margin)
	scale := min(avail_w / max(span_x, 1e-9), avail_h / max(span_y, 1e-9))
	if span_x <= 1e-12 && span_y <= 1e-12 do scale = 1.0
	mid_x := (min_x + max_x) * 0.5
	mid_y := (min_y + max_y) * 0.5
	cx := f64(rect.x) + f64(rect.w) * 0.5
	cy := f64(rect.y) + f64(rect.h) * 0.5

	zbuf := make([]f32, vw * vh, allocator)
	defer delete(zbuf, allocator)
	NEG_INF_DEPTH :: f32(-3.402823466e38)
	for i in 0 ..< vw * vh do zbuf[i] = NEG_INF_DEPTH

	// Light from the upper left and front in view space (x right, y up, z towards the viewer).
	light_x := f64(-0.45)
	light_y := f64(0.65)
	light_z := f64(0.60)
	light_len := math.sqrt(light_x * light_x + light_y * light_y + light_z * light_z)
	if light_len > 1e-12 {
		light_x /= light_len
		light_y /= light_len
		light_z /= light_len
	}

	for face in shape.faces {
		count := face.count
		if count < 3 || count > 4 do continue
		ok := true
		idx: [4]int
		for c in 0 ..< count {
			ci := face.corner[c]
			if ci < 0 || ci >= npts {
				ok = false
				break
			}
			if !rot[ci].valid {
				ok = false
				break
			}
			idx[c] = ci
		}
		if !ok do continue

		v0 := rot[idx[0]]
		v1 := rot[idx[1]]
		v2 := rot[idx[2]]
		// Face normal in rotated (view) space, from the first non-degenerate triplet.
		nx := (v1.y - v0.y) * (v2.z - v0.z) - (v1.z - v0.z) * (v2.y - v0.y)
		ny := (v1.z - v0.z) * (v2.x - v0.x) - (v1.x - v0.x) * (v2.z - v0.z)
		nz := (v1.x - v0.x) * (v2.y - v0.y) - (v1.y - v0.y) * (v2.x - v0.x)
		n_len := math.sqrt(nx * nx + ny * ny + nz * nz)
		if n_len < 1e-18 && count == 4 {
			v3 := rot[idx[3]]
			nx = (v2.y - v0.y) * (v3.z - v0.z) - (v2.z - v0.z) * (v3.y - v0.y)
			ny = (v2.z - v0.z) * (v3.x - v0.x) - (v2.x - v0.x) * (v3.z - v0.z)
			nz = (v2.x - v0.x) * (v3.y - v0.y) - (v2.y - v0.y) * (v3.x - v0.x)
			n_len = math.sqrt(nx * nx + ny * ny + nz * nz)
		}
		intensity := f64(0.35)
		if n_len > 1e-18 {
			dot := (nx * light_x + ny * light_y + nz * light_z) / n_len
			if nz < 0 do dot = -dot   // seen from behind: the side towards the viewer is the one lit
			intensity += 0.65 * clamp(dot, 0, 1)
		}
		if intensity > 1 do intensity = 1
		r := u32(f64(SHAPE_BASE_R) * intensity)
		g := u32(f64(SHAPE_BASE_G) * intensity)
		b := u32(f64(SHAPE_BASE_B) * intensity)
		color := r << 16 | g << 8 | b
		light := u32(intensity * 256)

		// Project the face corners.
		sx: [4]f32
		sy: [4]f32
		sz: [4]f32
		for c in 0 ..< count {
			p := rot[idx[c]]
			sx[c] = f32(cx + (p.x - mid_x) * scale)
			sy[c] = f32(cy - (p.y - mid_y) * scale)
			sz[c] = f32(p.z)
		}
		if len(texture.pixels) == 0 {
			raster_triangle(fb, fb_w, zbuf, vx0, vy0, vw, vh, sx[0], sy[0], sz[0], sx[1], sy[1], sz[1], sx[2], sy[2], sz[2], color)
			if count == 4 {
				raster_triangle(fb, fb_w, zbuf, vx0, vy0, vw, vh, sx[0], sy[0], sz[0], sx[2], sy[2], sz[2], sx[3], sy[3], sz[3], color)
			}
			continue
		}
		// In texture pixels, down from the top; near 0 so far repeats keep their precision.
		uv: [4][2]f32
		from := [2]f64{math.floor(face.uv[0].x), math.floor(face.uv[0].y)}
		for c in 0 ..< count do uv[c] = {f32((face.uv[c].x - from.x) * f64(texture.w)), f32((from.y - face.uv[c].y) * f64(texture.h))}
		raster_triangle(fb, fb_w, zbuf, vx0, vy0, vw, vh, sx[0], sy[0], sz[0], sx[1], sy[1], sz[1], sx[2], sy[2], sz[2], light, texture, uv[0], uv[1], uv[2])
		if count == 4 {
			raster_triangle(fb, fb_w, zbuf, vx0, vy0, vw, vh, sx[0], sy[0], sz[0], sx[2], sy[2], sz[2], sx[3], sy[3], sz[3], light, texture, uv[0], uv[2], uv[3])
		}
	}
	return true
}

// The nearest pixel of the repeating texture, darkened.
@(private = "file")
texel :: #force_inline proc "contextless" (texture: shapenodes.Texture, at: [2]f32, light: u32) -> u32 {
	x := int(math.floor(at.x)) %% texture.w
	y := int(math.floor(at.y)) %% texture.h
	c := texture.pixels[y * texture.w + x]
	return ((c & 0xff00ff) * light >> 8) & 0xff00ff | ((c & 0x00ff00) * light >> 8) & 0x00ff00
}

@(private = "file")
raster_triangle :: proc(
	fb: []u32, fb_w: int, zbuf: []f32, vx0, vy0, vw, vh: int,
	ax, ay, az, bx, by, bz, cx, cy, cz: f32, color: u32,   // with a texture: its brightness, 256 for all of it
	texture := shapenodes.Texture{}, uv_a := [2]f32{}, uv_b := [2]f32{}, uv_c := [2]f32{},
) {
	area := shape_edge(ax, ay, bx, by, cx, cy)
	if !(math.abs(f64(area)) > 1e-12) do return
	x0, y0, z0 := ax, ay, az
	x1, y1, z1 := bx, by, bz
	x2, y2, z2 := cx, cy, cz
	uv1, uv2 := uv_b, uv_c
	if area < 0 {
		x1, x2 = x2, x1
		y1, y2 = y2, y1
		z1, z2 = z2, z1
		uv1, uv2 = uv2, uv1
		area = -area
	}

	minx := min(x0, min(x1, x2))
	maxx := max(x0, max(x1, x2))
	miny := min(y0, min(y1, y2))
	maxy := max(y0, max(y1, y2))
	ix0 := max(vx0, int(math.floor(f64(minx))))
	ix1 := min(vx0 + vw - 1, int(math.floor(f64(maxx))))
	iy0 := max(vy0, int(math.floor(f64(miny))))
	iy1 := min(vy0 + vh - 1, int(math.floor(f64(maxy))))
	if ix0 > ix1 || iy0 > iy1 do return

	// Edge function increments: edge(a, b, p) = (bx-ax)*(py-ay) - (by-ay)*(px-ax).
	dw0x := -(y2 - y1)
	dw0y := x2 - x1
	dw1x := -(y0 - y2)
	dw1y := x0 - x2
	dw2x := -(y1 - y0)
	dw2y := x1 - x0

	px0 := f32(ix0) + 0.5
	py0 := f32(iy0) + 0.5
	w0_row := shape_edge(x1, y1, x2, y2, px0, py0)
	w1_row := shape_edge(x2, y2, x0, y0, px0, py0)
	w2_row := shape_edge(x0, y0, x1, y1, px0, py0)
	inv_area := f32(1.0) / area
	textured := len(texture.pixels) > 0

	for py in iy0 ..= iy1 {
		w0 := w0_row
		w1 := w1_row
		w2 := w2_row
		row := py * fb_w
		zrow := (py - vy0) * vw
		for px in ix0 ..= ix1 {
			if w0 >= 0 && w1 >= 0 && w2 >= 0 {
				z := (w0 * z0 + w1 * z1 + w2 * z2) * inv_area
				zi := zrow + (px - vx0)
				if z > zbuf[zi] {
					zbuf[zi] = z
					if textured {
						at := (w0 * uv_a + w1 * uv1 + w2 * uv2) * inv_area
						fb[row + px] = texel(texture, at, color)
					} else {
						fb[row + px] = color
					}
				}
			}
			w0 += dw0x
			w1 += dw1x
			w2 += dw2x
		}
		w0_row += dw0y
		w1_row += dw1y
		w2_row += dw2y
	}
}
