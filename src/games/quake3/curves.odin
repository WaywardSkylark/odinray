// SPDX-License-Identifier: GPL-2.0-or-later
// Turn plain level curve primitives into Quake III patchDef2 control grids and inset clip brushes.
package quake3

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

CLIP_MATERIAL :: -2
TRIGGER_MATERIAL :: -3   // jump pad and teleporter triggers: never drawn, lit or solid
CLIP_MIN_HALF :: f32(0.25)   // odinray units (8 Quake units)

SPHERE_W :: 17
SPHERE_H :: 9
SIDE_W :: 17
SIDE_H :: 3
CAP_SIZE :: 5

@(private)
curve_local_to_quake :: proc(curve: levels.Curve, local: scene.Vec3) -> scene.Vec3 {
	xf := curve.transform
	world := xf.position + linalg.quaternion_mul_vector3(xf.rotation, local * xf.scale)
	return quake.to_quake(world)
}

@(private)
curve_point :: proc(curve: levels.Curve, local: scene.Vec3, u, v: f32) -> Patch_Point {
	return Patch_Point{pos = curve_local_to_quake(curve, local), uv = {u, v}}
}

@(private)
patch_handle_scale :: proc(spans: int) -> f32 {
	return 1 / math.cos(math.PI / f32(spans))
}

@(private)
flip_grid_columns :: proc(grid: ^Patch_Grid) {
	for r in 0 ..< grid.height {
		for c in 0 ..< grid.width / 2 {
			a := r * grid.width + c
			b := r * grid.width + (grid.width - 1 - c)
			grid.points[a], grid.points[b] = grid.points[b], grid.points[a]
		}
	}
}

@(private)
curve_mirrored :: proc(curve: levels.Curve) -> bool {
	s := curve.transform.scale
	return s.x * s.y * s.z < 0
}

@(private)
curve_patchable :: proc(curve: levels.Curve) -> bool {
	if curve.surface == .Water || curve.surface == .Slick do return false
	if curve.radius <= 0 do return false
	if curve.kind != .Sphere && curve.height <= 0 do return false
	s := curve.transform.scale
	return abs(s.x) > 1e-6 && abs(s.y) > 1e-6 && abs(s.z) > 1e-6
}

// No-collision curves still emit their patches but need no player-clipping inset brush.
@(private)
curve_needs_clip_brush :: proc(curve: levels.Curve) -> bool {
	return curve.surface != .No_Collision
}

// World-size texture coordinates for patch surfaces: one texture tile spans 64*material_scale
// Quake units (2*material_scale odinray units), matching brush faces. The 0.5 offset centers a
// tile on the pattern origin like the map face's half-tile texture shift.
@(private)
curve_st_scale :: proc(material_scale: f32) -> f32 {
	s := material_scale if material_scale > 0 else 1
	return 1 / (2 * s)
}

@(private)
curve_abs_scale :: proc(curve: levels.Curve) -> (kx, ky, kz: f32) {
	sc := curve.transform.scale
	return abs(sc.x), abs(sc.y), abs(sc.z)
}

@(private)
make_sphere_grid :: proc(curve: levels.Curve, material_scale: f32) -> Patch_Grid {
	grid := Patch_Grid{width = SPHERE_W, height = SPHERE_H}
	grid.points = make([]Patch_Point, grid.width * grid.height, context.allocator)
	n := (SPHERE_W - 1) / 2
	m := (SPHERE_H - 1) / 2
	f := patch_handle_scale(n)
	g := patch_handle_scale(2 * m)
	k := curve_st_scale(material_scale)
	kx, ky, kz := curve_abs_scale(curve)
	kh := (kx + kz) * 0.5
	for r in 0 ..< SPHERE_H {
		a := math.PI * f32(r) / f32(2 * m)
		sg := g if r % 2 == 1 else f32(1)
		sin_a := math.sin(a) * sg
		cos_a := math.cos(a) * sg
		if r == 0 {
			sin_a = 0
			cos_a = 1
		} else if r == SPHERE_H - 1 {
			sin_a = 0
			cos_a = -1
		}
		for c in 0 ..< SPHERE_W {
			theta := math.PI * f32(c) / f32(n)
			sc := f if c % 2 == 1 else f32(1)
			radial := curve.radius * sin_a * sc
			local := scene.Vec3{
				radial * math.cos(theta),
				-curve.radius * cos_a,
				-radial * math.sin(theta),
			}
			u := 0.5 + theta * curve.radius * kh * k
			v := 0.5 + a * curve.radius * ky * k
			grid.points[r * grid.width + c] = curve_point(curve, local, u, v)
		}
	}
	if curve_mirrored(curve) do flip_grid_columns(&grid)
	return grid
}

