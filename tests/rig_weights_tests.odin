// SPDX-License-Identifier: GPL-2.0-or-later
// Weight brush core: add/subtract/smooth, stroke undo (only touched points), cancel, created skin.
package tests

import "core:math/linalg"
import "core:testing"
import "src:scene"

@(private)
rw_near :: proc(a, b: scene.Vec3) -> bool { return linalg.length(a - b) < 1e-4 }

@(private)
rw_skin_sum :: proc(s: scene.Mesh_Skin) -> f32 {
	sum: f32
	for k in 0 ..< 4 do sum += s.weight[k]
	return sum
}

@(private)
rw_skin_check :: proc(t: ^testing.T, m: ^scene.Mesh, skin: scene.Mesh_Skin, tag: string) {
	sum := f32(0)
	count := 0
	for k in 0 ..< 4 {
		w := skin.weight[k]
		if !(w >= 0) || w != w do testing.expectf(t, false, "%s: bad weight %v", tag, w)
		if w > 0 {
			count += 1
			sum += w
			if int(skin.bone[k]) >= len(m.bones) do testing.expectf(t, false, "%s: bad bone index %d", tag, skin.bone[k])
			for j in 0 ..< k {
				if skin.weight[j] > 0 && skin.bone[j] == skin.bone[k] do testing.expectf(t, false, "%s: duplicate bone %d", tag, skin.bone[k])
			}
		}
	}
	if count > 4 do testing.expectf(t, false, "%s: %d positive bones", tag, count)
	if count > 0 && abs(sum - 1) > 1e-4 do testing.expectf(t, false, "%s: weights sum to %v", tag, sum)
}

@(private)
rw_skin_check_all :: proc(t: ^testing.T, m: ^scene.Mesh, tag: string) {
	for skin in m.skin do rw_skin_check(t, m, skin, tag)
}

@(private)
rw_copy_skins :: proc(m: scene.Mesh) -> []scene.Mesh_Skin {
	out := make([]scene.Mesh_Skin, len(m.skin))
	copy(out, m.skin[:])
	return out
}

@(private)
rw_same_skins :: proc(a, b: []scene.Mesh_Skin) -> bool {
	if len(a) != len(b) do return false
	for s, i in a {
		for k in 0 ..< 4 {
			if s.bone[k] != b[i].bone[k] || s.weight[k] != b[i].weight[k] do return false
		}
	}
	return true
}

@(private)
rw_pose_matches_current :: proc(m: ^scene.Mesh) -> bool {
	ref := scene.mesh_clone(m^)
	defer scene.mesh_destroy(&ref)
	scene.mesh_pose_update(&ref)
	if len(m.posed) != len(ref.posed) do return false
	for p, i in m.posed do if !rw_near(p, ref.posed[i]) do return false
	return true
}

@(private)
rw_bone :: proc(parent: int, joint: scene.Vec3) -> scene.Mesh_Bone {
	return scene.Mesh_Bone{parent = parent, rest = linalg.matrix4_translate(joint), turn = 1}
}

// A box rig with five bones and mixed skin: 4-bone, 2-bone, and 1-bone points.
@(private)
rw_rig_mesh :: proc(with_skin := true, posed := false) -> scene.Mesh {
	m := scene.mesh_box({2, 2, 2})
	append(&m.bones,
		rw_bone(-1, {0, 0, 0}),
		rw_bone(0, {0, 1, 0}),
		rw_bone(1, {0, 2, 0}),
		rw_bone(2, {0, 3, 0}),
		rw_bone(-1, {1, 0, 0}),
	)
	if with_skin {
		append(&m.skin,
			scene.Mesh_Skin{bone = {0, 1, 2, 3}, weight = {0.4, 0.3, 0.2, 0.1}},
			scene.Mesh_Skin{bone = {0, 1, 0, 0}, weight = {0.6, 0.4, 0, 0}},
			scene.Mesh_Skin{bone = {1, 2, 0, 0}, weight = {0.5, 0.5, 0, 0}},
			scene.Mesh_Skin{bone = {2, 0, 0, 0}, weight = {1, 0, 0, 0}},
			scene.Mesh_Skin{bone = {1, 2, 3, 4}, weight = {0.25, 0.25, 0.25, 0.25}},
			scene.Mesh_Skin{bone = {3, 4, 0, 0}, weight = {0.7, 0.3, 0, 0}},
			scene.Mesh_Skin{bone = {0, 4, 0, 0}, weight = {0.8, 0.2, 0, 0}},
			scene.Mesh_Skin{bone = {2, 3, 0, 0}, weight = {0.35, 0.65, 0, 0}},
		)
	}
	if posed {
		m.bones[0].move = {0.2, 0, 0}
		m.bones[1].turn = linalg.quaternion_angle_axis_f32(0.4, {0, 0, 1})
		scene.mesh_pose_update(&m)
	}
	return m
}

