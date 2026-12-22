// SPDX-License-Identifier: GPL-2.0-or-later
// Unreal T3D maps both ways (UT99 and UT2004), from T3D text written here: no game data.
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/unreal"
import "src:levels"
import "src:scene"
import "src:scenefile"

// A floor, a crate, a player start facing +x, a health pack and a lamp.
@(private = "file")
t3d_room :: proc() -> scene.Scene {
	s := scene.default_scene()
	for &n in s.nodes do n.hidden = true
	grey := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {0, -0.5, 0}, grey)
	scene.add_node(&s, "Crate", scene.Shape(scene.Box{size = {1, 1, 1}}), {2, 0.5, 1}, grey)
	start := scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {1, 0, -2}, grey)
	scene.find_node(&s, start).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	scene.add_node(&s, "Health", scene.Node_Kind(scene.Item{kind = .Health}), {-2, 0.5, 2}, grey)
	scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 0.5, 0.25}, brightness = 2, radius = 0.1}), {0, 3, 0}, grey)
	return s
}

// A lamp that lights a room in odinray lights it in the game: seen in UT99, a lamp of 13 at
// LightRadius 27 and LightBrightness 77 lit the Red Room evenly; radius 8 left it black and
// radius 48 at 123 washed it out.
@(test)
t3d_lamp_reach_lights_a_room :: proc(t: ^testing.T) {
	bright, radius := unreal.unreal_light(13 * levels.LAMP_LIGHT, .UT99)
	testing.expect_value(t, radius, f32(27))
	testing.expect_value(t, bright, f32(77))
	_, wide := unreal.unreal_light(13 * levels.LAMP_LIGHT, .UT2004)
	testing.expect(t, wide > radius, "UT2004's bigger units need a longer reach")
	weak, _ := unreal.unreal_light(0.001, .UT99)
	testing.expect_value(t, weak, f32(32))   // never so dim the editor shows nothing
}

// A stock light (radius 64, brightness 64) comes in as a lamp of about 13 in UT2004 and more in
// UT99, whose units are smaller: the strength a room-lighting lamp has in odinray.
@(test)
package_light_is_a_room_lamp :: proc(t: ^testing.T) {
	lamp04 := unreal.light_brightness(64, 64, 60) / levels.LAMP_LIGHT
	testing.expectf(t, lamp04 > 10 && lamp04 < 16, "UT2004 stock light is lamp %v", lamp04)
	testing.expect(t, unreal.light_brightness(64, 64, 48) > unreal.light_brightness(64, 64, 60), "the same light reaches further in odinray units in UT99")
	testing.expect(t, unreal.light_brightness(128, 64, 60) > unreal.light_brightness(64, 64, 60), "brighter is brighter")
	testing.expect(t, unreal.light_brightness(64, 16, 60) < unreal.light_brightness(64, 64, 60) / 8, "a short reach is a much weaker lamp")
}

@(test)
t3d_units_and_yaw_turn_back :: proc(t: ^testing.T) {
	p := scene.Vec3{1.5, 2, -3}
	for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
		testing.expect(t, linalg.length(unreal.from_unreal(unreal.to_unreal(p, game), game) - p) < 1e-5, "to and from Unreal")
	}
	testing.expect(t, unreal.to_unreal({0, 1, 0}, .UT99) == {0, 0, 48}, "odinray up is Unreal Z, 48 units to one")
	testing.expect(t, unreal.to_unreal({1, 0, 0}, .UT2004).x == 60, "UT2004 is 1.25 times UT99")
	for yaw in ([4]i32{0, 16384, 32768, 49152}) {
		testing.expectf(t, unreal.unreal_yaw(unreal.forward_from_yaw(f32(yaw))) == yaw, "yaw %d turns back", yaw)
	}
}

