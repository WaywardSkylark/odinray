// SPDX-License-Identifier: GPL-2.0-or-later
// A glTF model brought in with its parts and looks, and a group written as one model again.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import app "src:."
import "src:meshio"
import "src:scene"
import "src:scenefile"

// Triangles with points of their own, as most programs write them: each has its three normals.
@(private = "file")
Soup :: struct { points, normals: [dynamic]scene.Vec3 }

@(private = "file")
soup_quad :: proc(s: ^Soup, p, n: [4]scene.Vec3) {
	for k in ([6]int{0, 1, 2, 0, 2, 3}) {
		append(&s.points, p[k])
		append(&s.normals, n[k])
	}
}

@(private = "file")
soup_box :: proc(size: scene.Vec3) -> (s: Soup) {
	s.points.allocator, s.normals.allocator = context.temp_allocator, context.temp_allocator
	m := scene.mesh_box(size)
	defer scene.mesh_destroy(&m)
	for f, fi in m.faces {
		n := scene.mesh_face_normal(m, fi)
		p: [4]scene.Vec3
		for k in 0 ..< 4 do p[k] = m.positions[m.corners[f.first + u32(k)].vertex]
		soup_quad(&s, p, {n, n, n, n})
	}
	return
}

// A round wall, flat ends, and a cone on it that is round too: a sharp edge between two round surfaces.
@(private = "file")
soup_tower :: proc(sides: int) -> (s: Soup) {
	s.points.allocator, s.normals.allocator = context.temp_allocator, context.temp_allocator
	out :: proc(i, sides: int) -> scene.Vec3 { a := f32(i % sides) / f32(sides) * math.TAU; return {math.sin(a), 0, math.cos(a)} }
	UP :: scene.Vec3{0, 1, 0}
	for i in 0 ..< sides {
		a, b := out(i, sides), out(i + 1, sides)
		soup_quad(&s, {a, b, b + UP, a + UP}, {a, b, b, a})
		for p in ([3]scene.Vec3{{}, b, a}) { append(&s.points, p); append(&s.normals, -UP) }
		slope :: proc(v: scene.Vec3) -> scene.Vec3 { return linalg.normalize(v + {0, 1, 0}) }
		for p in ([3]scene.Vec3{a + UP, b + UP, {0, 2, 0}}) do append(&s.points, p)
		append(&s.normals, slope(a), slope(b), slope(a + b))
	}
	return
}

// A box with two curved strips round each upright edge, and the line between the two sharp.
@(private = "file")
soup_casing :: proc() -> (s: Soup) {
	s.points.allocator, s.normals.allocator = context.temp_allocator, context.temp_allocator
	way :: proc(degrees: f32) -> scene.Vec3 { a := math.to_radians(degrees); return {math.sin(a), 0, math.cos(a)} }
	wall :: proc(s: ^Soup, a, b, na, nb: scene.Vec3) {
		UP :: scene.Vec3{0, 1, 0}
		soup_quad(s, {a, b, b + UP, a + UP}, {na, nb, nb, na})
	}
	for side in 0 ..< 4 {
		turn := f32(90 * side)
		edge := (way(turn) + way(turn + 90)) * 0.8   // what the corner turns round
		a, middle, b := edge + way(turn) * 0.2, edge + way(turn + 45) * 0.2, edge + way(turn + 90) * 0.2
		wall(&s, a, middle, way(turn), way(turn + 22.5))
		wall(&s, middle, b, way(turn + 67.5), way(turn + 90))
		wall(&s, b, (way(turn + 90) + way(turn + 180)) * 0.8 + way(turn + 90) * 0.2, way(turn + 90), way(turn + 90))
	}
	return
}

@(private = "file")
Piece :: struct { name: string, soup: Soup, material: int, at: scene.Vec3 }

@(private = "file")
MATERIALS :: `{"name":"red","pbrMetallicRoughness":{"baseColorFactor":[0.5,0.1,0.05,1],"metallicFactor":0.1,"roughnessFactor":0.8}},` +
	`{"name":"iron","pbrMetallicRoughness":{"baseColorFactor":[0.1,0.2,0.3,1],"metallicFactor":0.4,"roughnessFactor":0.7}},` +
	`{"name":"lamp","pbrMetallicRoughness":{"baseColorFactor":[1,1,1,1],"metallicFactor":0,"roughnessFactor":1},"emissiveFactor":[1,0.5,0],"extensions":{"KHR_materials_emissive_strength":{"emissiveStrength":4}}}`

