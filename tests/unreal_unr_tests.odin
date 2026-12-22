// SPDX-License-Identifier: GPL-2.0-or-later
// The UT99 map writer (.unr), checked by reading its maps back with the package reader: no game
// data.
package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/unreal"
import "src:levels"
import "src:maths"
import "src:scene"

@(private = "file")
unr_box :: proc(lvl: ^levels.Level, lo, hi: scene.Vec3) {
	s := levels.Solid{face_count = 6, material = -1}
	s.faces[0] = {normal = {-1, 0, 0}, point = lo}
	s.faces[1] = {normal = {1, 0, 0}, point = hi}
	s.faces[2] = {normal = {0, -1, 0}, point = lo}
	s.faces[3] = {normal = {0, 1, 0}, point = hi}
	s.faces[4] = {normal = {0, 0, -1}, point = lo}
	s.faces[5] = {normal = {0, 0, 1}, point = hi}
	append(&lvl.solids, s)
}

// A 4 x 1 x 4 floor; on it a cube and a box through the cube's side, their tops and two sides on
// one plane; a stack of two boxes whose corners lie 0.0024 Unreal units apart, so they weld; a
// player start, a light, a pickup in the air and one buried in the cube, a jump pad and a teleporter.
@(private = "file")
unr_level :: proc() -> levels.Level {
	lvl: levels.Level
	unr_box(&lvl, {0, 0, 0}, {4, 1, 4})
	unr_box(&lvl, {1, 1, 1}, {2, 2, 2})
	unr_box(&lvl, {1.5, 1, 1}, {2.5, 2, 2})
	unr_box(&lvl, {3.2, 1, 0.2}, {3.7, 1.5, 0.7})
	unr_box(&lvl, {3.2 + 0.00005, 1.5, 0.2}, {3.7, 2, 0.7})
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {4, 2, 4}, true
	append(&lvl.spawns, levels.Spawn{position = {3, 1.75, 3}, forward = {1, 0, 0}})
	append(&lvl.lights, levels.Point_Light{position = {2, 1.8, 3}, color = {1, 1, 1}, brightness = 1})
	append(&lvl.items, levels.Level_Item{kind = .Health, position = {3, 1.2, 1}})
	append(&lvl.items, levels.Level_Item{kind = .Armor, position = {1.2, 1.5, 1.5}})
	append(&lvl.jumps, levels.Jump{position = {0.5, 1, 3.5}, landing = {0.5, 1, 0.5}})
	append(&lvl.teleports, levels.Teleport{position = {0.5, 1, 2}, destination = {2.5, 1.5, 3.5}, forward = {0, 0, 1}})
	return lvl
}

