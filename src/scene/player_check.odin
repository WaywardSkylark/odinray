// SPDX-License-Identifier: GPL-2.0-or-later
// Shared, game-agnostic player clearance for level markers: a Quake player box against the
// scene's solid shapes. Hidden nodes, shapes under CSG booleans, and unsupported shape kinds
// take no part.
package scene

import "core:math"
import "core:math/linalg"
import "core:strings"
import "src:maths"

// 32 Quake units per odinray unit. A player is 30 wide and 56 tall.
@(private)
PC_PLAYER_HALF_WIDTH :: f32(15.0 / 32.0)   // 0.46875
@(private)
PC_PLAYER_HEIGHT :: f32(56.0 / 32.0)       // 1.75
@(private)
PC_STAND_BELOW :: f32(24.0 / 32.0)         // standing origin is 0.75 above the feet
@(private)
PC_STAND_ABOVE :: f32(32.0 / 32.0)         // standing top is 1.0 above the origin
@(private)
PC_SUPPORT_EPS :: f32(0.01)                // lift the tested bottom off supporting floors
@(private)
PC_TOUCH_EPS :: f32(1e-4)                  // touching faces count as overlapping
@(private)
PC_SCALE_EPS :: f32(1e-8)
@(private)
PC_TERRAIN_BASE :: f32(-1)                 // terrain bottom in its local space

// One blocked level marker. `name` and `solid` are cloned with marker_blocks's allocator;
// the caller frees them (and the returned slice) with that allocator.
Marker_Block :: struct {
	id:    Node_ID,
	name:  string,
	solid: string,
}

// All blocked markers in scene node order. Names and solid labels are cloned with `allocator`;
// the caller owns the returned slice and every string in it.
marker_blocks :: proc(s: ^Scene, allocator := context.allocator) -> []Marker_Block {
	if s == nil do return nil
	count := 0
	for &n in s.nodes {
		if !pc_marker_visible(s, &n) do continue
		xf := node_world_xform(s, &n)
		wlo, whi, ok := pc_player_bounds(&n, xf.position)
		if !ok do continue
		_, hit := pc_marker_blocker(s, wlo, whi)
		if hit do count += 1
	}
	if count == 0 do return nil
	blocks := make([]Marker_Block, count, allocator)
	at := 0
	for &n in s.nodes {
		if !pc_marker_visible(s, &n) do continue
		xf := node_world_xform(s, &n)
		wlo, whi, ok := pc_player_bounds(&n, xf.position)
		if !ok do continue
		solid, hit := pc_marker_blocker(s, wlo, whi)
		if !hit do continue
		blocks[at] = Marker_Block{
			id = n.id,
			name = strings.clone(pc_marker_name(&n), allocator),
			solid = strings.clone(pc_solid_name(solid), allocator),
		}
		at += 1
	}
	return blocks
}

// Check one marker. The blocker string is a non-owning view of the solid's node name (or a
// static kind label), valid while the scene is unchanged; no allocation is made.
marker_blocked :: proc(s: ^Scene, id: Node_ID) -> (blocker: string, blocked: bool) {
	n := pc_marker_visible_node(s, id)
	if n == nil do return "", false
	xf := node_world_xform(s, n)
	wlo, whi, ok := pc_player_bounds(n, xf.position)
	if !ok do return "", false
	solid, hit := pc_marker_blocker(s, wlo, whi)
	if !hit do return "", false
	return pc_solid_name(solid), true
}

// Check one marker and return its block. On success `block.name` and `block.solid` are cloned
// with `allocator`; the caller frees them.
marker_block_for :: proc(s: ^Scene, id: Node_ID, allocator := context.allocator) -> (block: Marker_Block, ok: bool) {
	n := pc_marker_visible_node(s, id)
	if n == nil do return {}, false
	xf := node_world_xform(s, n)
	wlo, whi, bounds_ok := pc_player_bounds(n, xf.position)
	if !bounds_ok do return {}, false
	solid, hit := pc_marker_blocker(s, wlo, whi)
	if !hit do return {}, false
	return Marker_Block{
		id = n.id,
		name = strings.clone(pc_marker_name(n), allocator),
		solid = strings.clone(pc_solid_name(solid), allocator),
	}, true
}