@(private)
rw_rig_quad :: proc() -> scene.Mesh {
	m: scene.Mesh
	append(&m.positions, {-1, 0, -1}, {1, 0, -1}, {1, 0, 1}, {-1, 0, 1})
	_ = scene.mesh_add_face(&m, {0, 1, 2, 3})
	append(&m.bones,
		rw_bone(-1, {0, 0, 0}),
		rw_bone(0, {0, 1, 0}),
		rw_bone(1, {0, 2, 0}),
	)
	append(&m.skin,
		scene.Mesh_Skin{bone = {0, 1, 0, 0}, weight = {0.75, 0.25, 0, 0}},
		scene.Mesh_Skin{bone = {1, 2, 0, 0}, weight = {0.6, 0.4, 0, 0}},
		scene.Mesh_Skin{bone = {0, 2, 0, 0}, weight = {0.5, 0.5, 0, 0}},
		scene.Mesh_Skin{bone = {2, 0, 0, 0}, weight = {1, 0, 0, 0}},
	)
	return m
}

@(test)
rig_weight_lookup_and_invalid_inputs :: proc(t: ^testing.T) {
	skin := scene.Mesh_Skin{bone = {2, 0, 0, 0}, weight = {0.7, 0.3, 0, 0}}
	testing.expect(t, abs(scene.skin_weight_for_bone(skin, 2) - 0.7) < 1e-6, "lookup finds a bone")
	testing.expect(t, abs(scene.skin_weight_for_bone(skin, 0) - 0.3) < 1e-6, "lookup finds another slot")
	testing.expect(t, scene.skin_weight_for_bone(skin, 1) == 0, "absent bone weighs zero")
	testing.expect(t, scene.skin_weight_for_bone(skin, -1) == 0, "negative bone weighs zero")
	testing.expect(t, scene.skin_weight_for_bone(skin, 70000) == 0, "out-of-range bone weighs zero")

	m := rw_rig_mesh(true, false)
	defer scene.mesh_destroy(&m)
	before := rw_copy_skins(m)
	defer delete(before)
	testing.expect(t, !scene.mesh_weight_add(&m, -1, 0, 0.5), "invalid point refused")
	testing.expect(t, !scene.mesh_weight_add(&m, len(m.positions), 0, 0.5), "past-end point refused")
	testing.expect(t, !scene.mesh_weight_add(&m, 0, -1, 0.5), "negative bone refused")
	testing.expect(t, !scene.mesh_weight_add(&m, 0, len(m.bones), 0.5), "past-end bone refused")
	testing.expect(t, !scene.mesh_weight_add(&m, 0, 0, 0), "zero amount is a no-op")
	testing.expect(t, !scene.mesh_weight_add(&m, 0, 0, -0.5), "negative amount is a no-op")
	testing.expect(t, !scene.mesh_weight_subtract(&m, 0, 4, 0.2), "subtracting an absent bone is a no-op")
	testing.expect(t, !scene.mesh_weight_subtract(&m, 0, 0, 0), "zero subtract is a no-op")
	testing.expect(t, !scene.mesh_weight_smooth(&m, 0, nil, 0.5), "smooth without neighbours is a no-op")
	testing.expect(t, !scene.mesh_weight_smooth(&m, 0, {1, 2}, 0), "zero smooth amount is a no-op")
	testing.expect(t, !scene.mesh_weight_smooth(&m, 0, {1, 2}, -1), "negative smooth amount is a no-op")
	testing.expect(t, !scene.mesh_weight_smooth(&m, -1, {1, 2}, 0.5), "invalid point smooth refused")
	testing.expect(t, rw_same_skins(before, m.skin[:]), "failed weight calls left every skin untouched")
	testing.expect(t, !scene.mesh_weight_add(nil, 0, 0, 0.5), "nil mesh refused")
}

