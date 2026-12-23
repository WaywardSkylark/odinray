// SPDX-License-Identifier: GPL-2.0-or-later
// Rig skin stays one entry per point through every mesh tool, and edit mode edits the rest shape.
package tests

import "core:math"
import "core:math/linalg"
import "core:sync"
import "core:testing"
import "src:scene"
import editor "../src"

@(private)
rig_skin_near :: proc(a, b: scene.Vec3) -> bool { return linalg.length(a - b) < 1e-4 }

@(private)
rig_skin_rig :: proc(m: ^scene.Mesh, posed := true) {
	append(&m.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	append(&m.bones, scene.Mesh_Bone{parent = 0, rest = linalg.matrix4_translate(scene.Vec3{0, 1, 0}), turn = 1})
	append(&m.bones, scene.Mesh_Bone{parent = 1, rest = linalg.matrix4_translate(scene.Vec3{0, 2, 0}), turn = 1})
	for i in 0 ..< len(m.positions) {
		b0 := u16(i % 2)
		b1 := u16((i + 1) % 3)
		if b1 == b0 do b1 = u16((int(b0) + 1) % 3)
		w0 := f32(0.6) + f32(i % 3) * f32(0.1)
		append(&m.skin, scene.Mesh_Skin{bone = {b0, b1, 0, 0}, weight = {w0, 1 - w0, 0, 0}})
	}
	if posed {
		m.bones[0].move = scene.Vec3{0.05, 0, 0}
		m.bones[1].turn = linalg.quaternion_angle_axis_f32(0.35, {0, 0, 1})
		scene.mesh_pose_update(m)
	}
}

@(private)
rig_skin_check :: proc(t: ^testing.T, m: ^scene.Mesh, tag: string) {
	if len(m.skin) > 0 do testing.expectf(t, len(m.skin) == len(m.positions), "%s: skin %d entries for %d points", tag, len(m.skin), len(m.positions))
	for f, fi in m.frames do testing.expectf(t, len(f) == len(m.positions), "%s: frame %d has %d points for %d", tag, fi + 1, len(f), len(m.positions))
	for s, i in m.skin {
		sum := f32(0)
		ok := true
		for k in 0 ..< 4 {
			w := s.weight[k]
			if !(w >= 0) || w != w do ok = false
			if w > 0 {
				sum += w
				if int(s.bone[k]) >= len(m.bones) do ok = false
			}
		}
		if !ok {
			testing.expectf(t, false, "%s: point %d has a bad skin entry %v", tag, i, s)
			break
		}
		if sum > 0 {
			if abs(sum - 1) > 1e-4 {
				testing.expectf(t, false, "%s: point %d weights sum to %v, not 1", tag, i, sum)
				break
			}
		}
	}
	if scene.mesh_is_posed(m^) && len(m.skin) > 0 {
		if len(m.posed) != len(m.positions) {
			testing.expectf(t, false, "%s: posed has %d points for %d", tag, len(m.posed), len(m.positions))
			return
		}
		ref := scene.mesh_clone(m^)
		scene.mesh_pose_update(&ref)
		good := true
		for p, i in m.posed {
			if !rig_skin_near(p, ref.posed[i]) {
				testing.expectf(t, false, "%s: posed point %d is stale: %v, should be %v", tag, i, p, ref.posed[i])
				good = false
				break
			}
		}
		scene.mesh_destroy(&ref)
		if good do testing.expect(t, true, tag)
	} else if len(m.posed) > 0 {
		testing.expectf(t, false, "%s: an unposed mesh has posed points", tag)
	}
}

@(private)
rig_skin_quad :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {-1, 0, -1}, {1, 0, -1}, {1, 0, 1}, {-1, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	return m
}

@(private)
rig_skin_two_quads :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {-1, 0, -1}, {0, 0, -1}, {0, 0, 0}, {-1, 0, 0}, {1, 0, 0}, {2, 0, 0}, {2, 0, 1}, {1, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	_ = scene.mesh_add_face(&m, {4, 5, 6, 7})
	return m
}

@(private)
rig_skin_weld_mesh :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {0, 0, 0}, {1, 0, 0}, {1, 0, 1}, {0, 0, 1}, {1, 0, 0}, {2, 0, 0}, {2, 0, 1}, {1, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	_ = scene.mesh_add_face(&m, {4, 5, 6, 7})
	return m
}

@(private)
rig_skin_grid :: proc() -> scene.Mesh {
	m: scene.Mesh
	for z in 0 ..< 3 do for x in 0 ..< 3 do append(&m.positions, {f32(x), 0, f32(z)})
	for z in 0 ..< 2 do for x in 0 ..< 2 {
		a := u32(z * 3 + x)
		_ = scene.mesh_add_face(&m, {a, a + 3, a + 4, a + 1})
	}
	return m
}

@(private)
rig_skin_open_box :: proc() -> scene.Mesh {
	m := scene.mesh_box({2, 2, 2})
	_ = scene.mesh_delete_face(&m, 5)
	return m
}

@(private)
rig_skin_tri_grid :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {0, 0, 0}, {1, 0, 0}, {1, 0, 1}, {0, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 3, 2})
	_ = scene.mesh_add_face(&m, {0, 2, 1})
	return m
}