// One human-readable line naming every blocked marker and its solid. Built with `allocator`;
// returns "" when there are no blocks.
marker_block_message :: proc(blocks: []Marker_Block, allocator := context.allocator) -> string {
	if len(blocks) == 0 do return ""
	b := strings.builder_make(allocator)
	strings.write_string(&b, "player markers inside or touching solids:")
	for block, i in blocks {
		if i == 0 {
			strings.write_string(&b, " ")
		} else {
			strings.write_string(&b, ", ")
		}
		strings.write_string(&b, block.name)
		strings.write_string(&b, " (")
		strings.write_string(&b, block.solid)
		strings.write_string(&b, ")")
	}
	return strings.to_string(b)
}

// A short notice for one blocked marker, e.g. "Jump pad is inside or touching Box". Built with
// `allocator`.
marker_first_text :: proc(block: Marker_Block, allocator := context.allocator) -> string {
	b := strings.builder_make(allocator)
	strings.write_string(&b, block.name)
	strings.write_string(&b, " is inside or touching ")
	strings.write_string(&b, block.solid)
	return strings.to_string(b)
}

@(private)
pc_marker_visible_node :: proc(s: ^Scene, id: Node_ID) -> ^Node {
	if s == nil do return nil
	n := find_node(s, id)
	if n == nil do return nil
	if !is_level_marker(n) do return nil
	if pc_hidden(s, n) || pc_under_boolean(s, n) do return nil
	return n
}

@(private)
pc_marker_visible :: proc(s: ^Scene, n: ^Node) -> bool {
	if s == nil || n == nil do return false
	if !is_level_marker(n) do return false
	if pc_hidden(s, n) || pc_under_boolean(s, n) do return false
	return true
}

@(private)
pc_hidden :: proc(s: ^Scene, n: ^Node) -> bool {
	if n == nil do return true
	if n.hidden do return true
	if s == nil do return false
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := find_node(s, cur)
		if p == nil do break
		if p.hidden do return true
		cur = p.parent
	}
	return false
}

@(private)
pc_under_boolean :: proc(s: ^Scene, n: ^Node) -> bool {
	if s == nil || n == nil do return false
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := find_node(s, cur)
		if p == nil do break
		if _, is_op := p.kind.(CSG_Op); is_op do return true
		cur = p.parent
	}
	return false
}

@(private)
pc_marker_name :: proc(n: ^Node) -> string {
	if n.name != "" do return n.name
	#partial switch _ in n.kind {
	case Jump_Pad:   return "Jump pad"
	case Teleporter: return "Teleporter"
	case Arrival:    return "Landing"
	case Player_Start: return "Player start"
	}
	return "Marker"
}

@(private)
pc_solid_name :: proc(n: ^Node) -> string {
	if n.name != "" do return n.name
	shape, is_shape := n.kind.(Shape)
	if !is_shape do return "Solid"
	#partial switch _ in shape {
	case Box:         return "Box"
	case Cylinder:    return "Cylinder"
	case Cone:        return "Cone"
	case Sphere:      return "Sphere"
	case Heightfield: return "Terrain"
	}
	return "Solid"
}

@(private)
pc_supported_shape :: proc(shape: Shape) -> bool {
	#partial switch _ in shape {
	case Box, Cylinder, Cone, Sphere, Heightfield: return true
	}
	return false
}

// The marker's tested player box in world space: bottom lifted by PC_SUPPORT_EPS, top fixed.
@(private)
pc_player_bounds :: proc(n: ^Node, pos: Vec3) -> (lo, hi: Vec3, ok: bool) {
	#partial switch _ in n.kind {
	case Jump_Pad, Teleporter:
		lo = {pos.x - PC_PLAYER_HALF_WIDTH, pos.y + PC_SUPPORT_EPS, pos.z - PC_PLAYER_HALF_WIDTH}
		hi = {pos.x + PC_PLAYER_HALF_WIDTH, pos.y + PC_PLAYER_HEIGHT, pos.z + PC_PLAYER_HALF_WIDTH}
		return lo, hi, true
	case Player_Start, Arrival:
		lo = {pos.x - PC_PLAYER_HALF_WIDTH, pos.y - PC_STAND_BELOW + PC_SUPPORT_EPS, pos.z - PC_PLAYER_HALF_WIDTH}
		hi = {pos.x + PC_PLAYER_HALF_WIDTH, pos.y + PC_STAND_ABOVE, pos.z + PC_PLAYER_HALF_WIDTH}
		return lo, hi, true
	}
	return {}, {}, false
}