@(test)
unr_map_reads_back_as_the_level :: proc(t: ^testing.T) {
	lvl := unr_level()
	defer levels.destroy_level(&lvl)
	data := unreal.write_unr(&lvl, "DM-Test")
	out, ok, message := unreal.read_map_level(data)
	defer levels.destroy_imported_level(&out)
	defer delete(message)
	testing.expectf(t, ok, "the map reads: %s", message)

	// Air meets rock over the room's inside (8 x 6 x 8: the level and 2 units round it) and the
	// solids' faces outside each other: floor 48, less 1.5 under the joined boxes, which show 6.5,
	// and the stack shows 2 more (its four sides and top, less the floor under it).
	area := f32(0)
	faces := 0
	for &m in out.models {
		if m.name != "world" do continue
		for f in m.faces {
			pts := make([]scene.Vec3, f.count, context.temp_allocator)
			for k in 0 ..< int(f.count) do pts[k] = m.positions[m.corners[int(f.first) + k].vertex]
			c: scene.Vec3
			for k in 1 ..< len(pts) - 1 do c += maths.cross(pts[k] - pts[0], pts[k + 1] - pts[0])
			area += maths.length(c) / 2
			faces += 1
		}
	}
	want := f32(2 * (64 + 48 + 48) + 48 - 1.5 + 6.5 + 2)
	testing.expectf(t, faces > 0 && abs(area - want) < 0.05, "walls of %v square units, want %v (%d faces)", area, want, faces)

	if len(out.spawns) == 1 {
		sp := out.spawns[0]
		testing.expectf(t, maths.length(sp.position - {3, 1.75, 3}) < 1e-3, "the start stands on the floor: %v", sp.position)
		testing.expectf(t, maths.length(sp.forward - {1, 0, 0}) < 1e-3, "and faces the same way: %v", sp.forward)
	} else {
		testing.expectf(t, false, "one player start, got %d", len(out.spawns))
	}
	testing.expectf(t, len(out.lights) == 1, "one light, got %d", len(out.lights))
	testing.expectf(t, len(out.items) == 2, "two pickups, got %d", len(out.items))

	// The stack's corners: one point each, none a weld's width from another.
	for &m in out.models {
		if m.name != "world" do continue
		for p, i in m.positions do for q in m.positions[i + 1:] {
			d := maths.length(p - q) * 48
			testing.expectf(t, d == 0 || d > 0.01, "two points %v apart: %v and %v", d, p, q)
		}
	}
	if len(out.jumps) == 1 {
		testing.expectf(t, maths.length(out.jumps[0].position - {0.5, 1, 3.5}) < 1e-3, "the pad stands where it was: %v", out.jumps[0].position)
		testing.expectf(t, maths.length(out.jumps[0].landing - {0.5, 1, 0.5}) < 1e-3, "and lands where it did: %v", out.jumps[0].landing)
	} else {
		testing.expectf(t, false, "one jump pad, got %d", len(out.jumps))
	}
	if len(out.teleports) == 1 {
		tp := out.teleports[0]
		testing.expectf(t, maths.length(tp.position - {0.5, 1, 2}) < 1e-3, "the teleporter stands where it was: %v", tp.position)
		testing.expectf(t, maths.length(tp.destination - {2.5, 1.5, 3.5}) < 1e-3, "and sends to the same place: %v", tp.destination)
		testing.expectf(t, maths.length(tp.forward - {0, 0, 1}) < 1e-3, "facing the same way: %v", tp.forward)
	} else {
		testing.expectf(t, false, "one teleporter, got %d", len(out.teleports))
	}
}

// The zone number a map's actor of this class stands in (from its Region), and its leaf.
@(private = "file")
unr_zone_of :: proc(p: ^unreal.Package, class: string) -> (zone, leaf: int, found: bool) {
	for &e in p.exports {
		if unreal.export_class(p, &e) != class do continue
		props, _ := unreal.export_props(p, &e)
		pr := unreal.prop_find(props, "Region")
		if pr == nil || len(pr.data) < 6 do return 0, 0, false
		n := len(pr.data)
		leaf = int(i32(u32(pr.data[n - 5]) | u32(pr.data[n - 4]) << 8 | u32(pr.data[n - 3]) << 16 | u32(pr.data[n - 2]) << 24))
		return int(pr.data[n - 1]), leaf, true
	}
	return 0, 0, false
}

@(test)
unr_map_puts_air_in_zone_one_and_rock_in_zone_zero :: proc(t: ^testing.T) {
	lvl := unr_level()
	defer levels.destroy_level(&lvl)
	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok && p.version == 68, "a UT99 package: %s", message)

	// UT99 kills a player who starts in zone 0 ("fell out of the world").
	for c in ([]string{"PlayerStart", "Light", "MedBox"}) {
		zone, leaf, found := unr_zone_of(&p, c)
		testing.expectf(t, found && zone == 1 && leaf >= 0, "%s stands in the air: zone %d leaf %d", c, zone, leaf)
	}
	zone, leaf, found := unr_zone_of(&p, "ThighPads")
	testing.expectf(t, found && zone == 0 && leaf == -1, "the pickup in the cube is in the rock: zone %d leaf %d", zone, leaf)

	level := unreal.find_export(&p, "Level", "MyLevel")
	testing.expect(t, level != nil, "the level is MyLevel")
	world := unreal.find_export(&p, "Model", "Model0")
	if world == nil {
		testing.expect(t, false, "the compiled level")
		return
	}
	m, mok := unreal.read_model(&p, world)
	testing.expect(t, mok && m.sound && len(m.nodes) > 0, "its nodes point inside its lists")
	for n in m.nodes do if n.count > 14 {
		testing.expectf(t, false, "a node of %d points; the game's own maps keep to 15", n.count)
		break
	}
	brushes := 0
	for &e in p.exports do if unreal.export_class(&p, &e) == "Brush" do brushes += 1
	testing.expectf(t, brushes == 7, "the builder, the room and five solids as brushes for UnrealEd: %d", brushes)
	testing.expectf(t, len(unreal.read_brushes(&p)) == 7, "and each has its polygons")
}

