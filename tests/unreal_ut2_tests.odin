// SPDX-License-Identifier: GPL-2.0-or-later
// The UT2004 map writer (.ut2), checked by reading its maps back: no game data. The reader of the
// compiled level's UT2004 half lives here; it is also run over the game's own smallest map when
// ODINRAY_UT2004_DIR names the game's folder, so the writer and the game agree on the layout.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/unreal"
import "src:levels"
import "src:maths"
import "src:scene"

@(private = "file")
box :: proc(lvl: ^levels.Level, lo, hi: scene.Vec3, material := -1) {
	s := levels.Solid{face_count = 6, material = material}
	s.faces[0] = {normal = {-1, 0, 0}, point = lo}
	s.faces[1] = {normal = {1, 0, 0}, point = hi}
	s.faces[2] = {normal = {0, -1, 0}, point = lo}
	s.faces[3] = {normal = {0, 1, 0}, point = hi}
	s.faces[4] = {normal = {0, 0, -1}, point = lo}
	s.faces[5] = {normal = {0, 0, 1}, point = hi}
	append(&lvl.solids, s)
}

// A floor of one material and a cube of another, with one of everything a map can hold.
@(private = "file")
level :: proc() -> levels.Level {
	lvl: levels.Level
	append(&lvl.materials, levels.Material{color = {0.8, 0.1, 0.1}}, levels.Material{color = {0.1, 0.1, 0.8}})
	box(&lvl, {0, 0, 0}, {8, 1, 8}, 0)
	box(&lvl, {3, 1, 3}, {4, 2, 4}, 1)
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {8, 2, 8}, true
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 1}, forward = {1, 0, 0}}, levels.Spawn{position = {7, 1.75, 7}, forward = {-1, 0, 0}})
	append(&lvl.lights, levels.Point_Light{position = {2, 1.8, 3}, color = {1, 1, 1}, brightness = 1})
	append(&lvl.items, levels.Level_Item{kind = .Health, position = {6, 1.2, 1}}, levels.Level_Item{kind = .Shotgun, position = {6, 1.2, 2}})
	append(&lvl.jumps, levels.Jump{position = {0.5, 1, 3.5}, landing = {0.5, 1, 0.5}})
	append(&lvl.teleports, levels.Teleport{position = {0.5, 1, 6}, destination = {2.5, 1.5, 3.5}, forward = {0, 0, 1}})
	lvl.sun, lvl.have_sun = levels.Sun{dir = {0, 1, 0}, color = {1, 0.9, 0.8}}, true
	return lvl
}

@(private = "file") Node :: struct { vert_pool, surf, count, bound, section, first, lightmap: int, children: bool }
@(private = "file") Section :: struct { verts: [][10]f32, nodes, page: int, flags: u32 }
@(private = "file") Lightmap :: struct { page, surf, x, y, w, h: int, m: [16]f32, corner, dx, dy: [3]f32 }
@(private = "file") Page :: struct { maps: []int, blocks: [2][]u8, format: u8, size: [2]int }
@(private = "file")
World :: struct {
	points, vectors: [][3]f32,
	nodes:    []Node,
	normals:  []int,   // each surface's
	verts:    []int,
	leaves:   int,
	hulls:    []i32,
	sections: []Section,
	maps:     []Lightmap,
	pages:    []Page,
	skips:    bool,   // every "skip to here" in the pages points just past its bytes
	left:     int,    // bytes after all of it: 0 when the layout is right
}

