// SPDX-License-Identifier: GPL-2.0-or-later
// Export, import back, compare: one model through every model format and one level through every
// map format. What each format is known to lose is written down here (and in the manual, "What
// each format keeps"), so a new loss fails, and so does a mended one that isn't written down.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:games/unreal"
import "src:levels"
import "src:meshio"
import "src:scene"

@(private = "file")
Part :: enum {
	Shape,        // every triangle where it was, facing the same way
	Quads,        // faces of more than three corners stay whole
	UVs,          // each corner's place on the picture
	Groups,       // which faces belong together, and the names
	Pictures,     // each group's picture
	Smooth,       // which faces are smooth and which flat
	Frames,       // the points in every animation frame
	Frame_Names,
	Loops,        // runs of frames the game plays by itself, with their times
	Tags,         // attachment points, in every frame
	Colours,      // light painted on the corners
	Cut_Outs,     // alpha below this is a hole, or above it
	Glow,         // groups that give off light in the raytracer
}
@(private = "file")
Parts :: bit_set[Part]

// A lopsided wedge and a box of three groups whose faces take turns, with a face of four corners
// among the triangles, three frames, two attachment points and a different texture position on
// every corner. Nothing in it is the same mirrored, turned or upside down.
@(private = "file")
rt_model :: proc(picture: string) -> scene.Mesh {
	m := scene.mesh_box({20, 40, 10})
	for g in m.groups do delete(g)
	clear(&m.groups)
	for &p in m.positions do if p.y > 0 && p.x > 0 do p += {6, 3, -2}
	base := u32(len(m.positions))
	append(&m.positions, scene.Vec3{20, 0, 0}, scene.Vec3{31, 1, 2}, scene.Vec3{22, 14, 1}, scene.Vec3{23, 2, 9})
	for tri in ([4][3]u32{{0, 2, 1}, {0, 1, 3}, {1, 2, 3}, {0, 3, 2}}) {
		scene.mesh_add_face(&m, []u32{base + tri[0], base + tri[1], base + tri[2]})
	}
	for name in ([3]string{"Left arm", "Body", "Left leg"}) do append(&m.groups, strings.clone(name))
	for image in ([3]string{picture, "", ""}) do append(&m.group_images, strings.clone(image))
	append(&m.group_alpha_cutoff, 0.5, 0, 0)
	append(&m.group_alpha_invert, true, false, false)
	append(&m.group_emission, scene.Vec3{}, scene.Vec3{0, 2.5, 0.5}, scene.Vec3{})
	for &f, i in m.faces {
		f.group = u16(i % 3)
		f.smooth = i % 2 == 0
	}
	// 64ths, the step of the Quake formats' blank skins, so they can be exact.
	for &c, i in m.corners {
		c.uv = {f32((i * 7) % 60 + 1) / 64, f32((i * 11) % 50 + 3) / 64}
		c.color = {u8(i * 3), u8(200 - i * 2), 90, 255}
	}
	for k in 1 ..= 2 {
		frame: [dynamic]scene.Vec3
		for p in m.positions do append(&frame, p * (1 + 0.25 * f32(k)) + {f32(k), 5, 0})
		append(&m.frames, frame)
	}
	for name in ([3]string{"stand", "run1", "run2"}) do append(&m.frame_names, strings.clone(name))
	append(&m.frame_loops, scene.Frame_Loop{}, scene.Frame_Loop{1, 0.1}, scene.Frame_Loop{1, 0.3})
	for name in ([2]string{"tag_weapon", "tag_head"}) {
		tag := scene.Mesh_Tag{name = strings.clone(name)}
		for k in 0 ..< 3 do append(&tag.frames, scene.Mesh_Tag_Frame{{f32(k), 5, -3}, {{0, 0, -1}, {0, 1, 0}, {1, 0, 0}}})
		append(&m.tags, tag)
	}
	return m
}

@(private = "file")
Rt_Tri :: struct { face: int, corners: [3]u32 }