@(test)
rig_weight_add_keeps_sum_and_replaces_weakest :: proc(t: ^testing.T) {
	m := rw_rig_mesh(true, false)
	defer scene.mesh_destroy(&m)

	// Two-bone point gains a third bone.
	testing.expect(t, scene.mesh_weight_add(&m, 1, 2, 0.5), "adding a new bone succeeds")
	rw_skin_check(t, &m, m.skin[1], "two-bone add")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[1], 2) - 0.5 / 1.5) < 1e-4, "new bone gets its added share")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[1], 0) - 0.6 / 1.5) < 1e-4, "existing bone is renormalized")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[1], 1) - 0.4 / 1.5) < 1e-4, "second existing bone is renormalized")
	testing.expect(t, abs(rw_skin_sum(m.skin[1]) - 1) < 1e-5, "weights sum to one after add")

	// Full four-bone point has no room: the weakest slot (bone 3 at 0.1) is replaced by bone 4.
	testing.expect(t, scene.mesh_weight_add(&m, 0, 4, 0.3), "adding a fifth bone replaces the weakest slot")
	rw_skin_check(t, &m, m.skin[0], "full point replace weakest")
	testing.expect(t, scene.skin_weight_for_bone(m.skin[0], 4) > 0, "the new bone is present")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 3)) < 1e-6, "the weakest bone was dropped")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 4) - 0.3 / 1.2) < 1e-4, "new bone takes its added weight then normalizes")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 0) - 0.4 / 1.2) < 1e-4, "stronger bones keep their relative shares")
	testing.expect(t, abs(rw_skin_sum(m.skin[0]) - 1) < 1e-5, "full point still sums to one")

	// Adding to a bone already present keeps four slots and just raises its share.
	testing.expect(t, scene.mesh_weight_add(&m, 4, 4, 0.25), "adding to an existing bone succeeds")
	rw_skin_check(t, &m, m.skin[4], "existing full add")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[4], 4) - 0.5 / 1.25) < 1e-4, "existing bone increases")
	testing.expect(t, abs(rw_skin_sum(m.skin[4]) - 1) < 1e-5, "existing bone add renormalizes")

	// Adding to a point with no weights creates a single normalized bone.
	m.skin[3] = {}
	testing.expect(t, scene.mesh_weight_add(&m, 3, 2, 0.2), "adding to a zero skin succeeds")
	rw_skin_check(t, &m, m.skin[3], "zero skin add")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[3], 2) - 1) < 1e-5, "zero skin becomes weight one")
	testing.expect(t, !scene.mesh_weight_add(&m, 3, 2, 0.5), "adding to a single-bone point is already normalized")
}

@(test)
rig_weight_subtract_normalizes_and_drops_zero :: proc(t: ^testing.T) {
	m := rw_rig_mesh(true, false)
	defer scene.mesh_destroy(&m)
	m.skin[0] = scene.Mesh_Skin{bone = {0, 1, 2, 0}, weight = {0.6, 0.3, 0.1, 0}}

	testing.expect(t, scene.mesh_weight_subtract(&m, 0, 0, 0.2), "subtracting from a bone succeeds")
	rw_skin_check(t, &m, m.skin[0], "subtract redistribute")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 0) - 0.4 / 0.8) < 1e-4, "selected bone is reduced then normalized")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 1) - 0.3 / 0.8) < 1e-4, "other bones are renormalized up")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 2) - 0.1 / 0.8) < 1e-4, "third bone is renormalized up")

	testing.expect(t, scene.mesh_weight_subtract(&m, 0, 1, 0.8), "subtracting past zero drops the bone")
	rw_skin_check(t, &m, m.skin[0], "subtract drop zero")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 1)) < 1e-6, "zeroed bone is gone")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 0) + scene.skin_weight_for_bone(m.skin[0], 2) - 1) < 1e-4, "remaining bones sum to one")

	// The only bone stays at 1 so a point never ends up weightless.
	m.skin[3] = scene.Mesh_Skin{bone = {2, 0, 0, 0}, weight = {1, 0, 0, 0}}
	testing.expect(t, !scene.mesh_weight_subtract(&m, 3, 2, 0.5), "subtracting the only bone changes nothing")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[3], 2) - 1) < 1e-5, "the only bone stays at one")
	rw_skin_check(t, &m, m.skin[3], "only bone subtract")

	// Subtracting one of two bones not fully drops it and normalizes the survivor to one.
	testing.expect(t, scene.mesh_weight_subtract(&m, 1, 0, 1), "subtracting a two-bone point down to one bone")
	rw_skin_check(t, &m, m.skin[1], "subtract to survivor")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[1], 1) - 1) < 1e-5, "surviving bone is normalized to one")
}

