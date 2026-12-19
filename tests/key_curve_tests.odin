// SPDX-License-Identifier: GPL-2.0-or-later
// Key kinds (Smooth, Linear, Step, Flat) and Loop: the poses between keys, the wrap back to the
// first key, the scene file's key and loop lines, the glb's animation and the frames baked from it.
package tests

import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"
import "src:scenefile"

// A box on one bone, Root, keyed at the frames given with Root moved along X by the amounts given.
@(private = "file")
slide_scene :: proc(s: ^scene.Scene, h: ^scene.History, frames: []int, xs: []f32) -> scene.Mesh_ID {
	m := scene.mesh_box({0.2, 0.2, 0.2})
	append(&m.bones, rig_bone("Root", -1, {0, 0, 0}))
	for _ in m.positions do append(&m.skin, scene.Mesh_Skin{bone = {0, 0, 0, 0}, weight = {1, 0, 0, 0}})
	id := rig_add_test_mesh(s, m)
	for f, i in frames {
		scene.find_mesh(s, id).bones[0].move = {xs[i], 0, 0}
		scene.mesh_set_key(s, h, id, f)
	}
	return id
}

@(private = "file")
x_at :: proc(s: ^scene.Scene, id: scene.Mesh_ID, frame: f32) -> f32 {
	m := scene.find_mesh(s, id)
	scene.mesh_pose_at(m, frame)
	return m.bones[0].move.x
}

@(private = "file")
kind_of :: proc(s: ^scene.Scene, id: scene.Mesh_ID, frame: int) -> scene.Key_Kind {
	kind, _ := scene.mesh_key_kind_at(scene.find_mesh(s, id)^, frame)
	return kind
}

@(private = "file")
close :: proc(a, b: f32) -> bool { return abs(a - b) < 1e-4 }

@(test)
each_kind_shapes_the_stretch_after_its_key :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := slide_scene(&s, &h, {0, 10, 20}, {0, 1, 3})
	kind, ok := scene.mesh_key_kind_at(scene.find_mesh(&s, id)^, 0)
	testing.expect(t, ok && kind == .Smooth, "a new key is Smooth")

	// Smooth curves through the keys around it: 0 -> 1 heading for 3 is slower at first.
	testing.expectf(t, close(x_at(&s, id, 5), 0.4375), "Smooth midpoint: %v", x_at(&s, id, 5))
	testing.expect(t, close(x_at(&s, id, 10), 1) && close(x_at(&s, id, 20), 3), "and passes through its keys")

	testing.expect(t, scene.mesh_cycle_key_kind(&s, &h, id, 0), "the kind button")
	testing.expect(t, kind_of(&s, id, 0) == .Linear, "Smooth, then Linear")
	testing.expectf(t, close(x_at(&s, id, 5), 0.5), "Linear midpoint: %v", x_at(&s, id, 5))
	testing.expectf(t, close(x_at(&s, id, 2.5), 0.25), "Linear quarter: %v", x_at(&s, id, 2.5))

	scene.mesh_cycle_key_kind(&s, &h, id, 0)
	testing.expectf(t, close(x_at(&s, id, 5), 0) && close(x_at(&s, id, 9.9), 0), "Step holds: %v", x_at(&s, id, 9.9))
	testing.expect(t, close(x_at(&s, id, 10), 1), "until the next key")

	scene.mesh_cycle_key_kind(&s, &h, id, 0)
	testing.expectf(t, close(x_at(&s, id, 5), 0.5), "Flat midpoint: %v", x_at(&s, id, 5))
	testing.expectf(t, close(x_at(&s, id, 2.5), 0.15625), "Flat eases out: %v", x_at(&s, id, 2.5))
	for f in 0 ..= 10 {
		x := x_at(&s, id, f32(f))
		testing.expectf(t, x >= 0 && x <= 1, "Flat never goes past its keys: %v at %d", x, f)
	}
	scene.mesh_cycle_key_kind(&s, &h, id, 0)
	testing.expect(t, kind_of(&s, id, 0) == .Smooth, "after Flat comes Smooth again")
	testing.expect(t, scene.undo(&s, &h) && kind_of(&s, id, 0) == .Flat, "undo gives Flat back")
	testing.expect(t, !scene.mesh_cycle_key_kind(&s, &h, id, 7), "no key at frame 7: nothing to change")

	// Keying again keeps the frame's kind; every bone of a frame shares it.
	x_at(&s, id, 0)
	scene.mesh_set_key(&s, &h, id, 0)
	testing.expect(t, kind_of(&s, id, 0) == .Flat, "Key again keeps Flat")

	// The baked frames follow the kind: Step holds frame 0's points to frame 9.
	scene.mesh_cycle_key_kind(&s, &h, id, 0)
	scene.mesh_cycle_key_kind(&s, &h, id, 0)
	scene.mesh_cycle_key_kind(&s, &h, id, 0)
	m := scene.find_mesh(&s, id)
	testing.expect(t, kind_of(&s, id, 0) == .Step, "back to Step")
	baked := scene.mesh_bake_keys(m^)
	defer scene.mesh_destroy(&baked)
	testing.expect(t, len(baked.frames) == 20, "21 frames baked")
	testing.expect(t, baked.frames[8][0] == baked.positions[0] && baked.frames[9][0] != baked.positions[0], "the bake holds until frame 10")
}