@(private)
make_side_grid :: proc(curve: levels.Curve, material_scale: f32) -> Patch_Grid {
	grid := Patch_Grid{width = SIDE_W, height = SIDE_H}
	grid.points = make([]Patch_Point, grid.width * grid.height, context.allocator)
	n := (SIDE_W - 1) / 2
	f := patch_handle_scale(n)
	k := curve_st_scale(material_scale)
	kx, ky, kz := curve_abs_scale(curve)
	kh := (kx + kz) * 0.5
	slant := math.sqrt((curve.radius * kh) * (curve.radius * kh) + (curve.height * ky) * (curve.height * ky))
	for r in 0 ..< SIDE_H {
		t := f32(r) / f32(SIDE_H - 1)
		y := -curve.height * 0.5 + curve.height * t
		radius := curve.radius
		if curve.kind == .Cone do radius *= 1 - t
		for c in 0 ..< SIDE_W {
			theta := math.PI * f32(c) / f32(n)
			sc := f if c % 2 == 1 else f32(1)
			r_handle := radius * sc
			local := scene.Vec3{r_handle * math.cos(theta), y, -r_handle * math.sin(theta)}
			u := 0.5 + theta * radius * kh * k
			v: f32
			if curve.kind == .Cone {
				v = 0.5 + t * slant * k
			} else {
				v = 0.5 + y * ky * k
			}
			grid.points[r * grid.width + c] = curve_point(curve, local, u, v)
		}
	}
	if curve_mirrored(curve) do flip_grid_columns(&grid)
	return grid
}

// 5x5 cap grid matching the 8-arc ring of the side patch: boundary controls copy the ring's
// quarter controls and interior controls come from a bilinear Coons blend of those boundaries.
@(private)
make_cap_grid :: proc(curve: levels.Curve, top: bool, material_scale: f32) -> Patch_Grid {
	N :: CAP_SIZE
	grid := Patch_Grid{width = N, height = N}
	grid.points = make([]Patch_Point, N * N, context.allocator)
	f := patch_handle_scale((SIDE_W - 1) / 2)
	y := curve.height * 0.5 if top else -curve.height * 0.5
	locals: [N * N]scene.Vec3
	for r in 0 ..< N {
		for c in 0 ..< N {
			idx := r * N + c
			boundary := r == 0 || r == N - 1 || c == 0 || c == N - 1
			if boundary {
				angle := f32(0)
				handle := false
				if r == 0 {
					angle = f32(c) * (math.PI * 0.5) / f32(N - 1)
					handle = c % 2 == 1
				} else if c == N - 1 {
					angle = math.PI * 0.5 + f32(r) * (math.PI * 0.5) / f32(N - 1)
					handle = r % 2 == 1
				} else if r == N - 1 {
					angle = math.PI + f32(N - 1 - c) * (math.PI * 0.5) / f32(N - 1)
					handle = c % 2 == 1
				} else {
					angle = math.PI * 1.5 + f32(N - 1 - r) * (math.PI * 0.5) / f32(N - 1)
					handle = r % 2 == 1
				}
				rad := curve.radius * (f if handle else 1)
				locals[idx] = scene.Vec3{rad * math.cos(angle), y, -rad * math.sin(angle)}
			}
		}
	}
	for r in 1 ..< N - 1 {
		for c in 1 ..< N - 1 {
			u := f32(c) / f32(N - 1)
			v := f32(r) / f32(N - 1)
			top_l := locals[c]
			bot_l := locals[(N - 1) * N + c]
			left_l := locals[r * N]
			right_l := locals[r * N + (N - 1)]
			corner_tl := locals[0]
			corner_tr := locals[N - 1]
			corner_bl := locals[(N - 1) * N]
			corner_br := locals[N * N - 1]
			p := top_l * (1 - v) + bot_l * v + left_l * (1 - u) + right_l * u
			p -= corner_tl * ((1 - u) * (1 - v)) + corner_tr * (u * (1 - v)) + corner_bl * ((1 - u) * v) + corner_br * (u * v)
			locals[r * N + c] = p
		}
	}
	k := curve_st_scale(material_scale)
	kx, _, kz := curve_abs_scale(curve)
	for r in 0 ..< N {
		for c in 0 ..< N {
			idx := r * N + c
			u := 0.5 + locals[idx].x * kx * k
			v := 0.5 + locals[idx].z * kz * k
			grid.points[idx] = curve_point(curve, locals[idx], u, v)
		}
	}
	if top == curve_mirrored(curve) do flip_grid_columns(&grid)
	return grid
}