@(test)
t3d_item_classes_cover_each_kind_and_read_back :: proc(t: ^testing.T) {
	for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
		for kind in scene.Item_Kind {
			class := unreal.item_class(game, kind)
			if class == "" do continue
			back, ok := unreal.item_kind_for_class(class, game)
			testing.expectf(t, ok && unreal.item_class(game, back) == class, "%v %v: %s reads back as a kind with the same class", game, kind, class)
		}
	}
	testing.expect(t, unreal.item_class(.UT99, .Rocket_Launcher) == "UT_Eightball", "UT99 rocket launcher")
	testing.expect(t, unreal.item_class(.UT2004, .Mega_Health) == "SuperHealthPack", "UT2004 mega health")
	kind, ok := unreal.item_kind_for_class("XPickups.SuperHealthPack")
	testing.expect(t, ok && kind == .Mega_Health, "a class with its package")
	kind, ok = unreal.item_kind_for_class("botpack.medbox")
	testing.expect(t, ok && kind == .Health, "any case")
	kind, _ = unreal.item_kind_for_class("HealthPack", .UT2004)
	testing.expect(t, kind == .Health, "HealthPack is plain health in UT2004")
	kind, _ = unreal.item_kind_for_class("HealthPack")
	testing.expect(t, kind == .Mega_Health, "and the big keg in UT99")
	// Older classes stock UT99 maps place are read too (any case, with or without a package),
	// but never written.
	aliases := [?]struct { class: string, kind: scene.Item_Kind }{
		{"SniperRifle", .Railgun}, {"BulletBox", .Slugs}, {"Botpack.ripper", .Plasma_Gun},
		{"bladehopper", .Cells}, {"enforcer", .Machine_Gun}, {"EClip", .Bullets},
		{"UnrealShare.ShieldBelt", .Battle_Suit}, {"Armor", .Heavy_Armor}, {"FlakBox", .Shells},
		{"RocketCan", .Rockets}, {"GESBioRifle", .Grenade_Launcher}, {"Bandages", .Small_Health},
	}
	for a in aliases {
		kind, ok = unreal.item_kind_for_class(a.class)
		testing.expectf(t, ok && kind == a.kind, "%s reads as %v, got %v", a.class, a.kind, kind)
		short := a.class[strings.last_index_byte(a.class, '.') + 1:]
		for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
			for k in scene.Item_Kind do testing.expectf(t, !strings.equal_fold(unreal.item_class(game, k), short), "%s is never written", a.class)
		}
	}
	_, ok = unreal.item_kind_for_class("SCUBAGear")
	testing.expect(t, !ok, "no kind fits the scuba gear")
	_, ok = unreal.item_kind_for_class("PathNode")
	testing.expect(t, !ok, "not a pickup")
}

@(test)
t3d_export_writes_brushes_actors_and_unreal_winding :: proc(t: ^testing.T) {
	s := t3d_room()
	defer scene.destroy(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
		text := unreal.write_t3d(&lvl, game, "odinray_room")
		defer delete(text)
		testing.expect(t, strings.has_prefix(text, "Begin Map\nBegin Actor Class=Brush Name=Brush\n"), "the builder brush comes first")
		first_csg := strings.index(text, "CsgOper=")
		testing.expect(t, first_csg >= 0 && strings.has_prefix(text[first_csg:], "CsgOper=CSG_Subtract"), "then the room is carved out of the rock")
		testing.expectf(t, strings.count(text, "CsgOper=CSG_Add") == len(lvl.solids), "one add brush per solid (%d)", len(lvl.solids))
		testing.expect(t, strings.count(text, "Class=PlayerStart") == 1, "the player start")
		testing.expect(t, strings.contains(text, "Rotation=(Yaw=0)") || strings.contains(text, "Rotation=(Yaw=32768)") || strings.contains(text, "Yaw="), "facing")
		health := "Class=MedBox" if game == .UT99 else "Class=HealthPack"
		testing.expectf(t, strings.contains(text, health), "%v health is %s", game, health)
		testing.expect(t, strings.contains(text, "Class=Light") && strings.contains(text, "LightSaturation="), "the lamp")
		tex := "Texture=odinray_room_m" if game == .UT99 else "Texture=odinray_room.m"
		testing.expectf(t, strings.contains(text, tex), "%v textures: %s", game, tex)

		// Every polygon is wound so Unreal's normal, (v1 - v0) x (v2 - v0) summed, is the Normal line's.
		polys, bad := 0, 0
		rest := text
		normal: scene.Vec3
		verts: [dynamic]scene.Vec3
		defer delete(verts)
		for raw in strings.split_lines_iterator(&rest) {
			line := strings.trim_space(raw)
			if strings.has_prefix(line, "Normal") do normal = t3d_test_vector(line)
			if strings.has_prefix(line, "Vertex") do append(&verts, t3d_test_vector(line))
			if line == "End Polygon" {
				sum: scene.Vec3
				for i in 2 ..< len(verts) do sum += linalg.cross(verts[i - 1] - verts[0], verts[i] - verts[0])
				if linalg.dot(linalg.normalize0(sum), normal) < 0.99 do bad += 1
				polys += 1
				clear(&verts)
			}
		}
		testing.expectf(t, polys >= 6 * (len(lvl.solids) + 2) && bad == 0, "%d polygons, %d wound the wrong way", polys, bad)
	}
}