// First solid in scene node order that blocks the player box.
@(private)
pc_marker_blocker :: proc(s: ^Scene, wlo, whi: Vec3) -> (solid: ^Node, blocked: bool) {
	if s == nil do return nil, false
	for &n in s.nodes {
		if pc_hidden(s, &n) || pc_under_boolean(s, &n) do continue
		shape, is_shape := n.kind.(Shape)
		if !is_shape do continue
		if !pc_supported_shape(shape) do continue
		xf := node_world_xform(s, &n)
		hit := false
		#partial switch sh in shape {
		case Box:
			hit = pc_box_blocked(xf, sh, wlo, whi)
		case Cylinder:
			hit = pc_cylinder_blocked(xf, sh, wlo, whi)
		case Cone:
			hit = pc_cone_blocked(xf, sh, wlo, whi)
		case Sphere:
			// A glowing sphere exports as a light with no brush: nothing to be stuck in.
			m := int(n.material)
			glows := m >= 0 && m < len(s.materials) && max(s.materials[m].emission.x, s.materials[m].emission.y, s.materials[m].emission.z) > 1e-5
			if !glows do hit = pc_sphere_blocked(xf, sh, wlo, whi)
		case Heightfield:
			hit = pc_heightfield_blocked(xf, sh, wlo, whi)
		}
		if hit do return &n, true
	}
	return nil, false
}

@(private)
pc_unit_quat :: proc(q: quaternion128) -> quaternion128 {
	l := math.sqrt(q.w * q.w + q.x * q.x + q.y * q.y + q.z * q.z)
	if l < PC_SCALE_EPS do return quaternion(w = 1, x = 0, y = 0, z = 0)
	return quaternion(w = q.w / l, x = q.x / l, y = q.y / l, z = q.z / l)
}

// World AABB into a shape's local space: affine inverse with a near-zero scale guard. The
// local AABB of the eight transformed corners is conservative for rotated pieces.
@(private)
pc_local_aabb :: proc(xf: Transform, wlo, whi: Vec3) -> (lo, hi: Vec3, ok: bool) {
	sx, sy, sz := xf.scale.x, xf.scale.y, xf.scale.z
	if abs(sx) < PC_SCALE_EPS || abs(sy) < PC_SCALE_EPS || abs(sz) < PC_SCALE_EPS do return {}, {}, false
	q := pc_unit_quat(xf.rotation)
	inv_q := quaternion(w = q.w, x = -q.x, y = -q.y, z = -q.z)
	first := true
	for mask in 0 ..< 8 {
		corner := Vec3{
			whi.x if mask & 1 != 0 else wlo.x,
			whi.y if mask & 2 != 0 else wlo.y,
			whi.z if mask & 4 != 0 else wlo.z,
		}
		d := linalg.quaternion_mul_vector3(inv_q, corner - xf.position)
		p := Vec3{d.x / sx, d.y / sy, d.z / sz}
		if first {
			lo, hi = p, p
			first = false
		} else {
			lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
			hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
		}
	}
	return lo, hi, true
}

// Box: exact-ish separating-axis test between the world AABB and the transformed OBB.
@(private)
pc_box_blocked :: proc(xf: Transform, sh: Box, wlo, whi: Vec3) -> bool {
	q := pc_unit_quat(xf.rotation)
	axes := [3]Vec3{
		linalg.quaternion_mul_vector3(q, Vec3{1, 0, 0}),
		linalg.quaternion_mul_vector3(q, Vec3{0, 1, 0}),
		linalg.quaternion_mul_vector3(q, Vec3{0, 0, 1}),
	}
	ext := Vec3{
		abs(sh.size.x * xf.scale.x) * 0.5,
		abs(sh.size.y * xf.scale.y) * 0.5,
		abs(sh.size.z * xf.scale.z) * 0.5,
	}
	return pc_obb_aabb_overlap(xf.position, axes, ext, wlo, whi)
}

