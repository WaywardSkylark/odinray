// SPDX-License-Identifier: GPL-2.0-or-later
// Convex brush half-space intersection and conversion of parsed .map brushes into imported models.
package quake

import "core:math"
import "core:strings"
import "src:levels"
import "src:maths"
import "src:scene"

@(private)
map_face_distance :: proc(f: Map_Source_Face) -> f32 {
	return maths.dot(f.normal, f.point)
}

map_brush_vertices :: proc(faces: []Map_Source_Face) -> [dynamic]scene.Vec3 {
	verts: [dynamic]scene.Vec3
	verts.allocator = context.temp_allocator
	EPS :: f32(1e-4)
	dists := make([]f32, len(faces), context.temp_allocator)
	for f, i in faces do dists[i] = map_face_distance(f)
	for i in 0 ..< len(faces) {
		for j in i + 1 ..< len(faces) {
			for k in j + 1 ..< len(faces) {
				ni, nj, nk := faces[i].normal, faces[j].normal, faces[k].normal
				det := maths.dot(ni, maths.cross(nj, nk))
				if abs(det) < 1e-6 do continue
				point := (maths.cross(nj, nk) * dists[i] +
					maths.cross(nk, ni) * dists[j] +
					maths.cross(ni, nj) * dists[k]) / det
				inside := true
				for f, fi in faces {
					if maths.dot(f.normal, point) > dists[fi] + EPS {
						inside = false
						break
					}
				}
				if !inside do continue
				duplicate := false
				for v in verts {
					diff := v - point
					if maths.dot(diff, diff) < EPS * EPS {
						duplicate = true
						break
					}
				}
				if !duplicate do append(&verts, point)
			}
		}
	}
	return verts
}

@(private)
map_newell_normal :: proc(pts: []scene.Vec3) -> scene.Vec3 {
	n: scene.Vec3
	for i in 0 ..< len(pts) {
		a := pts[i]
		b := pts[(i + 1) % len(pts)]
		n.x += (a.y - b.y) * (a.z + b.z)
		n.y += (a.z - b.z) * (a.x + b.x)
		n.z += (a.x - b.x) * (a.y + b.y)
	}
	return n
}

map_face_polygon :: proc(verts: []scene.Vec3, f: Map_Source_Face, d: f32) -> [dynamic]scene.Vec3 {
	EPS :: f32(1e-3)
	poly: [dynamic]scene.Vec3
	poly.allocator = context.temp_allocator
	center: scene.Vec3
	for v in verts {
		if abs(maths.dot(f.normal, v) - d) <= EPS {
			append(&poly, v)
			center += v
		}
	}
	if len(poly) < 3 do return poly
	center /= f32(len(poly))
	helper: scene.Vec3 = {0, 0, 1} if abs(f.normal.z) < 0.9 else {1, 0, 0}
	u := maths.normalize(maths.cross(f.normal, helper))
	v := maths.cross(f.normal, u)
	Angles :: struct { p: scene.Vec3, a: f32 }
	ordered := make([]Angles, len(poly), context.temp_allocator)
	for p, i in poly {
		rel := p - center
		ordered[i] = Angles{p, math.atan2(maths.dot(rel, v), maths.dot(rel, u))}
	}
	for i in 1 ..< len(ordered) {
		x := ordered[i]
		j := i - 1
		for j >= 0 && ordered[j].a > x.a {
			ordered[j + 1] = ordered[j]
			j -= 1
		}
		ordered[j + 1] = x
	}
	for o, i in ordered do poly[i] = o.p
	if maths.dot(map_newell_normal(poly[:]), f.normal) < 0 {
		for i in 0 ..< len(poly) / 2 {
			poly[i], poly[len(poly) - 1 - i] = poly[len(poly) - 1 - i], poly[i]
		}
	}
	return poly
}

@(private)
map_model_name :: proc(classname: string) -> string {
	if classname == "" || strings.equal_fold(classname, "worldspawn") do return strings.clone("World")
	return strings.clone(classname)
}

@(private)
map_build_models :: proc(out: ^levels.Imported_Level, doc: ^Map_Document, resolver: ^Map_Texture_Resolver) {
	widths: [dynamic]int
	widths.allocator = context.temp_allocator
	heights: [dynamic]int
	heights.allocator = context.temp_allocator
	tried: [dynamic]bool
	tried.allocator = context.temp_allocator
	for &e in doc.entities {
		if strings.has_prefix(strings.to_lower(e.classname, context.temp_allocator), "trigger_") do continue   // the games never draw these
		if len(e.brushes) == 0 do continue
		model := levels.Imported_Model{
			name = map_model_name(e.classname),
			model_index = len(out.models),
			entity_index = -1,
		}
		for &b in e.brushes {
			if len(b.faces) < 4 do continue
			verts := map_brush_vertices(b.faces[:])
			if len(verts) < 4 do continue
			for &f in b.faces {
				d := map_face_distance(f)
				poly := map_face_polygon(verts[:], f, d)
				if len(poly) < 3 do continue
				ti := levels.imported_add_texture(out, f.texture)
				for len(widths) <= ti {
					append(&widths, 64)
					append(&heights, 64)
					append(&tried, false)
				}
				if !tried[ti] {
					tried[ti] = true
					w, h, path := map_texture_resolve(resolver, f.texture)
					if w > 0 && h > 0 {
						widths[ti] = w
						heights[ti] = h
					}
					if path != "" do out.textures[ti].image_path = path
				}
				w := max(widths[ti], 1)
				h := max(heights[ti], 1)
				su := f.scale_u if abs(f.scale_u) > 1e-6 else 1
				sv := f.scale_v if abs(f.scale_v) > 1e-6 else 1
				first_corner := len(model.corners)
				for p in poly {
					append(&model.positions, p)
					append(&model.corners, levels.Imported_Corner{
						vertex = u32(len(model.positions) - 1),
						uv = {
							(maths.dot(p, f.u_axis) / su + f.u_offset) / f32(w),
							(maths.dot(p, f.v_axis) / sv + f.v_offset) / f32(h),
						},
					})
				}
				append(&model.faces, levels.Imported_Face{
					first = u32(first_corner),
					count = u32(len(poly)),
					texture = ti,
				})
			}
		}
		if len(model.faces) > 0 {
			append(&out.models, model)
		} else {
			delete(model.name)
			delete(model.positions)
			delete(model.corners)
			delete(model.faces)
		}
	}
}