// The whole compiled level of a UT2004 map, to its last byte.
@(private = "file")
read_world :: proc(p: ^unreal.Package, e: ^unreal.Export) -> (w: World, ok: bool) {
	R :: ^unreal.Reader
	list :: proc(r: R, $T: typeid) -> []T {
		n := unreal.r_index(r)
		if r.bad || n < 0 || n > len(r.data) - r.at do r.bad = true
		return make([]T, 0 if r.bad else n, context.temp_allocator)
	}
	_, reader := unreal.export_props(p, e)
	r := &reader
	unreal.r_take(r, 41)
	w.vectors = list(r, [3]f32)
	for &v in w.vectors do v = unreal.r_vec(r)
	w.points = list(r, [3]f32)
	for &v in w.points do v = unreal.r_vec(r)
	w.nodes = list(r, Node)
	for &n in w.nodes {
		unreal.r_take(r, 16 + 8 + 1)
		n.vert_pool, n.surf = unreal.r_index(r), unreal.r_index(r)
		back, front := unreal.r_index(r), unreal.r_index(r)
		n.children = back >= 0 || front >= 0
		unreal.r_index(r)
		unreal.r_index(r)
		n.bound = unreal.r_index(r)
		unreal.r_take(r, 16)
		unreal.r_index(r)
		unreal.r_index(r)
		n.count = int(unreal.r_u8(r))
		unreal.r_take(r, 8)
		n.section, n.first, n.lightmap = unreal.r_i32(r), unreal.r_i32(r), unreal.r_i32(r)
	}
	w.normals = list(r, int)
	for &s in w.normals {
		unreal.r_index(r)
		unreal.r_u32(r)
		unreal.r_index(r)
		s = unreal.r_index(r)
		for _ in 0 ..< 4 do unreal.r_index(r)
		unreal.r_take(r, 20)
	}
	w.verts = list(r, int)
	for &v in w.verts {
		v = unreal.r_index(r)
		unreal.r_index(r)
	}
	unreal.r_i32(r)
	zones := unreal.r_i32(r)   // read once: a loop's end is worked out again each time round
	for _ in 0 ..< zones {
		unreal.r_index(r)
		unreal.r_take(r, 20)
	}
	unreal.r_index(r)   // Polys
	unreal.r_take(r, len(list(r, u8)) * 25)   // bounds
	w.hulls = list(r, i32)
	for &h in w.hulls do h = i32(unreal.r_i32(r))
	w.leaves = unreal.r_index(r)
	for _ in 0 ..< w.leaves {
		for _ in 0 ..< 3 do unreal.r_index(r)
		unreal.r_take(r, 8)
	}
	lights := unreal.r_index(r)
	for _ in 0 ..< lights do unreal.r_index(r)
	unreal.r_take(r, 8)
	w.sections = list(r, Section)
	for &s in w.sections {
		s.verts = list(r, [10]f32)
		for &v in s.verts do for &c in v do c = unreal.r_f32(r)
		s.nodes = unreal.r_i32(r)
		unreal.r_index(r)
		unreal.r_i32(r)
		s.flags = unreal.r_u32(r)
		s.page = unreal.r_i32(r)
	}
	w.maps = list(r, Lightmap)
	for &m in w.maps {
		m.page, m.surf = unreal.r_index(r), unreal.r_index(r)
		unreal.r_index(r)   // zone
		m.x, m.y, m.w, m.h = unreal.r_index(r), unreal.r_index(r), unreal.r_index(r), unreal.r_index(r)
		for &c in m.m do c = unreal.r_f32(r)
		m.corner, m.dx, m.dy = unreal.r_vec(r), unreal.r_vec(r), unreal.r_vec(r)
		shadows := unreal.r_index(r)   // bits by light
		for _ in 0 ..< shadows {
			unreal.r_index(r)
			unreal.r_take(r, unreal.r_index(r))
			unreal.r_take(r, 28)
		}
		unreal.r_index(r)
		unreal.r_i32(r)
	}
	w.pages = list(r, Page)
	w.skips = true
	for &g in w.pages {
		unreal.r_index(r)
		g.maps = list(r, int)
		for &i in g.maps do i = unreal.r_i32(r)
		unreal.r_take(r, 12)
		for &b in g.blocks {
			end := int(unreal.r_u32(r))
			b = unreal.r_take(r, unreal.r_index(r))
			if end != r.at do w.skips = false
		}
		g.format = unreal.r_u8(r)
		g.size = {unreal.r_i32(r), unreal.r_i32(r)}
		unreal.r_i32(r)
	}
	w.left = e.offset + e.size - r.at
	return w, !r.bad
}

// What holds in every UT2004 map, the game's and ours: sections, lightmaps and pages agree with
// the nodes that name them.
@(private = "file")
check_world :: proc(t: ^testing.T, w: ^World) {
	testing.expectf(t, w.left == 0 && w.skips, "the level is read to its last byte: %d left, skips right %v", w.left, w.skips)
	in_section := make([]int, len(w.sections), context.temp_allocator)
	for n in w.nodes {
		testing.expect(t, (n.bound >= 0) == n.children, "a node has a box when it has children")
		if n.section < 0 do continue
		if n.section >= len(w.sections) || n.first + n.count > len(w.sections[n.section].verts) {
			testing.expect(t, false, "a node's section holds its points")
			return
		}
		s := w.sections[n.section]
		in_section[n.section] += 1
		if n.lightmap < 0 do continue
		m := w.maps[n.lightmap]
		testing.expect(t, m.surf == n.surf && m.page == s.page, "a node, its surface's lightmap and its section's page agree")
		for v, k in s.verts[n.first:][:n.count] {
			at := w.points[w.verts[n.vert_pool + k]]
			testing.expectf(t, maths.length(scene.Vec3{v[0], v[1], v[2]} - at) < 0.5, "a section's point is the node's: %v and %v", v, at)
			// The matrix puts the point inside the surface's own lumels, where the page place says.
			for c, i in ([2]f32{f32(m.x), f32(m.y)}) {
				q := v[0] * m.m[i] + v[1] * m.m[4 + i] + v[2] * m.m[8 + i] + m.m[12 + i]
				testing.expectf(t, abs((c + q) / 512 - v[5 + i]) < 1e-4, "a point's place on the page: %v, says %v", (c + q) / 512, v[5 + i])
				testing.expectf(t, q > 0 && q < f32(m.w if i == 0 else m.h), "inside its lightmap: %v", q)
			}
		}
	}
	for s, i in w.sections do testing.expect(t, s.nodes == in_section[i], "a section counts its nodes")
	for g in w.pages do testing.expect(t, g.size == {512, 512} && (g.format == 3 || g.format == 7), "a page is a 512 x 512 DXT picture")
	for m, i in w.maps {
		testing.expect(t, m.x + m.w <= 512 && m.y + m.h <= 512 && m.x % 8 == 0 && m.y % 8 == 0, "a lightmap lies on its page")
		listed := false
		for j in w.pages[m.page].maps do if i == j do listed = true
		testing.expect(t, listed, "its page lists it")
	}
}

