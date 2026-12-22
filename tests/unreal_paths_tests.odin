// SPDX-License-Identifier: GPL-2.0-or-later
// Paths for bots (bot_paths.odin) and what the UT99 map says of them: no game data.
package tests

import "core:math"
import "core:testing"
import "src:games/quake"
import "src:games/unreal"
import "src:levels"
import "src:scene"

@(private = "file")
box :: proc(lvl: ^levels.Level, lo, hi: scene.Vec3) {
	s := levels.Solid{face_count = 6, material = -1}
	s.faces[0] = {normal = {-1, 0, 0}, point = lo}
	s.faces[1] = {normal = {1, 0, 0}, point = hi}
	s.faces[2] = {normal = {0, -1, 0}, point = lo}
	s.faces[3] = {normal = {0, 1, 0}, point = hi}
	s.faces[4] = {normal = {0, 0, -1}, point = lo}
	s.faces[5] = {normal = {0, 0, 1}, point = hi}
	append(&lvl.solids, s)
	if !lvl.have_bounds do lvl.lo, lvl.hi, lvl.have_bounds = lo, hi, true
	for k in 0 ..< 3 do lvl.lo[k], lvl.hi[k] = min(lvl.lo[k], lo[k]), max(lvl.hi[k], hi[k])
}

@(private = "file")
Spec :: struct { distance, from, to, radius, height, flags: int }

// A written map's reach specs, read from its Level by the layout of the game's own maps.
@(private = "file")
read_specs :: proc(t: ^testing.T, p: ^unreal.Package) -> [dynamic]Spec {
	out := make([dynamic]Spec, context.temp_allocator)
	level := unreal.find_export(p, "Level", "MyLevel")
	_, r := unreal.export_props(p, level)
	n := int(unreal.r_i32(&r))
	unreal.r_i32(&r)
	for _ in 0 ..< n do unreal.r_index(&r)
	for _ in 0 ..< 4 do unreal.r_string(&r)
	options := unreal.r_index(&r)   // (a range asks for its end again each time)
	for _ in 0 ..< options do unreal.r_string(&r)
	unreal.r_i32(&r)
	unreal.r_i32(&r)
	unreal.r_index(&r)   // the compiled level
	count := unreal.r_index(&r)
	for _ in 0 ..< count {
		s: Spec
		s.distance = int(unreal.r_i32(&r))
		s.from, s.to = unreal.r_index(&r), unreal.r_index(&r)
		s.radius, s.height, s.flags = int(unreal.r_i32(&r)), int(unreal.r_i32(&r)), int(unreal.r_i32(&r))
		testing.expect(t, unreal.r_u8(&r) == 0, "a spec that is not pruned")
		append(&out, s)
	}
	return out
}

// A 24 x 24 floor, its top at 1. A wall at x 12 with a doorway at z 4 to 6; past it a ledge one unit
// up; a tower four up that only a jump pad reaches; an island in the air with a teleporter there and one
// back; a pillar nothing reaches. A pickup on the ledge, the tower, the island and the pillar, in that order.
@(private = "file")
paths_level :: proc() -> levels.Level {
	lvl: levels.Level
	box(&lvl, {0, 0, 0}, {24, 1, 24})
	box(&lvl, {12, 1, 0}, {12.5, 5, 4})
	box(&lvl, {12, 1, 6}, {12.5, 5, 24})
	box(&lvl, {18, 1, 2}, {22, 2, 6})
	box(&lvl, {18, 1, 16}, {22, 5, 20})
	box(&lvl, {2, 14, 14}, {8, 15, 20})
	box(&lvl, {2, 1, 22}, {3, 9, 23})
	append(&lvl.spawns, levels.Spawn{position = {3, 1.75, 3}, forward = {1, 0, 0}})
	append(&lvl.spawns, levels.Spawn{position = {20, 1.75, 10}, forward = {1, 0, 0}})
	append(&lvl.items, levels.Level_Item{kind = .Health, position = {20, 2.2, 4}})
	append(&lvl.items, levels.Level_Item{kind = .Health, position = {20, 5.2, 18}})
	append(&lvl.items, levels.Level_Item{kind = .Health, position = {5, 15.2, 17}})
	append(&lvl.items, levels.Level_Item{kind = .Health, position = {2.5, 9.2, 22.5}})
	append(&lvl.jumps, levels.Jump{position = {15.5, 1, 18}, landing = {20, 5.8, 18}})
	append(&lvl.teleports, levels.Teleport{position = {3, 1, 9}, destination = {3.5, 15.8, 15.5}, forward = {1, 0, 0}})
	append(&lvl.teleports, levels.Teleport{position = {7, 15, 19}, destination = {8, 1.8, 10}, forward = {1, 0, 0}})
	return lvl
}