@(private = "file")
write_model :: proc(t: ^testing.T, path: string, pieces: []Piece, extra := "", one_node := false) {
	bin := make([dynamic]u8, context.temp_allocator)
	b: [6]strings.Builder   // nodes, meshes, primitives, views, accessors, roots
	for &x in b do x = strings.builder_make(context.temp_allocator)
	for p, i in pieces {
		comma := "," if i > 0 else ""
		for list in ([2][]scene.Vec3{p.soup.points[:], p.soup.normals[:]}) {
			fmt.sbprintf(&b[3], "%s{{\"buffer\":0,\"byteOffset\":%d,\"byteLength\":%d}}", "," if len(bin) > 0 else "", len(bin), 12 * len(list))
			fmt.sbprintf(&b[4], "%s{{\"bufferView\":%d,\"componentType\":5126,\"count\":%d,\"type\":\"VEC3\"}}", "," if len(bin) > 0 else "", strings.count(strings.to_string(b[3]), "buffer\"") - 1, len(list))
			for v in list do for x in v do gltf_put_u32(&bin, transmute(u32)x)
		}
		prim := fmt.tprintf("{{\"attributes\":{{\"POSITION\":%d,\"NORMAL\":%d}}%s}}", 2 * i, 2 * i + 1, fmt.tprintf(",\"material\":%d", p.material) if p.material >= 0 else "")
		fmt.sbprintf(&b[2], "%s%s", comma, prim)
		fmt.sbprintf(&b[1], "%s{{\"primitives\":[%s]}}", comma, prim)
		fmt.sbprintf(&b[0], "%s{{\"name\":\"%s\",\"mesh\":%d,\"translation\":[%v,%v,%v]}}", comma, p.name, i, p.at.x, p.at.y, p.at.z)
		fmt.sbprintf(&b[5], "%s%d", comma, i)
	}
	text := [6]string{}
	for x, i in b do text[i] = strings.to_string(x)
	if one_node do text[0], text[1], text[5] = `{"name":"all","mesh":0}`, fmt.tprintf("{{\"primitives\":[%s]}}", text[2]), "0"
	json := strings.concatenate({`{"asset":{"version":"2.0"},"scenes":[{"nodes":[`, text[5], `]}],"nodes":[`, text[0], `],"meshes":[`, text[1], `],"materials":[`, MATERIALS,
		`],"accessors":[`, text[4], `],"bufferViews":[`, text[3], `],"buffers":[{"byteLength":`, fmt.tprint(len(bin)), `}]`, extra, `}`}, context.temp_allocator)
	bytes := gltf_make_glb(json, bin[:])
	defer delete(bytes)
	testing.expect(t, os.write_entire_file(path, bytes) == nil, "the model is written")
}

@(private = "file")
engine :: proc() -> [4]Piece {
	return {{"block", soup_box({1, 1, 1}), 0, {0, 2, 0}}, {"frame", soup_box({4, 0.5, 2}), 1, {}}, {"tower", soup_tower(16), 2, {1, 2, 0}}, {"block", soup_box({1, 1, 1}), 0, {-1.5, 2, 0}}}
}

@(private = "file")
thing :: proc(s: ^scene.Scene, name: string) -> (n: ^scene.Node, m: ^scene.Mesh) {
	for &x in s.nodes do if !x.hidden && x.name == name {
		id, _ := scene.mesh_of(&x)
		return &x, scene.find_mesh(s, id)
	}
	return
}

// What a picture of a scene is made from: each triangle's places, whether it is round, and its look.
@(private = "file")
seen :: proc(s: ^scene.Scene) -> string {
	b := strings.builder_make(context.temp_allocator)
	for &n in s.nodes do if !n.hidden {
		x := scene.node_world_xform(s, &n)
		fmt.sbprintf(&b, "%s in %d at %.4f\n", n.name, int(n.parent), x.position)
		id, _ := scene.mesh_of(&n)
		m := scene.find_mesh(s, id)
		if m == nil do continue
		for f in m.faces {
			for c in m.corners[f.first:][:f.count] do fmt.sbprintf(&b, "%.4f ", m.positions[c.vertex])
			look := s.materials[scene.face_material(&n, m, int(f.group))]
			fmt.sbprintf(&b, "%v %.3f %.3f %.3f %.3f\n", f.smooth, look.color, look.roughness, look.metal, look.emission)
		}
	}
	return strings.to_string(b)
}

