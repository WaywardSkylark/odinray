// SPDX-License-Identifier: GPL-2.0-or-later
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

local_normal :: proc(n: ^scene.Node, v: maths.Vec3) -> maths.Vec3 {
	// Normals are inverse-transformed by scale, then rotated.
	inv := maths.Vec3{
		1 / (n.xform.scale.x if math.abs(n.xform.scale.x) > 1e-9 else 1),
		1 / (n.xform.scale.y if math.abs(n.xform.scale.y) > 1e-9 else 1),
		1 / (n.xform.scale.z if math.abs(n.xform.scale.z) > 1e-9 else 1),
	}
	return maths.normalize(linalg.quaternion_mul_vector3(n.xform.rotation, v * inv))
}

shade :: proc(s: ^scene.Scene, color, normal: maths.Vec3) -> maths.Vec3 {
	return shade_point(s, color, normal, {0, 0, 0})
}

// Backward-compatible entry point; internal rendering calls shade_point_lit with Target.point_lights.
shade_point :: proc(s: ^scene.Scene, color, normal, point: maths.Vec3) -> maths.Vec3 {
	return shade_point_lit(s, collect_point_lights(s), color, normal, point)
}

shade_point_lit :: proc(s: ^scene.Scene, lights: Point_Lights, color, normal, point: maths.Vec3) -> maths.Vec3 {
	light := maths.Vec3{0, 1, 0}
	light_col := maths.Vec3{1, 1, 1}
	if len(s.lights) > 0 {
		light = s.lights[0].dir
		light_col = s.lights[0].color
	}
	d := max(maths.dot(normal, light), 0)
	amb := POINT_AMBIENT if lights.count > 0 else AMBIENT
	out := color * (maths.Vec3{amb, amb, amb} + light_col * d)
	for i in 0 ..< lights.count {
		p := lights.items[i]
		v := p.pos - point
		d2 := maths.dot(v, v)
		if d2 < 1e-6 do continue
		nl := max(maths.dot(normal, v) / math.sqrt(d2), 0)
		out += color * p.color * (nl * POINT_STRENGTH / (1 + POINT_FALLOFF * d2))
	}
	return out
}

collect_point_lights :: proc(s: ^scene.Scene) -> Point_Lights {
	out: Point_Lights
	for &n in s.nodes {
		if n.hidden do continue
		i := int(n.material)
		if i < 0 || i >= len(s.materials) do continue
		e := s.materials[i].emission
		if maths.length(e) < 1e-6 do continue
		xf := scene.node_world_xform(s, &n)
		if out.count < len(out.items) {
			out.items[out.count] = {xf.position, e}
			out.count += 1
		}
	}
	return out
}

world_to_local :: proc(n: ^scene.Node, p: maths.Vec3) -> maths.Vec3 {
	q := n.xform.rotation
	inv := quaternion(w = q.w, x = -q.x, y = -q.y, z = -q.z)
	v := linalg.quaternion_mul_vector3(inv, p - n.xform.position)
	return v / n.xform.scale
}

pattern_color :: proc(base: maths.Vec3, p: scene.Pattern, local, normal: maths.Vec3) -> maths.Vec3 {
	if p.kind == .None do return base
	scale := p.scale if p.scale > 0 else 1
	switch p.kind {
	case .Checker:
		i := int(math.floor(local.x / scale)) + int(math.floor(local.y / scale)) + int(math.floor(local.z / scale))
		return p.color_b if i & 1 != 0 else base
	case .Stripes:
		return p.color_b if int(math.floor(local.x / scale)) & 1 != 0 else base
	case .Noise:
		return base + (p.color_b - base) * value_noise3(local / scale)
	case .Zigzag:
		x := local.x / scale
		v := local.z / scale + abs((x - math.floor(x)) * 2 - 1)
		return p.color_b if int(math.floor(v)) & 1 != 0 else base
	case .Terrain:
		high := p.high if p.high > p.low else p.low + 1
		height := clamp((local.y - p.low) / (high - p.low), 0, 1)
		slope := clamp((1 - abs(normal.y) - p.slope) * 4, 0, 1)
		c := base + (p.color_b - base) * slope
		return c + (p.color_c - c) * height
	case .None:
	}
	return base
}

hash3 :: proc(x, y, z: int) -> u32 {
	h := u64(x + 4096) * 0x9E3779B97F4A7C15 ~ u64(y + 4096) * 0xC2B2AE3D27D4EB4F ~ u64(z + 4096)
	h ~= h >> 30; h *= 0xBF58476D1CE4E5B9; h ~= h >> 27; h *= 0x94D049BB133111EB; h ~= h >> 31
	return u32(h >> 32)
}

