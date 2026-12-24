// SPDX-License-Identifier: GPL-2.0-or-later
// Models in exported levels: each closed, convex piece is a solid; what can't be one is named.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:games/unreal"
import "src:levels"
import "src:maths"
import "src:scene"
import "src:texture"

@(private = "file")
add_model_node :: proc(s: ^scene.Scene, name: string, m: scene.Mesh, at: scene.Vec3) -> scene.Node_ID {
	return scene.add_node(s, name, scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(s, m)}), at, 0)
}

// Is p inside one of the level's solids?
@(private = "file")
solid_at :: proc(l: ^levels.Level, p: scene.Vec3) -> bool {
	for &sol in l.solids {
		inside := true
		for f in sol.faces[:sol.face_count] do if linalg.dot(p - f.point, f.normal) > 1e-4 do inside = false
		if inside do return true
	}
	return false
}

@(test)
a_circle_of_pillars_is_twelve_solids :: proc(t: ^testing.T) {
	s: scene.Scene
	h: scene.History
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	pillar := scene.mesh_box({0.5, 3, 0.5})
	id := scene.add_mesh(&s, pillar)
	node := scene.add_node(&s, "Pillars", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 1.5, 0}, 0)
	testing.expect_value(t, scene.recipe_start(&s, &h, id, .Circle), "")
	values := scene.find_mesh(&s, id).recipe.values
	values[scene.CIRCLE_COPIES], values[scene.CIRCLE_RADIUS] = 12, 6
	testing.expect_value(t, scene.recipe_change(&s, &h, id, values), "")
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expect_value(t, len(l.solids), 12)
	testing.expect_value(t, l.skipped_message, "")
	for sol in l.solids do testing.expect_value(t, sol.face_count, 6)
	testing.expect(t, !solid_at(&l, {0, 1.5, 0}), "the middle is free")
	hits := 0
	for i in 0 ..< 360 {
		a := math.to_radians(f32(i))
		if solid_at(&l, {6 * math.cos(a), 1.5, 6 * math.sin(a)}) do hits += 1
	}
	testing.expectf(t, hits > 40 && hits < 90, "twelve pillars stand on the ring: %d of 360", hits)
	testing.expect(t, l.have_bounds && l.hi.y > 2.99 && l.lo.x < -5.9, "the level reaches round them")

	q1, q2, q3 := quake.build_map(&l, "x.wad"), quake2.build_map(&l), quake3.build_map(&l)
	defer delete(q1.text)
	defer delete(q2.text)
	defer delete(q3.text)
	for text, i in ([]string{q1.text, q2.text, q3.text}) {
		testing.expectf(t, strings.count(text, "mat0") == 72, "Quake game %d has the twelve pillars' six sides: %d", i, strings.count(text, "mat0"))
	}
	at := strings.index(q1.text, "\"classname\" \"func_detail\"")
	testing.expect(t, at > 0 && strings.count(q1.text[at:], "mat0") == 72, "as detail in Quake")
	testing.expect(t, strings.count(q2.text, " 134217728 0 0\n") == 72 && strings.count(q3.text, " 134217728 0 0\n") == 72, "and in Quake II and III")
	t3d := unreal.write_t3d(&l, .UT99, "")
	defer delete(t3d)
	testing.expectf(t, strings.count(t3d, "CsgOper=CSG_Add") == 12, "and the .t3d: %d", strings.count(t3d, "CsgOper=CSG_Add"))

	scene.find_node(&s, node).game_surface = .Left_Out
	without := levels.describe_scene(&s)
	defer levels.destroy_level(&without)
	testing.expect(t, len(without.solids) == 0 && without.skipped_message == "", "left out when asked, without a word")
}

@(test)
models_turned_mirrored_and_side_by_side_are_solids :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	// two boxes sharing a whole side, as a wall of blocks does
	two := scene.mesh_box({1, 1, 1})
	n := u32(len(two.positions))
	for i in 0 ..< n do append(&two.positions, two.positions[i] + {1, 0, 0})
	for f in two.faces[:6] {
		first := u32(len(two.corners))
		for c in f.first ..< f.first + f.count {
			corner := two.corners[c]
			corner.vertex += n
			append(&two.corners, corner)
		}
		append(&two.faces, scene.Mesh_Face{first, f.count, f.group, false})
	}
	id := add_model_node(&s, "Blocks", two, {0, 2, 0})
	node := scene.find_node(&s, id)
	node.xform.rotation = linalg.quaternion_angle_axis_f32(0.7, {0, 1, 0})
	node.xform.scale = {-2, 1, 0.5}
	// a box whose sides share no points, as many files store it
	loose := scene.mesh_box({1, 1, 1})
	points := make([dynamic]scene.Vec3)
	for &c in loose.corners {
		append(&points, loose.positions[c.vertex])
		c.vertex = u32(len(points) - 1)
	}
	delete(loose.positions)
	loose.positions = points
	add_model_node(&s, "Loose", loose, {5, 1, 0})
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expect_value(t, l.skipped_message, "")
	testing.expect_value(t, len(l.solids), 3)
	testing.expect(t, solid_at(&l, {0, 2, 0}) && solid_at(&l, {5, 1, 0}), "where they stand")
	testing.expect(t, !solid_at(&l, {0, 2.6, 0}) && !solid_at(&l, {5.6, 1, 0}), "and not beside")
}

