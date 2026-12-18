// SPDX-License-Identifier: GPL-2.0-or-later
// Regression tests for the ui-trips fixes: scene swaps, tag drags, splash Esc, and tool setup.
package tests

import "core:os"
import "core:testing"
import app "src:."
import "src:platform"
import "src:scene"
import "src:scenefile"
import "src:trace"

@(private)
ui_trips_scene :: proc(t: ^testing.T, text: string) -> scene.Scene {
	s: scene.Scene
	ok, msg := scenefile.read(text, &s)
	testing.expectf(t, ok, "scene text did not parse: %s", msg)
	return s
}

@(test)
swapping_scenes_with_the_same_edit_count_restarts_the_renderer :: proc(t: ^testing.T) {
	a := ui_trips_scene(t, `odinray scene 1
camera target 0 1 0 yaw 0.5 pitch 0.3 distance 6 fov 45
sky top 0.3 0.5 0.8 horizon 0.85 0.88 0.9
material color 0.5 0.5 0.5 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Ground" plane
  material 0`)
	defer scene.destroy(&a)
	b := ui_trips_scene(t, `odinray scene 1
camera target 0 1 0 yaw 0.5 pitch 0.3 distance 8 fov 45
sky top 0.1 0.2 0.4 horizon 0.4 0.5 0.6
material color 0.8 0.2 0.2 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Ground" plane
  material 0`)
	testing.expect(t, a.edit_count == b.edit_count && a.generation != b.generation,
		"loaded scenes share an edit count but have distinct identities")
	r := trace.make_renderer(32, 32, false, true, 1, 0, false, 1, false, 4, false)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &a)
	testing.expect(t, r.snap != nil && r.snap.generation == a.generation, "renderer used the first scene")
	scene.destroy(&a)
	a = b
	changed := trace.step(&r, &a)
	testing.expect(t, changed, "swapping in a scene restarts the renderer")
	testing.expect(t, r.passes == 0 && trace.samples(&r) == 0, "the new scene starts a fresh picture")
	testing.expect(t, r.seen_edit == a.edit_count && r.seen_generation == a.generation, "renderer tracks the new scene identity")
	testing.expect(t, r.snap != nil && r.snap.edit == a.edit_count && r.snap.generation == a.generation,
		"renderer snapshot belongs to the new scene")
}

@(test)
a_tag_step_stops_a_following_node_drag_from_coalescing :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	id := scene.Node_ID(2)
	was := scene.node_values(scene.find_node(&s, id))
	scene.set_tag(&s, &h, id, "tag_torso")
	testing.expect(t, h.at == 1 && len(h.edits) == 1 && h.edits[0].is_tag, "tag step recorded")

	moved := was
	moved.xform.position = {5, 0, 0}
	testing.expect(t, scene.set_node(&s, &h, id, moved, dragging = true), "drag applies")
	testing.expect(t, h.at == 2 && len(h.edits) == 2 && !h.edits[1].is_tag, "drag gets its own node step")
	second := moved
	second.xform.position = {6, 0, 0}
	scene.set_node(&s, &h, id, second, dragging = true)
	testing.expect(t, h.at == 2 && len(h.edits) == 2, "the rest of the drag folds into the node step")

	testing.expect(t, scene.undo(&s, &h), "undo the drag")
	testing.expect(t, scene.find_node(&s, id).xform.position == was.xform.position &&
		scene.find_node(&s, id).tag == "tag_torso", "node restored, tag still set")
	testing.expect(t, scene.undo(&s, &h), "undo the tag")
	testing.expect(t, scene.find_node(&s, id).tag == "" &&
		scene.find_node(&s, id).xform.position == was.xform.position, "both edits undo independently")
	testing.expect(t, scene.redo(&s, &h) && scene.find_node(&s, id).tag == "tag_torso", "redo the tag")
	testing.expect(t, scene.redo(&s, &h) && scene.find_node(&s, id).xform.position == second.xform.position, "redo the drag")
}

@(test)
escape_leave_skips_the_splash :: proc(t: ^testing.T) {
	testing.expect(t, !app.splash_skipped(platform.Input{}), "no input keeps the splash")
	testing.expect(t, app.splash_skipped(platform.Input{leave = true}), "Esc (leave) skips the splash")
	testing.expect(t, app.splash_skipped(platform.Input{escape = true}), "text-cancel Esc skips the splash")
	testing.expect(t, app.splash_skipped(platform.Input{pressed = true}), "a click skips the splash")
	testing.expect(t, !app.splash_skipped(platform.Input{quit = true}), "quit is handled separately")
}

@(test)
get_tools_script_accepts_ninja_without_make :: proc(t: ^testing.T) {
	when ODIN_OS != .Linux do return
	state, out, errout, err := os.process_exec({command = []string{"sh", "tools/test-get-tools.sh"}}, context.temp_allocator)
	testing.expectf(t, err == nil && state.exit_code == 0,
		"get-tools ninja test failed: %v exit %d\n%s\n%s", err, state.exit_code, string(out), string(errout))
}