@(private = "file")
rt_triangles :: proc(m: scene.Mesh) -> []Rt_Tri {
	out := make([dynamic]Rt_Tri, context.temp_allocator)
	for f, fi in m.faces {
		buf := make([]u32, (f.count - 2) * 3, context.temp_allocator)
		for i in 0 ..< scene.mesh_face_triangles(m, m.positions[:], f, buf) do append(&out, Rt_Tri{fi, {buf[i * 3], buf[i * 3 + 1], buf[i * 3 + 2]}})
	}
	return out[:]
}

// What of `a` is still in `b`, points within `near` of where they were.
@(private = "file")
rt_kept :: proc(a, b: scene.Mesh, near: f32) -> (kept: Parts) {
	kept = ~{}
	ta, tb := rt_triangles(a), rt_triangles(b)
	if len(ta) != len(tb) do return {}
	if len(a.faces) != len(b.faces) do kept -= {.Quads}
	if len(a.frames) != len(b.frames) do kept -= {.Frames}
	name :: proc(list: []string, i: int) -> string { return list[i] if i < len(list) else "" }
	named := make(map[u16]u16, context.temp_allocator)   // which group of b holds a group of a
	for x in ta {
		// The triangle of b with the same three points in the same order, from any of the three.
		// (No two triangles of the model share all their points.)
		found := false
		look: for y in tb do for turn in 0 ..< 3 {
			same := true
			for k in 0 ..< 3 do if linalg.length(a.positions[a.corners[x.corners[k]].vertex] - b.positions[b.corners[y.corners[(k + turn) % 3]].vertex]) > near do same = false
			if !same do continue
			found = true
			fa, fb := a.faces[x.face], b.faces[y.face]
			for k in 0 ..< 3 {
				ca, cb := a.corners[x.corners[k]], b.corners[y.corners[(k + turn) % 3]]
				if linalg.length(ca.uv - cb.uv) > 1e-4 do kept -= {.UVs}
				if ca.color != cb.color do kept -= {.Colours}
				for frame, fi in a.frames do if fi < len(b.frames) && linalg.length(frame[ca.vertex] - b.frames[fi][cb.vertex]) > near do kept -= {.Frames}
			}
			if fa.smooth != fb.smooth do kept -= {.Smooth}
			if g, seen := named[fa.group]; seen && g != fb.group do kept -= {.Groups}
			named[fa.group] = fb.group
			if name(a.groups[:], int(fa.group)) != name(b.groups[:], int(fb.group)) do kept -= {.Groups}
			if (name(a.group_images[:], int(fa.group)) != "") != (name(b.group_images[:], int(fb.group)) != "") do kept -= {.Pictures}
			cut := b.group_alpha_cutoff[fb.group] if int(fb.group) < len(b.group_alpha_cutoff) else 0
			if a.group_alpha_cutoff[fa.group] != cut do kept -= {.Cut_Outs}
			if a.group_alpha_invert[fa.group] != (int(fb.group) < len(b.group_alpha_invert) && b.group_alpha_invert[fb.group]) do kept -= {.Cut_Outs}
			if a.group_emission[fa.group] != (b.group_emission[fb.group] if int(fb.group) < len(b.group_emission) else {}) do kept -= {.Glow}
			break look
		}
		if !found do return {}
	}
	if len(b.groups) != len(a.groups) do kept -= {.Groups}
	for n, i in a.frame_names do if name(b.frame_names[:], i) != n do kept -= {.Frame_Names}
	if len(a.frame_loops) != len(b.frame_loops) do kept -= {.Loops}
	else do for l, i in a.frame_loops do if l != b.frame_loops[i] do kept -= {.Loops}
	if len(a.tags) != len(b.tags) do return kept - {.Tags}
	for ta2, i in a.tags {
		tb2 := b.tags[i]
		if ta2.name != tb2.name || len(ta2.frames) != len(tb2.frames) do return kept - {.Tags}
		for f, k in ta2.frames {
			d := linalg.length(f.origin - tb2.frames[k].origin)
			for axis in 0 ..< 3 do d = max(d, linalg.length(f.axis[axis] - tb2.frames[k].axis[axis]))
			if d > 1e-3 do kept -= {.Tags}
		}
	}
	return
}