@(test)
loop_blends_back_to_the_first_key :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := slide_scene(&s, &h, {0, 10}, {0, 1})
	m := scene.find_mesh(&s, id)
	testing.expect(t, scene.mesh_anim_frames(m^) == 11, "without Loop: frames 0 to 10")
	testing.expect(t, close(x_at(&s, id, 15), 1), "after the last key it holds")

	testing.expect(t, scene.mesh_set_loop(&s, &h, id, true), "Loop on")
	m = scene.find_mesh(&s, id)
	testing.expect(t, m.loop && scene.mesh_anim_frames(m^) == 20, "Loop adds a gap as long as the last stretch")
	testing.expectf(t, close(x_at(&s, id, 15), 0.5), "halfway back to the first key: %v", x_at(&s, id, 15))
	testing.expectf(t, close(x_at(&s, id, 20), 0) && close(x_at(&s, id, 25), 0.5), "and round again: %v", x_at(&s, id, 25))
	testing.expectf(t, close(x_at(&s, id, -5), 0.5), "before frame 0 too: %v", x_at(&s, id, -5))
	m = scene.find_mesh(&s, id)
	baked := scene.mesh_bake_keys(m^)
	defer scene.mesh_destroy(&baked)
	testing.expect(t, len(baked.frames) == 19, "the bake has the whole round: 20 frames")
	testing.expect(t, linalg.length(baked.frames[14][0] - (m.positions[0] + {0.5, 0, 0})) < 1e-4, "its frame 15 is halfway back")

	// A player's last move runs to the end of the round.
	scene.mesh_cycle_move(&s, &h, id, 0)
	_, count, _ := scene.mesh_move_range(scene.find_mesh(&s, id)^, .Stand)
	testing.expect(t, count == 20, "Stand runs all 20 frames")

	testing.expect(t, scene.undo(&s, &h) && scene.undo(&s, &h) && !scene.find_mesh(&s, id).loop, "undo turns Loop off")
}

@(test)
kinds_and_loop_go_through_the_scene_file :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := slide_scene(&s, &h, {0, 10}, {0, 1})
	m := scene.find_mesh(&s, id)
	m.source = strings.clone("slide.glb")
	scene.mesh_cycle_key_kind(&s, &h, id, 10)
	scene.mesh_cycle_key_kind(&s, &h, id, 10)
	scene.mesh_set_loop(&s, &h, id, true)
	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "  key 10 Root ") && strings.contains(text, " step\n"), "a Step key says so")
	testing.expect(t, strings.contains(text, "  loop on\n"), "the loop line is written")
	for line in strings.split_lines(text, context.temp_allocator) {
		if strings.has_prefix(line, "  key 0 ") do testing.expect(t, strings.has_suffix(line, " 0 0"), "a Smooth key writes no kind")
	}

	fresh: scene.Scene
	defer scene.destroy(&fresh)
	fh: scene.History
	defer scene.history_destroy(&fh)
	fid := slide_scene(&fresh, &fh, {}, {})
	for raw in strings.split_lines(text, context.temp_allocator) {
		line := strings.trim_space(raw)
		if !strings.has_prefix(line, "key ") && !strings.has_prefix(line, "loop ") do continue
		ok, msg := scenefile.apply_pose_line(line, &fresh, 0)
		if msg != "" do delete(msg)
		testing.expectf(t, ok, "reads back: %s", line)
	}
	fm := scene.find_mesh(&fresh, fid)
	k10, _ := scene.mesh_key_kind_at(fm^, 10)
	k0, _ := scene.mesh_key_kind_at(fm^, 0)
	testing.expect(t, fm.loop && k10 == .Step && k0 == .Smooth, "Loop, Step and Smooth come back")

	// A line from before kinds: Smooth. A word from a newer odinray: Smooth too.
	ok, msg := scenefile.apply_pose_line("key 30 Root 0 0 0 1 2 0 0", &fresh, 0)
	testing.expect(t, ok && msg == "", "an old key line still reads")
	ok, msg = scenefile.apply_pose_line("key 40 Root 0 0 0 1 2 0 0 bouncy", &fresh, 0)
	testing.expect(t, ok && msg == "", "an unknown kind word still reads")
	fm = scene.find_mesh(&fresh, fid)
	k30, _ := scene.mesh_key_kind_at(fm^, 30)
	k40, _ := scene.mesh_key_kind_at(fm^, 40)
	testing.expect(t, k30 == .Smooth && k40 == .Smooth, "both as Smooth")
}

