// SPDX-License-Identifier: GPL-2.0-or-later
// Player clearance for Jump_Pad, Teleporter, Arrival and Player_Start markers against the
// solid shapes, plus marker block names, messages and helpers.
package tests

import "core:math"
import "core:math/linalg"
import "core:testing"
import "src:scene"

@(private="file")
Clearance_Marker :: enum { Player_Start, Arrival, Jump_Pad, Teleporter }

@(private="file")
Clearance_Solid :: enum { Box, Cylinder, Cone, Sphere, Terrain }

@(private="file")
Clearance_Case :: enum { Inside, Touching, Clear }

@(private="file")
clearance_marker_pos :: proc(kind: Clearance_Marker, floor_y: f32) -> scene.Vec3 {
	switch kind {
	case .Player_Start, .Arrival: return {0, floor_y + 0.75, 0}
	case .Jump_Pad, .Teleporter:  return {0, floor_y, 0}
	}
	return {}
}

@(private="file")
clearance_add_marker :: proc(s: ^scene.Scene, mat: scene.Material_ID, kind: Clearance_Marker, floor_y: f32) -> scene.Node_ID {
	pos := clearance_marker_pos(kind, floor_y)
	switch kind {
	case .Player_Start: return scene.add_node(s, "Start", scene.Node_Kind(scene.Player_Start{}), pos, mat)
	case .Arrival:      return scene.add_node(s, "Landing", scene.Node_Kind(scene.Arrival{}), pos, mat)
	case .Jump_Pad:     return scene.add_node(s, "Pad", scene.Node_Kind(scene.Jump_Pad{}), pos, mat)
	case .Teleporter:   return scene.add_node(s, "Tele", scene.Node_Kind(scene.Teleporter{}), pos, mat)
	}
	return 0
}

@(private="file")
clearance_solid_label :: proc(kind: Clearance_Solid) -> string {
	switch kind {
	case .Box:      return "Box"
	case .Cylinder: return "Cylinder"
	case .Cone:     return "Cone"
	case .Sphere:   return "Sphere"
	case .Terrain:  return "Terrain"
	}
	return ""
}

// 5x5 terrain over 8x8, 1 high. The centre sample carries the bump; other samples are flat base.
@(private="file")
clearance_terrain_hf :: proc(base, bump: f32) -> scene.Heightfield {
	samples := make([]f32, 25)
	for i in 0 ..< len(samples) do samples[i] = base
	samples[2 * 5 + 2] = bump
	return scene.Heightfield{res = {5, 5}, samples = samples, size = {8, 1, 8}}
}

@(private="file")
clearance_add_solid :: proc(s: ^scene.Scene, mat: scene.Material_ID, kind: Clearance_Solid, relation: Clearance_Case) {
	switch kind {
	case .Box:
		box_pos: scene.Vec3
		switch relation {
		case .Inside:   box_pos = {0, 0.875, 0}
		case .Touching: box_pos = {0.46875 + 0.5, 0.875, 0}
		case .Clear:    box_pos = {1.3, 0.875, 0}
		}
		scene.add_node(s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), box_pos, mat)
	case .Cylinder:
		cyl_pos: scene.Vec3
		cyl_radius: f32
		switch relation {
		case .Inside:
			cyl_pos = {0, 0.875, 0}
			cyl_radius = 1.0
		case .Touching:
			cyl_pos = {0.96875, 1.0, 0}
			cyl_radius = 0.5
		case .Clear:
			cyl_pos = {1.4, 1.0, 0}
			cyl_radius = 0.5
		}
		scene.add_node(s, "Cylinder", scene.Shape(scene.Cylinder{radius = cyl_radius, height = 2}), cyl_pos, mat)
	case .Cone:
		cone_pos: scene.Vec3
		cone_radius: f32
		switch relation {
		case .Inside:
			cone_pos = {0, 1.01, 0}
			cone_radius = 1.0
		case .Touching:
			cone_pos = {0.96875, 1.01, 0}
			cone_radius = 0.5
		case .Clear:
			cone_pos = {1.4, 1.01, 0}
			cone_radius = 0.5
		}
		scene.add_node(s, "Cone", scene.Shape(scene.Cone{radius = cone_radius, height = 2}), cone_pos, mat)
	case .Sphere:
		sphere_pos: scene.Vec3
		sphere_radius: f32
		switch relation {
		case .Inside:
			sphere_pos = {0, 0.875, 0}
			sphere_radius = 1.2
		case .Touching:
			sphere_pos = {0.96875, 1.0, 0}
			sphere_radius = 0.5
		case .Clear:
			sphere_pos = {1.4, 1.0, 0}
			sphere_radius = 0.5
		}
		scene.add_node(s, "Sphere", scene.Shape(scene.Sphere{radius = sphere_radius}), sphere_pos, mat)
	case .Terrain:
		base, bump: f32
		switch relation {
		case .Inside:
			base = 0
			bump = 1
		case .Touching:
			base = 0.01
			bump = 0.01
		case .Clear:
			base = 0
			bump = 1
		}
		scene.add_node(s, "Terrain", scene.Shape(clearance_terrain_hf(base, bump)), {0, 0, 0}, mat)
	}
}