@(test)
unr_bots_get_everywhere_a_player_can_and_nowhere_else :: proc(t: ^testing.T) {
	lvl := paths_level()
	defer levels.destroy_level(&lvl)
	data := unreal.write_unr(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, ok, "a UT99 package: %s", message)
	specs := read_specs(t, &p)
	testing.expect(t, len(specs) > 0, "the level has paths")

	at := make(map[int][3]f32, 64, context.temp_allocator)   // the listed points
	starts := make([dynamic]int, context.temp_allocator)
	marks := make(map[string]int, 8, context.temp_allocator)   // by the pickup marked
	info := unreal.find_export(&p, "LevelInfo", "LevelInfo0")
	props, _ := unreal.export_props(&p, info)
	paths, upstream := 0, 0
	for ref := unreal.prop_object(props, "NavigationPointList"); ref > 0 && !(ref in at); {
		e := &p.exports[ref - 1]
		props, _ = unreal.export_props(&p, e)
		at[ref] = unreal.prop_vec(props, "Location")
		switch unreal.export_class(&p, e) {
		case "PlayerStart": append(&starts, ref)
		case "InventorySpot":
			item := unreal.prop_object(props, "markedItem")
			marks[p.exports[item - 1].name] = ref
			own, _ := unreal.export_props(&p, &p.exports[item - 1])
			testing.expect(t, unreal.prop_object(own, "myMarker") == ref, "a pickup knows its marker")
		}
		for i in 0 ..< 17 {
			if pr := unreal.prop_find(props, "Paths", i); pr != nil {
				one := pr^
				one.index = 0   // (prop_int reads the first of a row)
				k := unreal.prop_int([]unreal.Prop{one}, one.name)
				testing.expectf(t, i < 16 && specs[k].from == ref, "Paths[%d] of %s starts there", i, e.name)
				paths += 1
			}
			if unreal.prop_find(props, "upstreamPaths", i) != nil do upstream += 1
		}
		ref = unreal.prop_object(props, "nextNavigationPoint")
	}
	testing.expectf(t, paths == len(specs) && upstream == len(specs), "every spec is named at both ends: %d and %d of %d", paths, upstream, len(specs))

	special := 0
	for s in specs {
		a, aok := at[s.from]
		b, bok := at[s.to]
		testing.expect(t, aok && bok, "a spec joins two listed points")
		if s.flags == 32 {
			special += 1
			continue
		}
		d := b - a
		far := math.sqrt(d.x * d.x + d.y * d.y + d.z * d.z)
		testing.expectf(t, abs(f32(s.distance) - far) <= 1 && far < 1000, "a walk's length: %d for %v", s.distance, far)
		// Unreal's y is z here. The wall stands at x 576 to 600; its doorway is y 192 to 288.
		if min(a.x, b.x) < 576 && max(a.x, b.x) > 600 && max(a.z, b.z) < 400 {
			for wall in ([]f32{576, 600}) {
				y := a.y + d.y * (wall - a.x) / d.x
				testing.expectf(t, y - f32(s.radius) >= 191 && y + f32(s.radius) <= 289, "through the doorway, not the wall: %v to %v, %d wide", a, b, s.radius)
			}
		}
	}
	testing.expectf(t, special == 4, "the pad's two and one for each teleporter: %d", special)

	reach :: proc(specs: []Spec, from: int) -> map[int]bool {
		seen := make(map[int]bool, 64, context.temp_allocator)
		seen[from] = true
		for grew := true; grew; {
			grew = false
			for s in specs do if (s.from in seen) && !(s.to in seen) do seen[s.to], grew = true, true
		}
		return seen
	}
	testing.expectf(t, len(starts) == 2, "both starts are listed: %d", len(starts))
	testing.expectf(t, len(marks) == 3 && !("MedBox3" in marks), "the pillar's pickup is not marked: %v", marks)
	for start in starts {
		seen := reach(specs[:], start)
		testing.expectf(t, len(seen) == len(at), "every point is reached from a start: %d of %d", len(seen), len(at))
	}
	for name, ref in marks {
		seen := reach(specs[:], ref)
		for start in starts do testing.expectf(t, start in seen, "and back from %s", name)
	}
}