@(private)
rig_skin_boundary_corner :: proc(m: ^scene.Mesh) -> int {
	Key :: struct { a, b: u32 }
	uses := make(map[Key]int, context.temp_allocator)
	for f in m.faces do for k in 0 ..< f.count {
		a := m.corners[f.first + k].vertex
		b := m.corners[f.first + (k + 1) % f.count].vertex
		uses[Key{min(a, b), max(a, b)}] += 1
	}
	for f in m.faces do for k in 0 ..< f.count {
		a := m.corners[f.first + k].vertex
		b := m.corners[f.first + (k + 1) % f.count].vertex
		if uses[Key{min(a, b), max(a, b)}] == 1 do return int(f.first) + int(k)
	}
	return -1
}

@(private)
rig_skin_base :: proc(tool: string) -> scene.Mesh {
	switch tool {
	case "extrude_edges", "fill_hole": return rig_skin_open_box()
	case "extrude_edges_quad", "bridge": return rig_skin_two_quads()
	case "weld": return rig_skin_weld_mesh()
	case "smooth_open": return rig_skin_grid()
	case "tris_to_quads", "triangulate": return rig_skin_tri_grid()
	case "drop_unused", "drop_unused_extra":
		m := scene.mesh_box({2, 2, 2})
		append(&m.positions, {9, 9, 9})
		return m
	case: return scene.mesh_box({2, 2, 2})
	}
}