@(private="file")
clearance_check_solid_case :: proc(t: ^testing.T, marker_kind: Clearance_Marker, solid_kind: Clearance_Solid, relation: Clearance_Case) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	floor_y := f32(0)
	if solid_kind == .Terrain && relation == .Clear do floor_y = 1
	marker := clearance_add_marker(&s, mat, marker_kind, floor_y)
	if relation == .Clear {
		// A supporting floor under the marker must not itself count as a blocker.
		scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {4, 1, 4}}), {0, floor_y - 0.5, 0}, mat)
	}
	clearance_add_solid(&s, mat, solid_kind, relation)
	blocker, blocked := scene.marker_blocked(&s, marker)
	want := relation != .Clear
	testing.expectf(t, blocked == want, "%v with %v %v: blocked=%v blocker=%s", marker_kind, solid_kind, relation, blocked, blocker)
	if want {
		testing.expectf(t, blocker == clearance_solid_label(solid_kind), "%v with %v %v: blocker=%s", marker_kind, solid_kind, relation, blocker)
	} else {
		testing.expectf(t, blocker == "", "%v with %v clear: blocker=%s", marker_kind, solid_kind, blocker)
	}
}

@(test)
player_markers_inside_touching_and_clear_for_every_marker_and_solid :: proc(t: ^testing.T) {
	markers := [4]Clearance_Marker{.Player_Start, .Arrival, .Jump_Pad, .Teleporter}
	solids := [5]Clearance_Solid{.Box, .Cylinder, .Cone, .Sphere, .Terrain}
	relations := [3]Clearance_Case{.Inside, .Touching, .Clear}
	for marker in markers {
		for solid in solids {
			for relation in relations {
				clearance_check_solid_case(t, marker, solid, relation)
			}
		}
	}
}

@(test)
terrain_flat_supports_player_bump_blocks_and_above_is_clear :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	start := clearance_add_marker(&s, mat, .Player_Start, 0)
	flat_terrain := scene.add_node(&s, "Flat Terrain", scene.Shape(clearance_terrain_hf(0, 0)), {0, 0, 0}, mat)
	_, blocked := scene.marker_blocked(&s, start)
	testing.expect(t, !blocked, "flat terrain supports the player without blocking")

	scene.find_node(&s, flat_terrain).hidden = true
	scene.add_node(&s, "Bump", scene.Shape(clearance_terrain_hf(0, 1)), {0, 0, 0}, mat)
	_, blocked = scene.marker_blocked(&s, start)
	testing.expect(t, blocked, "a bump under the player blocks")

	n := scene.find_node(&s, start)
	n.xform.position.y = 1.75
	_, blocked = scene.marker_blocked(&s, start)
	testing.expect(t, !blocked, "standing box above the bump is clear")
}