@(test)
rig_weight_smooth_averages_blends_and_keeps_four :: proc(t: ^testing.T) {
	m := rw_rig_mesh(true, false)
	defer scene.mesh_destroy(&m)

	// Point 0 -> bone 0 only. Neighbours 1 and 2 carry bones 1 and 2.
	m.skin[0] = scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[1] = scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[2] = scene.Mesh_Skin{bone = {2, 0, 0, 0}, weight = {1, 0, 0, 0}}
	// Extra neighbours point at bones 3 and 4 for the top-four test.
	m.skin[3] = scene.Mesh_Skin{bone = {3, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[4] = scene.Mesh_Skin{bone = {4, 0, 0, 0}, weight = {1, 0, 0, 0}}

	testing.expect(t, scene.mesh_weight_smooth(&m, 0, {1, 2}, 0.5), "smooth blends towards neighbours")
	rw_skin_check(t, &m, m.skin[0], "smooth blend")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 0) - 0.5) < 1e-4, "old bone keeps half")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 1) - 0.25) < 1e-4, "first neighbour bone gets a quarter")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 2) - 0.25) < 1e-4, "second neighbour bone gets a quarter")

	// Smoothing again against the same neighbours leaves it unchanged.
	testing.expect(t, !scene.mesh_weight_smooth(&m, 0, {1, 2}, 0.0), "zero amount does nothing")

	// Five neighbour bones plus the old bone: keep only the strongest four and normalize.
	m.skin[0] = scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[1] = scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[2] = scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[3] = scene.Mesh_Skin{bone = {2, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[4] = scene.Mesh_Skin{bone = {3, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[5] = scene.Mesh_Skin{bone = {4, 0, 0, 0}, weight = {1, 0, 0, 0}}
	testing.expect(t, scene.mesh_weight_smooth(&m, 0, {1, 2, 3, 4, 5, 999}, 1), "smooth with many neighbours keeps four")
	rw_skin_check(t, &m, m.skin[0], "smooth top four")
	testing.expect(t, scene.skin_weight_for_bone(m.skin[0], 1) > 0, "first neighbour bone is kept")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 4)) < 1e-6, "weakest tied bone is dropped with invalid neighbour ignored")
	testing.expect(t, abs(scene.skin_weight_for_bone(m.skin[0], 0) - 0.25) < 1e-4, "tied surviving bones are normalized")

	// No change when every neighbour has the same skin as the point.
	m.skin[0] = scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}}
	m.skin[1] = scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}}
	testing.expect(t, !scene.mesh_weight_smooth(&m, 0, {1}, 0.5), "smooth with identical neighbours changes nothing")
	testing.expect(t, !scene.mesh_weight_smooth(&m, 0, {999, 1000}, 0.5), "smooth with no valid neighbours changes nothing")

	// Quad fixture with 2-bone and 4-bone points also stays valid.
	q := rw_rig_quad()
	defer scene.mesh_destroy(&q)
	testing.expect(t, scene.mesh_weight_add(&q, 0, 2, 0.3), "quad point gains a bone")
	rw_skin_check(t, &q, q.skin[0], "quad add")
	testing.expect(t, scene.mesh_weight_smooth(&q, 0, {1, 2, 3}, 0.4), "quad smooth succeeds")
	rw_skin_check(t, &q, q.skin[0], "quad smooth")
}