@(test)
a_model_that_cant_be_solid_is_named :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	holed := scene.mesh_box({1, 1, 1})
	pop(&holed.faces)
	add_model_node(&s, "Crate", holed, {0, 1, 0})
	flag: scene.Mesh
	append(&flag.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{1, 1, 0})
	append(&flag.groups, strings.clone("part"))
	_ = scene.mesh_add_face(&flag, {0, 1, 2}, nil, 0)
	add_model_node(&s, "Flag", flag, {3, 1, 0})
	inside := scene.mesh_box({4, 4, 4})
	for f in inside.faces do for k in 0 ..< f.count / 2 {
		a, b := &inside.corners[f.first + k], &inside.corners[f.first + f.count - 1 - k]
		a^, b^ = b^, a^
	}
	add_model_node(&s, "Room", inside, {6, 1, 0})
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expect_value(t, len(l.solids), 0)
	for part in ([]string{"models left out: ", "Crate (it isn't closed: 4 open edges)", "Flag (it isn't closed: 3 open edges)", "Room (its faces look inwards)"}) {
		testing.expectf(t, strings.contains(l.skipped_message, part), "%q is in %q", part, l.skipped_message)
	}
}

@(test)
models_that_bend_inwards_are_cut_into_solids :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	// a cross-shaped floor plan, two units high: one face of twelve corners below and above
	OUTLINE :: [12][2]f32{{1, -3}, {1, -1}, {3, -1}, {3, 1}, {1, 1}, {1, 3}, {-1, 3}, {-1, 1}, {-3, 1}, {-3, -1}, {-1, -1}, {-1, -3}}
	cross: scene.Mesh
	append(&cross.groups, strings.clone("part"))
	bottom, top: [12]u32
	for p, i in OUTLINE {
		append(&cross.positions, scene.Vec3{p.x, 0, p.y}, scene.Vec3{p.x, 2, p.y})
		bottom[i], top[11 - i] = u32(i * 2), u32(i * 2 + 1)
	}
	_ = scene.mesh_add_face(&cross, bottom[:], nil, 0)
	_ = scene.mesh_add_face(&cross, top[:], nil, 0)
	for i in 0 ..< u32(12) {
		n := (i + 1) % 12
		_ = scene.mesh_add_face(&cross, {i * 2, i * 2 + 1, n * 2 + 1, n * 2}, nil, 0)
	}
	id := add_model_node(&s, "Cross", cross, {0, 0, 0})
	for mirror in ([]f32{1, -1}) {
		scene.find_node(&s, id).xform.scale = {mirror, 1, 1}
		l := levels.describe_scene(&s)
		defer levels.destroy_level(&l)
		testing.expect_value(t, l.skipped_message, "")
		testing.expectf(t, abs(l.spawns[0].position.y - 2.75) < 1e-3, "the start, inside it, goes on top: %v", l.spawns[0].position)
		testing.expectf(t, len(l.solids) >= 3 && len(l.solids) <= 5, "a cross is a few boxes: %d", len(l.solids))
		for x in -3 ..= 3 do for z in -3 ..= 3 {
			p := scene.Vec3{f32(x) + 0.1, 1, f32(z) + 0.1}
			want := (abs(p.x) < 1 && abs(p.z) < 3) || (abs(p.z) < 1 && abs(p.x) < 3)
			testing.expectf(t, solid_at(&l, p) == want, "solid at %v: %v", p, want)
		}
	}

	dented := scene.mesh_box({1, 1, 1})
	for &p in dented.positions do if p.x > 0 && p.y > 0 && p.z > 0 do p = {0.1, 0.1, 0.1}
	scene.find_node(&s, id).hidden = true
	add_model_node(&s, "Dent", dented, {6, 1, 0})
	l := levels.describe_scene(&s)
	defer levels.destroy_level(&l)
	testing.expect(t, l.models_left_out == "" && len(l.solids) > 1, "a dented box too")
	testing.expect(t, solid_at(&l, {5.7, 0.7, -0.3}) && !solid_at(&l, {6.3, 1.3, 0.3}), "with its dent free")
}