@(test)
unr_export_file_beside_the_t3d_and_never_over_a_stranger :: proc(t: ^testing.T) {
	lvl := unr_level()
	defer levels.destroy_level(&lvl)
	dir := test_temp_path(t)
	unr := strings.concatenate({dir, "/DM-Room.unr"}, context.temp_allocator)
	t3d := strings.concatenate({dir, "/DM-Room.t3d"}, context.temp_allocator)
	ok, message := unreal.export_level(&lvl, unr, .UT99)
	delete(message)
	testing.expectf(t, ok && os.exists(unr) && os.exists(t3d), "an OUT.unr path gives OUT.unr and OUT.t3d: %s", message)
	ok2, message2 := unreal.export_level(&lvl, unr, .UT99)
	delete(message2)
	testing.expect(t, ok2, "writes over its own map")

	before, _ := os.read_entire_file(t3d, context.temp_allocator)
	_ = os.write_entire_file(unr, transmute([]u8)string("someone's map"))
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 3}, forward = {0, 0, 1}})   // a .t3d written now would differ
	ok3, message3 := unreal.export_level(&lvl, unr, .UT99)
	defer delete(message3)
	testing.expect(t, !ok3 && strings.contains(message3, ".unr was not written by odinray"), "a .unr made elsewhere is left alone")
	after, _ := os.read_entire_file(t3d, context.temp_allocator)
	testing.expect(t, string(before) == string(after), "and nothing is written when it is refused")
}

// The game's own walk down the compiled level: every start, light and pickup in the air (zone 1,
// no rock), and the floor under a start solid rock with a hull, so a player stands on it.
@(test)
unr_map_points_as_the_game_finds_them :: proc(t: ^testing.T) {
	lvl := unr_level()
	defer levels.destroy_level(&lvl)
	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok, "a UT99 package: %s", message)
	world := unreal.find_export(&p, "Model", "Model0")
	if world == nil {
		testing.expect(t, false, "the compiled level")
		return
	}
	m, mok := unreal.read_model(&p, world)
	testing.expect(t, mok && len(m.hulls) > 0, "the compiled level has collision hulls")

	starts := 0
	for &e in p.exports {
		class := unreal.export_class(&p, &e)
		switch class {
		case "PlayerStart", "Light", "MedBox", "ThighPads":
		case: continue
		}
		props, _ := unreal.export_props(&p, &e)
		at := unreal.prop_vec(props, "Location")
		zone, solid := unreal.model_point(&m, at)
		if class == "ThighPads" {   // buried in the cube on purpose
			testing.expectf(t, zone == 0 && solid, "the pickup in the cube is in rock: zone %d solid %v", zone, solid)
			continue
		}
		testing.expectf(t, zone == 1 && !solid, "%s at %v is in the air: zone %d solid %v", class, at, zone, solid)
		if class != "PlayerStart" do continue
		starts += 1
		// Its feet are half a player's height below; the floor is 1 unit (48 Unreal units) thick.
		zone, solid = unreal.model_point(&m, at - {0, 0, 39 + 10})
		testing.expectf(t, zone == 0 && solid, "the floor under the start is rock the player stands on: zone %d solid %v", zone, solid)
		zone, solid = unreal.model_point(&m, at - {0, 0, 39 - 1})
		testing.expectf(t, zone == 1 && !solid, "and just above it is air: zone %d solid %v", zone, solid)
	}
	testing.expect(t, starts == 1, "the level's player start")
}