// A lone start high on a pillar: a bot falls to the floor and never comes back up, and has the floor to
// roam. The rock under the level is no floor, though it is wider.
@(test)
bots_roam_the_floor_below_a_perch :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	box(&lvl, {0, 0, 0}, {12, 1, 12})
	box(&lvl, {5, 1, 5}, {7, 5, 7})
	append(&lvl.spawns, levels.Spawn{position = {6, 20, 6}, forward = {1, 0, 0}})
	append(&lvl.items, levels.Level_Item{kind = .Health, position = {2, 1.2, 10}})
	solids := paths_solids(&lvl, .UT2004)
	rock := make([]unreal.Csg_Brush, len(solids) + 1, context.temp_allocator)
	copy(rock, solids)
	far := unreal.V3{4000, 4000, 0}
	under := unreal.Csg_Brush{lo = {-far.x, -far.y, -300}, hi = {far.x, far.y, -100}, planes = make([]unreal.Bsp_Plane, 6, context.temp_allocator)}
	for k in 0 ..< 3 {
		n: unreal.V3
		n[k] = 1
		under.planes[2 * k], under.planes[2 * k + 1] = {-n, -under.lo[k]}, {n, under.hi[k]}
	}
	rock[len(solids)] = under
	nav := unreal.nav_build(&lvl, rock, .UT2004)
	item, low := false, false
	for p in nav.points {
		if p.kind == .Item do item = true
		if p.feet.z < 0 do low = true
	}
	testing.expectf(t, item && len(nav.links) > 0, "the floor is linked, with its pickup: %d points, %d links", len(nav.points), len(nav.links))
	testing.expect(t, !low, "and nothing on the rock below")
}

// Three steps that double back get no node when they lead nowhere; as the only way up to a pickup they do.
@(test)
bots_climb_small_blocks_only_to_get_somewhere :: proc(t: ^testing.T) {
	for with_tower in ([]bool{false, true}) {
		lvl: levels.Level
		defer levels.destroy_level(&lvl)
		box(&lvl, {0, 0, 0}, {16, 1, 16})
		box(&lvl, {6, 1, 8}, {7, 1.8, 9})
		box(&lvl, {6, 1, 6}, {7, 2.6, 8})
		box(&lvl, {5, 1, 6}, {6, 3.4, 7})
		if with_tower {
			box(&lvl, {2, 1, 7}, {6, 4.2, 11})
			append(&lvl.items, levels.Level_Item{kind = .Health, position = {4, 4.4, 9}})
		}
		append(&lvl.spawns, levels.Spawn{position = {13, 1.75, 13}, forward = {1, 0, 0}})
		nav := unreal.nav_build(&lvl, paths_solids(&lvl, .UT99), .UT99)
		steps, item := 0, -1
		for p, i in nav.points {
			if p.kind == .Item do item = i
			if p.feet.z > 60 && p.feet.z < 190 do steps += 1
		}
		testing.expectf(t, (steps > 0) == with_tower && (item >= 0) == with_tower, "tower %v: %d nodes on the steps, the pickup %d", with_tower, steps, item)
		if item < 0 do continue
		seen := make([]bool, len(nav.points), context.temp_allocator)
		for p, i in nav.points do seen[i] = p.kind == .Start
		for grew := true; grew; {
			grew = false
			for l in nav.links do if seen[l.from] && !seen[l.to] do seen[l.to], grew = true, true
		}
		testing.expect(t, seen[item], "and bots get up to it")
	}
}