@(test)
a_model_comes_in_with_its_parts_and_looks :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	path := fmt.tprintf("%s/engine.glb", dir)
	pieces := engine()
	write_model(t, path, pieces[:])
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera.target = {10, 0, 0}
	materials := len(s.materials)
	id, message := app.import_model(&s, &h, path)
	if !testing.expect(t, id != 0 && message == "", message) do return
	group := scene.find_node(&s, id)
	_, is_group := group.kind.(scene.Group)
	testing.expect(t, is_group && group.name == "engine", "a group named after the file")
	testing.expect(t, len(s.materials) == materials + 3, "a look for each material")
	block, block_mesh := thing(&s, "block")
	second, _ := thing(&s, "block 2")
	tower, tower_mesh := thing(&s, "tower")
	frame, _ := thing(&s, "frame")
	if !testing.expect(t, block != nil && second != nil && tower != nil && frame != nil, "the parts have their names, each its own") do return
	testing.expect(t, block.material == second.material && block.material != frame.material, "a material used twice is one look")
	look := s.materials[tower.material]
	testing.expect(t, look.emission == {4, 2, 0} && look.roughness == 1 && look.metal == 0, "glow, roughness and metal")
	testing.expect(t, abs(s.materials[frame.material].metal - 0.4) < 1e-6 && abs(s.materials[frame.material].color.z - 0.3) < 1e-6, "the frame is iron")
	lo, hi, _ := app.node_bounds(&s, id)
	testing.expectf(t, abs(lo.y) < 1e-4 && abs(hi.y - 4.25) < 1e-4 && abs((lo.x + hi.x) / 2 - 10) < 1e-4, "it stands on the ground under the view: %v %v", lo, hi)
	testing.expect(t, linalg.length(scene.node_world_xform(&s, tower).position - {11, 2.25, 0}) < 1e-4, "a part has its own middle")

	// Joined where the light is the same: the edge between wall and roof stays sharp.
	testing.expect(t, len(block_mesh.positions) == 8, "a box has eight points")
	testing.expectf(t, len(tower_mesh.positions) == 1 + 16 + 16 + 16 + 16, "the sharp edge keeps two rows, and the tip a point for each way it looks, got %d", len(tower_mesh.positions))
	round := 0
	for f in tower_mesh.faces do if f.smooth do round += 1
	testing.expect(t, round == 3 * 16 && len(tower_mesh.faces) == 4 * 16, "round stays round and flat flat")

	// One undo step, and back.
	was := strings.clone(seen(&s), context.temp_allocator)
	scene.undo(&s, &h)
	visible := 0
	for n in s.nodes do if !n.hidden do visible += 1
	testing.expect(t, visible == 2 && h.at == 0, "one step takes it away")
	scene.redo(&s, &h)
	testing.expect(t, seen(&s) == was, "and brings it back whole")
}

// Two points at one place are all a mesh has to keep an edge sharp between two round faces. Joining these 8 would make the
// edge round, and the picture another than the file's. They are harmless, and no others stay double.
@(test)
a_sharp_edge_between_round_faces_keeps_its_points :: proc(t: ^testing.T) {
	path := fmt.tprintf("%s/housing.glb", test_temp_path(t))
	write_model(t, path, {{"casing", soup_casing(), 0, {}}, {"lid", soup_box({2, 0.1, 2}), 1, {0, 1.05, 0}}})
	s: scene.Scene
	defer scene.destroy(&s)
	id, message := app.import_model(&s, nil, path)
	if !testing.expect(t, id != 0, message) do return
	_, casing := thing(&s, "casing")
	_, lid := thing(&s, "lid")
	doubled, none := scene.mesh_check(casing), scene.mesh_check(lid)
	testing.expectf(t, len(doubled[.Doubled]) == 8 && len(casing.positions) == 4 * 2 * 4, "the 8 on the sharp lines stay, got %d of %d points", len(doubled[.Doubled]), len(casing.positions))
	testing.expect(t, len(none[.Doubled]) == 0, "a flat box has none")
}

@(test)
a_model_in_parts_is_the_same_after_saving :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	for one_node in ([2]bool{false, true}) {
		path := fmt.tprintf("%s/engine%v.glb", dir, one_node)
		pieces := engine()
		write_model(t, path, pieces[:], one_node = one_node)
		s: scene.Scene
		defer scene.destroy(&s)
		s.camera.distance, s.camera.fov_y = 6, 1
		id, message := app.import_model(&s, nil, path)
		if !testing.expect(t, id != 0, message) do return
		file := fmt.tprintf("%s/scene%v.odinray", dir, one_node)
		testing.expect(t, meshio.save_scene_meshes(&s, file) && scenefile.save(file, &s), "it is saved")
		back: scene.Scene
		defer scene.destroy(&back)
		ok, why := scenefile.load(file, &back)
		defer delete(why)
		if !testing.expect(t, ok && why == "", why) do return
		testing.expectf(t, len(seen(&back)) == len(seen(&s)), "nothing is lost")
		count :: proc(s: ^scene.Scene) -> (points, looks: int) {
			used := make(map[scene.Material_ID]bool, context.temp_allocator)
			for &n in s.nodes do if ref, is_mesh := scene.mesh_of(&n); is_mesh {
				points += len(scene.find_mesh(s, ref).positions)
				for l in scene.node_looks(s, &n) do used[l] = true
			}
			return points, len(used)
		}
		p0, l0 := count(&s)
		p1, l1 := count(&back)
		testing.expectf(t, p0 == p1 && l0 == 3 && l1 == 3, "%d points and %d looks, then %d and %d", p0, l0, p1, l1)
		again, read, _ := meshio.load_mesh(path)
		defer scene.mesh_destroy(&again)
		testing.expect(t, read && len(again.positions) == len(pieces[0].soup.points) * 2 + len(pieces[1].soup.points) + len(pieces[2].soup.points) && len(again.group_look) == 0, "the file read for a scene is as it always was")
	}
}