@(test)
marker_clearance_ignores_hidden_csg_and_unsupported_nodes :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	pad := scene.add_node(&s, "Pad", scene.Node_Kind(scene.Jump_Pad{}), {0, 0, 0}, mat)
	hidden_box := scene.add_node(&s, "Hidden", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0.875, 0}, mat)
	scene.find_node(&s, hidden_box).hidden = true
	hidden_parent := scene.add_node(&s, "Hidden parent", scene.Node_Kind(scene.Group{}), {0, 0, 0}, mat)
	scene.find_node(&s, hidden_parent).hidden = true
	hidden_child := scene.add_node(&s, "Hidden child", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0.875, 0}, mat)
	scene.find_node(&s, hidden_child).parent = hidden_parent
	csg := scene.add_node(&s, "Union", scene.Node_Kind(scene.CSG_Op.Union), {0, 0, 0}, mat)
	in_boolean := scene.add_node(&s, "Inside boolean", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0.875, 0}, mat)
	scene.find_node(&s, in_boolean).parent = csg
	scene.add_node(&s, "Torus", scene.Shape(scene.Torus{major = 1, minor = 1}), {0, 0.875, 0}, mat)
	scene.add_node(&s, "Plane", scene.Shape(scene.Plane{}), {0, 0.5, 0}, mat)
	scene.add_node(&s, "Mesh", scene.Shape(scene.Mesh_Ref{}), {0, 0.875, 0}, mat)
	scene.add_node(&s, "Group", scene.Node_Kind(scene.Group{}), {0, 0, 0}, mat)
	hidden_marker := scene.add_node(&s, "Hidden pad", scene.Node_Kind(scene.Jump_Pad{}), {0, 0, 0}, mat)
	scene.find_node(&s, hidden_marker).hidden = true
	marker_parent := scene.add_node(&s, "Hidden marker parent", scene.Node_Kind(scene.Group{}), {0, 0, 0}, mat)
	scene.find_node(&s, marker_parent).hidden = true
	child_marker := scene.add_node(&s, "Hidden child pad", scene.Node_Kind(scene.Jump_Pad{}), {0, 0, 0}, mat)
	scene.find_node(&s, child_marker).parent = marker_parent

	_, blocked := scene.marker_blocked(&s, pad)
	testing.expect(t, !blocked, "hidden, under-CSG and unsupported shapes do not block")
	blocks := scene.marker_blocks(&s)
	testing.expect(t, len(blocks) == 0, "hidden markers are not reported")
	if len(blocks) > 0 do clearance_free_blocks(blocks)
	_, hidden_blocked := scene.marker_blocked(&s, hidden_marker)
	testing.expect(t, !hidden_blocked, "a hidden marker is ignored")
	_, child_blocked := scene.marker_blocked(&s, child_marker)
	testing.expect(t, !child_blocked, "a marker with a hidden parent is ignored")

	scene.add_node(&s, "Wall", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0.875, 0}, mat)
	blocker, blocked_now := scene.marker_blocked(&s, pad)
	testing.expectf(t, blocked_now && blocker == "Wall", "the visible wall blocks: %s %v", blocker, blocked_now)
	blocks = scene.marker_blocks(&s)
	testing.expectf(t, len(blocks) == 1, "one blocked marker, got %d", len(blocks))
	if len(blocks) == 1 {
		testing.expect(t, blocks[0].id == pad && blocks[0].name == "Pad" && blocks[0].solid == "Wall", "block fields")
	}
	clearance_free_blocks(blocks)
}

@(private="file")
clearance_check_shape_xform :: proc(
	t: ^testing.T,
	label: string,
	marker_kind: Clearance_Marker,
	floor_y: f32,
	shape: scene.Node_Kind,
	xform: scene.Transform,
	want_blocked: bool,
) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	marker := clearance_add_marker(&s, mat, marker_kind, floor_y)
	solid := scene.add_node(&s, "Solid", shape, xform.position, mat)
	scene.find_node(&s, solid).xform = xform
	_, blocked := scene.marker_blocked(&s, marker)
	testing.expectf(t, blocked == want_blocked, "%s: blocked=%v want=%v", label, blocked, want_blocked)
}