@(test)
every_model_format_keeps_what_it_can :: proc(t: ^testing.T) {
	picture := test_temp_path(t, "skin.png")
	testing.expect(t, os.write_entire_file(picture, RT_PNG[:]) == nil, "the picture is written")
	m := rt_model(picture)
	defer scene.mesh_destroy(&m)
	cases := [?]struct { ending: string, near: f32, lost: Parts }{
		{"obj", 1e-4, {.Frames, .Frame_Names, .Loops, .Tags, .Colours, .Cut_Outs, .Glow}},
		{"glb", 1e-4, {.Quads}},
		{"gltf", 1e-4, {.Quads}},
		// Points on a grid of 255 steps across the model (MDL: across all its frames), and of 1/64 unit.
		{"md2", 0.2, {.Quads, .Groups, .Pictures, .Smooth, .Loops, .Tags, .Colours, .Cut_Outs, .Glow}},
		{"mdl", 0.2, {.Quads, .Groups, .Pictures, .Smooth, .Tags, .Colours, .Cut_Outs, .Glow}},
		{"md3", 0.02, {.Quads, .Smooth, .Loops, .Colours, .Cut_Outs, .Glow}},
	}
	for c in cases {
		path := test_temp_path(t, fmt.tprintf("model.%s", c.ending))
		testing.expectf(t, meshio.save_mesh(path, m), "%s: saves", c.ending)
		back, ok, message := meshio.load_mesh(path)
		defer scene.mesh_destroy(&back)
		testing.expectf(t, ok, "%s: opens: %s", c.ending, message)
		if !ok do continue
		lost := ~rt_kept(m, back, c.near)
		testing.expectf(t, lost == c.lost, "%s: loses %v, and should lose only %v", c.ending, lost, c.lost)
	}
}

// Two by two texels: red, green over blue, white.
@(private = "file")
RT_PNG := [?]u8{137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82, 0, 0, 0, 2, 0, 0, 0, 2, 8, 2, 0, 0, 0, 253, 212, 154, 115, 0, 0, 0, 18, 73, 68, 65, 84, 120, 218, 99, 248, 207, 192, 192, 0, 194, 12, 255, 129, 0, 0, 31, 238, 5, 251, 241, 171, 186, 119, 0, 0, 0, 0, 73, 69, 78, 68, 174, 66, 96, 130}

// odinray's own part of a glTF file, damaged: the model still opens, without what was damaged.
@(test)
a_damaged_glTF_extra_does_not_stop_the_model :: proc(t: ^testing.T) {
	path := test_temp_path(t, "torn.gltf")
	m := rt_model("")
	defer scene.mesh_destroy(&m)
	testing.expect(t, meshio.save_mesh(path, m), "saves")
	data, err := os.read_entire_file(path, context.temp_allocator)
	testing.expect(t, err == nil, "is there")
	text, _ := strings.replace(string(data), `"loops":[[0,0]`, `"loops":[["x",0]`, 1, context.temp_allocator)
	text, _ = strings.replace(text, `{"name":"tag_head","frames":[`, `{"name":7,"frames":[`, 1, context.temp_allocator)
	testing.expect(t, len(text) != len(data), "damaged")
	testing.expect(t, os.write_entire_file(path, transmute([]u8)text) == nil, "written")
	back, ok, message := meshio.load_mesh(path)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok, "opens: %s", message)
	testing.expectf(t, len(back.frame_loops) == 0 && len(back.tags) == 1 && len(back.frames) == 2, "%d loops, %d tags, %d frames", len(back.frame_loops), len(back.tags), len(back.frames))
}