// A model kept whole (Quake III, UT2004) has its material's pattern laid as a wall beside it has; a
// part with a picture of its own keeps that picture's places.
@(test)
a_models_pattern_lies_as_on_walls :: proc(t: ^testing.T) {
	for skinned in ([]bool{false, true}) {
		s: scene.Scene
		defer scene.destroy(&s)
		scene.add_material(&s, {color = {1, 1, 0}, roughness = 1, pattern = {kind = .Checker, color_b = {0, 0, 1}, scale = 0.3}})
		scene.add_node(&s, "Block", scene.Shape(scene.Box{size = {1, 2, 3}}), {5, 1, 0}, 0)
		open := scene.mesh_box({1, 2, 3})
		for f, i in open.faces do if scene.mesh_face_normal(open, i).y < -0.5 {
			_ = f
			ordered_remove(&open.faces, i)
			break
		}
		for &c, i in open.corners do c.uv = {f32(i % 7) / 7, 0.25}
		if skinned {
			clear(&open.group_images)
			skin := strings.concatenate({test_temp_path(t), "/skin.png"}, context.temp_allocator)
			testing.expect(t, app.save_png(skin, {0xFF0000, 0xFF00, 0xFF, 0xFFFFFF}, 2, 2), "a picture")
			append(&open.group_images, strings.clone(skin))
		}
		add_model_node(&s, "Open", open, {0.3, 1.1, 0.2})
		l := levels.describe_scene(&s)
		defer levels.destroy_level(&l)
		testing.expect_value(t, len(l.props), 1)

		// Quake III: its compiler lays a 64 texel picture along the world's axes, moved by half of it
		files, _, _ := quake3.q3_props(&l)
		if !testing.expect_value(t, len(files), 1) do return
		m, ok, _ := quake.read_md3(files[0].bytes)
		defer scene.mesh_destroy(&m)
		testing.expect(t, ok && len(m.faces) == 10, "the MD3 reads")
		for f, i in m.faces {
			n := quake.to_quake_dir(scene.mesh_face_normal(m, i))
			across, down := [3]f32{1, 0, 0}, [3]f32{0, 0, -1}
			if abs(n.z) > 0.9 do down = {0, -1, 0}
			else if abs(n.x) > 0.9 do across = {0, 1, 0}
			for c in m.corners[f.first:][:f.count] {
				if skinned {
					testing.expect(t, abs(c.uv.y - 0.25) < 1e-5, "its own places")
					continue
				}
				at := quake.to_quake(m.positions[c.vertex] / quake.Q1_SCALE + l.props[0].middle)
				want := [2]f32{linalg.dot(at, across) / 0.3 + 32, linalg.dot(at, down) / 0.3 + 32} / 64
				testing.expectf(t, linalg.length(c.uv - want) < 0.02, "Quake III: %v, a wall has %v", c.uv, want)
			}
		}

		// UT2004: as the faces of the block, a brush
		data, _ := unreal.write_ut2(&l, "DM-Test")
		p, read, message := unreal.read_package(data)
		defer unreal.destroy_package(&p)
		defer delete(message)
		if !testing.expect(t, read, "the map reads") do return
		block: []unreal.Poly
		for b in unreal.read_brushes(&p) do if b.name == "Brush2" do block = b.polys
		mesh, mok := unreal.read_static_mesh(&p, unreal.find_export(&p, "StaticMesh", "OdinMesh0"))
		testing.expect(t, mok && len(block) == 6 && len(mesh.indices) == 30, "the block and the mesh")
		for k := 0; k + 3 <= len(mesh.indices); k += 3 {
			a := int(mesh.indices[k])
			if skinned {
				testing.expect(t, abs(mesh.uvs[a].y - 0.25) < 1e-5, "its own places")
				continue
			}
			found := false
			for po in block do if linalg.dot(po.normal, mesh.normals[a]) > 0.99 {
				found = true
				at := mesh.positions[a] + unreal.to_unreal(l.props[0].middle, .UT2004) - po.base
				start := mesh.uvs[a] - {linalg.dot(at, po.texture_u), linalg.dot(at, po.texture_v)} / 64
				testing.expectf(t, linalg.length(start - linalg.round(start)) < 2e-3, "UT2004: they start together, whole tiles apart: %v", start)
				for j in 1 ..< 3 {
					b := int(mesh.indices[k + j])
					way := mesh.positions[b] - mesh.positions[a]
					want := [2]f32{linalg.dot(way, po.texture_u), linalg.dot(way, po.texture_v)} / 64
					testing.expectf(t, linalg.length(mesh.uvs[b] - mesh.uvs[a] - want) < 1e-3, "UT2004: %v, a wall has %v", mesh.uvs[b] - mesh.uvs[a], want)
				}
			}
			testing.expect(t, found, "a face of the block looks the same way")
		}
	}
}