@(private = "file")
open_map :: proc(t: ^testing.T, data: []u8) -> (p: unreal.Package, ok: bool) {
	message: string
	p, ok, message = unreal.read_package(data)
	testing.expectf(t, ok, "the package reads: %s", message)
	delete(message)
	return
}

@(test)
ut2_map_reads_back_as_the_level :: proc(t: ^testing.T) {
	lvl := level()
	defer levels.destroy_level(&lvl)
	data, done := unreal.write_ut2(&lvl, "DM-Test")
	testing.expect(t, done, "written")
	out, ok, message := unreal.read_map_level(data)
	defer levels.destroy_imported_level(&out)
	defer delete(message)
	testing.expectf(t, ok, "the map reads: %s", message)
	near :: proc(a, b: scene.Vec3) -> bool { return maths.length(a - b) < 1e-3 }
	testing.expectf(t, len(out.spawns) == 2 && near(out.spawns[0].position, {1, 1.75, 1}) && near(out.spawns[0].forward, {1, 0, 0}), "the starts: %v", out.spawns[:])
	testing.expectf(t, len(out.items) == 2 && out.items[0].kind == .Health && out.items[1].kind == .Shotgun, "the pickups: %v", out.items[:])
	testing.expectf(t, len(out.jumps) == 1 && near(out.jumps[0].position, {0.5, 1, 3.5}) && near(out.jumps[0].landing, {0.5, 1, 0.5}), "the jump pad and its landing: %v", out.jumps[:])
	testing.expectf(t, len(out.teleports) == 1 && near(out.teleports[0].position, {0.5, 1, 6}) && near(out.teleports[0].destination, {2.5, 1.5, 3.5}), "the teleporter: %v", out.teleports[:])
	testing.expect(t, len(out.lights) >= 1, "the lamp")
}

@(test)
ut2_map_level_layout_and_navigation :: proc(t: ^testing.T) {
	lvl := level()
	defer levels.destroy_level(&lvl)
	data, _ := unreal.write_ut2(&lvl, "DM-Test")
	p, ok := open_map(t, data)
	defer unreal.destroy_package(&p)
	if !ok do return
	testing.expectf(t, p.version == 127, "a UT2004 package: %d", p.version)
	world, wok := read_world(&p, unreal.find_export(&p, "Model", "Model0"))
	testing.expect(t, wok && len(world.nodes) > 0 && len(world.hulls) > 0 && len(world.maps) > 0, "a compiled level, with hulls to stand on and lightmaps")
	check_world(t, &world)

	// Every brush, for UnrealEd: the builder, the room and the two solids.
	testing.expect_value(t, len(unreal.read_brushes(&p)), 4)
	m, _ := unreal.read_model(&p, unreal.find_export(&p, "Model", "Model0"))
	testing.expect(t, m.sound, "the nodes point inside their lists")

	// From the LevelInfo along nextNavigationPoint: two starts, the pad, its landing, two teleporters
	// (and the bots' own points between them: unreal_paths_tests.odin).
	props, _ := unreal.export_props(&p, unreal.find_export(&p, "LevelInfo", "LevelInfo0"))
	at, steps, starts := unreal.prop_object(props, "NavigationPointList"), 0, 0
	for turns := 0; at > 0 && turns < 1000; turns += 1 {
		e := &p.exports[at - 1]
		switch unreal.export_class(&p, e) {
		case "PlayerStart":
			starts += 1
			steps += 1
		case "UTJumppad", "JumpSpot", "Teleporter": steps += 1
		}
		next, _ := unreal.export_props(&p, e)
		at = unreal.prop_object(next, "nextNavigationPoint")
	}
	testing.expectf(t, steps == 6 && starts == 2, "the navigation chain: %d points, %d starts", steps, starts)
}

// Lit where the baker says: the colour of a point on the wall is the colour of its lumel.
@(test)
ut2_map_pages_hold_the_bakers_light :: proc(t: ^testing.T) {
	lvl := level()
	defer levels.destroy_level(&lvl)
	// Bright where x is under 4 on the floor, dark elsewhere.
	bake :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool {
		for q, i in points do out[i] = {1, 0.5, 0.25} if normals[i].y > 0.9 && q.x < 4 else {}
		return true
	}
	data, done := unreal.write_ut2(&lvl, "DM-Test", levels.Lightmap_Baker{bake = bake})
	testing.expect(t, done, "written")
	p, ok := open_map(t, data)
	defer unreal.destroy_package(&p)
	if !ok do return
	w, wok := read_world(&p, unreal.find_export(&p, "Model", "Model0"))
	testing.expect(t, wok, "the compiled level")
	want := levels.lightmap_rgb({1, 0.5, 0.25})
	seen := 0
	for m in w.maps {
		up := w.vectors[w.normals[m.surf]].z > 0.99
		if !up || abs(m.corner.z - 60) > 0.5 do continue   // the floor's top, 1 unit up
		pic := unreal.decode_pixels(.DXT1, 512, 512, w.pages[m.page].blocks[0])
		for at in ([2][3]f32{{2 * 60, 6 * 60, 60}, {6 * 60, 6 * 60, 60}}) {
			x := m.x + int(math.floor(at.x * m.m[0] + at.y * m.m[4] + at.z * m.m[8] + m.m[12]))
			y := m.y + int(math.floor(at.x * m.m[1] + at.y * m.m[5] + at.z * m.m[9] + m.m[13]))
			c := pic[(y * 512 + x) * 4:][:3]
			lit := at.x < 4 * 60
			for k in 0 ..< 3 do testing.expectf(t, abs(int(c[k]) - (int(want[k]) if lit else 0)) <= 5, "the floor at %v is %v, want %v", at, c, want if lit else [3]u8{})
			seen += 1
		}
	}
	testing.expectf(t, seen == 2, "the floor has a lightmap: %d", seen)

	stop :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool { return false }
	_, done = unreal.write_ut2(&lvl, "DM-Test", levels.Lightmap_Baker{bake = stop})
	testing.expect(t, !done, "a stopped bake writes nothing")
}

