// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:player"
import "src:scene"

@(private="file")
player_near3 :: proc(a, b: scene.Vec3) -> bool { return linalg.length(a - b) < 1e-4 }

@(private="file")
write_player_mesh :: proc(path, tag_name: string, tag_origin: scene.Vec3, size: scene.Vec3) -> bool {
	m := scene.mesh_box(size)
	defer scene.mesh_destroy(&m)
	if tag_name != "" {
		tag := scene.Mesh_Tag{name = strings.clone(tag_name)}
		append(&tag.frames, scene.Mesh_Tag_Frame{origin = tag_origin, axis = {{1, 0, 0}, {0, 1, 0}, {0, 0, 1}}})
		append(&m.tags, tag)
	}
	bytes, ok, _ := meshio.write_md3(m, filepath.base(path))
	if !ok do return false
	defer delete(bytes)
	return os.write_entire_file(path, bytes) == nil
}

@(test)
players_import_as_a_tagged_hierarchy_and_undo_as_one_action :: proc(t: ^testing.T) {
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	dir, _ := filepath.join({tmp, "odinray-player-test"}, context.temp_allocator)
	_ = os.make_directory(dir)
	lower_path, _ := filepath.join({dir, "lower.md3"}, context.temp_allocator)
	upper_path, _ := filepath.join({dir, "upper.md3"}, context.temp_allocator)
	head_path, _ := filepath.join({dir, "head.md3"}, context.temp_allocator)
	other_path, _ := filepath.join({dir, "other.md3"}, context.temp_allocator)
	defer os.remove(dir)
	defer os.remove(lower_path)
	defer os.remove(upper_path)
	defer os.remove(head_path)
	testing.expect(t, write_player_mesh(lower_path, "tag_torso", {0, 10, 0}, {2, 4, 2}), "lower.md3 writes")
	testing.expect(t, write_player_mesh(upper_path, "tag_head", {0, 20, 0}, {3, 4, 2}), "upper.md3 writes")
	testing.expect(t, write_player_mesh(head_path, "", {}, {2, 2, 2}), "head.md3 writes")

	files, ok := player.player_files(lower_path)
	testing.expect(t, ok, "a player's lower path finds the three files")
	testing.expectf(t, files.lower == lower_path && files.upper == upper_path && files.head == head_path,
		"paths point at the three files: %v", files)
	_, upper_ok := player.player_files(upper_path)
	testing.expect(t, upper_ok, "any of the three names finds the player")
	_, other_ok := player.player_files(other_path)
	testing.expect(t, !other_ok, "another file name is not a player")

	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {3, 0, 5}, yaw = 0.5, pitch = 0.25, distance = 6, fov_y = 0.8}
	h: scene.History
	defer scene.history_destroy(&h)
	legs, message := player.import_player(&s, &h, lower_path)
	testing.expectf(t, legs != 0 && message == "", "the whole player imports: %s", message)
	if legs == 0 do return
	testing.expectf(t, len(s.nodes) == 3, "three nodes, got %d", len(s.nodes))
	legs_n := scene.find_node(&s, legs)
	body_n := scene.find_node(&s, scene.Node_ID(2))
	head_n := scene.find_node(&s, scene.Node_ID(3))
	if legs_n == nil || body_n == nil || head_n == nil do return
	testing.expect(t, legs_n.name == "Legs" && body_n.name == "Body" && head_n.name == "Head", "node names")
	testing.expect(t, legs_n.parent == 0 && body_n.parent == legs_n.id && head_n.parent == body_n.id, "parent chain")
	testing.expect(t, legs_n.tag == "" && body_n.tag == "tag_torso" && head_n.tag == "tag_head", "tags")
	f32_size: f32 = 1.0 / 32
	testing.expectf(t, player_near3(legs_n.xform.scale, {f32_size, f32_size, f32_size}),
		"root scale is 1/32, got %v", legs_n.xform.scale)
	testing.expectf(t, player_near3(body_n.xform.scale, {1, 1, 1}) && player_near3(head_n.xform.scale, {1, 1, 1}),
		"body and head keep their own scale 1")
	testing.expectf(t, player_near3(legs_n.xform.position, {3, 2 * f32_size, 5}),
		"legs are grounded at the camera target, got %v", legs_n.xform.position)
	head_w := scene.node_world_xform(&s, head_n)
	testing.expectf(t, player_near3(head_w.position, {3, 1, 5}),
		"head world transform follows both tags, got %v", head_w.position)
	testing.expectf(t, player_near3(head_w.scale, {f32_size, f32_size, f32_size}),
		"head world scale is 1/32, got %v", head_w.scale)
	testing.expectf(t, len(s.materials) == 1 && player_near3(s.materials[0].color, {0.7, 0.7, 0.7}),
		"the three parts share one grey material")

	testing.expect(t, h.at > 0 && scene.undo(&s, &h), "undo works")
	testing.expectf(t, h.at == 0, "one undo undoes the whole player, at %d", h.at)
	for n in s.nodes do testing.expectf(t, n.hidden, "%s is hidden after undo", n.name)
	testing.expect(t, scene.redo(&s, &h) && h.at > 0, "redo brings it back")
	for n in s.nodes do testing.expectf(t, !n.hidden, "%s is shown after redo", n.name)
	restored := scene.find_node(&s, legs)
	restored_head := scene.find_node(&s, scene.Node_ID(3))
	testing.expectf(t, restored != nil && restored.tag == "" && restored_head != nil && restored_head.tag == "tag_head",
		"redo restores the tags")

	// No history still imports the same hierarchy, grounded at the origin like import_model.
	plain: scene.Scene
	defer scene.destroy(&plain)
	plain.camera = scene.Camera{target = {3, 0, 5}, yaw = 0.5, pitch = 0.25, distance = 6, fov_y = 0.8}
	plain_legs, plain_message := player.import_player(&plain, nil, lower_path)
	testing.expectf(t, plain_legs != 0 && plain_message == "", "imports without a history: %s", plain_message)
	if plain_legs == 0 do return
	testing.expect(t, len(plain.nodes) == 3, "three nodes without a history")
	pn := scene.find_node(&plain, plain_legs)
	pb := scene.find_node(&plain, scene.Node_ID(2))
	ph := scene.find_node(&plain, scene.Node_ID(3))
	if pn == nil || pb == nil || ph == nil do return
	testing.expectf(t, player_near3(pn.xform.position, {0, 2 * f32_size, 0}),
		"without history legs stand at the origin, got %v", pn.xform.position)
	testing.expect(t, pb.parent == pn.id && ph.parent == pb.id && pb.tag == "tag_torso" && ph.tag == "tag_head",
		"tags and parents are set without a history")
}
