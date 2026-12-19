// SPDX-License-Identifier: GPL-2.0-or-later
// Jump pad and teleporter targets after a delete: saved renumbered with the nodes, and files
// odinray 1.1.0 saved with stale targets still open.
package tests

import "core:fmt"
import "core:strconv"
import "core:strings"
import "core:testing"
import "src:scene"
import "src:scenefile"

@(test)
targets_and_parents_survive_a_delete_save_open :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {0, 1, 0}, pitch = 0.3, distance = 12, fov_y = 0.8}
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	sphere := scene.add_node_step(&s, &h, "Sphere", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, mat)
	group := scene.add_node_step(&s, &h, "Group", scene.Node_Kind(scene.Group{}), {0, 0, 0}, mat)
	child := scene.add_node_step(&s, &h, "Child", scene.Shape(scene.Box{size = {1, 1, 1}}), {1, 0, 0}, mat)
	scene.find_node(&s, child).parent = group
	_ = scene.add_link_pair(&s, &h, false, {-4, 0, 0}, {0, 0, 1}, mat)
	_ = scene.add_link_pair(&s, &h, true, {4, 0, 0}, {0, 0, -1}, mat)
	lonely := scene.add_link_pair(&s, &h, false, {0, 0, 4}, {1, 0, 0}, mat)
	testing.expect(t, scene.remove_node(&s, &h, sphere), "the sphere is deleted")
	testing.expect(t, scene.remove_node(&s, &h, scene.link_target(scene.find_node(&s, lonely)^)), "one landing is deleted on its own")

	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	text := scenefile.write(&kept)
	defer delete(text)
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok && msg == "", "the saved scene opens cleanly: %v %s", ok, msg)
	if msg != "" do delete(msg)
	if !ok do return

	by_name :: proc(s: ^scene.Scene, name: string) -> ^scene.Node {
		for &n in s.nodes do if n.name == name do return &n
		return nil
	}
	pads := 0
	for n in back.nodes {
		#partial switch k in n.kind {
		case scene.Jump_Pad:
			pads += 1
			if k.landing == 0 do continue   // the pad whose landing was deleted
			l := scene.find_node(&back, k.landing)
			testing.expect(t, l != nil && l.name == "Landing", "a jump pad still names its own landing")
		case scene.Teleporter:
			d := scene.find_node(&back, k.destination)
			testing.expect(t, d != nil && d.name == "Destination", "the teleporter still names its destination")
		}
	}
	testing.expect_value(t, pads, 2)
	c, g := by_name(&back, "Child"), by_name(&back, "Group")
	testing.expect(t, c != nil && g != nil && c.parent == g.id, "a child keeps its parent")
}

// The 1.1.0 pattern: every target too high by the number of nodes deleted before it, so some
// point at a later pair's arrival and the last ones past the end. The file opens, relinked.
@(test)
stale_targets_from_1_1_0_are_relinked :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	s.camera = scene.Camera{target = {0, 1, 0}, pitch = 0.3, distance = 12, fov_y = 0.8}
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {20, 0.5, 20}}), {0, -0.25, 0}, mat)
	_ = scene.add_link_pair(&s, &h, false, {-4, 0, 0}, {0, 0, 1}, mat)   // pad 2, landing 3
	_ = scene.add_link_pair(&s, &h, false, {0, 0, 0}, {0, 0, 1}, mat)    // pad 4, landing 5
	_ = scene.add_link_pair(&s, &h, true, {4, 0, 0}, {0, 0, -1}, mat)    // teleporter 6, destination 7
	text := scenefile.write(&s)
	defer delete(text)

	// Shift every target up by 4, as a 1.1.0 save after four deletes did.
	b := strings.builder_make(context.temp_allocator)
	rest := text
	for line in strings.split_lines_iterator(&rest) {
		if strings.has_prefix(line, "  target ") {
			n, _ := strconv.parse_int(strings.trim_space(line[len("  target "):]))
			fmt.sbprintf(&b, "  target %d\n", n + 4)
		} else {
			fmt.sbprintf(&b, "%s\n", line)
		}
	}
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(strings.to_string(b), &back)
	defer if msg != "" do delete(msg)
	testing.expectf(t, ok, "the file opens: %s", msg)
	testing.expectf(t, strings.contains(msg, "linked again"), "and says the links were repaired: %s", msg)
	if !ok do return
	testing.expect_value(t, scene.link_target(back.nodes[1]), scene.Node_ID(3))
	testing.expect_value(t, scene.link_target(back.nodes[3]), scene.Node_ID(5))
	testing.expect_value(t, scene.link_target(back.nodes[5]), scene.Node_ID(7))
}