// A floor with a cube on it, a lamp a little above the cube to one side and a faint one in a far corner: the
// floor past the cube lies in the cube's shadow, the floor before it is lit, and the faint lamp
// does not reach the cube's top. Read back from the written map's lightmaps.
@(test)
unr_map_lightmaps_hold_each_lamps_shadows :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	unr_box(&lvl, {0, 0, 0}, {8, 1, 8})
	unr_box(&lvl, {3, 1, 3}, {4, 2, 4})
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {8, 2, 8}, true
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 1}, forward = {1, 0, 0}})
	append(&lvl.lights, levels.Point_Light{position = {1, 2.5, 3.5}, color = {1, 1, 1}, brightness = 2})
	append(&lvl.lights, levels.Point_Light{position = {7.5, 1.2, 0.5}, color = {1, 1, 1}, brightness = 0.001})
	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok, "a UT99 package: %s", message)
	world := unreal.find_export(&p, "Model", "Model0")
	if world == nil {
		testing.expect(t, false, "the compiled level")
		return
	}
	m, mok := unreal.read_model(&p, world)
	testing.expect(t, mok && len(m.lightmaps) > 0 && len(m.light_bits) > 0, "the level has lightmaps")
	lamp, faint := 0, 0
	for &e, i in p.exports {
		if e.name == "Light0" do lamp = i + 1
		if e.name == "Light1" do faint = i + 1
	}
	testing.expect(t, lamp > 0 && faint > 0, "both lamps are actors")

	// The surface facing up whose plane holds the point (Unreal units).
	surface_at :: proc(m: ^unreal.Model, at: [3]f32) -> int {
		for s, i in m.surfs {
			n := m.vectors[s.normal]
			b := m.points[s.base]
			if n.z > 0.99 && abs(at.z - b.z) < 0.5 do return i
		}
		return -1
	}
	U :: proc(p: scene.Vec3) -> [3]f32 { return unreal.to_unreal(p, .UT99) }
	floor := surface_at(&m, U({6, 1, 3.5}))
	top := surface_at(&m, U({3.5, 2, 3.5}))
	testing.expect(t, floor >= 0 && top >= 0 && floor != top, "the floor and the cube's top are surfaces")
	for s in m.surfs do testing.expect(t, s.flags & 0x00400000 == 0, "no surface is unlit")

	lit, listed := unreal.model_lumel(&m, floor, U({1.8, 1, 5}), lamp)
	testing.expectf(t, listed && lit, "the floor before the cube is lit: listed %v lit %v", listed, lit)
	lit, listed = unreal.model_lumel(&m, floor, U({6, 1, 3.5}), lamp)
	testing.expectf(t, listed && !lit, "the floor behind the cube is in its shadow: listed %v lit %v", listed, lit)
	lit, listed = unreal.model_lumel(&m, top, U({3.5, 2, 3.5}), lamp)
	testing.expectf(t, listed && lit, "the cube's top sees the lamp: listed %v lit %v", listed, lit)
	_, listed = unreal.model_lumel(&m, top, U({3.5, 2, 3.5}), faint)
	testing.expect(t, !listed, "the faint lamp does not reach the cube's top")
}