// Grey light stays grey on a page, though its format keeps fewer shades of red and blue than of green.
@(test)
ut2_map_pages_keep_grey_light_grey :: proc(t: ^testing.T) {
	lvl := level()
	defer levels.destroy_level(&lvl)
	bake :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool {
		for q, i in points do out[i] = 0.002 + 0.02 * abs(q.x) + 0.01 * abs(q.z)
		return true
	}
	data, done := unreal.write_ut2(&lvl, "DM-Test", levels.Lightmap_Baker{bake = bake})
	testing.expect(t, done, "written")
	p, ok := open_map(t, data)
	defer unreal.destroy_package(&p)
	if !ok do return
	w, wok := read_world(&p, unreal.find_export(&p, "Model", "Model0"))
	testing.expect(t, wok, "the compiled level")
	worst, lit := 0, 0
	for g in w.pages do for size, i in ([2]int{512, 256}) {
		pic := unreal.decode_pixels(.DXT1, size, size, g.blocks[i])
		for at := 0; at < len(pic); at += 4 {
			r, g, b := int(pic[at]), int(pic[at + 1]), int(pic[at + 2])
			if r + g + b > 0 do lit += 1
			worst = max(worst, max(r, g, b) - min(r, g, b))
		}
	}
	testing.expectf(t, lit > 1000 && worst <= 3, "%d lit places, at most %d between a grey's red, green and blue", lit, worst)
}

@(test)
ut2_export_file_beside_the_t3d_and_never_over_a_stranger :: proc(t: ^testing.T) {
	lvl := level()
	defer levels.destroy_level(&lvl)
	dir := test_temp_path(t)
	path := strings.concatenate({dir, "/DM-Room.ut2"}, context.temp_allocator)
	testing.expect(t, os.make_directory_all(unreal.level_base(path)) == nil, "a folder with the level's name")
	ok, message := unreal.export_level(&lvl, path, .UT2004)
	testing.expectf(t, ok && os.exists(path) && os.exists(strings.concatenate({dir, "/DM-Room.t3d"}, context.temp_allocator)), "OUT.ut2 and OUT.t3d: %s", message)
	delete(message)
	for name in ([]string{"a/DM-Room.bsp", "a/DM-Room.t3d", "a/DM-Room.UNR", "a/DM-Room.ut2", "a/DM-Room"}) do testing.expect_value(t, unreal.level_base(name), "a/DM-Room")
	ok, message = unreal.export_level(&lvl, path, .UT2004)
	testing.expect(t, ok, "writes over its own map")
	delete(message)
	_ = os.write_entire_file(path, transmute([]u8)string("someone's map"))
	ok, message = unreal.export_level(&lvl, path, .UT2004)
	testing.expect(t, !ok && strings.contains(message, ".ut2 was not written by odinray"), "a .ut2 made elsewhere is left alone")
	delete(message)
}

// A cylinder is flat-sided in the map and round in odinray: its light is taken on the round
// surface, or the middle of each side would be baked from inside it, black. The room's own walls
// stand for the sky and have no lightmap.
@(test)
ut2_map_curves_are_lit_on_their_round_surface :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do delete(n.name)
	clear(&s.nodes)
	append(&s.nodes, scene.Node{id = 1, kind = scene.Shape(scene.Cylinder{radius = 0.5, height = 4}), xform = {position = {1, 2, 1}, rotation = 1, scale = {1, 1, 2}}})
	append(&s.nodes, scene.Node{id = 2, kind = scene.Player_Start{}, xform = {position = {4, 1, 4}, rotation = 1, scale = {1, 1, 1}}})
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	Seen :: struct { side: int, off: f32, facing: f32 }
	seen := Seen{facing = 1}
	bake :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool {
		seen := (^Seen)(user)
		for p, i in points do if abs(normals[i].y) < 0.1 {
			q := scene.Vec3{p.x - 1, 0, (p.z - 1) / 2}
			seen.side += 1
			seen.off = max(seen.off, abs(maths.length(q) - 0.5))
			seen.facing = min(seen.facing, maths.dot(normals[i], maths.normalize(scene.Vec3{q.x, 0, q.z / 2})))
		}
		return true
	}
	data, done := unreal.write_ut2(&lvl, "DM-Test", levels.Lightmap_Baker{bake = bake, user = &seen})
	testing.expect(t, done, "written")
	testing.expectf(t, seen.side > 100 && seen.off < 1e-3 && seen.facing > 0.999, "%d points on the side, at most %v off it, facing %v", seen.side, seen.off, seen.facing)
	p, ok := open_map(t, data)
	defer unreal.destroy_package(&p)
	if !ok do return
	w, wok := read_world(&p, unreal.find_export(&p, "Model", "Model0"))
	testing.expect(t, wok, "the compiled level")
	check_world(t, &w)
	dark := 0
	for n in w.nodes do if n.lightmap < 0 {
		dark += 1
		testing.expect(t, w.sections[n.section].page == -1 && w.sections[n.section].flags == 0x00400000, "the sky's section is unlit")
	}
	testing.expect(t, dark >= 6, "the room's six walls are unlit")
}