@(private)
rig_skin_run_tool :: proc(tool: string, m: ^scene.Mesh) -> bool {
	switch tool {
	case "extrude": return scene.mesh_extrude_face(m, 0, 0.1)
	case "inset": return scene.mesh_inset_face(m, 0, 0.2)
	case "delete_face": return scene.mesh_delete_face(m, 0)
	case "delete_faces": return scene.mesh_delete_faces(m, {0, 1})
	case "delete_faces_drop": return scene.mesh_delete_faces(m, {0, 1, 2, 3, 4})
	case "flip": return scene.mesh_flip_face(m, 0)
	case "subdivide_face": return scene.mesh_subdivide_face(m, 0)
	case "subdivide_faces": return scene.mesh_subdivide_faces(m, {0, 1})
	case "smooth", "smooth_open": return scene.mesh_smooth(m)
	case "split_edge": return scene.mesh_split_edge(m, 0) >= 0
	case "split_edges": return scene.mesh_split_edges(m, {0, 1})
	case "loop_cut": return scene.mesh_loop_cut(m, 0)
	case "bevel": return scene.mesh_bevel_edges(m, {0}, 0.15)
	case "bevel_touch":
		top := -1
		for f, fi in m.faces {
			all := true
			for k in 0 ..< f.count do if m.positions[m.corners[f.first + k].vertex].y < 0.99 do all = false
			if all do top = fi
		}
		if top < 0 do return false
		f := m.faces[top]
		cs := [4]int{int(f.first), int(f.first) + 1, int(f.first) + 2, int(f.first) + 3}
		return scene.mesh_bevel_edges(m, cs[:], 0.25)
	case "weld": return scene.mesh_weld(m, 0.01) > 0
	case "join":
		pts: [dynamic]u32
		defer delete(pts)
		scene.mesh_element_points(m^, .Face, 0, &pts)
		if len(pts) < 2 do return false
		return scene.mesh_join_points(m, pts[:2]) >= 0
	case "connect":
		f := m.faces[0]
		return scene.mesh_connect_points(m, m.corners[f.first].vertex, m.corners[f.first + 2].vertex)
	case "mirror_x": return scene.mesh_mirror(m, 0)
	case "mirror_y": return scene.mesh_mirror(m, 1)
	case "mirror_z": return scene.mesh_mirror(m, 2)
	case "fill_hole":
		c := rig_skin_boundary_corner(m)
		return c >= 0 && scene.mesh_fill_hole(m, c)
	case "bridge": return scene.mesh_bridge(m, 0, 4)
	case "dissolve": return scene.mesh_dissolve_edges(m, {0})
	case "extrude_edges":
		c := rig_skin_boundary_corner(m)
		return c >= 0 && scene.mesh_extrude_edges(m, {c}, {0, 1, 0})
	case "extrude_edges_quad": return scene.mesh_extrude_edges(m, {0, 1}, {0, 1, 0})
	case "duplicate":
		_, ok := scene.mesh_duplicate_faces(m, {0})
		return ok
	case "attach":
		src := scene.mesh_clone(m^)
		defer scene.mesh_destroy(&src)
		return scene.mesh_attach(m, src, linalg.matrix4_translate_f32({2, 0, 0}))
	case "tris_to_quads": return scene.mesh_tris_to_quads(m, nil) > 0
	case "triangulate": return scene.mesh_triangulate(m, nil)
	case "drop_unused", "drop_unused_extra":
		_ = scene.mesh_drop_unused(m)
		return true
	}
	return false
}

@(test)
rig_skin_keeps_up_with_every_point_tool :: proc(t: ^testing.T) {
	tools := []string{
		"extrude", "inset", "delete_face", "delete_faces", "delete_faces_drop", "flip",
		"subdivide_face", "subdivide_faces", "smooth", "smooth_open", "split_edge", "split_edges",
		"loop_cut", "bevel", "bevel_touch", "weld", "join", "connect",
		"mirror_x", "mirror_y", "mirror_z", "fill_hole", "bridge", "dissolve",
		"extrude_edges", "extrude_edges_quad", "duplicate", "attach",
		"tris_to_quads", "triangulate", "drop_unused", "drop_unused_extra",
	}
	for tool in tools {
		m := rig_skin_base(tool)
		rig_skin_rig(&m, true)
		ok := rig_skin_run_tool(tool, &m)
		testing.expectf(t, ok, "%s: tool should succeed on a rigged mesh", tool)
		rig_skin_check(t, &m, tool)
		scene.mesh_destroy(&m)
	}
}