@(test)
marker_clearance_handles_rotated_scaled_and_degenerate_solids :: proc(t: ^testing.T) {
	xf := scene.IDENTITY
	xf.position = {0.96875, 0.875, 0}
	xf.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	xf.scale = {2, 1, 1}
	clearance_check_shape_xform(t, "rotated scaled box touches", .Jump_Pad, 0, scene.Shape(scene.Box{size = {1, 1, 1}}), xf, true)
	xf.position = {1.6, 0.875, 0}
	clearance_check_shape_xform(t, "rotated scaled box clear", .Jump_Pad, 0, scene.Shape(scene.Box{size = {1, 1, 1}}), xf, false)

	xf = scene.IDENTITY
	xf.position = {0.4, 1, 0}
	xf.rotation = linalg.quaternion_from_euler_angle_z_f32(math.to_radians_f32(30))
	clearance_check_shape_xform(t, "rotated cylinder overlaps", .Jump_Pad, 0, scene.Shape(scene.Cylinder{radius = 0.5, height = 2}), xf, true)
	xf.position = {3, 1, 0}
	clearance_check_shape_xform(t, "rotated cylinder clear", .Jump_Pad, 0, scene.Shape(scene.Cylinder{radius = 0.5, height = 2}), xf, false)

	xf = scene.IDENTITY
	xf.position = {0.4, 2.01, 0}
	xf.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(30))
	xf.scale = {1, 2, 1}
	clearance_check_shape_xform(t, "rotated scaled cone overlaps", .Jump_Pad, 0, scene.Shape(scene.Cone{radius = 0.5, height = 2}), xf, true)
	xf.position = {3, 2.01, 0}
	clearance_check_shape_xform(t, "rotated scaled cone clear", .Jump_Pad, 0, scene.Shape(scene.Cone{radius = 0.5, height = 2}), xf, false)

	xf = scene.IDENTITY
	xf.position = {0, 0.875, 0}
	xf.rotation = linalg.quaternion_from_euler_angle_z_f32(math.to_radians_f32(30))
	xf.scale = {2, 1, 1}
	clearance_check_shape_xform(t, "rotated scaled sphere overlaps", .Jump_Pad, 0, scene.Shape(scene.Sphere{radius = 0.5}), xf, true)
	xf.position = {3, 0.875, 0}
	clearance_check_shape_xform(t, "rotated scaled sphere clear", .Jump_Pad, 0, scene.Shape(scene.Sphere{radius = 0.5}), xf, false)

	xf = scene.IDENTITY
	xf.position = {0, 0, 0}
	xf.rotation = linalg.quaternion_from_euler_angle_y_f32(math.to_radians_f32(90))
	xf.scale = {2, 1, 2}
	clearance_check_shape_xform(t, "rotated scaled terrain bump blocks", .Jump_Pad, 0, scene.Shape(clearance_terrain_hf(0, 1)), xf, true)
	clearance_check_shape_xform(t, "rotated scaled terrain above clear", .Jump_Pad, 1, scene.Shape(clearance_terrain_hf(0, 1)), xf, false)

	xf = scene.IDENTITY
	xf.position = {0, 0.875, 0}
	xf.scale = {0, 1, 1}
	clearance_check_shape_xform(t, "near-zero scale guarded", .Jump_Pad, 0, scene.Shape(scene.Sphere{radius = 1}), xf, false)
}

@(private="file")
clearance_free_blocks :: proc(blocks: []scene.Marker_Block) {
	for block in blocks {
		delete(block.name)
		delete(block.solid)
	}
	delete(blocks)
}