// A pane flush in a wall: solid all through, drawn by a Shader whose opacity is a picture with
// alpha, lit like the walls, and what closes off the space inside it is not drawn.
@(test)
ut2_map_glass_is_clear_and_solid :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	append(&lvl.materials, levels.Material{color = {0.8, 0.1, 0.1}}, levels.Material{color = {0.2, 0.4, 1}, transmission = 1})
	box(&lvl, {0, 0, 0}, {8, 1, 8}, 0)
	box(&lvl, {0, 1, 4}, {3, 3, 4.5}, 0)
	box(&lvl, {5, 1, 4}, {8, 3, 4.5}, 0)
	box(&lvl, {3, 1, 4}, {5, 3, 4.5}, 1)
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {8, 3, 8}, true
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 1}, forward = {1, 0, 0}})
	bake :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool {
		for &c in out do c = {0.5, 0.5, 0.5}
		return true
	}
	data, done := unreal.write_ut2(&lvl, "DM-Test", levels.Lightmap_Baker{bake = bake})
	testing.expect(t, done, "written")
	p, ok := open_map(t, data)
	defer unreal.destroy_package(&p)
	if !ok do return
	world := unreal.find_export(&p, "Model", "Model0")
	w, wok := read_world(&p, world)
	testing.expect(t, wok, "the compiled level")
	check_world(t, &w)

	m, _ := unreal.read_model(&p, world)
	m.hulls = w.hulls
	for q in ([]scene.Vec3{{4, 2, 4.25}, {3.05, 1.05, 4.05}, {4.95, 2.95, 4.45}}) {
		_, solid := unreal.model_point(&m, unreal.to_unreal(q, .UT2004))
		testing.expectf(t, solid, "the pane is solid at %v", q)
	}
	for q in ([]scene.Vec3{{4, 2, 3.95}, {4, 2, 4.55}, {4, 3.05, 4.25}}) {
		_, solid := unreal.model_point(&m, unreal.to_unreal(q, .UT2004))
		testing.expectf(t, !solid, "and air just off it at %v", q)
	}
	clear := 0
	for n, i in m.nodes {
		s := m.surfs[n.surf]
		hidden := s.flags & unreal.PF_INVISIBLE != 0
		testing.expect(t, (w.nodes[i].lightmap < 0) == (hidden || s.flags & 0x00400000 != 0), "what shows is lit")
		if hidden || unreal.export_class(&p, unreal.export_of(&p, s.texture)) != "Shader" do continue
		clear += 1
		testing.expect(t, s.flags == 0x20, "glass is semisolid")
		props, _ := unreal.export_props(&p, unreal.export_of(&p, s.texture))
		pic := unreal.prop_object(props, "Opacity")
		testing.expect(t, pic > 0 && pic == unreal.prop_object(props, "Diffuse"), "one picture for colour and opacity")
		got, read := unreal.read_texture(&p, unreal.export_of(&p, pic))
		testing.expect(t, read && len(got.rgba) == got.w * got.h * 4, "the picture reads")
		if read do testing.expectf(t, got.rgba[3] == 77 && got.rgba[2] > got.rgba[0], "blue, and 0.3 opaque: %v", got.rgba[:4])
	}
	testing.expectf(t, clear >= 3, "the pane's two sides and its top show: %d", clear)
}

// The game's own smallest map, read by the same reader: skipped without the game.
@(test)
ut2_layout_is_the_games_own :: proc(t: ^testing.T) {
	dir := os.get_env("ODINRAY_UT2004_DIR", context.temp_allocator)
	if dir == "" do return
	for name in ([]string{"Entry", "DM-1on1-Trite"}) {
		data, err := os.read_entire_file(strings.concatenate({dir, "/Maps/", name, ".ut2"}, context.temp_allocator), context.allocator)
		testing.expectf(t, err == nil, "%s.ut2 opens", name)
		if err != nil do continue
		defer delete(data)
		p, ok := open_map(t, data)
		defer unreal.destroy_package(&p)
		if !ok do continue
		best := -1
		for &e, i in p.exports do if unreal.export_class(&p, &e) == "Model" && (best < 0 || e.size > p.exports[best].size) do best = i
		w, wok := read_world(&p, &p.exports[best])
		testing.expectf(t, wok, "%s's compiled level reads", name)
		if wok do check_world(t, &w)
	}
}