// Walls side by side in an Unreal level carry their pattern on from one to the next: it lies from the
// world's middle, also a texture of the game's own, whatever its size, in the map and in the .t3d.
@(test)
unreal_walls_side_by_side_match :: proc(t: ^testing.T) {
	block :: proc(l: ^levels.Level, lo, hi: scene.Vec3, material: int) {
		s := levels.Solid{face_count = 6, material = material}
		for k in 0 ..< 6 {
			n: scene.Vec3
			n[k / 2] = 1 if k % 2 == 0 else -1
			s.faces[k] = {normal = n, point = hi if k % 2 == 0 else lo}
		}
		append(&l.solids, s)
	}
	fraction :: proc(v: [2]f32) -> f32 { return linalg.length(v - linalg.round(v)) }
	for game in ([]quake.Item_Game{.UT99, .UT2004}) do for own in ([]bool{false, true}) {
		l: levels.Level
		defer levels.destroy_level(&l)
		m := levels.Material{color = {1, 1, 0}, pattern = {kind = .Checker, color_b = {0, 0, 1}, scale = 0.3}}
		if own do m = {color = {1, 1, 0}, own = {"Walls.Brick", {128, 32}, 0.7}}
		size := [2]f32{128, 32} if own else {64, 64}
		tile := f32(1.4 if own else 0.6)
		append(&l.materials, m)
		block(&l, {0.2, 0.1, 0}, {1.3, 2, 0.5}, 0)
		block(&l, {1.3, 0.1, 0}, {3.1, 1.7, 0.5}, 0)
		l.lo, l.hi, l.have_bounds = {0, 0, 0}, {4, 3, 2}, true

		data: []u8
		if game == .UT99 do data = unreal.write_unr(&l, "DM-Test")
		else do data, _ = unreal.write_ut2(&l, "DM-Test")
		p, read, message := unreal.read_package(data)
		defer unreal.destroy_package(&p)
		defer delete(message)
		if !testing.expect(t, read, "the map reads") do return
		edge := unreal.to_unreal({1.3, 1, 0.5}, game)
		front := unreal.to_unreal_dir({0, 0, 1})
		want := [2]f32{1.3 / tile, -1 / tile} + 0.5
		walls := 0
		for b in unreal.read_brushes(&p) do if b.name == "Brush2" || b.name == "Brush3" do for po in b.polys {
			on := linalg.dot(scene.Vec3(po.vertices[0] - po.base), scene.Vec3(po.normal))
			testing.expectf(t, abs(on) < 0.01, "the start is a point of the face: %v off", on)
			if linalg.dot(scene.Vec3(po.normal), front) < 0.99 do continue
			walls += 1
			d := scene.Vec3(edge) - scene.Vec3(po.base)
			at := [2]f32{linalg.dot(d, scene.Vec3(po.texture_u)), linalg.dot(d, scene.Vec3(po.texture_v))} / size
			testing.expectf(t, fraction(at - want) < 2e-3, "%v %s: %v at the shared edge, wanted %v", game, b.name, at, want)
		}
		testing.expect_value(t, walls, 2)

		// the compiled level's own surfaces, which the game draws
		world, _ := unreal.read_model(&p, unreal.find_export(&p, "Model", "Model0"))
		drawn := 0
		for s in world.surfs {
			base, n := scene.Vec3(world.points[s.base]), scene.Vec3(world.vectors[s.normal])
			d := scene.Vec3(edge) - base
			if linalg.dot(n, front) < 0.99 || abs(linalg.dot(d, n)) > 0.01 do continue
			drawn += 1
			at := [2]f32{linalg.dot(d, scene.Vec3(world.vectors[s.texture_u])), linalg.dot(d, scene.Vec3(world.vectors[s.texture_v]))} / size
			testing.expectf(t, fraction(at - want) < 2e-3, "%v drawn: %v at the shared edge, wanted %v", game, at, want)
		}
		testing.expect_value(t, drawn, 2)

		// the .t3d, read back: its places count in tiles of 64 texels
		text := unreal.write_t3d(&l, game, "test")
		defer delete(text)
		imp, summary, ok, why := unreal.read_t3d_level(text, game)
		defer levels.destroy_imported_level(&imp)
		defer delete(summary)
		defer delete(why)
		testing.expectf(t, ok, "%s", why)
		corners := 0
		for model in imp.models do for f in model.faces {
			flat := true
			for c in model.corners[f.first:][:f.count] do if abs(model.positions[c.vertex].z - 0.5) > 1e-3 do flat = false
			if !flat do continue
			for c in model.corners[f.first:][:f.count] {
				q := model.positions[c.vertex]
				if abs(q.x - 1.3) > 1e-3 do continue
				corners += 1
				at := c.uv * 64 / size
				testing.expectf(t, fraction(at - [2]f32{q.x / tile, -q.y / tile} - 0.5) < 3e-3, "%v .t3d: %v at %v", game, at, q)
			}
		}
		testing.expect_value(t, corners, 4)
	}
}