@(test)
t3d_export_reads_back_as_the_same_level :: proc(t: ^testing.T) {
	s := t3d_room()
	defer scene.destroy(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
		text := unreal.write_t3d(&lvl, game, "odinray_room")
		defer delete(text)
		testing.expect(t, unreal.t3d_game_guess(text) == game, "the game is told from the file")
		imp, summary, ok, message := unreal.read_t3d_level(text, game)
		defer levels.destroy_imported_level(&imp)
		defer delete(summary)
		defer delete(message)
		testing.expectf(t, ok, "reads: %s", message)
		testing.expectf(t, len(imp.models) == len(lvl.solids) + 1, "the room and each solid, not the builder brush: %d", len(imp.models))
		testing.expect(t, strings.contains(summary, "not carved"), "the summary says brushes are not carved")
		testing.expect(t, len(imp.spawns) == 1 && linalg.length(imp.spawns[0].position - lvl.spawns[0].position) < 1e-3, "the start where it was")
		testing.expect(t, len(imp.spawns) == 1 && linalg.dot(imp.spawns[0].forward, lvl.spawns[0].forward) > 0.999, "facing the same way")
		testing.expect(t, len(imp.items) == 1 && imp.items[0].kind == .Health && linalg.length(imp.items[0].position - lvl.items[0].position) < 1e-3, "the health pack")
		testing.expect(t, len(imp.lights) == 1 && linalg.length(imp.lights[0].position - lvl.lights[0].position) < 1e-3, "the lamp")
		if len(imp.lights) == 1 {
			testing.expectf(t, linalg.length(imp.lights[0].color - lvl.lights[0].color) < 0.02, "its colour: %v vs %v", imp.lights[0].color, lvl.lights[0].color)
		}
		// The crate comes back as a solid of the same size whose faces look out; the room's look in.
		for m, mi in imp.models {
			lo, hi := m.positions[0], m.positions[0]
			centre: scene.Vec3
			for p in m.positions {
				lo, hi = linalg.min(lo, p), linalg.max(hi, p)
				centre += p
			}
			centre /= f32(len(m.positions))
			out_faces := 0
			for f in m.faces {
				pts := make([]scene.Vec3, f.count, context.temp_allocator)
				for i in 0 ..< int(f.count) do pts[i] = m.positions[m.corners[int(f.first) + i].vertex]
				n: scene.Vec3
				for i in 2 ..< len(pts) do n += linalg.cross(pts[i - 1] - pts[0], pts[i] - pts[0])
				if linalg.dot(n, pts[0] - centre) > 0 do out_faces += 1
			}
			if mi == 0 {
				testing.expectf(t, out_faces == 0, "the room's %d faces look inward", len(m.faces))
			} else {
				testing.expectf(t, out_faces == len(m.faces), "solid %d: %d of %d faces look outward", mi, out_faces, len(m.faces))
			}
			if linalg.length(hi - lo - {1, 1, 1}) < 1e-3 {
				testing.expect(t, linalg.length((lo + hi) / 2 - scene.Vec3{2, 0.5, 1}) < 1e-3, "the crate is where it was")
			}
		}
	}
}