@(test)
a_model_that_must_stay_one_stays_one :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	pieces := engine()
	for extra, i in ([2]string{`,"animations":[{"channels":[],"samplers":[]}]`, `,"extras":{"odinray_model":{}}`}) {
		path := fmt.tprintf("%s/one%d.glb", dir, i)
		write_model(t, path, pieces[:], extra)
		s: scene.Scene
		defer scene.destroy(&s)
		id, message := app.import_model(&s, nil, path)
		if !testing.expect(t, id != 0 && len(s.nodes) == 1, message) do continue
		n, m := thing(&s, fmt.tprintf("one%d", i))
		testing.expectf(t, len(scene.node_looks(&s, n)) == 3, "it has its looks, got %d", len(scene.node_looks(&s, n)))
		testing.expect(t, len(m.positions) == 2 * len(pieces[0].soup.points) + len(pieces[1].soup.points) + len(pieces[2].soup.points), "its points are as they were")
	}
	many := make([]Piece, 201, context.temp_allocator)
	box := soup_box({1, 1, 1})
	for &p, i in many do p = {fmt.tprintf("p%d", i), box, i % 3, {f32(i), 0, 0}}
	path := fmt.tprintf("%s/many.glb", dir)
	write_model(t, path, many)
	s: scene.Scene
	defer scene.destroy(&s)
	id, message := app.import_model(&s, nil, path)
	testing.expect(t, id != 0 && len(s.nodes) == 1 && strings.contains(message, "201 parts"), message)
	write_model(t, path, many[:200])
	r: scene.Scene
	defer scene.destroy(&r)
	id, message = app.import_model(&r, nil, path)
	testing.expect(t, id != 0 && len(r.nodes) == 201 && message == "", message)
}

@(test)
a_group_is_checked_and_exported_as_one_model :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	path := fmt.tprintf("%s/engine.glb", dir)
	pieces := engine()
	write_model(t, path, pieces[:])
	s: scene.Scene
	defer scene.destroy(&s)
	id, message := app.import_model(&s, nil, path)
	if !testing.expect(t, id != 0, message) do return
	h: scene.History
	defer scene.history_destroy(&h)
	sc := app.Script{s = &s, h = &h, w = 640, h_px = 360}
	defer app.script_destroy(&sc)
	ok: bool
	message, ok = app.script_run(&sc, "script", fmt.tprintf("game boxer\nturn engine 90\nmove engine 5 0 0\ncheck engine\nexport engine %s/out.md3\nexport engine %s/out.glb\n", dir, dir))
	if !testing.expect(t, ok, message) do return
	said := strings.to_string(sc.out)
	testing.expectf(t, sc.faults == 0 && strings.contains(said, "block:") && strings.contains(said, "tower:") && strings.contains(said, "block 2:"), "each part is checked: %s", said)
	message, ok = app.script_write(&sc)
	testing.expect(t, ok, message)
	back: scene.Scene
	defer scene.destroy(&back)
	id, message = app.import_model(&back, nil, fmt.tprintf("%s/out.glb", dir))
	if !testing.expect(t, id != 0 && len(back.nodes) == 1, message) do return
	n := &back.nodes[0]
	looks := scene.node_looks(&back, n)
	testing.expectf(t, len(looks) == 3, "one model in three looks, got %d", len(looks))
	_, m := thing(&back, "out")
	lo, hi := scene.mesh_bounds(m^)
	testing.expectf(t, linalg.length(hi - lo - {4, 4.25, 2}) < 1e-4, "its size is the group's own: %v", hi - lo)
	md3, read, why := meshio.load_mesh(fmt.tprintf("%s/out.md3", dir))
	defer scene.mesh_destroy(&md3)
	testing.expectf(t, read && len(md3.groups) >= 3, "the MD3 has its parts: %s %v", why, md3.groups)

	// What is wrong with one part stops it, by its name.
	message, ok = app.script_run(&sc, "script", fmt.tprintf("pick frame faces facing 1 0 0\ndelete\nexport engine %s/out.md3\n", dir))
	testing.expect(t, !ok && strings.contains(message, "frame has"), message)
}