@(test)
keys_go_through_a_glb_as_an_animation :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := slide_scene(&s, &h, {0, 4, 10}, {0, 1, 3})
	scene.mesh_cycle_key_kind(&s, &h, id, 4)   // Linear
	scene.mesh_cycle_key_kind(&s, &h, id, 4)   // Step
	m := scene.find_mesh(&s, id)
	m.bones[0].turn = linalg.quaternion_angle_axis_f32(0.8, {0, 1, 0})
	scene.mesh_set_key(&s, &h, id, 10)
	scene.mesh_set_loop(&s, &h, id, true)
	m = scene.find_mesh(&s, id)

	path := strings.concatenate({test_temp_path(t), "/slide.glb"}, context.temp_allocator)
	testing.expect(t, meshio.save_mesh(path, m^), "the keyed model saves as glb")
	back, ok, message := meshio.load_mesh(path)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok, "and opens: %s", message)
	testing.expect(t, len(back.frames) == 0, "its own animation is not baked into frames")
	testing.expect(t, back.loop, "Loop comes back")
	testing.expectf(t, len(back.keys) == len(m.keys), "every key comes back (%d of %d)", len(back.keys), len(m.keys))
	for k in m.keys {
		found := false
		for b in back.keys do if b.bone == k.bone && b.frame == k.frame {
			found = b.kind == k.kind && linalg.length(b.move - k.move) < 1e-5 && abs(linalg.dot(quat4(b.turn), quat4(k.turn))) > 0.99999
		}
		testing.expectf(t, found, "the key at %d comes back the same", k.frame)
	}

	// Another tool sees only the sampled animation: hide the keys and the samples must play the
	// same. The import bakes at 15 a second after its rest frame, so our frames 0, 2, 4... are its
	// animation frames 0, 3, 6... Its points are split by texture position, so compare the boxes.
	data, rerr := os.read_entire_file(path, context.allocator)
	testing.expect(t, rerr == nil, "read the glb")
	if rerr != nil do return
	defer delete(data)
	at := strings.index(string(data), "\"odinray_keys\"")
	testing.expect(t, at > 0, "the keys are in the extras")
	if at <= 0 do return
	copy(data[at:], "\"odinray_kezs\"")
	foreign_path := strings.concatenate({test_temp_path(t), "/foreign.glb"}, context.temp_allocator)
	testing.expect(t, os.write_entire_file(foreign_path, data) == nil, "write the copy")
	other, fok, fmsg := meshio.load_mesh(foreign_path)
	defer scene.mesh_destroy(&other)
	testing.expectf(t, fok, "the copy opens: %s", fmsg)
	baked := scene.mesh_bake_keys(m^)
	defer scene.mesh_destroy(&baked)
	testing.expectf(t, len(other.keys) == 0 && len(other.frames) == 3 * 15 / 2 + 1, "it is baked into frames, 1.5 s at 15 a second (%d)", len(other.frames))
	box :: proc(points: []scene.Vec3) -> (lo, hi: scene.Vec3) {
		lo, hi = points[0], points[0]
		for p in points do lo, hi = linalg.min(lo, p), linalg.max(hi, p)
		return
	}
	for f := 0; f < scene.mesh_anim_frames(m^) && 3 * f / 2 < len(other.frames); f += 2 {
		ours := baked.positions[:] if f == 0 else baked.frames[f - 1][:]
		alo, ahi := box(ours)
		blo, bhi := box(other.frames[3 * f / 2][:])
		off := max(linalg.length(alo - blo), linalg.length(ahi - bhi))
		testing.expectf(t, off < 1e-3, "frame %d plays the same (off by %v)", f, off)
	}
}

@(private = "file")
quat4 :: proc(q: quaternion128) -> [4]f32 { return {q.x, q.y, q.z, q.w} }