// The Quake games count a skin's rows from its top, as odinray does. A flip both ways would come
// back right and still be upside down in the game, so this looks in the files.
@(test)
quake_models_keep_v_from_the_top :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	append(&m.positions, scene.Vec3{0, 0, 0}, scene.Vec3{1, 0, 0}, scene.Vec3{0, 1, 0})
	scene.mesh_add_face(&m, []u32{0, 1, 2}, [][2]f32{{0.25, 0.125}, {0.25, 0.125}, {0.25, 0.125}})
	i32_at :: proc(b: []u8, at: int) -> int { return int((cast(^i32le)&b[at])^) }
	md2, ok2, _ := quake.write_md2(m, "t")
	defer delete(md2)
	st := i32_at(md2, 48)
	testing.expectf(t, ok2 && f32((cast(^i16le)&md2[st + 2])^) / f32(i32_at(md2, 12)) == 0.125, "MD2: an eighth of the way down")
	mdl, ok1, _ := quake.write_mdl(m, "t")
	defer delete(mdl)
	w, h := i32_at(mdl, 52), i32_at(mdl, 56)
	testing.expectf(t, ok1 && f32(i32_at(mdl, 84 + 4 + w * h + 8)) / f32(h) == 0.125, "MDL: an eighth of the way down")
}

// A floor, a box turned about two axes and stretched, a small tube, a player start facing neither axis,
// a pickup, a lamp, a spot lamp, a jump pad, a teleporter and the sun; every solid its own colour.
@(private = "file")
rt_scene :: proc() -> scene.Scene {
	s: scene.Scene
	s.camera = scene.Camera{target = {0, 1, 0}, yaw = 0.5, pitch = 0.3, distance = 8, fov_y = 0.785}
	append(&s.lights, scene.Light{dir = linalg.normalize(scene.Vec3{0.5, 0.8, 0.3}), color = {1, 0.95, 0.85}})
	turn := proc(x, y: f32) -> quaternion128 {
		return linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(y)) * linalg.quaternion_from_euler_angle_x_f32(math.to_radians_f32(x))
	}
	grey := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	red := scene.add_material(&s, scene.Material{color = {0.7, 0.2, 0.1}, roughness = 1})
	check := scene.add_material(&s, scene.Material{color = {0.1, 0.2, 0.7}, roughness = 1, pattern = {kind = .Checker, color_b = {1, 1, 1}, scale = 2}})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {10, 1, 12}}), {0, -0.5, 0}, grey)
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 2}}), {2, 2, 1}, red)
	scene.find_node(&s, box).xform.rotation = turn(20, 35)
	scene.find_node(&s, box).xform.scale = {1.5, 1, 0.5}
	scene.add_node(&s, "Tube", scene.Shape(scene.Cylinder{radius = 0.5, height = 2}), {-2, 1.5, -3}, check)
	start := scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {1, 0.75, -2}, grey)
	scene.find_node(&s, start).xform.rotation = turn(0, 45)
	scene.add_node(&s, "Rockets", scene.Node_Kind(scene.Item{kind = .Rocket_Launcher}), {-2, 0.5, 2}, grey)
	scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 0.5, 0.25}, brightness = 10, radius = 0.1}), {0, 3, 0}, grey)
	spot := scene.add_node(&s, "Spot", scene.Node_Kind(scene.Lamp{color = {0.25, 0.5, 1}, brightness = 20, radius = 0.1, spot = math.to_radians_f32(30)}), {-3, 3, 3}, grey)
	scene.find_node(&s, spot).xform.rotation = turn(30, 60)
	h: scene.History
	defer scene.history_destroy(&h)
	pad := scene.add_link_pair(&s, &h, false, {-3, 0, -1}, {1, 0, 0}, grey)
	scene.find_node(&s, scene.find_node(&s, pad).kind.(scene.Jump_Pad).landing).xform.position = {3, 2.5, -1}
	tele := scene.add_link_pair(&s, &h, true, {3, 0, 4}, {0, 0, -1}, grey)
	scene.find_node(&s, scene.find_node(&s, tele).kind.(scene.Teleporter).destination).xform.rotation = turn(0, 90)
	return s
}