// A model kept whole shows its own pictures: each is a material of the level once, on the parts that have
// it, tinted by the model's colour, and the right way up. One that can't be read is named and its part has the material.
@(test)
a_model_kept_whole_has_its_pictures :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)   // other tests empty the picture cache
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	good := strings.concatenate({test_temp_path(t), "/good.png"}, context.temp_allocator)
	pixels := make([]u32, 64 * 64, context.temp_allocator)
	QUARTERS := [4]u32{0xFF4020, 0x20FF40, 0x4020FF, 0xFFFFFF}
	for &c, i in pixels do c = QUARTERS[i / 64 / 32 * 2 + i % 64 / 32]
	testing.expect(t, app.save_png(good, pixels, 64, 64), "a picture with four different corners")
	TINT :: scene.Vec3{1, 0.5, 0.25}
	// a corner's place on the picture goes by where it is on the model: the left of it to the left, the top to the top
	place :: proc(p: scene.Vec3) -> [2]f32 { return {0.25 if p.x < 0 else 0.75, 0.25 if p.y > 0 else 0.75} }
	// what the renderer shows at a point of the model
	shown :: proc(path: string, p: scene.Vec3) -> [3]u8 {
		tex, _, _ := texture.texture_load(path)
		c := texture.sample(tex, place(p))
		return {u8(maths.to_srgb8(c.x * TINT.x)), u8(maths.to_srgb8(c.y * TINT.y)), u8(maths.to_srgb8(c.z * TINT.z))}
	}
	check :: proc(t: ^testing.T, game: string, rgba: []u8, w, h: int, uv: [2]f32, want: [3]u8) {
		at := (int(uv.y * f32(h)) * w + int(uv.x * f32(w))) * 4
		for k in 0 ..< 3 do testing.expectf(t, abs(int(rgba[at + k]) - int(want[k])) <= 9, "%s: at %v the texture is %v, the render %v", game, uv, rgba[at:][:3], want)
	}
	s: scene.Scene
	defer scene.destroy(&s)
	scene.add_material(&s, {color = TINT, roughness = 1})
	for k in 0 ..< 2 {
		open := scene.mesh_box({1, 2, 3})
		ordered_remove(&open.faces, 2)
		clear(&open.group_images)
		append(&open.group_images, strings.clone(good), strings.clone("nowhere/gone.png"), strings.clone(good), strings.clone(""))
		for name in ([]string{"b", "c", "d"}) do append(&open.groups, strings.clone(name))
		for &f, i in open.faces do f.group = u16(i % 4)   // five faces: two and one of the picture, one lost, one plain
		for &c in open.corners do c.uv = place(open.positions[c.vertex])
		add_model_node(&s, "Open", open, {f32(k) * 4, 1, 0})
	}
	for game in ([]string{"q3", "ut2004"}) {
		l := levels.describe_scene(&s)
		defer levels.destroy_level(&l)
		testing.expect_value(t, len(l.props), 2)
		testing.expect_value(t, len(l.materials), 1)   // games that leave the models out get no pictures of them
		if game == "q3" {
			files, _, left := quake3.q3_props(&l)
			testing.expect(t, len(files) == 2 && len(left) == 0, "both models")
			levels.name_models_left_out(&l, left)
			tga := quake3.build_material_tga(l.materials[1])
			defer delete(tga)
			path := strings.concatenate({test_temp_path(t), "/mat1.tga"}, context.temp_allocator)
			testing.expect(t, os.write_entire_file(path, tga) == nil, "the texture")
			tex, tok, _ := texture.texture_load(path)
			if !testing.expect(t, tok, "it reads") do return
			for file in files {
				m, ok, _ := quake.read_md3(file.bytes)
				defer scene.mesh_destroy(&m)
				if !testing.expect(t, ok && len(m.group_images) == 2, "a part for the material and one for the picture") do return
				testing.expect(t, m.group_images[0] != m.group_images[1], "two shaders")
				counts: [2]int
				for f in m.faces do counts[f.group] += 1
				testing.expectf(t, counts == {4, 6}, "two sides have the material and three the picture: %v", counts)
				for f in m.faces do if f.group == 1 do for c in m.corners[f.first:][:f.count] {
					testing.expect(t, linalg.length(c.uv - place(m.positions[c.vertex])) < 1e-5, "in its own places")
					check(t, game, tex.pixels, tex.width, tex.height, c.uv, shown(good, m.positions[c.vertex]))
				}
			}
		} else {
			data, done := unreal.write_ut2(&l, "DM-Test")
			p, read, message := unreal.read_package(data)
			defer unreal.destroy_package(&p)
			defer delete(message)
			if !testing.expect(t, done && read, "the map reads") do return
			first: int
			for name in ([]string{"OdinMesh0", "OdinMesh1"}) {
				mesh, ok := unreal.read_static_mesh(&p, unreal.find_export(&p, "StaticMesh", name))
				if !testing.expect(t, ok && len(mesh.sections) == 2 && len(mesh.indices) == 30, "two sections") do return
				a, b := mesh.sections[0], mesh.sections[1]
				testing.expectf(t, a.first_index == 0 && a.triangles == 4 && b.first_index == 12 && b.triangles == 6, "one after the other: %v", mesh.sections)
				testing.expect(t, a.material != b.material && unreal.ref_name(&p, b.material) == "odinray_dm_test_m1", "each with its texture")
				if first == 0 do first = b.material
				testing.expect(t, b.material == first, "the same for both models")
				pic, pok := unreal.read_texture(&p, unreal.export_of(&p, b.material))
				if !testing.expect(t, pok, "the texture reads") do return
				for i in mesh.indices[b.first_index:][:b.triangles * 3] {
					at := unreal.from_unreal(mesh.positions[i], .UT2004)
					testing.expect(t, linalg.length(mesh.uvs[i] - place(at)) < 1e-5, "in its own places")
					check(t, game, pic.rgba, pic.w, pic.h, mesh.uvs[i], shown(good, at))
				}
			}
		}
		testing.expect_value(t, len(l.materials), 2)
		testing.expectf(t, strings.count(l.skipped_message, "gone.png") == 1, "the lost one is named once: %s", l.skipped_message)
	}
}

// A triangle of a model in the scene, with its corners' places on the picture.
@(private = "file")
Side :: struct { points: [3]scene.Vec3, places: [3][2]f32, normal: scene.Vec3, pictured: bool }

// Closed models with a picture: turned and mirrored, with sides no flat laying fits, and one that is cut.
@(private = "file")
pictured_models :: proc(t: ^testing.T, s: ^scene.Scene) -> []Side {
	good := strings.concatenate({test_temp_path(t), "/wall.png"}, context.temp_allocator)
	testing.expect(t, app.save_png(good, {0xFF4020, 0x20FF40, 0x4020FF, 0xFFFFFF}, 2, 2), "a picture")
	sides := make([dynamic]Side, context.temp_allocator)
	scene.add_material(s, {color = {1, 0.5, 0.25}, roughness = 1})

	// plain box, box with spoilt sides, and an L that is cut into parts
	for kind in 0 ..< 3 {
		m: scene.Mesh
		if kind < 2 {
			m = scene.mesh_box({1, 2, 3})
		} else {
			L := [6][2]f32{{0, 0}, {3, 0}, {3, 1}, {1, 1}, {1, 2}, {0, 2}}
			append(&m.groups, strings.clone("l"))
			for z in ([]f32{0, 1}) do for p in L do append(&m.positions, scene.Vec3{p.x, p.y, z})
			scene.mesh_add_face(&m, {6, 7, 8, 9, 10, 11})
			scene.mesh_add_face(&m, {5, 4, 3, 2, 1, 0})
			for k in u32(0) ..< 6 do scene.mesh_add_face(&m, {k, (k + 1) % 6, (k + 1) % 6 + 6, k + 6})
		}
		clear(&m.group_images)
		append(&m.group_images, strings.clone(good), strings.clone("nowhere/gone.png"))
		append(&m.groups, strings.clone("lost"))
		plain := make(map[int]bool, context.temp_allocator)
		if kind == 1 {
			// one side as two triangles whose pictures don't run on, one with no area on the picture, one lost
			f := m.faces[0]
			ids := [4]u32{m.corners[f.first].vertex, m.corners[f.first + 1].vertex, m.corners[f.first + 2].vertex, m.corners[f.first + 3].vertex}
			m.faces[0].count = 3
			scene.mesh_add_face(&m, {ids[0], ids[2], ids[3]})
			m.faces[2].group = 1
			for i in ([]int{0, 1, 2, len(m.faces) - 1}) do plain[i] = true
		}
		for f, i in m.faces {
			a, n := m.positions[m.corners[f.first].vertex], scene.mesh_face_normal(m, i)
			across := linalg.normalize(m.positions[m.corners[f.first + 1].vertex] - a)
			down := linalg.cross(n, across)
			turn := f32(i) * 0.7 + 0.3
			for &c in m.corners[f.first:][:f.count] {
				d := m.positions[c.vertex] - a
				x, y := linalg.dot(d, across) * 0.4, linalg.dot(d, down) * 0.9
				c.uv = {x * math.cos(turn) - y * math.sin(turn) + 0.2 + f32(i) * 0.31, x * math.sin(turn) + y * math.cos(turn) - 1.6}
				if kind == 1 && i == 1 do c.uv = {c.uv.x, 0.5}
			}
		}
		id := add_model_node(s, "Model", m, {f32(kind) * 6 - 6, 3, 0.5})
		n := scene.find_node(s, id)
		n.xform.rotation = linalg.quaternion_from_euler_angles_f32(0.3, 0.8, -0.2, .XYZ)
		n.xform.scale = {-1.5, 0.8, 1} if kind != 1 else {1, 1, 1}
		for f, i in m.faces {
			tris := make([]u32, int(f.count - 2) * 3, context.temp_allocator)
			for k in 0 ..< scene.mesh_face_triangles(m, m.positions[:], f, tris) {
				side := Side{pictured = i not_in plain}
				for j in 0 ..< 3 {
					c := m.corners[tris[k * 3 + j]]
					side.points[j] = n.xform.position + linalg.quaternion_mul_vector3(n.xform.rotation, m.positions[c.vertex] * n.xform.scale)
					side.places[j] = c.uv
				}
				side.normal = linalg.normalize(linalg.cross(side.points[1] - side.points[0], side.points[2] - side.points[0]))
				if n.xform.scale.x < 0 do side.normal = -side.normal
				append(&sides, side)
			}
		}
	}
	return sides[:]
}