@(test)
rig_skin_drop_unused_remaps_weights :: proc(t: ^testing.T) {
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	// Point 1 is unused; the quad uses points 0, 2, 3, 4, so every later skin shifts down by one.
	append(&m.positions, {-1, 0, -1}, {9, 9, 9}, {1, 0, -1}, {1, 0, 1}, {-1, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 2, 3, 4})
	rig_skin_rig(&m, true)
	old_skin := make([]scene.Mesh_Skin, len(m.skin))
	defer delete(old_skin)
	copy(old_skin, m.skin[:])
	remap := scene.mesh_drop_unused(&m)
	testing.expect(t, len(remap) == 5 && remap[1] < 0, "the unused point is dropped")
	testing.expect(t, len(m.positions) == 4 && len(m.skin) == 4, "skin follows the remaining four points")
	rig_skin_check(t, &m, "drop_unused remap")
	for old in ([4]int{0, 2, 3, 4}) {
		ni := remap[old]
		if ni < 0 || ni >= len(m.skin) {
			testing.expectf(t, false, "old point %d has a bad new index %d", old, ni)
			continue
		}
		for k in 0 ..< 4 {
			testing.expectf(t, abs(m.skin[ni].weight[k] - old_skin[old].weight[k]) < 1e-5, "point %d weight %d kept its weight", old, k)
			if m.skin[ni].weight[k] > 0 do testing.expectf(t, m.skin[ni].bone[k] == old_skin[old].bone[k], "point %d weight %d kept its bone", old, k)
		}
	}
}