@(test)
marker_clearance_names_messages_and_single_helpers :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	scene.add_node(&s, "", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 0.875, 0}, mat)
	pad := scene.add_node(&s, "", scene.Node_Kind(scene.Jump_Pad{}), {0, 0, 0}, mat)
	landing := scene.add_node(&s, "Landing", scene.Node_Kind(scene.Arrival{}), {0, 0.75, 0}, mat)
	clear_start := scene.add_node(&s, "Clear Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 4}, mat)

	blocker, blocked := scene.marker_blocked(&s, pad)
	testing.expectf(t, blocked && blocker == "Box", "jump pad blocked by unnamed box: %s %v", blocker, blocked)
	blocker, blocked = scene.marker_blocked(&s, landing)
	testing.expectf(t, blocked && blocker == "Box", "landing blocked by unnamed box: %s %v", blocker, blocked)
	blocker, blocked = scene.marker_blocked(&s, clear_start)
	testing.expect(t, !blocked && blocker == "", "clear start has no blocker")

	blocks := scene.marker_blocks(&s)
	testing.expectf(t, len(blocks) == 2, "two blocked markers, got %d", len(blocks))
	if len(blocks) == 2 {
		testing.expect(t, blocks[0].id == pad && blocks[0].name == "Jump pad" && blocks[0].solid == "Box", "first block fields")
		testing.expect(t, blocks[1].id == landing && blocks[1].name == "Landing" && blocks[1].solid == "Box", "second block fields")
		message := scene.marker_block_message(blocks)
		testing.expect_value(t, message, "player markers inside or touching solids: Jump pad (Box), Landing (Box)")
		first := scene.marker_first_text(blocks[0])
		testing.expect_value(t, first, "Jump pad is inside or touching Box")
		delete(first)
		delete(message)
	}
	clearance_free_blocks(blocks)

	one, ok := scene.marker_block_for(&s, pad)
	testing.expect(t, ok && one.id == pad && one.name == "Jump pad" && one.solid == "Box", "single block_for fields")
	if ok {
		delete(one.name)
		delete(one.solid)
	}
	none, none_ok := scene.marker_block_for(&s, clear_start)
	testing.expect(t, !none_ok && none.id == 0 && none.name == "" && none.solid == "", "clear marker has no block_for")
	empty: []scene.Marker_Block
	testing.expect_value(t, scene.marker_block_message(empty), "")

	s2: scene.Scene
	defer scene.destroy(&s2)
	mat2 := scene.add_material(&s2, scene.Material{color = {1, 1, 1}, roughness = 1})
	tele := scene.add_node(&s2, "", scene.Node_Kind(scene.Teleporter{}), {0, 0, 0}, mat2)
	scene.add_node(&s2, "", scene.Shape(scene.Cylinder{radius = 1, height = 2}), {0, 1, 0}, mat2)
	start := scene.add_node(&s2, "", scene.Node_Kind(scene.Player_Start{}), {4, 0.75, 0}, mat2)
	scene.add_node(&s2, "", scene.Shape(scene.Cone{radius = 1, height = 2}), {4, 1.01, 0}, mat2)
	sky := scene.add_node(&s2, "Sky", scene.Node_Kind(scene.Arrival{}), {8, 0.75, 0}, mat2)
	scene.add_node(&s2, "", scene.Shape(scene.Sphere{radius = 1}), {8, 0.875, 0}, mat2)
	pad2 := scene.add_node(&s2, "Pad", scene.Node_Kind(scene.Jump_Pad{}), {12, 0, 0}, mat2)
	scene.add_node(&s2, "", scene.Shape(clearance_terrain_hf(0, 1)), {12, 0, 0}, mat2)
	arrival2 := scene.add_node(&s2, "", scene.Node_Kind(scene.Arrival{}), {16, 0.75, 0}, mat2)
	scene.add_node(&s2, "", scene.Shape(scene.Box{size = {2, 2, 2}}), {16, 0.875, 0}, mat2)

	blocks2 := scene.marker_blocks(&s2)
	testing.expectf(t, len(blocks2) == 5, "five blocked markers in order, got %d", len(blocks2))
	if len(blocks2) == 5 {
		testing.expect(t, blocks2[0].id == tele && blocks2[0].name == "Teleporter" && blocks2[0].solid == "Cylinder", "teleporter block")
		testing.expect(t, blocks2[1].id == start && blocks2[1].name == "Player start" && blocks2[1].solid == "Cone", "start block")
		testing.expect(t, blocks2[2].id == sky && blocks2[2].name == "Sky" && blocks2[2].solid == "Sphere", "sky block")
		testing.expect(t, blocks2[3].id == pad2 && blocks2[3].name == "Pad" && blocks2[3].solid == "Terrain", "pad block")
		testing.expect(t, blocks2[4].id == arrival2 && blocks2[4].name == "Landing" && blocks2[4].solid == "Box", "landing block")
		message2 := scene.marker_block_message(blocks2)
		testing.expect_value(t, message2, "player markers inside or touching solids: Teleporter (Cylinder), Player start (Cone), Sky (Sphere), Pad (Terrain), Landing (Box)")
		first2 := scene.marker_first_text(blocks2[1])
		testing.expect_value(t, first2, "Player start is inside or touching Cone")
		delete(first2)
		delete(message2)
	}
	clearance_free_blocks(blocks2)
	one2, ok2 := scene.marker_block_for(&s2, pad2)
	testing.expect(t, ok2 && one2.id == pad2 && one2.name == "Pad" && one2.solid == "Terrain", "single block_for on pad")
	if ok2 {
		delete(one2.name)
		delete(one2.solid)
	}
}

@(test)
marker_inside_a_glowing_sphere_is_clear :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	lamp := scene.add_material(&s, scene.Material{emission = {5, 5, 5}})
	scene.add_node(&s, "Light", scene.Shape(scene.Sphere{radius = 2}), {0, 0, 0}, lamp)
	a := scene.add_node(&s, "Landing", scene.Arrival{}, {0, 0, 0}, 0)
	_, blocked := scene.marker_blocked(&s, a)
	testing.expect(t, !blocked, "a glowing sphere is a light in the game, not a solid")
}