// A piece of wall in the level, checked against the model's sides at their middles and near their corners.
@(private = "file")
Wall :: struct { points: []scene.Vec3, normal, base, u, v: scene.Vec3, start: [2]f32, pictured: bool }
@(private = "file")
check_wall :: proc(t: ^testing.T, sides: []Side, w: Wall, size: f32, what: string, seen: []bool) {
	for side, i in sides {
		if linalg.dot(side.normal, w.normal) < 0.9999 || abs(linalg.dot(side.points[0] - w.points[0], w.normal)) > 6e-3 do continue   // q3map2 rounds corners to 1/8 unit: 0.004 here
		for weights in ([]scene.Vec3{{1, 1, 1} / 3, {0.8, 0.1, 0.1}, {0.1, 0.8, 0.1}, {0.1, 0.1, 0.8}}) {
			q, want: scene.Vec3
			for k in 0 ..< 3 {
				q += side.points[k] * weights[k]
				want.xy += side.places[k] * weights[k]
			}
			left, right := false, false
			for p, k in w.points {
				next := w.points[(k + 1) % len(w.points)]
				turn := linalg.dot(linalg.cross(next - p, q - p), w.normal) / linalg.length(next - p)
				if turn > 1e-4 do left = true
				if turn < -1e-4 do right = true
			}
			if left && right do continue   // not on this piece
			if weights.x == weights.y && weights.y == weights.z do seen[i] = true
			testing.expectf(t, w.pictured == side.pictured, "%s: side %d has the picture: %v", what, i, w.pictured)
			if !w.pictured || !side.pictured do continue
			at := [2]f32{linalg.dot(q - w.base, w.u), linalg.dot(q - w.base, w.v)} / size + w.start
			off := at - want.xy
			testing.expectf(t, linalg.length(off - linalg.round(off)) < 6e-3, "%s: side %d has %v of the picture at %v, the model %v", what, i, at, q, want.xy)
		}
	}
}