// The sun becomes the level's even light, and a spotlight lights only inside its cone.
@(test)
unr_map_sun_and_spotlight_cone :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	unr_box(&lvl, {0, 0, 0}, {8, 1, 8})
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {8, 3, 8}, true
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 1}, forward = {1, 0, 0}})
	// Straight down from 2 units up, 20 degrees each way: it lights about 0.7 units round its foot.
	append(&lvl.lights, levels.Point_Light{position = {4, 3, 4}, color = {1, 1, 1}, brightness = 2, aim = {0, -1, 0}, spot = math.to_radians(f32(20))})
	ambient :: proc(t: ^testing.T, lvl: ^levels.Level) -> int {
		data := unreal.write_unr(lvl, "DM-Test")
		p, ok, message := unreal.read_package(data)
		defer unreal.destroy_package(&p)
		defer delete(message)
		testing.expectf(t, ok, "a UT99 package: %s", message)
		info := unreal.find_export(&p, "LevelInfo", "LevelInfo0")
		if info == nil do return -1
		props, _ := unreal.export_props(&p, info)
		return unreal.prop_byte(props, "AmbientBrightness")
	}
	testing.expect(t, ambient(t, &lvl) == 0, "without a sun the level has no even light")
	lvl.sun, lvl.have_sun = levels.Sun{dir = {0, 1, 0}, color = {1, 0.9, 0.8}}, true
	testing.expect(t, ambient(t, &lvl) > 0, "the sun lights the level evenly")

	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok, "a UT99 package: %s", message)
	world := unreal.find_export(&p, "Model", "Model0")
	if world == nil {
		testing.expect(t, false, "the compiled level")
		return
	}
	m, _ := unreal.read_model(&p, world)
	spot := 0
	for &e, i in p.exports do if unreal.export_class(&p, &e) == "Spotlight" do spot = i + 1
	floor := -1
	for s, i in m.surfs do if m.vectors[s.normal].z > 0.99 do floor = i
	testing.expect(t, spot > 0 && floor >= 0, "the spotlight and the floor")
	U :: proc(p: scene.Vec3) -> [3]f32 { return unreal.to_unreal(p, .UT99) }
	lit, listed := unreal.model_lumel(&m, floor, U({4, 1, 4}), spot)
	testing.expectf(t, listed && lit, "the floor under the spotlight is lit: listed %v lit %v", listed, lit)
	lit, _ = unreal.model_lumel(&m, floor, U({6, 1, 4}), spot)
	testing.expect(t, !lit, "the floor 2 units aside, outside its cone, is dark")
}

// Each material, flat or patterned, is a texture of the map itself, read back as its picture; the
// faces name their solid's texture, laid on as the T3D export lays it.
@(test)
unr_map_textures_of_its_own :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	append(&lvl.materials, levels.Material{color = {0.8, 0.1, 0.1}})
	append(&lvl.materials, levels.Material{color = {1, 1, 1}, pattern = {kind = .Checker, color_b = {0, 0, 0.5}, scale = 0.5}})
	unr_box(&lvl, {0, 0, 0}, {4, 1, 4})
	unr_box(&lvl, {1, 1, 1}, {2, 2, 2})
	lvl.solids[1].material = 1
	lvl.solids[0].material = 0
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {4, 2, 4}, true
	append(&lvl.spawns, levels.Spawn{position = {3, 1.75, 3}, forward = {1, 0, 0}})
	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok, "a UT99 package: %s", message)

	red := unreal.find_export(&p, "Texture", "odinray_dm_test_m0")
	checker := unreal.find_export(&p, "Texture", "odinray_dm_test_m1")
	testing.expect(t, red != nil && checker != nil && unreal.find_export(&p, "Texture", "odinray_dm_test_world") != nil, "a texture per material and one for the walls, named as in the .t3d")
	if red == nil || checker == nil do return
	pic, pok := unreal.read_texture(&p, red)
	testing.expectf(t, pok && pic.width == 64 && pic.height == 64, "the flat material reads as a 64 x 64 picture: %v %dx%d", pok, pic.width, pic.height)
	if pok {
		want := [3]u8{u8(maths.to_srgb8(0.8)), u8(maths.to_srgb8(0.1)), u8(maths.to_srgb8(0.1))}
		testing.expectf(t, pic.rgba[0] == want[0] && pic.rgba[1] == want[1] && pic.rgba[2] == want[2], "its colour: %v, want %v", pic.rgba[:3], want)
	}
	// every stored size, down to 1 x 1, and each ends where it says
	props, r := unreal.export_props(&p, checker)
	mips := unreal.r_index(&r)
	testing.expectf(t, mips == 7, "7 sizes of the 64 x 64 checker, got %d", mips)
	for _ in 0 ..< mips {
		end := int(unreal.r_u32(&r))
		n := unreal.r_index(&r)
		unreal.r_take(&r, n)
		testing.expectf(t, end == r.at, "a size ends at %d, says %d", r.at, end)
		unreal.r_take(&r, 10)
	}
	_ = props
	cpic, cok := unreal.read_texture(&p, checker)
	colours := map[[3]u8]bool{}
	defer delete(colours)
	if cok do for i := 0; i < len(cpic.rgba); i += 4 do colours[{cpic.rgba[i], cpic.rgba[i + 1], cpic.rgba[i + 2]}] = true
	testing.expectf(t, len(colours) == 2, "the checker keeps its two colours: %d", len(colours))

	world := unreal.find_export(&p, "Model", "Model0")
	if world == nil do return
	m, _ := unreal.read_model(&p, world)
	for s in m.surfs {
		name := unreal.ref_name(&p, s.texture)
		up := m.vectors[s.normal].z > 0.99
		// the cube's top (Unreal z 96) is checker, 64 texels per unit of scale 0.5 times 2: 1.333 texels per Unreal unit
		at := m.points[s.base]
		if up && abs(at.z - 96) < 0.5 {
			testing.expectf(t, name == "odinray_dm_test_m1", "the cube's top names the checker: %s", name)
			tu := m.vectors[s.texture_u]
			testing.expectf(t, abs(tu.x - 64.0 / 48) < 1e-3, "at the .t3d's scale: %v", tu)
		}
		testing.expectf(t, strings.has_prefix(name, "odinray_dm_test_"), "every face names a texture of the map: %s", name)
	}
}

