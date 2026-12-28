// SPDX-License-Identifier: GPL-2.0-or-later
package raster

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"

// Reference nodes stay visible in the working view but clearly dimmer than the scene itself.
REFERENCE_DIM :: f32(0.4)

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
	amb := POINT_AMBIENT if lights.glows > 0 else AMBIENT
	if bands := scene.cel_bands(s.sky); bands > 0 {   // the cartoon look: all the light, in flat steps
		lit := maths.Vec3{amb, amb, amb} + light_col * d
		for i in 0 ..< lights.count do lit += lights.items[i].color * point_light_at(lights.items[i], point, normal)
		return color * scene.cel_light(lit, bands)
	}
	out := color * (maths.Vec3{amb, amb, amb} + light_col * d)
	for i in 0 ..< lights.count do out += color * lights.items[i].color * point_light_at(lights.items[i], point, normal)
	return out
}

// How strongly a point light lights a surface at `point` facing `normal`, before its colour. A
// lamp falls off with the square of the distance (never nearer than its own radius) and its
// spot cone; a glowing shape keeps the viewport's softer curve.
point_light_at :: proc(pl: Point_Light, point, normal: maths.Vec3) -> f32 {
	v := pl.pos - point
	d2 := maths.dot(v, v)
	if d2 < 1e-6 do return 0
	d := math.sqrt(d2)
	nl := max(maths.dot(normal, v) / d, 0)
	if !pl.is_lamp do return nl * POINT_STRENGTH / (1 + POINT_FALLOFF * d2)
	return nl * scene.lamp_cone(pl.lamp, pl.aim, -v / d) / max(d2, pl.lamp.radius * pl.lamp.radius)
}

collect_point_lights :: proc(s: ^scene.Scene) -> Point_Lights {
	out: Point_Lights
	for &n in s.nodes {
		if n.hidden || out.count >= len(out.items) do continue
		if lamp, is_lamp := n.kind.(scene.Lamp); is_lamp {
			xf := scene.node_world_xform(s, &n)
			out.items[out.count] = {xf.position, lamp.color * lamp.brightness, true, lamp, scene.lamp_aim(xf.rotation)}
			out.count += 1
			continue
		}
		for id in scene.node_looks(s, &n) {
			if int(id) >= len(s.materials) || out.count >= len(out.items) do continue
			if s.materials[id].graph.out[.Glow] > 0 do continue   // as in the raytracer: seen, but no lamp
			e := s.materials[id].emission
			if maths.length(e) < 1e-6 do continue
			xf := scene.node_world_xform(s, &n)
			at := xf.position
			if ref, is_mesh := scene.mesh_of(&n); is_mesh && id != n.material {   // from the faces that glow
				at += linalg.quaternion_mul_vector3(xf.rotation, scene.mesh_look_middle(&n, scene.find_mesh(s, ref), id) * xf.scale)
			}
			out.items[out.count] = {pos = at, color = e}
			out.count += 1
			out.glows += 1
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
	return scene.pattern_color(base, p, local, normal)
}

// Backward-compatible entry point; internal rendering calls shade_node_lit with Target.point_lights.
shade_node :: proc(s: ^scene.Scene, n: ^scene.Node, normal: maths.Vec3, point: maths.Vec3) -> maths.Vec3 {
	return shade_node_lit(s, collect_point_lights(s), n, normal, point)
}

shade_node_lit :: proc(s: ^scene.Scene, lights: Point_Lights, n: ^scene.Node, normal: maths.Vec3, point: maths.Vec3) -> maths.Vec3 {
	i := int(n.material)
	if i >= 0 && i < len(s.materials) {
		m := &s.materials[i]
		if m.pattern.kind == .None && m.graph.count == 0 && m.metal == 0 && maths.length(m.emission) < 1e-6 {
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
	s: ^scene.Scene, lights: Point_Lights, n: ^scene.Node, normal: maths.Vec3, point, local: maths.Vec3, tint := maths.Vec3{1, 1, 1}, finish: ^[scene.Finish]f32 = nil,
) -> maths.Vec3 {
	i := int(n.material)
	if i < 0 || i >= len(s.materials) do return {0.8, 0.8, 0.8}
	m := &s.materials[i]
	base, glow, metal, rough := m.color * tint, m.emission, m.metal, m.roughness
	if m.graph.count > 0 {
		over := f32(0)
		if hf, is_hf := scene.as_heightfield(n^); is_hf do over = max(hf.size.x, hf.size.z)
		f := scene.material_surface(m, local, normal, over)
		base, glow, metal, rough = f.color * tint, f.glow, f.metal, f.roughness
	} else if m.pattern.kind != .None {
		base = pattern_color(m.color * tint, m.pattern, local, normal)
	}
	open := f32(1)
	if finish != nil {   // painted on: in place of the look's own, and its glow comes over the light
		rough, metal, open = clamp(finish[.Rough], 0.04, 1), finish[.Metal], scene.finish_shade(finish[.Shade])
		if finish[.Glow] >= 1 && glow != {} do return glow
		glow = scene.finish_glow(base, glow) * finish[.Glow]
	} else if maths.length(glow) > 1e-6 do return glow
	light := maths.Vec3{0, 1, 0}
	light_col := maths.Vec3{1, 1, 1}
	if len(s.lights) > 0 {
		light = s.lights[0].dir
		light_col = s.lights[0].color
	}
	d := max(maths.dot(normal, light), 0)
	amb := POINT_AMBIENT if lights.glows > 0 else AMBIENT
	ambient := maths.Vec3{amb, amb, amb}
	if _, is_hf := scene.as_heightfield(n^); is_hf {
		slope := clamp(1 - abs(normal.y), 0, 1)
		sky := (s.sky.top + s.sky.horizon) * 0.5
		ambient = ambient * (1 - slope) + sky * (0.22 * slope)
	}
	if bands := scene.cel_bands(s.sky); bands > 0 {
		lit := ambient + light_col * d
		for pi in 0 ..< lights.count do lit += lights.items[pi].color * point_light_at(lights.items[pi], point, normal)
		out := base * scene.cel_light(lit, bands)
		return out if finish == nil else out * open + glow
	}
	out := base * (ambient + light_col * d)
	for pi in 0 ..< lights.count do out += base * lights.items[pi].color * point_light_at(lights.items[pi], point, normal)
	if metal > 0 {
		out = out * (1 - metal) + base * metal_mirrors(s, lights, n, normal, point, rough) * metal
	}
	return out if finish == nil else out * open + glow
}

// Whether a material changes too finely across a surface for the colours at its corners to do.
shown_by_pixel :: proc(m: ^scene.Material) -> bool {
	if m.graph.count > 0 do return true
	#partial switch m.pattern.kind {
	case .Checker, .Stripes, .Noise, .Zigzag, .Picture: return true
	}
	return false
}

material_pattern :: proc(s: ^scene.Scene, id: scene.Material_ID) -> (pattern: scene.Pattern, base: maths.Vec3, pixel: bool) {
	base = {0.8, 0.8, 0.8}
	if int(id) >= 0 && int(id) < len(s.materials) {
		m := &s.materials[int(id)]
		pattern = m.pattern
		base = m.color
		pixel = shown_by_pixel(m)
	}
	return
}

material_color :: proc(s: ^scene.Scene, id: scene.Material_ID) -> maths.Vec3 {
	i := int(id)
	if i < 0 || i >= len(s.materials) do return {0.8, 0.8, 0.8}
	return s.materials[i].color
}