@(test)
rig_skin_separate_and_attach :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&m)
	rig_skin_rig(&m, true)
	part, ok := scene.mesh_separate(&m, {0, 1})
	testing.expect(t, ok, "separate succeeds on a rigged mesh")
	if ok {
		testing.expect(t, len(part.bones) == 3, "part copies the bones")
		testing.expect(t, len(part.skin) == len(part.positions) && len(part.skin) > 0, "part copies its points' skin")
		testing.expect(t, len(part.posed) == len(part.positions), "part pose is rebuilt")
		rig_skin_check(t, &part, "separate part")
		scene.mesh_destroy(&part)
	}
	rig_skin_check(t, &m, "separate original")

	// Attach an unrigged mesh to a rigged one: the new points get zero weights.
	dst := scene.mesh_box({2, 2, 2})
	defer scene.mesh_destroy(&dst)
	rig_skin_rig(&dst, true)
	before := len(dst.positions)
	src := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&src)
	testing.expect(t, scene.mesh_attach(&dst, src, linalg.matrix4_translate_f32({4, 0, 0})), "attach unrigged succeeds")
	testing.expect(t, len(dst.skin) == len(dst.positions) && len(dst.positions) == before + len(src.positions), "attach adds zero skins for unrigged source points")
	for i in before ..< len(dst.positions) {
		sum := f32(0)
		for k in 0 ..< 4 do sum += dst.skin[i].weight[k]
		testing.expectf(t, abs(sum) < 1e-6, "attached unrigged point %d has zero weight", i)
	}
	rig_skin_check(t, &dst, "attach unrigged to rigged")

	// Attach a rigged mesh whose bone indices are beyond the destination's: its bones come along
	// and its weights are remapped onto them.
	bt := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&bt)
	append(&bt.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	for i in 0 ..< len(bt.positions) do append(&bt.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	scene.mesh_pose_update(&bt)
	bsrc := scene.mesh_box({1, 1, 1})
	defer scene.mesh_destroy(&bsrc)
	for _ in 0 ..< 4 do append(&bsrc.bones, scene.Mesh_Bone{parent = -1, rest = 1, turn = 1})
	for _ in 0 ..< len(bsrc.positions) do append(&bsrc.skin, scene.Mesh_Skin{bone = {3, 0, 0, 0}, weight = {1, 0, 0, 0}})
	scene.mesh_pose_update(&bsrc)
	testing.expect(t, scene.mesh_attach(&bt, bsrc, 1), "attach rigged source succeeds")
	testing.expect(t, len(bt.bones) == 5, "source bones are copied into destination")
	testing.expect(t, bt.skin[len(bt.positions) - 1].bone[0] == 4, "source bone index is remapped into destination")
	rig_skin_check(t, &bt, "attach rigged to different rig")
}

@(test)
edit_mode_edits_rest_and_leaving_restores_pose :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // edit mode is program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	s: scene.Scene
	defer scene.destroy(&s)
	m := scene.mesh_box({2, 2, 2})
	rig_skin_rig(&m, true)
	mid := scene.add_mesh(&s, m)
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	id := scene.add_node(&s, "Rigged", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)

	mm := scene.find_mesh(&s, mid)
	rest := make([]scene.Vec3, len(mm.positions))
	defer delete(rest)
	copy(rest, mm.positions[:])
	testing.expect(t, len(mm.posed) == len(mm.positions), "the mesh starts posed")
	differs := false
	for p, i in mm.positions do if !rig_skin_near(p, mm.posed[i]) do differs = true
	testing.expect(t, differs, "the pose moves some points away from rest")

	editor.edit_enter(&s, id)
	defer if editor.edit.on do editor.edit_leave()
	mm = scene.find_mesh(&s, mid)
	testing.expectf(t, mm.shown == -1, "editing a rigged mesh shows rest (shown=%d)", mm.shown)
	shown := scene.mesh_points(mm^)
	same_rest := len(shown) == len(rest)
	if same_rest do for p, i in rest do if !rig_skin_near(p, shown[i]) do same_rest = false
	testing.expect(t, same_rest, "edit mode displays the unposed points")

	// Moving a point while editing changes rest, not the stale pose.
	h: scene.History
	defer scene.history_destroy(&h)
	to := mm.positions[0] + scene.Vec3{0, 0.25, 0}
	moved := [1]scene.Vec3{to}
	pts := [1]u32{0}
	testing.expect(t, scene.move_mesh_points(&s, &h, mid, pts[:], moved[:]), "moving a rest point succeeds")
	shown = scene.mesh_points(scene.find_mesh(&s, mid)^)
	testing.expect(t, rig_skin_near(shown[0], to), "edit mode shows the moved rest point")

	editor.edit_leave()
	mm = scene.find_mesh(&s, mid)
	testing.expect(t, mm.shown == 0, "leaving edit mode shows the pose again")
	testing.expect(t, len(mm.posed) == len(mm.positions), "leaving rebuilds posed to match points")
	testing.expect(t, len(mm.posed) > 0, "the posed shape is back")
	ref := scene.mesh_clone(mm^)
	defer scene.mesh_destroy(&ref)
	scene.mesh_pose_update(&ref)
	same_pose := len(mm.posed) == len(ref.posed)
	if same_pose do for p, i in mm.posed do if !rig_skin_near(p, ref.posed[i]) do same_pose = false
	testing.expect(t, same_pose, "leaving refreshes the pose from the edited rest shape")
	shown = scene.mesh_points(mm^)
	testing.expect(t, rig_skin_near(shown[0], mm.posed[0]), "mesh_points returns posed after leaving edit mode")
	moved_pose := false
	for p, i in mm.positions do if !rig_skin_near(mm.posed[i], p) do moved_pose = true
	testing.expect(t, moved_pose, "the restored pose still differs from rest")
}

@(test)
rig_skin_unposed_mesh_keeps_no_pose :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	rig_skin_rig(&m, false)
	testing.expect(t, scene.mesh_extrude_face(&m, 0, 0.5), "extrude succeeds")
	rig_skin_check(t, &m, "unposed extrude")
	testing.expect(t, len(m.posed) == 0, "an unposed mesh stays unposed after a tool")
	scene.mesh_destroy(&m)
}

@(test)
rig_skin_zero_weight_point_stays_zero :: proc(t: ^testing.T) {
	m := scene.mesh_box({2, 2, 2})
	rig_skin_rig(&m, false)
	m.skin[0] = {}
	testing.expect(t, scene.mesh_split_edge(&m, int(m.faces[0].first)) >= 0, "split edge succeeds")
	rig_skin_check(t, &m, "unweighted split")
	scene.mesh_destroy(&m)
}