// All patchDef2 grids for one curve: sphere 17x9, cylinder side 17x3 + two caps, cone side
// 17x3 + base cap. Caller destroys the list and its grids.
build_curve_grids :: proc(curve: levels.Curve, material_scale := f32(1)) -> (grids: [dynamic]Patch_Grid, ok: bool) {
	grids.allocator = context.allocator
	switch curve.kind {
	case .Sphere:
		if curve.radius <= 0 do return grids, false
		append(&grids, make_sphere_grid(curve, material_scale))
	case .Cylinder:
		if curve.radius <= 0 || curve.height <= 0 do return grids, false
		append(&grids, make_side_grid(curve, material_scale))
		append(&grids, make_cap_grid(curve, false, material_scale))
		append(&grids, make_cap_grid(curve, true, material_scale))
	case .Cone:
		if curve.radius <= 0 || curve.height <= 0 do return grids, false
		append(&grids, make_side_grid(curve, material_scale))
		append(&grids, make_cap_grid(curve, false, material_scale))
	}
	return grids, len(grids) > 0
}

destroy_curve_grids :: proc(grids: ^[dynamic]Patch_Grid) {
	for &g in grids^ do destroy_patch_grid(&g)
	delete(grids^)
	grids^ = {}
}

// Expand shared map bounds to include a curve's world extent and mark geometry present.
include_curve_bounds :: proc(b: ^quake.Map_Builder, curve: levels.Curve) {
	lo, hi: scene.Vec3
	switch curve.kind {
	case .Sphere:
		lo = {-curve.radius, -curve.radius, -curve.radius}
		hi = {curve.radius, curve.radius, curve.radius}
	case .Cylinder, .Cone:
		lo = {-curve.radius, -curve.height * 0.5, -curve.radius}
		hi = {curve.radius, curve.height * 0.5, curve.radius}
	}
	xf := curve.transform
	for mask in 0 ..< 8 {
		local := scene.Vec3{
			hi.x if mask & 1 != 0 else lo.x,
			hi.y if mask & 2 != 0 else lo.y,
			hi.z if mask & 4 != 0 else lo.z,
		}
		world := xf.position + linalg.quaternion_mul_vector3(xf.rotation, local * xf.scale)
		quake.include_point(b, quake.to_quake(world))
	}
	b.have_geometry = true
}