// A wall with a pane flush in it, on a floor, and a metal cube. The pane is seen through and
// solid all through, though nothing shows inside it; the floor under it is whole; the lamp on one
// side lights the floor on the other through it but not through the wall.
@(test)
unr_map_glass_is_clear_and_solid :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	append(&lvl.materials, levels.Material{color = {1, 1, 1}, transmission = 1})
	append(&lvl.materials, levels.Material{color = {0.8, 0.6, 0.3}, metal = 1})
	unr_box(&lvl, {0, 0, 0}, {8, 1, 8})
	unr_box(&lvl, {0, 1, 4}, {3, 3, 4.5})
	unr_box(&lvl, {5, 1, 4}, {8, 3, 4.5})
	unr_box(&lvl, {3, 1, 4}, {5, 3, 4.5})
	unr_box(&lvl, {6, 1, 6}, {7, 2, 7})
	lvl.solids[3].material = 0
	lvl.solids[4].material = 1
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {8, 3, 8}, true
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 1}, forward = {1, 0, 0}})
	append(&lvl.lights, levels.Point_Light{position = {4, 2, 2.5}, color = {1, 1, 1}, brightness = 2})
	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok, "a UT99 package: %s", message)
	world := unreal.find_export(&p, "Model", "Model0")
	if world == nil {
		testing.expect(t, false, "the compiled level")
		return
	}
	m, _ := unreal.read_model(&p, world)
	U :: proc(p: scene.Vec3) -> [3]f32 { return unreal.to_unreal(p, .UT99) }
	for q in ([]scene.Vec3{{4, 2, 4.25}, {3.05, 1.05, 4.05}, {4.95, 2.95, 4.45}}) {
		_, solid := unreal.model_point(&m, U(q))
		testing.expectf(t, solid, "the pane is solid at %v", q)
	}
	for q in ([]scene.Vec3{{4, 2, 3.95}, {4, 2, 4.55}, {4, 3.05, 4.25}}) {
		_, solid := unreal.model_point(&m, U(q))
		testing.expectf(t, !solid, "and air just off it at %v", q)
	}

	clear, floor := 0, -1
	floor_area := f32(0)
	for n in m.nodes {
		s := m.surfs[n.surf]
		b := m.points[s.base]
		if s.flags & unreal.PF_TRANSLUCENT != 0 do clear += 1
		if m.vectors[s.normal].z < 0.99 || abs(b.z - 48) > 0.5 || s.flags & unreal.PF_INVISIBLE != 0 do continue
		floor = n.surf
		pts := make([][3]f32, n.count, context.temp_allocator)
		for k in 0 ..< n.count do pts[k] = m.points[m.verts[n.vert_pool + k]]
		c: scene.Vec3
		for k in 1 ..< len(pts) - 1 do c += maths.cross(scene.Vec3(pts[k] - pts[0]), scene.Vec3(pts[k + 1] - pts[0]))
		floor_area += maths.length(c) / 2 / (48 * 48)
	}
	testing.expect(t, clear >= 3, "the pane's two sides and its top are translucent")
	testing.expectf(t, abs(floor_area - (64 - 3 - 1)) < 0.05, "the floor goes on under the pane: %v square units", floor_area)

	lamp := 0
	for &e, i in p.exports do if e.name == "Light0" do lamp = i + 1
	lit, _ := unreal.model_lumel(&m, floor, U({4, 1, 5.5}), lamp)
	testing.expect(t, lit, "light passes the pane")
	lit, _ = unreal.model_lumel(&m, floor, U({0.7, 1, 5}), lamp)
	testing.expect(t, !lit, "and not the wall")

	// The metal cube's painted reflection goes on round its edge from one side to the next, and is
	// lighter above than at its horizon; its lumels are as close as the other walls'.
	Side :: struct { at: [2]f32, lumels: int }
	side_at :: proc(p: ^unreal.Package, m: ^unreal.Model, n, q: [3]f32) -> (out: Side, found: bool) {
		for s in m.surfs {
			b := m.points[s.base]
			if unreal.ref_name(p, s.texture) != "odinray_dm_test_m1" || maths.dot(scene.Vec3(m.vectors[s.normal]), scene.Vec3(n)) < 0.99 do continue
			d := scene.Vec3(q - b)
			out.at = {maths.dot(d, scene.Vec3(m.vectors[s.texture_u])), maths.dot(d, scene.Vec3(m.vectors[s.texture_v]))}
			if s.lightmap >= 0 do out.lumels = m.lightmaps[s.lightmap].size.x
			return out, true
		}
		return
	}
	edge := U({7, 1.5, 6})
	east := unreal.to_unreal_dir({1, 0, 0})
	north := unreal.to_unreal_dir({0, 0, -1})
	a, aok := side_at(&p, &m, east, edge)
	b, bok := side_at(&p, &m, north, edge)
	turn := abs(a.at.x - b.at.x)
	turn = min(turn, abs(turn - 64))
	testing.expectf(t, aok && bok && abs(a.at.y - b.at.y) < 0.01, "the horizon is level: %v %v", a, b)
	testing.expectf(t, turn < 5, "the picture goes on round the edge: %v texels apart", turn)
	testing.expectf(t, a.lumels >= 2, "the cube's side has lumels: %d", a.lumels)
	shine := unreal.find_export(&p, "Texture", "odinray_dm_test_m1")
	pic, pok := unreal.read_texture(&p, shine)
	testing.expect(t, pok && pic.rgba[0] > pic.rgba[33 * 64 * 4], "light above, dark at the horizon")
}

// A box with No collision, standing on the floor and half inside a solid box.
@(test)
unr_map_no_collision_is_seen_and_walked_through :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	unr_box(&lvl, {0, 0, 0}, {8, 1, 8})
	unr_box(&lvl, {2, 1, 2}, {4, 3, 4})
	unr_box(&lvl, {5, 1, 5}, {6, 3, 6})
	lvl.solids[1].surface = .No_Collision
	unr_box(&lvl, {3, 1, 2.5}, {5, 2, 3.5})
	lvl.lo, lvl.hi, lvl.have_bounds = {0, 0, 0}, {8, 3, 8}, true
	append(&lvl.spawns, levels.Spawn{position = {1, 1.75, 1}, forward = {1, 0, 0}})
	append(&lvl.lights, levels.Point_Light{position = {4, 2.8, 5}, color = {1, 1, 1}, brightness = 2})
	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok, "a package: %s", message)
	world := unreal.find_export(&p, "Model", "Model0")
	if world == nil {
		testing.expect(t, false, "the compiled level")
		return
	}
	m, _ := unreal.read_model(&p, world)
	U :: proc(p: scene.Vec3) -> [3]f32 { return unreal.to_unreal(p, .UT99) }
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