@(test)
rig_weight_stroke_one_undo_step_and_live_pose :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, rw_rig_mesh(true, true))
	m := scene.find_mesh(&s, id)
	if m == nil do return
	before_skins := rw_copy_skins(m^)
	defer delete(before_skins)
	before_posed := make([]scene.Vec3, len(m.posed))
	defer delete(before_posed)
	copy(before_posed, m.posed[:])
	testing.expect(t, len(before_posed) == len(m.positions) && len(before_posed) > 0, "fixture starts posed")
	version0 := m.version
	edit0 := s.edit_count

	stroke, ok := scene.weight_stroke_begin(&s, id, 4)
	testing.expect(t, ok, "stroke begins on a valid mesh and bone")
	testing.expect(t, rw_same_skins(before_skins, m.skin[:]), "begin does not mutate skin")
	testing.expect(t, m.version == version0 && s.edit_count == edit0, "begin does not touch version or scene")

	hits1 := []scene.Weight_Hit{
		{point = 0, falloff = 1},
		{point = 1, falloff = 0.8},
		{point = 0, falloff = 0.5},
		{point = 999, falloff = 1},
		{point = 2, falloff = -1},
		{point = 3, falloff = 2},
	}
	testing.expect(t, scene.weight_stroke_stamp(&s, &stroke, .Add, hits1, 0.6), "first add stamp changes points")
	testing.expect(t, h.at == 0, "stamp does not record undo before end")
	testing.expect(t, m.version > version0, "stamp bumps version or pose")
	testing.expect(t, s.edit_count > edit0, "stamp touches the scene")
	rw_skin_check_all(t, m, "stroke add stamp 1")
	testing.expect(t, rw_pose_matches_current(m), "posed points follow the first stamp")

	hits2 := []scene.Weight_Hit{
		{point = 4, falloff = 0.9},
		{point = 5, falloff = 0.7},
		{point = 6, falloff = 0.5},
	}
	testing.expect(t, scene.weight_stroke_stamp(&s, &stroke, .Subtract, hits2, 0.4), "subtract stamp changes points")
	rw_skin_check_all(t, m, "stroke subtract stamp 2")
	testing.expect(t, rw_pose_matches_current(m), "posed points follow the second stamp")

	hits3 := []scene.Weight_Hit{{point = 1, falloff = 1}, {point = 7, falloff = 0.8}}
	testing.expect(t, scene.weight_stroke_stamp(&s, &stroke, .Smooth, hits3, 0.7), "smooth stamp changes points using face adjacency")
	rw_skin_check_all(t, m, "stroke smooth stamp 3")
	testing.expect(t, rw_pose_matches_current(m), "posed points follow the third stamp")

	// Point 7 is touched, point 0 is touched, and no untouched point is stored.
	after_skins := rw_copy_skins(m^)
	defer delete(after_skins)
	after_posed := make([]scene.Vec3, len(m.posed))
	defer delete(after_posed)
	copy(after_posed, m.posed[:])
	testing.expect(t, scene.weight_stroke_end(&s, &h, &stroke), "end records one undo step")
	testing.expect(t, h.at == 1 && len(h.edits) == 1, "several stamps make one undo step")
	testing.expect(t, h.edits[0].is_weights && h.edits[0].mesh == id, "the step is a weight edit for this mesh")
	testing.expect(t, !h.edits[0].is_mesh_shape && len(h.edits[0].mesh_before.positions) == 0, "weight edit does not copy the mesh")
	testing.expect(t, len(h.edits[0].weight_points) == 7 && len(h.edits[0].weight_points) < len(m.positions), "undo holds only changed points")
	testing.expect(t, len(h.edits[0].weights_before) == 7 && len(h.edits[0].weights_after) == 7, "before and after match changed points")
	testing.expect(t, !h.edits[0].weights_created, "existing skin was not marked created")
	found_p0_once := 0
	for p in h.edits[0].weight_points do if p == 0 do found_p0_once += 1
	testing.expect(t, found_p0_once == 1, "a point hit twice in one stroke is recorded once")

	testing.expect(t, scene.undo(&s, &h), "undo the weight stroke")
	testing.expect(t, h.at == 0, "undo consumed the step")
	testing.expect(t, rw_same_skins(before_skins, m.skin[:]), "undo restores every skin exactly")
	testing.expect(t, rw_pose_matches_current(m), "undo refreshes the pose")
	for p, i in m.posed {
		if !rw_near(p, before_posed[i]) {
			testing.expect(t, false, "undo did not restore the old posed shape")
			break
		}
	}

	testing.expect(t, scene.redo(&s, &h), "redo the weight stroke")
	testing.expect(t, h.at == 1, "redo restores the step")
	testing.expect(t, rw_same_skins(after_skins, m.skin[:]), "redo restores every skin exactly")
	testing.expect(t, rw_pose_matches_current(m), "redo refreshes the pose")
	for p, i in m.posed {
		if !rw_near(p, after_posed[i]) {
			testing.expect(t, false, "redo did not restore the new posed shape")
			break
		}
	}

	// Unposed strokes bump the version and keep posed empty.
	id2 := scene.add_mesh(&s, rw_rig_mesh(true, false))
	m2 := scene.find_mesh(&s, id2)
	if m2 == nil do return
	v2 := m2.version
	st2, ok2 := scene.weight_stroke_begin(&s, id2, 0)
	testing.expect(t, ok2, "unposed stroke begins")
	testing.expect(t, scene.weight_stroke_stamp(&s, &st2, .Add, []scene.Weight_Hit{{point = 1, falloff = 1}}, 0.5), "unposed stamp changes skin")
	testing.expect(t, m2.version > v2 && len(m2.posed) == 0, "unposed stamp bumps version and builds no pose")
	testing.expect(t, scene.weight_stroke_end(&s, &h, &st2) && h.at == 2, "second stroke adds a second undo step")
}

