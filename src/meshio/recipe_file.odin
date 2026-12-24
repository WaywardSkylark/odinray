// SPDX-License-Identifier: GPL-2.0-or-later
// A model's recipe in its file, so its numbers can still be changed after the scene is opened
// again: a comment line in an OBJ, a note in the extras of a glTF. The file's own faces always
// win: a recipe that no longer makes them (another program changed the model) is left out.
package meshio

import "core:encoding/json"
import "core:fmt"
import "core:strings"
import "src:scene"
import "src:shapenodes"

OBJ_RECIPE :: "# odinray recipe "

// A group's number in the file: groups are read back in the order their faces come.
@(private = "file")
groups_in_order :: proc(m: scene.Mesh) -> map[u16]u16 {
	out := make(map[u16]u16, context.temp_allocator)
	for f in m.faces do if f.group not_in out do out[f.group] = u16(len(out))
	return out
}

// The recipe as one line of JSON; "" when the mesh has none, or was edited by hand since.
@(private)
recipe_json :: proc(m: scene.Mesh) -> string {
	m := m
	if !scene.recipe_live(&m) do return ""
	r := m.recipe
	order := groups_in_order(m)
	b := strings.builder_make(context.temp_allocator)
	name, _ := fmt.enum_value_to_string(r.kind)
	fmt.sbprintf(&b, "{{\"kind\":\"%s\",\"values\":[", name)
	for v, i in r.values do fmt.sbprintf(&b, "%s%v", "," if i > 0 else "", v)
	strings.write_string(&b, "],\"points\":[")
	for p, i in r.points do fmt.sbprintf(&b, "%s%v,%v,%v", "," if i > 0 else "", p.x, p.y, p.z)
	strings.write_string(&b, "],\"corners\":[")   // point, and place on the picture
	for c, i in r.corners do fmt.sbprintf(&b, "%s%d,%v,%v", "," if i > 0 else "", c.vertex, c.uv.x, c.uv.y)
	strings.write_string(&b, "],\"faces\":[")     // corners, group, smooth
	for f, i in r.faces do fmt.sbprintf(&b, "%s%d,%d,%d", "," if i > 0 else "", f.count, order[f.group], int(f.smooth))
	strings.write_string(&b, "]")
	if r.kind == .Nodes {
		text, err := json.marshal(r.text, allocator = context.temp_allocator)
		if err != nil do return ""
		fmt.sbprintf(&b, ",\"text\":%s", string(text))
	}
	strings.write_string(&b, "}")
	return strings.to_string(b)
}

@(private = "file")
recipe_parse :: proc(o: json.Object) -> (r: scene.Recipe, ok: bool) {
	numbers :: proc(o: json.Object, key: string, each: int) -> ([]f32, bool) {
		list, has := gltf_field_arr(o, key)
		if !has || len(list) % each != 0 do return nil, false
		out := make([]f32, len(list), context.temp_allocator)
		return out, gltf_numbers(json.Value(o[key]), out)
	}
	name := gltf_string(o["kind"]) or_return
	r.kind = fmt.string_to_enum_value(scene.Recipe_Kind, name) or_return
	values := numbers(o, "values", scene.RECIPE_VALUES) or_return
	points := numbers(o, "points", 3) or_return
	corners := numbers(o, "corners", 3) or_return
	faces := numbers(o, "faces", 3) or_return
	if r.kind == .None || len(values) != scene.RECIPE_VALUES do return
	copy(r.values[:], values)
	r.values = scene.recipe_clamp(r.kind, r.values)
	defer if !ok do scene.recipe_destroy(&r)
	for i := 0; i < len(points); i += 3 do append(&r.points, scene.Vec3{points[i], points[i + 1], points[i + 2]})
	for i := 0; i < len(corners); i += 3 {
		if corners[i] < 0 || int(corners[i]) >= len(r.points) do return
		append(&r.corners, scene.Mesh_Corner{vertex = u32(corners[i]), uv = {corners[i + 1], corners[i + 2]}})
	}
	first := 0
	for i := 0; i < len(faces); i += 3 {
		count := int(clamp(faces[i], 0, scene.RECIPE_MAX_CORNERS))
		if count < 3 || first + count > len(r.corners) || faces[i + 1] < 0 || faces[i + 1] > 65535 do return
		append(&r.faces, scene.Mesh_Face{u32(first), u32(count), u16(faces[i + 1]), faces[i + 2] != 0})
		first += count
	}
	if r.kind == .Nodes do r.text = strings.clone(gltf_string(o["text"]) or_return)
	return r, first == len(r.corners)
}

// Whether two meshes have the same faces: places in space and on the picture, group by group (a
// glTF is written so, its larger faces cut into triangles).
@(private = "file")
same_faces :: proc(made, file: ^scene.Mesh) -> bool {
	if len(made.faces) != len(file.faces) do scene.mesh_triangulate(made, nil)
	if len(made.faces) != len(file.faces) || len(made.corners) != len(file.corners) do return false
	in_groups :: proc(m: ^scene.Mesh) -> []scene.Mesh_Face {
		counts := make(map[u16]int, context.temp_allocator)
		for f in m.faces do counts[f.group] += 1
		order := groups_in_order(m^)
		starts := make([]int, len(order) + 1, context.temp_allocator)
		for group, n in order do starts[n + 1] = counts[group]
		for i in 1 ..< len(starts) do starts[i] += starts[i - 1]
		out := make([]scene.Mesh_Face, len(m.faces), context.temp_allocator)
		for f in m.faces {
			g := order[f.group]
			out[starts[g]] = f
			out[starts[g]].group = g
			starts[g] += 1
		}
		return out
	}
	size: f32
	for p in made.positions do size = max(size, abs(p.x), abs(p.y), abs(p.z))
	near := size * 1e-5
	a_faces, b_faces := in_groups(made), in_groups(file)
	for a, i in a_faces {
		b := b_faces[i]
		if a.count != b.count || a.group != b.group || a.smooth != b.smooth do return false
		for k in 0 ..< a.count {
			ca, cb := made.corners[a.first + k], file.corners[b.first + k]
			d := made.positions[ca.vertex] - file.positions[cb.vertex]
			if max(abs(d.x), abs(d.y), abs(d.z)) > near do return false
			if max(abs(ca.uv.x - cb.uv.x), abs(ca.uv.y - cb.uv.y)) > 1e-4 * (1 + abs(ca.uv.x) + abs(ca.uv.y)) do return false
		}
	}
	return true
}

// Give a mesh just read the recipe its file carries, when that still makes the faces in the file.
@(private)
recipe_from_json :: proc(m: ^scene.Mesh, o: json.Object) {
	r, ok := recipe_parse(o)
	if !ok do return
	made: scene.Mesh
	message: string
	if r.kind == .Nodes do made, message = shapenodes.mesh_from_text(r.text)
	else do made, message = scene.recipe_build(r)
	defer scene.mesh_destroy(&made)
	if message != "" || !same_faces(&made, m) {
		scene.recipe_destroy(&r)
		return
	}
	r.made = scene.mesh_faces_hash(m^)
	scene.recipe_destroy(&m.recipe)
	m.recipe = r
}
