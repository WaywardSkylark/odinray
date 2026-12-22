// SPDX-License-Identifier: GPL-2.0-or-later
// Import... with an Unreal map: through the app's own import, as a file on disk.
package tests

import "core:os"
import "core:testing"
import app "src:."
import "src:scene"

@(test)
unreal_map_opens_through_import :: proc(t: ^testing.T) {
	root :: "odinray_test_unreal_open"
	_ = os.remove_all(root)
	defer os.remove_all(root)
	_ = os.make_directory_all(root)
	u := up_new(UP_UT99)
	up_ut99_map(&u)
	// the ending in capitals, as old game folders often have it
	testing.expect(t, os.write_entire_file(root + "/DM-Test.UNR", up_bytes(&u)) == nil)
	testing.expect(t, os.write_entire_file(root + "/broken.ut2", []u8{1, 2, 3}) == nil)

	s := scene.default_scene()
	defer scene.destroy(&s)
	history: scene.History
	defer scene.history_destroy(&history)
	shown :: proc(s: ^scene.Scene) -> (n: int) {
		for node in s.nodes do if !node.hidden do n += 1
		return
	}
	starter := shown(&s)
	node, message := app.import_model(&s, &history, root + "/DM-Test.UNR")
	defer delete(message)
	if !testing.expectf(t, node != 0, "%s", message) do return
	// the untouched starter scene makes way for the level: world, door, light, start, pickup
	testing.expect_value(t, shown(&s), 5)
	testing.expect(t, s.nodes[0].hidden)
	testing.expect_value(t, scene.find_node(&s, node).name, "world")
	// the view starts at the player start's middle (in Unreal 24 of its 48 up, less the 4 a UT99 player stands higher) and 0.6 up, looking the way it faces
	eye := scene.camera_eye(s.camera)
	testing.expectf(t, up_near(eye, {2, 20.0 / 48 + 0.6, 1}, 1e-3), "the view starts at %v", eye)
	testing.expect(t, up_near(s.camera.target - eye, {0, 0, 2}, 1e-3))
	// and it is one undo step back to the starter scene
	scene.undo(&s, &history)
	testing.expect_value(t, shown(&s), starter)
	testing.expect(t, !s.nodes[0].hidden)

	// a file that is no package leaves the scene alone and says why
	bad, why := app.import_model(&s, &history, root + "/broken.ut2")
	defer delete(why)
	testing.expect_value(t, bad, scene.Node_ID(0))
	testing.expect_value(t, why, "not an Unreal package")
	testing.expect_value(t, shown(&s), starter)
}