@(test)
rig_weight_stroke_cancel_and_invalid :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, rw_rig_mesh(true, true))
	m := scene.find_mesh(&s, id)
	if m == nil do return
	before_skins := rw_copy_skins(m^)
	defer delete(before_skins)
	before_posed := make([]scene.Vec3, len(m.posed))
	defer delete(before_posed)
	copy(before_posed, m.posed[:])

	// Invalid begin.
	bad, ok := scene.weight_stroke_begin(&s, scene.Mesh_ID(99), 0)
	testing.expect(t, !ok, "begin refuses a missing mesh")
	_, ok = scene.weight_stroke_begin(&s, id, -1)
	testing.expect(t, !ok, "begin refuses a negative bone")
	_, ok = scene.weight_stroke_begin(&s, id, len(m.bones))
	testing.expect(t, !ok, "begin refuses a past-end bone")
	scene.weight_stroke_cancel(&s, &bad)
	testing.expect(t, rw_same_skins(before_skins, m.skin[:]), "invalid begin leaves skin alone")

	// Invalid stamp inputs and no-op stamps.
	stroke, ok_valid := scene.weight_stroke_begin(&s, id, 0)
	testing.expect(t, ok_valid, "valid stroke begins")
	testing.expect(t, !scene.weight_stroke_stamp(&s, &stroke, .Add, nil, 0.5), "empty hits do nothing")
	testing.expect(t, !scene.weight_stroke_stamp(&s, &stroke, .Add, []scene.Weight_Hit{{point = 0, falloff = 1}}, 0), "zero strength does nothing")
	testing.expect(t, !scene.weight_stroke_stamp(&s, &stroke, .Add, []scene.Weight_Hit{{point = 0, falloff = 1}}, -1), "negative strength does nothing")
	testing.expect(t, !scene.weight_stroke_stamp(&s, &stroke, .Add, []scene.Weight_Hit{{point = 0, falloff = 0}}, 0.5), "zero falloff does nothing")
	testing.expect(t, !scene.weight_stroke_stamp(&s, &stroke, .Add, []scene.Weight_Hit{{point = 777, falloff = 1}}, 0.5), "invalid hit point does nothing")
	testing.expect(t, rw_same_skins(before_skins, m.skin[:]), "no-op stamps leave skin untouched")
	testing.expect(t, !scene.weight_stroke_end(&s, &h, &stroke), "end without touched points returns false")
	testing.expect(t, h.at == 0 && rw_same_skins(before_skins, m.skin[:]), "empty end adds no undo step and frees")

	// Cancel restores touched points and the live pose without adding history.
	stroke2, ok2 := scene.weight_stroke_begin(&s, id, 3)
	testing.expect(t, ok2, "cancel stroke begins")
	testing.expect(t, scene.weight_stroke_stamp(&s, &stroke2, .Add, []scene.Weight_Hit{{point = 1, falloff = 1}, {point = 2, falloff = 0.5}}, 0.8), "cancel stroke stamps")
	testing.expect(t, !rw_same_skins(before_skins, m.skin[:]), "stamp changed skins before cancel")
	edit_before_cancel := s.edit_count
	scene.weight_stroke_cancel(&s, &stroke2)
	testing.expect(t, rw_same_skins(before_skins, m.skin[:]), "cancel restores touched skins exactly")
	testing.expect(t, rw_pose_matches_current(m), "cancel refreshes the pose")
	testing.expect(t, s.edit_count > edit_before_cancel, "cancel touches the scene so renderers redraw")
	for p, i in m.posed {
		if !rw_near(p, before_posed[i]) {
			testing.expect(t, false, "cancel restores the old posed shape")
			break
		}
	}
	testing.expect(t, h.at == 0, "cancel records no undo step")
	// Cancelling a zero stroke is harmless.
	zero: scene.Weight_Stroke
	scene.weight_stroke_cancel(&s, &zero)
	testing.expect(t, rw_same_skins(before_skins, m.skin[:]), "cancelling a zero stroke changes nothing")

	// Node dragging after a weight edit does not merge into the weight step.
	mat := scene.add_material(&s, scene.Material{color = {0.7, 0.7, 0.7}})
	nid := scene.add_node(&s, "Rigged", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, mat)
	stroke3, ok3 := scene.weight_stroke_begin(&s, id, 2)
	testing.expect(t, ok3 && scene.weight_stroke_stamp(&s, &stroke3, .Add, []scene.Weight_Hit{{point = 1, falloff = 1}}, 0.4), "stroke before drag")
	testing.expect(t, scene.weight_stroke_end(&s, &h, &stroke3) && h.at == 1, "weight stroke recorded")
	v := scene.node_values(scene.find_node(&s, nid))
	v.xform.position.x += 1
	testing.expect(t, scene.set_node(&s, &h, nid, v, true), "dragging the node succeeds after a weight edit")
	testing.expect(t, h.at == 2, "node drag does not fold into the weight edit")
	testing.expect(t, h.edits[0].is_weights && !h.edits[1].is_weights, "both steps keep their own kinds")
}