// Simple convex box clip brush inscribed inside the curve: a sphere gets an inner cube, a
// cylinder a square prism, a cone a low central box. Clip brushes keep players (and bots) inside
// the one-sided patches and cover seams; they use the invisible odinray/clip shader.
make_curve_clip_brush :: proc(curve: levels.Curve) -> (brush: quake.Map_Brush, ok: bool) {
	center: scene.Vec3
	half: scene.Vec3
	switch curve.kind {
	case .Sphere:
		h := curve.radius / math.sqrt(f32(3)) * 0.9
		half = {h, h, h}
	case .Cylinder:
		h := curve.radius * 0.6
		half = {h, curve.height * 0.5, h}
	case .Cone:
		h := curve.radius * 0.45
		center = {0, -curve.height * 3 / 8, 0}
		half = {h, curve.height / 8, h}
	}
	if half.x <= 0 || half.y <= 0 || half.z <= 0 do return brush, false
	xf := curve.transform
	// bspc fails ("Tried parent") on very thin clip brushes, and nobody needs to stand on a
	// shape that small, so small curves keep only their patches.
	world_half := half * scene.Vec3{abs(xf.scale.x), abs(xf.scale.y), abs(xf.scale.z)}
	if min(world_half.x, world_half.y, world_half.z) < CLIP_MIN_HALF do return brush, false
	points: [8]scene.Vec3
	for mask in 0 ..< 8 {
		local := center + scene.Vec3{
			half.x if mask & 1 != 0 else -half.x,
			half.y if mask & 2 != 0 else -half.y,
			half.z if mask & 4 != 0 else -half.z,
		}
		world := xf.position + linalg.quaternion_mul_vector3(xf.rotation, local * xf.scale)
		points[mask] = quake.to_quake(world)
	}
	centroid: scene.Vec3
	for p in points do centroid += p
	centroid /= 8
	faces := [6][4]int{
		{1, 3, 7, 5},
		{0, 4, 6, 2},
		{2, 6, 7, 3},
		{0, 1, 5, 4},
		{4, 5, 7, 6},
		{0, 2, 3, 1},
	}
	brush.material = CLIP_MATERIAL
	brush.surface = .Solid
	for f in faces {
		pts: [4]scene.Vec3
		fc: scene.Vec3
		for idx, k in f {
			pts[k] = points[idx]
			fc += pts[k]
		}
		fc /= 4
		n: scene.Vec3
		for i in 0 ..< 4 {
			a := pts[i]
			c := pts[(i + 1) % 4]
			n.x += (a.y - c.y) * (a.z + c.z)
			n.y += (a.z - c.z) * (a.x + c.x)
			n.z += (a.x - c.x) * (a.y + c.y)
		}
		if n.x * (fc.x - centroid.x) + n.y * (fc.y - centroid.y) + n.z * (fc.z - centroid.z) < 0 do n = -n
		l := math.sqrt(n.x * n.x + n.y * n.y + n.z * n.z)
		if l < 1e-9 do continue
		n /= l
		if brush.face_count < len(brush.faces) {
			brush.faces[brush.face_count] = quake.Map_Face{normal = n, point = fc}
			brush.face_count += 1
		}
	}
	return brush, brush.face_count > 0
}

// q3_skipped_message names only kinds Quake III/OpenArena cannot export: spheres become patches.
q3_skipped_message :: proc(lvl: ^levels.Level) -> string {
	parts: [dynamic]string
	parts.allocator = context.temp_allocator
	add :: proc(parts: ^[dynamic]string, n: int, name: string) {
		if n <= 0 do return
		append(parts, fmt.tprintf("%d %s", n, name))
	}
	sk := lvl.skipped
	add(&parts, sk.tori, "torus")
	add(&parts, sk.booleans, "boolean")
	if len(parts) == 0 do return strings.clone(lvl.models_left_out) if lvl.models_left_out != "" else ""
	b := strings.builder_make(context.allocator)
	if lvl.models_left_out != "" do fmt.sbprintf(&b, "%s; ", lvl.models_left_out)
	strings.write_string(&b, "skipped: ")
	for p, i in parts {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_string(&b, p)
	}
	return strings.to_string(b)
}