// A box with No collision, standing on the floor and half inside a solid box.
@(test)
ut2_map_no_collision_is_seen_and_walked_through :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	box(&lvl, {0, 0, 0}, {8, 1, 8}, 0)
	box(&lvl, {2, 1, 2}, {4, 3, 4}, 0)
	box(&lvl, {5, 1, 5}, {6, 3, 6}, 0)
	lvl.solids[1].surface = .No_Collision
	box(&lvl, {3, 1, 2.5}, {5, 2, 3.5}, 0)
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {8, 3, 8}, true
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 1}, forward = {1, 0, 0}})
	append(&lvl.lights, levels.Point_Light{position = {4, 2.8, 5}, color = {1, 1, 1}, brightness = 2})
	append(&lvl.materials, levels.Material{color = {0.8, 0.1, 0.1}})
	data, _ := unreal.write_ut2(&lvl, "DM-Test")
	p, ok := open_map(t, data)
	defer unreal.destroy_package(&p)
	if !ok do return
	world := unreal.find_export(&p, "Model", "Model0")
	w, wok := read_world(&p, world)
	testing.expect(t, wok, "the compiled level")
	check_world(t, &w)
	m, _ := unreal.read_model(&p, world)
	m.hulls = w.hulls
	U :: proc(p: scene.Vec3) -> [3]f32 { return unreal.to_unreal(p, .UT2004) }
	for q in ([]scene.Vec3{{2.5, 2, 2.2}, {2.05, 1.05, 2.05}, {3.5, 2.9, 3.9}, {3.5, 2.5, 3}}) {
		zone, solid := unreal.model_point(&m, U(q))
		testing.expectf(t, zone == 1 && !solid, "air inside the decoration at %v: zone %d", q, zone)
	}
	for q in ([]scene.Vec3{{5.5, 2, 5.5}, {3.5, 1.5, 3}, {4.5, 1.5, 3}, {2.5, 0.9, 2.2}}) {
		_, solid := unreal.model_point(&m, U(q))
		testing.expectf(t, solid, "solids go on being solid at %v", q)
	}
	area := f32(0)   // its four sides and its top; the floor side faces rock
	for n in m.nodes {
		if m.surfs[n.surf].flags & unreal.PF_NOT_SOLID == 0 do continue
		first := scene.Vec3(m.points[m.verts[n.vert_pool]])
		for k in 1 ..< n.count - 1 {
			a, b := scene.Vec3(m.points[m.verts[n.vert_pool + k]]), scene.Vec3(m.points[m.verts[n.vert_pool + k + 1]])
			area += maths.length(maths.cross(a - first, b - first)) / 2
		}
	}
	unit := maths.length(scene.Vec3(U({1, 0, 0}) - U({0, 0, 0})))
	area /= unit * unit
	testing.expectf(t, abs(area - (4 * 4 + 4 - 1)) < 0.05, "its faces but for the part in the solid box: %v", area)
}