@(private = "file")
Level_Part :: enum {
	Shapes,         // every solid's corners, with a face on each of its sides
	Round_Shapes,   // the same, for the tube
	Materials,      // one texture name for each material
	Picture_Size,   // how big the texture is on each face
	Starts,         // where, and facing which way
	Items,
	Lamps,          // where they are
	Lamp_Colour,
	Lamp_Strength,
	Spots,          // which way they shine and how wide
	Sun,
	Pads,           // where, and where they land
	Teleporters,    // where, where to, and facing which way there
}

// What of `lvl` is in the imported level `imp`, and in `back`, the scene it makes described again.
@(private = "file")
rt_level_kept :: proc(lvl, back: ^levels.Level, imp: ^levels.Imported_Level) -> (kept: bit_set[Level_Part]) {
	kept = ~{}
	near :: proc(a, b: scene.Vec3, within: f32 = 2e-3) -> bool { return linalg.length(a - b) <= within }
	names := make(map[string]int, context.temp_allocator)   // texture name: the material it stands for
	for &solid in lvl.solids {
		shape := Level_Part.Round_Shapes if solid.face_count > 6 else .Shapes
		for p in rt_corners(solid) {
			found := false
			for m in imp.models do for q in m.positions do if near(p, q) do found = true
			if !found do kept -= {shape}
		}
		for side in solid.faces[:solid.face_count] {
			found := false
			for m in imp.models do for face in m.faces {
				a, b, c := m.corners[face.first], m.corners[face.first + 1], m.corners[face.first + 2]
				p, q, r := m.positions[a.vertex], m.positions[b.vertex], m.positions[c.vertex]
				if linalg.dot(linalg.normalize(linalg.cross(q - p, r - p)), side.normal) < 0.999 || abs(linalg.dot(p - side.point, side.normal)) > 0.01 do continue
				found = true
				name := imp.textures[face.texture].name
				if of, seen := names[name]; seen && of != solid.material && shape in kept do kept -= {.Materials}
				names[name] = solid.material
				// How fast u runs across the face. A material's tile covers 2 * scale units, laid
				// straight along the axis the face looks down most.
				e1, e2, u1, u2 := q - p, r - p, b.uv.x - a.uv.x, c.uv.x - a.uv.x
				d11, d12, d22 := linalg.dot(e1, e1), linalg.dot(e1, e2), linalg.dot(e2, e2)
				slope := linalg.length((e1 * (d22 * u1 - d12 * u2) + e2 * (d11 * u2 - d12 * u1)) / (d11 * d22 - d12 * d12))
				n := side.normal
				along := n.z if abs(n.x) > max(abs(n.y), abs(n.z)) else n.x
				want := math.sqrt(1 - along * along) / (2 * levels.material_texture_scale(lvl.materials[solid.material]))
				if abs(slope - want) > 1e-3 && shape in kept do kept -= {.Picture_Size}
			}
			if !found do kept -= {shape}
		}
	}
	if len(back.spawns) != len(lvl.spawns) do kept -= {.Starts}
	else do for a, i in lvl.spawns do if !near(a.position, back.spawns[i].position) || !near(a.forward, back.spawns[i].forward) do kept -= {.Starts}
	if len(back.items) != len(lvl.items) do kept -= {.Items}
	else do for a, i in lvl.items do if a.kind != back.items[i].kind || !near(a.position, back.items[i].position) do kept -= {.Items}
	if len(back.lights) != len(lvl.lights) do kept -= {.Lamps, .Lamp_Colour, .Lamp_Strength, .Spots}
	else do for a, i in lvl.lights {
		b := back.lights[i]
		if !near(a.position, b.position) do kept -= {.Lamps}
		if !near(a.color, b.color, 0.01) do kept -= {.Lamp_Colour}
		if abs(a.brightness - b.brightness) > 0.01 * a.brightness do kept -= {.Lamp_Strength}
		if abs(a.spot - b.spot) > 0.01 || a.spot > 0 && !near(a.aim, b.aim) do kept -= {.Spots}
	}
	if lvl.have_sun != back.have_sun do kept -= {.Sun}
	if len(back.jumps) != len(lvl.jumps) do kept -= {.Pads}
	else do for a, i in lvl.jumps do if !near(a.position, back.jumps[i].position) || !near(a.landing, back.jumps[i].landing) do kept -= {.Pads}
	if len(back.teleports) != len(lvl.teleports) do kept -= {.Teleporters}
	else do for a, i in lvl.teleports {
		b := back.teleports[i]
		if !near(a.position, b.position) || !near(a.destination, b.destination) || !near(a.forward, b.forward) do kept -= {.Teleporters}
	}
	return
}