@(test)
rig_weight_created_skin_undo_and_cancel :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.add_mesh(&s, rw_rig_mesh(false, true))
	m := scene.find_mesh(&s, id)
	if m == nil do return
	testing.expect(t, len(m.skin) == 0, "fixture starts without skin")
	testing.expect(t, len(m.posed) == 0, "no skin means no posed points yet")

	stroke, ok := scene.weight_stroke_begin(&s, id, 2)
	testing.expect(t, ok, "stroke begins on skinless rig")
	hits := []scene.Weight_Hit{{point = 0, falloff = 1}, {point = 1, falloff = 0.5}}
	testing.expect(t, scene.weight_stroke_stamp(&s, &stroke, .Add, hits, 0.5), "stamp creates skin and weights")
	testing.expect(t, len(m.skin) == len(m.positions), "created skin has one entry per point")
	rw_skin_check_all(t, m, "created skin stroke")
	testing.expect(t, len(m.posed) == len(m.positions), "created skin updates posed points")
	testing.expect(t, rw_pose_matches_current(m), "created skin pose is current")
	created_skins := rw_copy_skins(m^)
	defer delete(created_skins)
	created_posed := make([]scene.Vec3, len(m.posed))
	defer delete(created_posed)
	copy(created_posed, m.posed[:])
	testing.expect(t, scene.weight_stroke_end(&s, &h, &stroke) && h.at == 1, "created-skin stroke ends as one step")
	testing.expect(t, h.edits[0].weights_created, "the edit marks that it created the skin")

	testing.expect(t, scene.undo(&s, &h), "undo the created-skin stroke")
	testing.expect(t, len(m.skin) == 0, "undo clears created skin")
	testing.expect(t, len(m.posed) == 0, "undo clears pose built for the created skin")
	testing.expect(t, scene.redo(&s, &h), "redo the created-skin stroke")
	testing.expect(t, len(m.skin) == len(m.positions) && rw_same_skins(created_skins, m.skin[:]), "redo recreates the skin exactly")
	testing.expect(t, len(m.posed) == len(m.positions), "redo rebuilds posed points")
	for p, i in m.posed {
		if !rw_near(p, created_posed[i]) {
			testing.expect(t, false, "redo pose matches the created skin pose")
			break
		}
	}
	testing.expect(t, scene.undo(&s, &h), "undo created skin again")

	// Cancelling a stroke that created skin returns to empty skin.
	stroke2, ok2 := scene.weight_stroke_begin(&s, id, 1)
	testing.expect(t, ok2 && scene.weight_stroke_stamp(&s, &stroke2, .Add, []scene.Weight_Hit{{point = 2, falloff = 1}}, 0.6), "second created-skin stroke stamps")
	testing.expect(t, len(m.skin) == len(m.positions), "cancel fixture created skin")
	scene.weight_stroke_cancel(&s, &stroke2)
	testing.expect(t, len(m.skin) == 0, "cancel clears skin that the stroke created")
	testing.expect(t, len(m.posed) == 0, "cancel clears pose for the created skin")
}