// A model that becomes walls shows its own pictures in Unreal's games as it does in the render: on each side
// in the places its corners say, however it is turned, stretched, mirrored or cut into parts, in the
// brushes, the drawn world and the .t3d. A side no flat laying fits has the material, as do the games before.
@(test)
a_models_pictures_lie_on_its_walls :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	sides := pictured_models(t, &s)
	for game in ([]quake.Item_Game{.UT99, .UT2004}) {
		l := levels.describe_scene(&s)
		defer levels.destroy_level(&l)
		testing.expectf(t, len(l.props) == 0 && len(l.solids) > 3, "all are walls, one of them cut: %d", len(l.solids))
		testing.expect(t, len(l.materials) == 1 && !strings.contains(l.skipped_message, "gone.png"), "a game that can't lay them hears nothing of them")
		data: []u8
		if game == .UT99 {
			data = unreal.write_unr(&l, "DM-Test")
		} else {
			data, _ = unreal.write_ut2(&l, "DM-Test")
		}
		testing.expect_value(t, len(l.materials), 2)
		testing.expectf(t, strings.count(l.skipped_message, "gone.png") == 1, "%v: the lost one is named once: %s", game, l.skipped_message)
		size := f32(levels.tile_size(l.materials[1], unreal.UT99_TILES if game == .UT99 else unreal.UT2004_TILES).x)
		p, read, message := unreal.read_package(data)
		defer unreal.destroy_package(&p)
		defer delete(message)
		if !testing.expect(t, read, "the map reads") do return
		wall :: proc(points: [][3]f32, normal, base, u, v: [3]f32, pictured: bool, game: quake.Item_Game) -> Wall {
			w := Wall{points = make([]scene.Vec3, len(points), context.temp_allocator), normal = unreal.from_unreal_dir(normal), base = unreal.from_unreal(base, game), pictured = pictured}
			for q, i in points do w.points[i] = unreal.from_unreal(q, game)
			w.u, w.v = unreal.from_unreal_dir(u) * unreal.unreal_scale(game), unreal.from_unreal_dir(v) * unreal.unreal_scale(game)
			return w
		}
		PICTURE :: "odinray_dm_test_m1"

		seen := make([]bool, len(sides), context.temp_allocator)
		for b in unreal.read_brushes(&p) do if b.name != "Brush" && b.name != "Brush1" do for po in b.polys {
			check_wall(t, sides, wall(po.vertices, po.normal, po.base, po.texture_u, po.texture_v, unreal.ref_name(&p, po.texture) == PICTURE, game), size, fmt.tprintf("%v brush", game), seen)
		}
		for ok, i in seen do testing.expectf(t, ok, "%v: side %d is in a brush", game, i)

		clear_seen :: proc(seen: []bool) { for &x in seen do x = false }
		clear_seen(seen)
		world, _ := unreal.read_model(&p, unreal.find_export(&p, "Model", "Model0"))
		for n in world.nodes do if n.count > 2 {
			sf := world.surfs[n.surf]
			points := make([][3]f32, n.count, context.temp_allocator)
			for &q, i in points do q = world.points[world.verts[n.vert_pool + i]]
			check_wall(t, sides, wall(points, world.vectors[sf.normal], world.points[sf.base], world.vectors[sf.texture_u], world.vectors[sf.texture_v], unreal.ref_name(&p, sf.texture) == PICTURE, game), size, fmt.tprintf("%v drawn", game), seen)
		}
		for ok, i in seen do testing.expectf(t, ok, "%v: side %d is drawn", game, i)

		clear_seen(seen)
		text := unreal.write_t3d(&l, game, "odinray_dm_test")
		defer delete(text)
		points := make([dynamic][3]f32, context.temp_allocator)
		base, n, u, v: [3]f32
		pictured := false
		lines := text
		vector :: proc(line: string) -> (out: [3]f32) {
			for part, i in strings.split(strings.trim_space(line[strings.index_byte(line, ' '):]), ",", context.temp_allocator) do if i < 3 {
				out[i], _ = strconv.parse_f32(strings.trim_prefix(part, "+"))
			}
			return
		}
		for raw in strings.split_lines_iterator(&lines) {
			line := strings.trim_space(raw)
			switch {
			case strings.has_prefix(line, "Begin Polygon"):
				clear(&points)
				pictured = strings.contains(line, "m1")
			case strings.has_prefix(line, "Origin"):   base = vector(line)
			case strings.has_prefix(line, "Normal"):   n = vector(line)
			case strings.has_prefix(line, "TextureU"): u = vector(line)
			case strings.has_prefix(line, "TextureV"): v = vector(line)
			case strings.has_prefix(line, "Vertex"):   append(&points, vector(line))
			case strings.has_prefix(line, "End Polygon"):
				check_wall(t, sides, wall(points[:], n, base, u, v, pictured, game), size, fmt.tprintf("%v .t3d", game), seen)
			}
		}
		for ok, i in seen do testing.expectf(t, ok, "%v: side %d is in the .t3d", game, i)
	}
}

// The same in the Quake games, as their compilers read the .map: every side of the compiled level.
@(test)
a_models_pictures_lie_on_its_walls_in_quake :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	sides := pictured_models(t, &s)
	floor := scene.add_material(&s, {color = {1, 1, 0}, roughness = 1, pattern = {kind = .Checker, color_b = {0, 0, 1}, scale = 0.3}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {24, 0.5, 12}}), {0, -2, 0}, floor)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, -1, 5}, floor)
	root := test_temp_path(t)
	for game in ([]string{"q1", "q2", "q3"}) {
		l := levels.describe_scene(&s)
		defer levels.destroy_level(&l)
		dir := strings.concatenate({root, "/", game}, context.temp_allocator)
		_ = os.make_directory_all(dir)
		path := strings.concatenate({dir, "/skins.bsp"}, context.temp_allocator)
		ok: bool
		message: string
		switch game {
		case "q1":
			if quake.find_tool_bin("qbsp") != "" do ok, message = quake.export_level(&l, path)
			else do continue
		case "q2":
			if quake.find_tool_bin("qbsp") != "" do ok, message = quake2.export_level(&l, path)
			else do continue
		case "q3":
			if quake.find_q3map2_bin() != "" do ok, message = quake3.export_level(&l, path)
			else do continue
		}
		defer delete(message)
		testing.expectf(t, ok && strings.count(message, "gone.png") == 1, "%s: the lost one is named once: %s", game, message)
		if !ok do continue
		imp: levels.Imported_Level
		read: bool
		why: string
		switch game {
		case "q1": imp, read, why = quake.load_bsp_level(path)
		case "q2": imp, read, why = quake2.load_bsp_level(path)
		case "q3": imp, read, why = quake3.load_bsp_level(path)
		}
		defer levels.destroy_imported_level(&imp)
		defer delete(why)
		if !testing.expectf(t, read, "%s: %s", game, why) do continue
		seen := make([]bool, len(sides), context.temp_allocator)
		for model in imp.models do for f in model.faces {
			corners := model.corners[f.first:][:f.count]
			w := Wall{points = make([]scene.Vec3, f.count, context.temp_allocator), pictured = strings.has_suffix(imp.textures[f.texture].name, "mat2")}
			places := make([][2]f32, f.count, context.temp_allocator)
			for c, i in corners {
				w.points[i] = model.positions[c.vertex]
				places[i] = c.uv
			}
			best, area := 1, f32(0)
			for i in 1 ..< len(w.points) - 1 {
				if size := linalg.length(linalg.cross(w.points[i] - w.points[0], w.points[i + 1] - w.points[0])); size > area do best, area = i, size
			}
			e1, e2 := w.points[best] - w.points[0], w.points[best + 1] - w.points[0]
			n := linalg.cross(e1, e2)
			w.normal = linalg.normalize(n)
			// the axes the face's own corners say, from its first corner
			d1, d2 := linalg.cross(e2, n) / linalg.dot(n, n), linalg.cross(n, e1) / linalg.dot(n, n)
			s1, s2 := places[best] - places[0], places[best + 1] - places[0]
			w.u, w.v, w.base, w.start = d1 * s1.x + d2 * s2.x, d1 * s1.y + d2 * s2.y, w.points[0], places[0]
			check_wall(t, sides, w, 1, game, seen)
		}
		for ok, i in seen do testing.expectf(t, ok, "%s: side %d is in the level", game, i)
	}
}