@(test)
every_map_format_keeps_what_it_can :: proc(t: ^testing.T) {
	s := rt_scene()
	defer scene.destroy(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect(t, len(lvl.solids) == 3 && len(lvl.spawns) == 1 && len(lvl.items) == 1 && len(lvl.lights) == 2 && lvl.have_sun && len(lvl.jumps) == 1 && len(lvl.teleports) == 1, "the scene has one of everything")
	Format :: enum { Quake, Quake2, Quake3, T3D_UT99, T3D_UT2004, UNR, UT2 }
	lost := [Format]bit_set[Level_Part]{
		.Quake      = {.Spots, .Sun, .Pads, .Teleporters},
		.Quake2     = {.Spots, .Sun, .Pads, .Teleporters},
		.Quake3     = {.Round_Shapes, .Sun, .Pads, .Teleporters},
		.T3D_UT99   = {.Lamp_Strength, .Sun},
		.T3D_UT2004 = {.Lamp_Strength, .Sun},
		.UNR        = {.Lamp_Colour, .Lamp_Strength, .Sun},
		.UT2        = {.Lamp_Colour, .Lamp_Strength, .Sun},
	}
	for format in Format {
		imp: levels.Imported_Level
		ok: bool
		summary, message: string
		defer levels.destroy_imported_level(&imp)
		defer delete(summary)
		defer delete(message)
		switch format {
		case .Quake, .Quake2, .Quake3:
			r := quake.build_map(&lvl, "") if format == .Quake else quake2.build_map(&lvl) if format == .Quake2 else quake3.build_map(&lvl)
			defer delete(r.text)
			imp, summary, ok, message = quake.read_map_level(transmute([]u8)r.text)
		case .T3D_UT99, .T3D_UT2004:
			game := quake.Item_Game.UT99 if format == .T3D_UT99 else .UT2004
			text := unreal.write_t3d(&lvl, game, "rt")
			defer delete(text)
			imp, summary, ok, message = unreal.read_t3d_level(text, game)
		case .UNR:
			imp, ok, message = unreal.read_map_level(unreal.write_unr(&lvl, "DM-Rt"))
		case .UT2:
			data, _ := unreal.write_ut2(&lvl, "DM-Rt")
			imp, ok, message = unreal.read_map_level(data)
		}
		testing.expectf(t, ok, "%v: reads back: %s", format, message)
		if !ok do continue
		for m in imp.models do testing.expectf(t, !strings.has_prefix(m.name, "trigger_"), "%v: %s comes in as a box to see", format, m.name)
		scn: scene.Scene
		defer scene.destroy(&scn)
		res, added, why := levels.add_imported_level(&scn, nil, &imp)
		defer levels.destroy_import_result(&res)
		defer delete(why)
		testing.expectf(t, added, "%v: goes in a scene: %s", format, why)
		back := levels.describe_scene(&scn)
		defer levels.destroy_level(&back)
		gone := ~rt_level_kept(&lvl, &back, &imp)
		testing.expectf(t, gone == lost[format], "%v: loses %v, and should lose only %v", format, gone, lost[format])
	}
}

// A solid's corners: where three of its faces meet inside all the others.
@(private = "file")
rt_corners :: proc(s: levels.Solid) -> []scene.Vec3 {
	s := s
	out := make([dynamic]scene.Vec3, context.temp_allocator)
	faces := s.faces[:s.face_count]
	for a, i in faces do for b, j in faces[i + 1:] do next: for c in faces[i + j + 2:] {
		d := linalg.dot(a.normal, linalg.cross(b.normal, c.normal))
		if abs(d) < 1e-3 do continue
		p := (linalg.cross(b.normal, c.normal) * linalg.dot(a.point, a.normal) +
			linalg.cross(c.normal, a.normal) * linalg.dot(b.point, b.normal) +
			linalg.cross(a.normal, b.normal) * linalg.dot(c.point, c.normal)) / d
		for f in faces do if linalg.dot(p - f.point, f.normal) > 1e-3 do continue next
		append(&out, p)
	}
	return out[:]
}

// A seam in the picture layout splits a point in the file; opened again it is one point, and two points that only lie at
// one place are still two.
@(test)
a_glb_keeps_a_models_points :: proc(t: ^testing.T) {
	m := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&m)
	for &c, i in m.corners do c.uv = {f32(i), 0}   // no two corners agree: every point is on a seam
	frame := make([dynamic]scene.Vec3)
	for p in m.positions do append(&frame, p * 2)
	append(&m.frames, frame)
	top := m.faces[1]
	for k in 0 ..< top.count {   // one face on points of its own
		c := &m.corners[top.first + k]
		append(&m.positions, m.positions[c.vertex])
		append(&m.frames[0], m.frames[0][c.vertex])
		c.vertex = u32(len(m.positions) - 1)
	}
	reopened :: proc(t: ^testing.T, m: scene.Mesh, name: string) -> (back: scene.Mesh) {
		path := test_temp_path(t, name)
		testing.expect(t, meshio.save_mesh(path, m), "it saves")
		ok: bool
		message: string
		back, ok, message = meshio.load_mesh(path)
		testing.expect(t, ok, message)
		return
	}
	back := reopened(t, m, "split.glb")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, len(back.positions) == 12 && len(back.frames) == 1 && len(back.frames[0]) == 12, "12 points in both frames, got %d", len(back.positions))
	testing.expect(t, len(scene.mesh_check(&back)[.Doubled]) == 4, "the four doubles are still found")
	for c in back.corners do testing.expect(t, back.frames[0][c.vertex] == back.positions[c.vertex] * 2, "each frame's points stay together")

	testing.expect(t, scene.mesh_fix(&back, .Doubled), "it is mended")
	mended := reopened(t, back, "mended.glb")
	defer scene.mesh_destroy(&mended)
	testing.expectf(t, len(mended.positions) == 8 && len(scene.mesh_check(&mended)[.Doubled]) == 0, "it stays mended, got %d points", len(mended.positions))
	uvs := make(map[[2]f32]bool, context.temp_allocator)
	for c in mended.corners do uvs[c.uv] = true
	testing.expectf(t, len(uvs) == 24, "and each corner keeps its place in the picture, got %d", len(uvs))
}

// Another program's file, or an older one of ours, has no _POINT: each vertex is a point, as it always was.
@(test)
a_glb_without_the_points_opens_as_before :: proc(t: ^testing.T) {
	m := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&m)
	for &c, i in m.corners do c.uv = {f32(i), 0}
	bytes, made, why := meshio.write_glb(m)
	if !testing.expect(t, made, why) do return
	defer delete(bytes)
	at := strings.index(string(bytes), "\"_POINT\"")
	if !testing.expect(t, at > 0, "the file names each vertex's point") do return
	copy(bytes[at:], "\"_OTHER\"")
	path := test_temp_path(t, "other.glb")
	testing.expect(t, os.write_entire_file(path, bytes) == nil, "it is written")
	back, ok, message := meshio.load_mesh(path)
	defer scene.mesh_destroy(&back)
	testing.expect(t, ok, message)
	testing.expectf(t, len(back.positions) == 24, "a point for each corner, got %d", len(back.positions))
}