@(test)
t3d_import_places_brushes_and_reads_ut2004_actors :: proc(t: ^testing.T) {
	// UnrealEd's layout: a builder brush, a moved, scaled and turned subtract brush, an add brush,
	// a spotlight, a start facing +y and pickups (one with its package), and a path node.
	text := `Begin Map
Begin Actor Class=Brush Name=Brush
    Begin Brush Name=Brush
       Begin PolyList
          Begin Polygon
             Vertex   +00000.000000,+00000.000000,+00000.000000
             Vertex   +00000.000000,+00010.000000,+00000.000000
             Vertex   +00010.000000,+00000.000000,+00000.000000
          End Polygon
       End PolyList
    End Brush
End Actor
Begin Actor Class=Brush Name=Brush3
    CsgOper=CSG_Subtract
    MainScale=(Scale=(X=2.000000),SheerAxis=SHEER_ZX)
    Location=(X=600.000000,Z=60.000000)
    PrePivot=(X=10.000000)
    Rotation=(Yaw=16384)
    Begin Brush Name=Model3
       Begin PolyList
          Begin Polygon Texture=GenFloor.Base.Tile Flags=0
             Origin   +00010.000000,+00000.000000,+00000.000000
             Normal   +00000.000000,+00000.000000,-00001.000000
             TextureU +00001.000000,+00000.000000,+00000.000000
             TextureV +00000.000000,+00001.000000,+00000.000000
             Vertex   +00010.000000,+00000.000000,+00000.000000
             Vertex   +00040.000000,+00000.000000,+00000.000000
             Vertex   +00040.000000,+00030.000000,+00000.000000
             Vertex   +00010.000000,+00030.000000,+00000.000000
          End Polygon
       End PolyList
    End Brush
    Brush=Model'myLevel.Model3'
End Actor
Begin Actor Class=Spotlight Name=Spotlight0
    LightBrightness=128.000000
    LightHue=170
    LightSaturation=0
    LightCone=128
    Rotation=(Pitch=-16384)
    Location=(Y=-120.000000,Z=300.000000)
End Actor
Begin Actor Class=PlayerStart Name=PlayerStart0
    Location=(X=60.000000,Y=0.000000,Z=44.000000)
    Rotation=(Yaw=16384)
End Actor
Begin Actor Class=XPickups.SuperHealthPack Name=SuperHealthPack0
    Location=(X=120.000000)
End Actor
Begin Actor Class=RocketLauncherPickup Name=RocketLauncherPickup0
End Actor
Begin Actor Class=PathNode Name=PathNode0
End Actor
End Map
`
	game := unreal.t3d_game_guess(text)
	testing.expect(t, game == .UT2004, "Package.Texture names mean UT2004")
	imp, summary, ok, message := unreal.read_t3d_level(text, game)
	defer levels.destroy_imported_level(&imp)
	defer delete(summary)
	defer delete(message)
	testing.expectf(t, ok, "reads: %s", message)
	testing.expectf(t, len(imp.models) == 1 && len(imp.models[0].faces) == 1, "the builder brush is left out: %d models", len(imp.models))
	if len(imp.models) == 1 {
		m := imp.models[0]
		// Local (10..40, 0..30, 0): less the pivot (0..30), scaled 2 in X (0..60), turned a quarter
		// to +Y (x 0..-30, y 0..60), moved by (600, 0, 60): Unreal x 570..600, y 0..60, z 60.
		lo, hi := m.positions[0], m.positions[0]
		for p in m.positions do lo, hi = linalg.min(lo, p), linalg.max(hi, p)
		want_lo := unreal.from_unreal({570, 0, 60}, .UT2004)
		want_hi := unreal.from_unreal({600, 60, 60}, .UT2004)
		testing.expectf(t, linalg.length(lo - linalg.min(want_lo, want_hi)) < 1e-3 && linalg.length(hi - linalg.max(want_lo, want_hi)) < 1e-3, "placed: %v..%v", lo, hi)
		testing.expect(t, len(imp.textures) == 1 && imp.textures[0].name == "GenFloor.Base.Tile", "its texture by name")
	}
	testing.expect(t, len(imp.spawns) == 1 && linalg.length(imp.spawns[0].position - unreal.from_unreal({60, 0, 44}, .UT2004)) < 1e-4, "the start stands on the floor, its middle 0.75 up")
	testing.expect(t, len(imp.spawns) == 1 && linalg.length(imp.spawns[0].forward - scene.Vec3{0, 0, 1}) < 1e-4, "Yaw 16384 faces Unreal +Y, odinray +z")
	testing.expect(t, len(imp.items) == 2 && imp.items[0].kind == .Mega_Health && imp.items[1].kind == .Rocket_Launcher, "both pickups")
	if len(imp.lights) == 1 {
		l := imp.lights[0]
		testing.expect(t, abs(l.brightness - 1) < 1e-4, "LightBrightness 128 is brightness 1")
		testing.expectf(t, l.color.z > 0.99 && l.color.x < 0.05, "hue 170 is blue: %v", l.color)
		testing.expectf(t, l.aim.y < -0.99, "pitched straight down: %v", l.aim)
		testing.expectf(t, abs(l.spot - math.PI / 3) < 1e-3, "cone 128 is 60 degrees each side: %v", l.spot)
	} else {
		testing.expect(t, false, "one light")
	}
	testing.expect(t, strings.contains(summary, "PathNode"), "what was not read is named")

	_, _, bad_ok, bad_message := unreal.read_t3d_level("Begin Map\nEnd Map\n", .UT99)
	defer delete(bad_message)
	testing.expect(t, !bad_ok && bad_message != "", "an empty map is refused with a reason")
}