// A model that can't be made of brushes is a mesh in the map: it reads back in its place, every triangle
// is in one leaf of the collision tree inside its boxes, and its corners have the baker's light.
@(test)
ut2_map_keeps_an_open_model_as_a_mesh :: proc(t: ^testing.T) {
	bake :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool {
		for &c in out do c = {1, 0.5, 0.25}
		return true
	}
	for solid in ([]bool{true, false}) {
		s: scene.Scene
		defer scene.destroy(&s)
		scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
		_ = scene.add_node(&s, "Floor", scene.Shape(scene.Box{{8, 0.5, 8}}), {0, -0.5, 0}, 0)
		pipe: scene.Mesh   // open at both ends
		append(&pipe.groups, strings.clone("part"))
		SIDES :: 24
		for i in 0 ..< SIDES {
			angle := f32(i) * math.TAU / SIDES
			append(&pipe.positions, scene.Vec3{math.cos(angle), -1, math.sin(angle)}, scene.Vec3{math.cos(angle), 1, math.sin(angle)})
		}
		for i in u32(0) ..< SIDES {
			j := (i + 1) % SIDES
			_ = scene.mesh_add_face(&pipe, {2 * i, 2 * i + 1, 2 * j + 1, 2 * j}, nil, 0, true)
		}
		id := scene.add_node(&s, "Pipe", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, pipe)}), {2, 1, 3}, 0)
		if !solid do scene.find_node(&s, id).game_surface = .No_Collision
		lvl := levels.describe_scene(&s)
		defer levels.destroy_level(&lvl)
		testing.expectf(t, strings.contains(lvl.skipped_message, "Pipe"), "a game without meshes names it: %s", lvl.skipped_message)
		data, done := unreal.write_ut2(&lvl, "DM-Test", levels.Lightmap_Baker{bake = bake})
		testing.expect(t, done && lvl.props_written == 1 && lvl.skipped_message == "", "UT2004 has it")

		out, read, message := unreal.read_map_level(data)
		defer levels.destroy_imported_level(&out)
		defer delete(message)
		testing.expectf(t, read, "%s", message)
		found := false
		for m in out.models do if m.name == "OdinMesh0" {
			found = true
			lo, hi := scene.Vec3(1e9), scene.Vec3(-1e9)
			for v in m.positions do lo, hi = linalg.min(lo, v), linalg.max(hi, v)
			testing.expectf(t, linalg.length(lo - {1, 0, 2}) < 0.02 && linalg.length(hi - {3, 2, 4}) < 0.02, "in its place: %v %v", lo, hi)
			for f in m.faces {
				a, b, c := m.positions[m.corners[f.first].vertex], m.positions[m.corners[f.first + 1].vertex], m.positions[m.corners[f.first + 2].vertex]
				n, mid := linalg.cross(b - a, c - a), (a + b + c) / 3 - {2, 1, 3}
				if !testing.expect(t, linalg.dot(n, scene.Vec3{mid.x, 0, mid.z}) > 0, "its faces look outwards") do break
			}
		}
		testing.expect(t, found, "the mesh reads back")

		p, ok := open_map(t, data)
		defer unreal.destroy_package(&p)
		if !ok do return
		e := unreal.find_export(&p, "StaticMesh", "OdinMesh0")
		mesh, mok := unreal.read_static_mesh(&p, e)
		testing.expect(t, mok && len(mesh.indices) == 48 * 3, "its triangles")
		points, tris := len(mesh.positions), len(mesh.indices) / 3
		// what follows the triangles, counted from the end: unknown, name, physics, format; the editor's
		// triangles; then the collision triangles and the boxes
		r := unreal.Reader{data = p.data[:e.offset + e.size], at = e.offset + e.size - 10 - tris * 84 - len_index(tris) - 4}
		testing.expect_value(t, int(unreal.r_u32(&r)), e.offset + e.size - 10)
		testing.expect_value(t, unreal.r_index(&r), tris)
		r.at -= len_index(tris) + 4 + tris * 8
		corners := make([][3]int, tris, context.temp_allocator)
		for &c in corners {
			c = {int(unreal.r_u16(&r)), int(unreal.r_u16(&r)), int(unreal.r_u16(&r))}
			testing.expect(t, unreal.r_u16(&r) == 0 && max(c.x, c.y, c.z) < points, "a triangle of the mesh")
		}
		boxes := 31   // 48 triangles, halved until 5 or fewer: 16 leaves
		r.at = e.offset + e.size - 10 - tris * 84 - len_index(tris) - 4 - tris * 8 - len_index(tris) - boxes * 32 - 1
		testing.expect_value(t, unreal.r_index(&r), boxes)
		Box :: struct { lo, hi: [3]f32, leaf: bool, a, b: int }
		tree := make([]Box, boxes, context.temp_allocator)
		for &b in tree do b = {unreal.r_vec(&r), unreal.r_vec(&r), unreal.r_u32(&r) == 1, int(unreal.r_u16(&r)), int(unreal.r_u16(&r))}
		in_leaves := make([]int, tris, context.temp_allocator)
		inside :: proc(lo, hi: [3]f32, b: Box) -> bool { return linalg.min(lo, b.lo) == b.lo && linalg.max(hi, b.hi) == b.hi }
		for b, i in tree {
			if !b.leaf {
				if !testing.expect(t, b.a > i && b.b == b.a + 1 && b.b < boxes, "two boxes after their parent") do return
				testing.expect(t, inside(tree[b.a].lo, tree[b.a].hi, b) && inside(tree[b.b].lo, tree[b.b].hi, b), "inside it")
				continue
			}
			if !testing.expect(t, b.a >= 1 && b.a <= 5 && b.b + b.a <= tris, "a leaf of one to five") do return
			for k in b.b ..< b.b + b.a {
				in_leaves[k] += 1
				for v in corners[k] do testing.expect(t, inside(mesh.positions[v], mesh.positions[v], b), "its triangle inside its box")
			}
		}
		for n in in_leaves do testing.expect_value(t, n, 1)

		_, lr := unreal.export_props(&p, unreal.find_export(&p, "StaticMeshInstance", "StaticMeshInstance0"))
		testing.expect_value(t, unreal.r_index(&lr), points)
		want := levels.lightmap_rgb({1, 0.5, 0.25})
		testing.expect(t, unreal.r_u8(&lr) == want.r && unreal.r_u8(&lr) == want.g && unreal.r_u8(&lr) == want.b, "the baker's light")
		actor, _ := unreal.export_props(&p, unreal.find_export(&p, "StaticMeshActor", "StaticMeshActor0"))
		testing.expect(t, (unreal.prop_find(actor, "bCollideActors") == nil) == solid, "No collision is told to the game")
	}
}

@(private = "file")
len_index :: proc(v: int) -> int { return 1 if v < 0x40 else 2 }