// The Level drawer's Pattern per shape: each shape's pattern has a tile's middle at the shape's own middle, in
// every game's level, on walls, on what is left of a floor's plane and on a model kept whole. Without it, at the scene's.
@(test)
patterns_start_at_each_shape_when_asked :: proc(t: ^testing.T) {
	SCALE :: f32(0.35)
	middles := [4]scene.Vec3{{0.13, 1.21, -0.37}, {2.29, 1.4, -0.11}, {-2.33, 1.17, 0.19}, {0.41, -0.09, 0.53}}   // two boxes, an open one, a plane
	for shape in ([]bool{false, true}) {
		s: scene.Scene
		defer scene.destroy(&s)
		s.level.shape_patterns = shape
		mat := scene.add_material(&s, {color = {1, 1, 0}, roughness = 1, pattern = {kind = .Checker, color_b = {0, 0, 1}, scale = SCALE}})
		for at in middles[:2] do scene.add_node(&s, "Block", scene.Shape(scene.Box{size = {1.1, 0.9, 0.7}}), at, mat)
		open := scene.mesh_box({1, 1, 1})
		ordered_remove(&open.faces, 0)
		_ = add_model_node(&s, "Open", open, middles[2])
		scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), middles[3], mat)
		l := levels.describe_scene(&s)
		defer levels.destroy_level(&l)
		for way in ([]string{"q1", "q2", "q3", "q3 in Valve's form", ".unr", ".ut2", "UT99 .t3d", "UT2004 .t3d"}) {
			imp: levels.Imported_Level
			ok: bool
			summary, why: string
			switch way {
			case ".unr", ".ut2":
				data: []u8
				if way == ".unr" do data = unreal.write_unr(&l, "DM-Test")
				else do data, _ = unreal.write_ut2(&l, "DM-Test")
				imp, ok, why = unreal.read_map_level(data)
			case "UT99 .t3d", "UT2004 .t3d":
				game := quake.Item_Game.UT99 if way == "UT99 .t3d" else .UT2004
				text := unreal.write_t3d(&l, game, "test")
				defer delete(text)
				imp, summary, ok, why = unreal.read_t3d_level(text, game)
			case:
				made: quake.Map_Result
				switch way {
				case "q1": made = quake.build_map(&l, "")
				case "q2": made = quake2.build_map(&l)
				case "q3": made = quake3.build_map(&l)
				case:
					form := quake3.q3_map_format()
					form.valve = true
					made = quake.build_map_with_format(&l, form)
				}
				defer delete(made.text)
				imp, summary, ok, why = quake.read_map_level(transmute([]u8)made.text)
			}
			defer levels.destroy_imported_level(&imp)
			defer delete(summary)
			defer delete(why)
			if !testing.expectf(t, ok, "%s: %s", way, why) do continue
			seen: [4]int
			for m in imp.models do for f in m.faces {
				corners := m.corners[f.first:][:f.count]
				a, b, c := m.positions[corners[0].vertex], m.positions[corners[1].vertex], m.positions[corners[2].vertex]
				n := linalg.normalize0(linalg.cross(b - a, c - a))
				which := -1
				for q, i in middles {
					// the fronts of the boxes, and the top of the plane
					at, off := linalg.vector_dot(a, n), linalg.vector_dot(q, n)
					if i == 3 {
						if abs(n.y) > 0.999 && abs(a.y - q.y) < 2e-3 do which = i
					} else if abs(n.z) > 0.999 && abs(abs(at - off) - (0.35 if i < 2 else 0.5)) < 2e-3 && a.z > q.z && abs(a.x - q.x) < 0.6 {
						which = i
					}
				}
				if which < 0 do continue
				seen[which] += 1
				start := middles[which] if shape else 0
				for k in corners {
					q := (m.positions[k.vertex] - start) / (2 * SCALE)
					off := k.uv - ([2]f32{q.x, q.z if which == 3 else -q.y} + 0.5)
					testing.expectf(t, linalg.length(off - linalg.round(off)) < 5e-3, "%s, shape %d, each its own %v: %v off at %v", way, which, shape, off, m.positions[k.vertex])
				}
			}
			for count, i in seen do testing.expectf(t, count > 0 || i == 2 && way != ".ut2", "%s: shape %d is found", way, i)
		}
	}
}