value_noise3 :: proc(p: maths.Vec3) -> f32 {
	x := math.floor(p.x); y := math.floor(p.y); z := math.floor(p.z)
	fx := p.x - x; fy := p.y - y; fz := p.z - z
	ix, iy, iz := int(x), int(y), int(z)
	u := fx * fx * (3 - 2 * fx); v := fy * fy * (3 - 2 * fy); w := fz * fz * (3 - 2 * fz)
	c000 := f32(hash3(ix, iy, iz) & 0xffffff) / f32(0xffffff)
	c100 := f32(hash3(ix+1, iy, iz) & 0xffffff) / f32(0xffffff)
	c010 := f32(hash3(ix, iy+1, iz) & 0xffffff) / f32(0xffffff)
	c110 := f32(hash3(ix+1, iy+1, iz) & 0xffffff) / f32(0xffffff)
	c001 := f32(hash3(ix, iy, iz+1) & 0xffffff) / f32(0xffffff)
	c101 := f32(hash3(ix+1, iy, iz+1) & 0xffffff) / f32(0xffffff)
	c011 := f32(hash3(ix, iy+1, iz+1) & 0xffffff) / f32(0xffffff)
	c111 := f32(hash3(ix+1, iy+1, iz+1) & 0xffffff) / f32(0xffffff)
	x00 := c000 + (c100-c000)*u; x10 := c010 + (c110-c010)*u
	x01 := c001 + (c101-c001)*u; x11 := c011 + (c111-c011)*u
	y0 := x00 + (x10-x00)*v; y1 := x01 + (x11-x01)*v
	return y0 + (y1-y0)*w
}

// Backward-compatible entry point; internal rendering calls shade_node_lit with Target.point_lights.
shade_node :: proc(s: ^scene.Scene, n: ^scene.Node, normal: maths.Vec3, point: maths.Vec3) -> maths.Vec3 {
	return shade_node_lit(s, collect_point_lights(s), n, normal, point)
}

shade_node_lit :: proc(s: ^scene.Scene, lights: Point_Lights, n: ^scene.Node, normal: maths.Vec3, point: maths.Vec3) -> maths.Vec3 {
	i := int(n.material)
	if i >= 0 && i < len(s.materials) {
		m := s.materials[i]
		if m.pattern.kind == .None && m.metal == 0 && maths.length(m.emission) < 1e-6 {
			return shade_point_lit(s, lights, m.color, normal, point)
		}
	}
	return shade_node_local_lit(s, lights, n, normal, point, world_to_local(n, point))
}

// Backward-compatible entry point; internal rendering calls shade_node_local_lit with Target.point_lights.
shade_node_local :: proc(
	s: ^scene.Scene, n: ^scene.Node, normal: maths.Vec3, point, local: maths.Vec3,
) -> maths.Vec3 {
	return shade_node_local_lit(s, collect_point_lights(s), n, normal, point, local)
}

shade_node_local_lit :: proc(
	s: ^scene.Scene, lights: Point_Lights, n: ^scene.Node, normal: maths.Vec3, point, local: maths.Vec3,
) -> maths.Vec3 {
	i := int(n.material)
	if i < 0 || i >= len(s.materials) do return {0.8, 0.8, 0.8}
	m := s.materials[i]
	if maths.length(m.emission) > 1e-6 do return m.emission
	base := m.color
	if m.pattern.kind != .None do base = pattern_color(m.color, m.pattern, local, normal)
	light := maths.Vec3{0, 1, 0}
	light_col := maths.Vec3{1, 1, 1}
	if len(s.lights) > 0 {
		light = s.lights[0].dir
		light_col = s.lights[0].color
	}
	d := max(maths.dot(normal, light), 0)
	amb := POINT_AMBIENT if lights.count > 0 else AMBIENT
	ambient := maths.Vec3{amb, amb, amb}
	if _, is_hf := scene.as_heightfield(n^); is_hf {
		slope := clamp(1 - abs(normal.y), 0, 1)
		sky := (s.sky.top + s.sky.horizon) * 0.5
		ambient = ambient * (1 - slope) + sky * (0.22 * slope)
	}
	out := base * (ambient + light_col * d)
	for pi in 0 ..< lights.count {
		pl := lights.items[pi]
		v := pl.pos - point
		d2 := maths.dot(v, v)
		if d2 < 1e-6 do continue
		nl := max(maths.dot(normal, v) / math.sqrt(d2), 0)
		out += base * pl.color * (nl * POINT_STRENGTH / (1 + POINT_FALLOFF * d2))
	}
	if m.metal > 0 {
		eye := maths.normalize(scene.camera_eye(s.camera) - point)
		half := maths.normalize(light + eye)
		spec := math.pow(max(maths.dot(normal, half), 0), 8) * m.metal
		out += light_col * (spec * 0.8)
	}
	return out
}

material_pattern :: proc(s: ^scene.Scene, id: scene.Material_ID) -> (pattern: scene.Pattern, base: maths.Vec3, pixel: bool) {
	base = {0.8, 0.8, 0.8}
	if int(id) >= 0 && int(id) < len(s.materials) {
		m := s.materials[int(id)]
		pattern = m.pattern
		base = m.color
	}
	pixel = pattern.kind == .Checker || pattern.kind == .Stripes || pattern.kind == .Noise || pattern.kind == .Zigzag
	return
}

material_color :: proc(s: ^scene.Scene, id: scene.Material_ID) -> maths.Vec3 {
	i := int(id)
	if i < 0 || i >= len(s.materials) do return {0.8, 0.8, 0.8}
	return s.materials[i].color
}