@(test)
t3d_export_file_beside_the_scene_and_never_over_a_stranger :: proc(t: ^testing.T) {
	s := t3d_room()
	defer scene.destroy(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	dir := test_temp_path(t)
	bsp := strings.concatenate({dir, "/room.bsp"}, context.temp_allocator)
	t3d := strings.concatenate({dir, "/room.t3d"}, context.temp_allocator)
	ok, message := unreal.export_level(&lvl, bsp, .UT99)
	defer delete(message)
	testing.expectf(t, ok && os.exists(t3d), "writes room.t3d: %s", message)
	ok2, message2 := unreal.export_level(&lvl, bsp, .UT2004)
	defer delete(message2)
	testing.expect(t, ok2, "writes over its own .t3d")

	other := strings.concatenate({dir, "/mine.t3d"}, context.temp_allocator)
	_ = os.write_entire_file(other, transmute([]u8)string("Begin Map\nEnd Map\n"))
	ok3, message3 := unreal.export_level(&lvl, strings.concatenate({dir, "/mine.bsp"}, context.temp_allocator), .UT99)
	defer delete(message3)
	testing.expect(t, !ok3 && strings.contains(message3, "not written by odinray"), "a .t3d made elsewhere is left alone")
}

@(private = "file")
t3d_test_vector :: proc(line: string) -> scene.Vec3 {
	sp := strings.index_byte(line, ' ')
	parts := strings.split(strings.trim_space(line[sp:]), ",", context.temp_allocator)
	v: scene.Vec3
	for p, i in parts[:3] do v[i] = f32(strconv_f64(p))
	return v
}

@(private = "file")
strconv_f64 :: proc(s: string) -> f64 {
	v, _ := strconv.parse_f64(strings.trim_space(s))
	return v
}

@(test)
t3d_export_welds_points_unrealed_would_collapse :: proc(t: ^testing.T) {
	// A corner twice, a hair apart, and the last point back on the first.
	square := []scene.Vec3{{0, 0, 0}, {64, 0, 0}, {64, 0.0001, 0}, {64, 64, 0}, {0, 64, 0}, {0.004, 0, 0}}
	welded := unreal.weld_polygon(square)
	testing.expectf(t, len(welded) == 4, "a square keeps its four corners: %v", welded)
	sliver := []scene.Vec3{{0, 0, 0}, {0.003, 0, 0}, {10, 0, 0}, {10.002, 0.001, 0}}
	testing.expect(t, len(unreal.weld_polygon(sliver)) < 3, "a sliver is left with under three points, so it is not written")

	// The hall (round pillars, balls): no polygon has two neighbouring points closer than 0.01.
	s: scene.Scene
	defer scene.destroy(&s)
	ok, msg := scenefile.load("examples/hall.odinray", &s)
	defer delete(msg)
	testing.expectf(t, ok, "hall loads: %s", msg)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	text := unreal.write_t3d(&lvl, .UT99, "odinray_hall")
	defer delete(text)
	polys, close_pairs := 0, 0
	verts: [dynamic]scene.Vec3
	defer delete(verts)
	rest := text
	for raw in strings.split_lines_iterator(&rest) {
		line := strings.trim_space(raw)
		if strings.has_prefix(line, "Vertex") do append(&verts, t3d_test_vector(line))
		if line == "End Polygon" {
			if len(verts) < 3 do close_pairs += 1
			for i in 0 ..< len(verts) {
				if linalg.length(verts[i] - verts[(i + 1) % len(verts)]) < 0.01 do close_pairs += 1
			}
			polys += 1
			clear(&verts)
		}
	}
	testing.expectf(t, polys > 100 && close_pairs == 0, "%d polygons, %d with points closer than 0.01 or under three points", polys, close_pairs)
}

// A tube on a floor and a ball, away from the middle, at both games' scales: no polygon has two
// points closer than 0.01 or under three points, and no two brushes write one corner a hair apart
// (UnrealEd's CSG cut slivers there: 'FPoly::Fix: Collapsed a point' in UT2004).
@(test)
t3d_export_brushes_share_corners_exactly :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	grey := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 1, 8}}), {34.8, 6.4, -19.2}, grey)
	scene.add_node(&s, "Tube", scene.Shape(scene.Cylinder{radius = 0.7, height = 4}), {34.8, 8.9, -19.2}, grey)
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1.3}), {32.1, 8.2, -17.3}, grey)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
		text := unreal.write_t3d(&lvl, game, "odinray_tube")
		defer delete(text)
		polys, bad_polys, near := 0, 0, 0
		all, verts: [dynamic]scene.Vec3
		defer delete(all)
		defer delete(verts)
		rest := text
		for raw in strings.split_lines_iterator(&rest) {
			line := strings.trim_space(raw)
			if strings.has_prefix(line, "Vertex") do append(&verts, t3d_test_vector(line))
			if line == "End Polygon" {
				bad := len(verts) < 3
				for a, i in verts do for b in verts[i + 1:] do if linalg.length(a - b) < 0.01 do bad = true
				if bad do bad_polys += 1
				append(&all, ..verts[:])
				polys += 1
				clear(&verts)
			}
		}
		for a, i in all do for b in all[i + 1:] {
			d := linalg.length(a - b)
			if d > 0 && d < 0.01 do near += 1
		}
		testing.expectf(t, polys > 50 && bad_polys == 0, "%v: %d polygons, %d with points closer than 0.01 or under three", game, polys, bad_polys)
		testing.expectf(t, near == 0, "%v: %d pairs of points between 0 and 0.01 apart", game, near)
	}
}