@(private)
pc_obb_aabb_overlap :: proc(center: Vec3, axes: [3]Vec3, ext: Vec3, alo, ahi: Vec3) -> bool {
	ac := (alo + ahi) * 0.5
	ae := (ahi - alo) * 0.5
	t := center - ac
	for i in 0 ..< 3 {
		axis := Vec3{}
		axis[i] = 1
		ra := ae[i]
		ro := abs(maths.dot(axes[0], axis)) * ext.x +
			abs(maths.dot(axes[1], axis)) * ext.y +
			abs(maths.dot(axes[2], axis)) * ext.z
		if abs(maths.dot(t, axis)) > ra + ro + PC_TOUCH_EPS do return false
	}
	for j in 0 ..< 3 {
		axis := axes[j]
		ra := abs(axis.x) * ae.x + abs(axis.y) * ae.y + abs(axis.z) * ae.z
		ro := ext[j]
		if abs(maths.dot(t, axis)) > ra + ro + PC_TOUCH_EPS do return false
	}
	for i in 0 ..< 3 {
		e := Vec3{}
		e[i] = 1
		for j in 0 ..< 3 {
			axis := maths.cross(e, axes[j])
			l := maths.length(axis)
			if l < 1e-8 do continue
			axis /= l
			ra := abs(axis.x) * ae.x + abs(axis.y) * ae.y + abs(axis.z) * ae.z
			ro := abs(maths.dot(axes[0], axis)) * ext.x +
				abs(maths.dot(axes[1], axis)) * ext.y +
				abs(maths.dot(axes[2], axis)) * ext.z
			if abs(maths.dot(t, axis)) > ra + ro + PC_TOUCH_EPS do return false
		}
	}
	return true
}

@(private)
pc_interval_dist :: proc(lo, hi: f32) -> f32 {
	if lo <= 0 && hi >= 0 do return 0
	return min(abs(lo), abs(hi))
}

@(private)
pc_rect_radius_dist :: proc(lo_x, hi_x, lo_z, hi_z: f32) -> f32 {
	dx := pc_interval_dist(lo_x, hi_x)
	dz := pc_interval_dist(lo_z, hi_z)
	return math.sqrt(dx * dx + dz * dz)
}

// Cylinder: local AABB against a vertical cylinder with closed y and xz overlaps.
@(private)
pc_cylinder_blocked :: proc(xf: Transform, sh: Cylinder, wlo, whi: Vec3) -> bool {
	llo, lhi, ok := pc_local_aabb(xf, wlo, whi)
	if !ok do return false
	half_h := abs(sh.height) * 0.5
	if lhi.y < -half_h - PC_TOUCH_EPS || llo.y > half_h + PC_TOUCH_EPS do return false
	r := abs(sh.radius)
	return pc_rect_radius_dist(llo.x, lhi.x, llo.z, lhi.z) <= r + PC_TOUCH_EPS
}

// Cone: base radius R at y = -h/2, apex at y = +h/2. The lowest overlapping y gives the
// widest cross-section the player box can meet.
@(private)
pc_cone_blocked :: proc(xf: Transform, sh: Cone, wlo, whi: Vec3) -> bool {
	llo, lhi, ok := pc_local_aabb(xf, wlo, whi)
	if !ok do return false
	h := abs(sh.height)
	if h <= PC_SCALE_EPS do return false
	half_h := h * 0.5
	if lhi.y < -half_h - PC_TOUCH_EPS || llo.y > half_h + PC_TOUCH_EPS do return false
	ylow := max(llo.y, -half_h)
	yhigh := min(lhi.y, half_h)
	if ylow > yhigh {
		if ylow - yhigh > PC_TOUCH_EPS do return false
		ylow = yhigh
	}
	ylow = clamp(ylow, -half_h, half_h)
	rad_at := abs(sh.radius) * (half_h - ylow) / h
	return pc_rect_radius_dist(llo.x, lhi.x, llo.z, lhi.z) <= rad_at + PC_TOUCH_EPS
}

// Sphere: closest point of the local AABB to the origin against the radius.
@(private)
pc_sphere_blocked :: proc(xf: Transform, sh: Sphere, wlo, whi: Vec3) -> bool {
	llo, lhi, ok := pc_local_aabb(xf, wlo, whi)
	if !ok do return false
	cx := clamp(f32(0), llo.x, lhi.x)
	cy := clamp(f32(0), llo.y, lhi.y)
	cz := clamp(f32(0), llo.z, lhi.z)
	r := abs(sh.radius) + PC_TOUCH_EPS
	return cx * cx + cy * cy + cz * cz <= r * r
}