// A start over a peak too steep to stand on: a bot slides to the floor round it, past a ledge too high to drop from.
@(test)
bots_slide_off_a_peak :: proc(t: ^testing.T) {
	lvl: levels.Level
	defer levels.destroy_level(&lvl)
	box(&lvl, {0, 0, 0}, {16, 1, 16})
	append(&lvl.spawns, levels.Spawn{position = {8, 13, 8}, forward = {1, 0, 0}})
	solids := paths_solids(&lvl, .UT99)
	both := make([]unreal.Csg_Brush, 3, context.temp_allocator)
	both[0] = solids[0]
	// a pyramid 6 wide and 10 high on the floor's middle
	mid, foot, top := unreal.V3{384, 384, 48}, f64(144), f64(480)
	peak := unreal.Csg_Brush{lo = mid - {foot, foot, 0}, hi = mid + {foot, foot, top}, planes = make([]unreal.Bsp_Plane, 5, context.temp_allocator)}
	long := math.sqrt(top * top + foot * foot)
	for way, k in ([4]unreal.V3{{1, 0, 0}, {-1, 0, 0}, {0, 1, 0}, {0, -1, 0}}) {
		n := way * (top / long) + {0, 0, foot / long}
		tip := mid + {0, 0, top}
		peak.planes[k] = {n, n.x * tip.x + n.y * tip.y + n.z * tip.z}
	}
	peak.planes[4] = {{0, 0, -1}, -mid.z}
	both[1] = peak
	ledge := unreal.Csg_Brush{lo = mid + {20, -90, 0}, hi = mid + {140, 90, 380}, planes = make([]unreal.Bsp_Plane, 6, context.temp_allocator)}
	for k in 0 ..< 3 {
		n: unreal.V3
		n[k] = 1
		ledge.planes[2 * k], ledge.planes[2 * k + 1] = {n, ledge.hi[k]}, {-n, -ledge.lo[k]}
	}
	both[2] = ledge
	nav := unreal.nav_build(&lvl, both, .UT99)
	floor := 0
	for p in nav.points do if p.kind == .Path && p.feet.z < 60 do floor += 1
	testing.expectf(t, floor > 3 && len(nav.links) > 6, "the floor round the peak has paths: %d nodes, %d links", floor, len(nav.links))
}

@(test)
unr_without_a_start_has_no_paths :: proc(t: ^testing.T) {
	lvl := paths_level()
	defer levels.destroy_level(&lvl)
	clear(&lvl.spawns)
	p, ok, message := unreal.read_package(unreal.write_unr(&lvl, "DM-Test"))
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expect(t, ok && len(read_specs(t, &p)) == 0, "no start, no paths")
	props, _ := unreal.export_props(&p, unreal.find_export(&p, "LevelInfo", "LevelInfo0"))
	testing.expect(t, unreal.prop_object(props, "NavigationPointList") == 0, "and no list")
}

// UT2004's own shape of the same level's paths: the pad is a point bots walk onto, and links come in
// the sizes of its stock maps.
@(test)
ut2004_bots_walk_onto_the_pad_itself :: proc(t: ^testing.T) {
	lvl := paths_level()
	defer levels.destroy_level(&lvl)
	nav := unreal.nav_build(&lvl, paths_solids(&lvl, .UT2004), .UT2004)
	onto, thrown, on := 0, 0, 0
	for l in nav.links {
		a, b := nav.points[l.from], nav.points[l.to]
		if b.kind == .Pad do onto += 1
		if a.kind == .Pad {
			thrown += 1
			testing.expect(t, b.kind == .Landing && l.special, "from the pad a bot only flies")
		}
		if a.kind == .Landing do on += 1
		size := [2]int{l.radius, l.height}
		testing.expectf(t, l.special || size == {120, 120} || size == {72, 100} || size == {48, 80} || size == {26, 44}, "a size of the stock maps: %v", size)
	}
	testing.expectf(t, onto > 0 && thrown == 1 && on > 0, "onto the pad, over, and on from the landing: %d, %d, %d", onto, thrown, on)
	for p in nav.points do testing.expect(t, p.kind != .Landed, "with nothing beside the landing")
}