// A floor with a jump pad (landing higher up) and a teleporter (its destination turned).
@(private = "file")
t3d_pads_room :: proc() -> scene.Scene {
	s := t3d_room()
	h: scene.History
	defer scene.history_destroy(&h)
	grey := scene.Material_ID(0)
	pad := scene.add_link_pair(&s, &h, false, {-2, 0, -2}, {1, 0, 0}, grey)
	land := scene.find_node(&s, pad).kind.(scene.Jump_Pad).landing
	scene.find_node(&s, land).xform.position = {3, 2.5, -1}
	tele := scene.add_link_pair(&s, &h, true, {2, 0, 3}, {0, 0, -1}, grey)
	dest := scene.find_node(&s, tele).kind.(scene.Teleporter).destination
	scene.find_node(&s, dest).xform.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	return s
}

// A start or an arrival on or near a floor is lifted to standing height; one that stands, or hangs in
// the air, stays.
@(test)
starts_and_arrivals_are_lifted_to_stand :: proc(t: ^testing.T) {
	s := t3d_pads_room()
	defer scene.destroy(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	stood := lvl.teleports[0].destination
	lvl.spawns[0].position.y = scene.ROOM_PLAYER_HEIGHT
	starts, arrivals := unreal.lift_players(&lvl)
	testing.expect(t, starts == 0 && arrivals == 0 && lvl.teleports[0].destination == stood, "where odinray puts them, they stand")
	for low in ([]f32{0, 0.05, 0.4, 0.74, -0.2}) {
		lvl.teleports[0].destination = {stood.x, stood.y - scene.ARRIVAL_HEIGHT + low, stood.z}
		lvl.spawns[0].position.y = low
		starts, arrivals = unreal.lift_players(&lvl)
		testing.expect(t, starts == 1 && arrivals == 1, "too low: lifted")
		testing.expectf(t, abs(lvl.spawns[0].position.y - scene.ROOM_PLAYER_HEIGHT) < 1e-3, "the start from %v: %v", low, lvl.spawns[0].position.y)
		testing.expectf(t, abs(lvl.teleports[0].destination.y - stood.y) < 1e-3, "from %v to standing height: %v", low, lvl.teleports[0].destination.y)
	}
	lvl.teleports[0].destination.y = stood.y + 2
	_, arrivals = unreal.lift_players(&lvl)
	testing.expect(t, arrivals == 0, "in the air it stays")
	for &solid in lvl.solids do solid.surface = .No_Collision
	lvl.spawns[0].position.y -= 0.3
	starts, _ = unreal.lift_players(&lvl)
	testing.expect(t, starts == 0, "nobody stands on what is walked through")

	// In both games the player's whole height is then clear of the floor.
	for game in ([]quake.Item_Game{.UT99, .UT2004}) {
		at := unreal.to_unreal(stood, game) + unreal.start_lift(game)
		floor := unreal.to_unreal(stood - {0, scene.ARRIVAL_HEIGHT, 0}, game)
		testing.expectf(t, at.z - unreal.player_half_height(game) >= floor.z + 0.9, "%v: feet %v over the floor", game, at.z - unreal.player_half_height(game) - floor.z)
	}
}

@(test)
t3d_jump_pads_and_teleporters_go_both_ways :: proc(t: ^testing.T) {
	s := t3d_pads_room()
	defer scene.destroy(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect(t, len(lvl.jumps) == 1 && len(lvl.teleports) == 1, "the scene has a pad and a teleporter")
	for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
		text := unreal.write_t3d(&lvl, game, "odinray_room")
		defer delete(text)
		if game == .UT99 {
			testing.expect(t, strings.contains(text, "Class=Kicker") && strings.contains(text, "KickVelocity=(") && strings.contains(text, "bKillVelocity=True"), "UT99: a Kicker")
			testing.expect(t, strings.contains(text, "Event=\"odinray_land0\"") && strings.contains(text, "Tag=\"odinray_land0\""), "naming a JumpSpot at its landing")
		} else {
			testing.expect(t, strings.contains(text, "Class=UTJumpPad") && strings.contains(text, "JumpTarget=JumpSpot'MyLevel.JumpSpot0'") &&
				strings.contains(text, "Class=JumpSpot Name=JumpSpot0"), "UT2004: a UTJumpPad aimed at its JumpSpot")
		}
		testing.expect(t, strings.count(text, "Class=Teleporter") == 2 && strings.contains(text, "URL=\"odinray_to0\"") && strings.contains(text, "Tag=\"odinray_to0\""), "a teleporter pair")

		imp, summary, ok, message := unreal.read_t3d_level(text, game)
		defer levels.destroy_imported_level(&imp)
		defer delete(summary)
		defer delete(message)
		testing.expectf(t, ok, "reads: %s", message)
		testing.expectf(t, !strings.contains(summary, "JumpSpot") && !strings.contains(summary, "Teleporter"), "nothing of them is ignored: %s", summary)
		if len(imp.jumps) == 1 {
			testing.expectf(t, linalg.length(imp.jumps[0].position - lvl.jumps[0].position) < 1e-3, "%v pad where it was: %v", game, imp.jumps[0].position)
			testing.expectf(t, linalg.length(imp.jumps[0].landing - lvl.jumps[0].landing) < 0.02, "%v lands where it did: %v vs %v", game, imp.jumps[0].landing, lvl.jumps[0].landing)
		} else {
			testing.expectf(t, false, "%v: one pad, got %d", game, len(imp.jumps))
		}
		if len(imp.teleports) == 1 {
			tp, want := imp.teleports[0], lvl.teleports[0]
			testing.expect(t, linalg.length(tp.position - want.position) < 1e-3 && linalg.length(tp.destination - want.destination) < 1e-3, "the teleporter and where it sends")
			testing.expect(t, linalg.dot(tp.forward, want.forward) > 0.999, "facing the same way there")
		} else {
			testing.expectf(t, false, "%v: one teleporter, got %d", game, len(imp.teleports))
		}

		// Into a scene: a pad and a teleporter, each linked to its arrival, that describe the same again.
		back := scene.default_scene()
		defer scene.destroy(&back)
		for &n in back.nodes do n.hidden = true
		res, aok, amsg := levels.add_imported_level(&back, nil, &imp)
		defer levels.destroy_import_result(&res)
		defer delete(amsg)
		testing.expect(t, aok, "added to a scene")
		again := levels.describe_scene(&back)
		defer levels.destroy_level(&again)
		testing.expect(t, len(again.jumps) == 1 && len(again.teleports) == 1 && again.skipped.unlinked == 0, "the scene's pad and teleporter are linked")
		if len(again.jumps) == 1 && len(again.teleports) == 1 {
			testing.expect(t, linalg.length(again.jumps[0].landing - lvl.jumps[0].landing) < 0.02, "and land where they did")
			testing.expect(t, linalg.dot(again.teleports[0].forward, lvl.teleports[0].forward) > 0.999, "and face where they did")
		}
	}
}

@(test)
t3d_kick_landing_comes_back_to_its_height :: proc(t: ^testing.T) {
	// A pad with no landing named: its throw comes back down to the height it left.
	for game in ([2]quake.Item_Game{.UT99, .UT2004}) {
		v, _ := quake.jump_arc({100, 100, 50}, {900, 100, 50}, unreal.UNREAL_GRAVITY, unreal.pad_rise(game))
		got := unreal.kick_landing({100, 100, 50}, v, game)
		testing.expectf(t, linalg.length(got - scene.Vec3{900, 100, 50}) < 0.5, "%v: a level throw lands where it was aimed: %v", game, got)
	}
	up := unreal.kick_landing({10, 20, 30}, {0, 0, 800}, .UT99)
	testing.expect(t, linalg.length(up - scene.Vec3{10, 20, 30}) < 1e-4, "straight up comes down where it left")
	// AS-HiSpeed's Kicker, thrown mostly sideways: along its throw, at its own height.
	got := unreal.kick_landing({0, 0, 0}, {-1024, 0, 256}, .UT99)
	testing.expectf(t, got.x < -100 && abs(got.y) < 1e-3 && abs(got.z) < 1e-3, "a sideways kick lands along its throw: %v", got)
}

@(test)
t3d_reads_ut99_kickers_and_teleporters_written_by_unrealed :: proc(t: ^testing.T) {
	text := `Begin Map
Begin Actor Class=Kicker Name=Kicker0
     KickVelocity=(X=-1024.000000,Z=256.000000)
     Location=(X=-480.000000,Y=0.000000,Z=96.000000)
     CollisionRadius=320.000000
     CollisionHeight=96.000000
End Actor
Begin Actor Class=Teleporter Name=Teleporter0
     URL="RtowerD"
     Tag="RtowerS"
     Location=(X=96.000000,Y=-48.000000,Z=39.000000)
End Actor
Begin Actor Class=Teleporter Name=Teleporter1
     URL="RtowerS"
     Tag="RtowerD"
     Location=(X=-960.000000,Y=480.000000,Z=-201.000000)
     Rotation=(Yaw=16384)
End Actor
Begin Actor Class=Teleporter Name=Teleporter2
     URL="DM-Deck16][#Start"
     Tag="Away"
End Actor
End Map
`
	imp, summary, ok, message := unreal.read_t3d_level(text, .UT99)
	defer levels.destroy_imported_level(&imp)
	defer delete(summary)
	defer delete(message)
	testing.expectf(t, ok, "reads: %s", message)
	testing.expectf(t, len(imp.jumps) == 1, "the kicker: %d", len(imp.jumps))
	if len(imp.jumps) == 1 {
		testing.expect(t, linalg.length(imp.jumps[0].position - unreal.from_unreal({-480, 0, 0}, .UT99)) < 1e-4, "standing on the floor under its middle")
		testing.expect(t, imp.jumps[0].landing.x < imp.jumps[0].position.x, "thrown its way")
	}
	testing.expectf(t, len(imp.teleports) == 2, "both ways of the pair, not the one to another level: %d", len(imp.teleports))
	if len(imp.teleports) == 2 {
		testing.expect(t, linalg.length(imp.teleports[0].destination - unreal.from_unreal(scene.Vec3{-960, 480, -201} - unreal.start_lift(.UT99), .UT99)) < 1e-4, "S goes to D")
		testing.expect(t, linalg.length(imp.teleports[0].forward - unreal.forward_from_yaw(16384)) < 1e-4, "facing D's way")
	}
}