// Terrain: transform into terrain local space, then compare the tested bottom with the
// highest surface over the footprint while the player top is above the terrain base.
@(private)
pc_heightfield_blocked :: proc(xf: Transform, sh: Heightfield, wlo, whi: Vec3) -> bool {
	resx, resz := sh.res[0], sh.res[1]
	if resx < 2 || resz < 2 do return false
	if len(sh.samples) < resx * resz do return false
	if sh.size.x <= 0 || sh.size.z <= 0 do return false
	llo, lhi, ok := pc_local_aabb(xf, wlo, whi)
	if !ok do return false
	half_x := sh.size.x * 0.5
	half_z := sh.size.z * 0.5
	if lhi.x < -half_x - PC_TOUCH_EPS || llo.x > half_x + PC_TOUCH_EPS do return false
	if lhi.z < -half_z - PC_TOUCH_EPS || llo.z > half_z + PC_TOUCH_EPS do return false
	if lhi.y < PC_TERRAIN_BASE - PC_TOUCH_EPS do return false
	fx0 := max(llo.x, -half_x)
	fx1 := min(lhi.x, half_x)
	if fx0 > fx1 {
		fx0 = clamp((fx0 + fx1) * 0.5, -half_x, half_x)
		fx1 = fx0
	}
	fz0 := max(llo.z, -half_z)
	fz1 := min(lhi.z, half_z)
	if fz0 > fz1 {
		fz0 = clamp((fz0 + fz1) * 0.5, -half_z, half_z)
		fz1 = fz0
	}
	max_h := pc_terrain_max_height(sh, fx0, fx1, fz0, fz1)
	return max_h + PC_TOUCH_EPS >= llo.y
}

@(private)
pc_terrain_max_height :: proc(hf: Heightfield, x0, x1, z0, z1: f32) -> f32 {
	resx, resz := hf.res[0], hf.res[1]
	half_x := hf.size.x * 0.5
	half_z := hf.size.z * 0.5
	max_h := pc_terrain_bilinear_height(hf, (x0 + x1) * 0.5, (z0 + z1) * 0.5)
	corners := [4][2]f32{{x0, z0}, {x1, z0}, {x0, z1}, {x1, z1}}
	for c in corners {
		h := pc_terrain_bilinear_height(hf, c[0], c[1])
		if h > max_h do max_h = h
	}
	dx := hf.size.x / f32(resx - 1)
	dz := hf.size.z / f32(resz - 1)
	ix0 := clamp(int(math.floor((x0 + half_x) / dx)), 0, resx - 1)
	ix1 := clamp(int(math.ceil((x1 + half_x) / dx)), 0, resx - 1)
	iz0 := clamp(int(math.floor((z0 + half_z) / dz)), 0, resz - 1)
	iz1 := clamp(int(math.ceil((z1 + half_z) / dz)), 0, resz - 1)
	for iz in iz0 ..= iz1 {
		z := -half_z + f32(iz) * dz
		if z < z0 - PC_TOUCH_EPS || z > z1 + PC_TOUCH_EPS do continue
		for ix in ix0 ..= ix1 {
			x := -half_x + f32(ix) * dx
			if x < x0 - PC_TOUCH_EPS || x > x1 + PC_TOUCH_EPS do continue
			h := hf.samples[iz * resx + ix] * hf.size.y
			if h > max_h do max_h = h
		}
	}
	return max_h
}

@(private)
pc_terrain_bilinear_height :: proc(hf: Heightfield, x, z: f32) -> f32 {
	resx, resz := hf.res[0], hf.res[1]
	half_x := hf.size.x * 0.5
	half_z := hf.size.z * 0.5
	tx := clamp((x + half_x) / hf.size.x, 0, 1) * f32(resx - 1)
	tz := clamp((z + half_z) / hf.size.z, 0, 1) * f32(resz - 1)
	x0 := clamp(int(math.floor(tx)), 0, resx - 1)
	z0 := clamp(int(math.floor(tz)), 0, resz - 1)
	x1 := min(x0 + 1, resx - 1)
	z1 := min(z0 + 1, resz - 1)
	fx := tx - f32(x0)
	fz := tz - f32(z0)
	h00 := hf.samples[z0 * resx + x0]
	h10 := hf.samples[z0 * resx + x1]
	h01 := hf.samples[z1 * resx + x0]
	h11 := hf.samples[z1 * resx + x1]
	top := h00 + (h10 - h00) * fx
	bottom := h01 + (h11 - h01) * fx
	return (top + (bottom - top) * fz) * hf.size.y
}