// The level's boxes as nav_build takes them (no rock round them).
@(private = "file")
paths_solids :: proc(lvl: ^levels.Level, game: quake.Item_Game) -> []unreal.Csg_Brush {
	out := make([]unreal.Csg_Brush, len(lvl.solids), context.temp_allocator)
	for s, i in lvl.solids {
		lo, hi := unreal.to_unreal(s.faces[0].point, game), unreal.to_unreal(s.faces[1].point, game)
		planes := make([]unreal.Bsp_Plane, 6, context.temp_allocator)
		for k in 0 ..< 3 {
			n: unreal.V3
			n[k] = 1
			planes[2 * k], planes[2 * k + 1] = {-n, -f64(lo[k])}, {n, f64(hi[k])}
			out[i].lo[k], out[i].hi[k] = f64(lo[k]), f64(hi[k])
		}
		out[i].planes = planes
	}
	return out
}

// The same level as a UT2004 map: each link an object, named in the list of the point it starts from,
// and every pickup reached but the pillar's.
@(test)
ut2_bots_get_everywhere_a_player_can_and_nowhere_else :: proc(t: ^testing.T) {
	lvl := paths_level()
	defer levels.destroy_level(&lvl)
	data, wrote := unreal.write_ut2(&lvl, "DM-Test")
	p, ok, message := unreal.read_package(data)
	defer unreal.destroy_package(&p)
	defer delete(message)
	testing.expectf(t, wrote && ok, "a UT2004 package: %s", message)
	links := make([dynamic][3]int, context.temp_allocator)   // from, to, flags
	class_of := make(map[int]string, 64, context.temp_allocator)   // the chain
	marks := make([dynamic]int, context.temp_allocator)
	props, _ := unreal.export_props(&p, unreal.find_export(&p, "LevelInfo", "LevelInfo0"))
	for ref := unreal.prop_object(props, "NavigationPointList"); ref > 0 && !(ref in class_of); {
		e := &p.exports[ref - 1]
		class_of[ref] = unreal.export_class(&p, e)
		props, _ = unreal.export_props(&p, e)
		if class_of[ref] == "InventorySpot" {
			append(&marks, ref)
			item, _ := unreal.export_props(&p, &p.exports[unreal.prop_object(props, "markedItem") - 1])
			testing.expect(t, unreal.prop_object(item, "myMarker") == ref, "a pickup knows its marker")
		}
		if list := unreal.prop_find(props, "PathList"); list != nil {
			r := unreal.Reader{data = list.data}
			count := unreal.r_index(&r)
			for _ in 0 ..< count {
				spec, _ := unreal.export_props(&p, &p.exports[unreal.r_index(&r) - 1])
				testing.expectf(t, unreal.prop_object(spec, "Start") == ref, "%s lists its own links", e.name)
				append(&links, [3]int{ref, unreal.prop_object(spec, "End"), unreal.prop_int(spec, "reachFlags")})
			}
			testing.expect(t, r.at == len(list.data), "and the list ends where it says")
		}
		ref = unreal.prop_object(props, "nextNavigationPoint")
	}
	specs, thrown, sent := 0, 0, 0
	for &e in p.exports do if unreal.export_class(&p, &e) == "ReachSpec" do specs += 1
	for l in links {
		testing.expect(t, l[1] in class_of, "a link ends at a point of the chain")
		if l[2] == 256 && class_of[l[0]] == "UTJumppad" && class_of[l[1]] == "JumpSpot" do thrown += 1
		if l[2] == 32 && class_of[l[0]] == "Teleporter" && class_of[l[1]] == "Teleporter" do sent += 1
	}
	testing.expectf(t, specs == len(links) && specs > 0, "every link is in a list: %d of %d", len(links), specs)
	testing.expectf(t, thrown == 1 && sent == 2, "the pad throws and the teleporters send: %d and %d", thrown, sent)
	testing.expectf(t, len(marks) == 3, "three pickups bots can get: %d", len(marks))
	for from, class in class_of do if class == "PlayerStart" {
		seen := make(map[int]bool, 64, context.temp_allocator)
		seen[from] = true
		for grew := true; grew; {
			grew = false
			for l in links do if (l[0] in seen) && !(l[1] in seen) do seen[l[1]], grew = true, true
		}
		testing.expectf(t, len(seen) == len(class_of), "every point is reached from a start: %d of %d", len(seen), len(class_of))
	}
}