// The game lights a mesh only from the lamps its record lists, at the corners marked as seen: of a box in a
// closed room with one lamp, the top and the side facing it; none of a box behind a screen. The same under a sun.
@(test)
ut2_models_are_lit_by_the_lamps_that_see_them :: proc(t: ^testing.T) {
	bake :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool {
		for &c in out do c = 0.2
		return true
	}
	for sun in ([]bool{false, true}) {
		s: scene.Scene
		defer scene.destroy(&s)
		scene.add_material(&s, {color = {0.7, 0.7, 0.7}, roughness = 1})
		wall :: proc(s: ^scene.Scene, size, at: scene.Vec3) { _ = scene.add_node(s, "Wall", scene.Shape(scene.Box{size}), at, 0) }
		wall(&s, {8, 0.5, 8}, {0, -0.25, 0})
		wall(&s, {3, 0.2, 3}, {-2.5, 2, 0})   // a roof over the second box
		wall(&s, {0.2, 3, 8}, {-1, 1.5, 0})   // and a screen before it
		if sun {
			append(&s.lights, scene.Light{dir = maths.normalize({-1, 2, 0}), color = {1, 1, 1}})
		} else {
			wall(&s, {8, 0.5, 8}, {0, 3.25, 0})
			for side in ([]f32{-4.25, 4.25}) {
				wall(&s, {0.5, 4, 9}, {side, 1.5, 0})
				wall(&s, {8, 4, 0.5}, {0, 1.5, side})
			}
			_ = scene.add_node(&s, "Lamp", scene.Node_Kind(scene.LAMP_DEFAULT), {0, 2.5, 0}, 0)
		}
		open := scene.mesh_box({1, 1, 1})
		ordered_remove(&open.faces, 0)   // open, so kept whole
		id := scene.add_mesh(&s, open)
		for x in ([]f32{2, -2.5}) do _ = scene.add_node(&s, "Open", scene.Shape(scene.Mesh_Ref{mesh = id}), {x, 0.6, 0}, 0)
		lvl := levels.describe_scene(&s)
		defer levels.destroy_level(&lvl)
		data, done := unreal.write_ut2(&lvl, "DM-Test")
		if !testing.expect(t, done && lvl.props_written == 2, "both are written") do return
		p, ok := open_map(t, data)
		defer unreal.destroy_package(&p)
		if !ok do return
		baked, bok := unreal.write_ut2(&lvl, "DM-Test", levels.Lightmap_Baker{bake = bake})
		testing.expect(t, bok, "written with baked light")
		bp, bread := open_map(t, baked)
		defer unreal.destroy_package(&bp)
		if !bread do return
		grey := int(levels.lightmap_rgb(0.2).g)
		for k in 0 ..< 2 {
			plain, _ := unreal.export_props(&p, unreal.find_export(&p, "StaticMeshActor", fmt.tprintf("StaticMeshActor%d", k)))
			testing.expect(t, unreal.prop_find(plain, "AmbientGlow") == nil, "no glow without baked light")
			props, _ := unreal.export_props(&bp, unreal.find_export(&bp, "StaticMeshActor", fmt.tprintf("StaticMeshActor%d", k)))
			glow := unreal.prop_byte(props, "AmbientGlow", 0)
			testing.expectf(t, glow == grey if k == 1 else glow > grey / 4 && glow < grey, "box %d glows %d of the %d baked: less where a lamp gives some", k, glow, grey)
			mesh, mok := unreal.read_static_mesh(&p, unreal.find_export(&p, "StaticMesh", fmt.tprintf("OdinMesh%d", k)))
			testing.expect(t, mok, "the mesh reads back")
			_, r := unreal.export_props(&p, unreal.find_export(&p, "StaticMeshInstance", fmt.tprintf("StaticMeshInstance%d", k)))
			points := unreal.r_index(&r)
			testing.expect_value(t, points, len(mesh.positions))
			r.at += 4 * points + 4
			testing.expect_value(t, unreal.r_index(&r), 1 - k)
			if k == 1 do break
			lamp := unreal.r_index(&r)
			testing.expect(t, lamp > 0 && strings.has_prefix(p.exports[lamp - 1].name, "Sunlight" if sun else "Light"), "the lamp of the map")
			testing.expect_value(t, unreal.r_index(&r), (points + 7) / 8)
			lit := 0
			for n, i in mesh.normals {
				seen := r.data[r.at + i / 8] >> uint(i % 8) & 1 == 1
				if seen do lit += 1
				testing.expectf(t, seen == (n.z > 0.9 || n.x < -0.9), "corner %d, facing %v: %v", i, n, seen)
			}
			testing.expect(t, lit > 0 && lit < points, "some lit, some not")
		}
	}
}

// A model with no file, and one no game can place, are named, not written.
@(test)
ut2_map_names_the_models_it_has_not :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	scene.add_material(&s, {color = {0.7, 0.2, 0.2}, roughness = 1})
	_ = scene.add_node(&s, "Floor", scene.Shape(scene.Box{{8, 0.5, 8}}), {0, -0.5, 0}, 0)
	broken := scene.mesh_box({1, 1, 1})
	broken.positions[0].x = math.nan_f32()
	_ = scene.add_node(&s, "Broken", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, broken)}), {2, 1, 3}, 0)
	_ = scene.add_node(&s, "Gone", scene.Shape(scene.Mesh_Ref{mesh = 99}), {2, 1, 3}, 0)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	_, done := unreal.write_ut2(&lvl, "DM-Test")
	testing.expect(t, done && lvl.props_written == 0, "written without them")
	for part in ([]string{"Broken (it has a broken point)", "Gone (its model is missing)"}) do testing.expectf(t, strings.contains(lvl.skipped_message, part), "%q is in %q", part, lvl.skipped_message)
	testing.expect(t, lvl.have_bounds && lvl.hi.x < 100, "and without them in its size")
}
