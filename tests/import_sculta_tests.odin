// SPDX-License-Identifier: GPL-2.0-or-later
// .sculta scripts as models, and the script command `import`.
package tests

import "core:fmt"
import "core:log"
import "core:os"
import "core:strings"
import "core:testing"
import app "src:."
import "src:scene"

@(private = "file")
TABLE :: `units("mm")
top = box(1200, 600, 40, z0=700) | mat("wood", color=(0.5, 0.3, 0.1))
leg = box(60, 60, 690, z0=0) | move(-500, 200, 0) | mat("iron", color=(0.2, 0.2, 0.2))
`

@(private = "file")
script :: proc(t: ^testing.T, name, text: string) -> string {
	path := fmt.tprintf("%s/%s", test_temp_path(t), name)
	testing.expect(t, os.write_entire_file(path, text) == nil, "the test's file can be written")
	return path
}

@(private = "file")
run :: proc(t: ^testing.T, text: string) -> (s: scene.Scene, said, message: string, ok: bool) {
	s = scene.default_scene()
	h: scene.History
	defer scene.history_destroy(&h)
	sc := app.Script{s = &s, h = &h, w = 640, h_px = 360}
	defer app.script_destroy(&sc)
	message, ok = app.script_run(&sc, "script", text)
	return s, strings.clone(strings.to_string(sc.out), context.temp_allocator), message, ok
}

@(test)
a_sculta_script_is_a_model :: proc(t: ^testing.T) {
	good, bad := script(t, "table.sculta", TABLE), script(t, "broken.sculta", "units(\"m\")\na = box(1, 1, 1)\nb = nonsense(4)\n")
	s := scene.default_scene()
	defer scene.destroy(&s)
	things := len(s.nodes)
	id, why := app.import_sculta(&s, nil, good, tool = "/no/such/program")
	testing.expectf(t, id == 0 && strings.contains(why, "could not run"), "a program that isn't there: %s", why)
	if _, found := app.find_on_path("sculta"); !found {
		id, why = app.import_model(&s, nil, good)
		testing.expectf(t, id == 0 && strings.contains(why, "tools/bin"), "it says what is missing and where it goes: %s", why)
		log.info("sculta isn't installed: no script was made into a model")
		return
	}
	id, why = app.import_model(&s, nil, bad)
	testing.expectf(t, id == 0 && strings.contains(why, "line 3") && strings.contains(why, "nonsense") && !strings.contains(why, "accepted"), "it names the line and what is wrong: %s", why)
	testing.expect(t, len(s.nodes) == things, "and the scene is as it was")
	id, why = app.import_model(&s, nil, good)
	if !testing.expect(t, id != 0, why) do return
	lo, hi, _ := app.node_bounds(&s, id)
	size := hi - lo
	testing.expectf(t, abs(size.x - 1.2) < 1e-3 && abs(size.y - 0.74) < 1e-3 && abs(size.z - 0.6) < 1e-3 && abs(lo.y) < 1e-4,
		"in metres, Y up, on the ground: %v", size)
	twice, said, message, ok := run(t, fmt.tprintf("new\nimport %s\nimport %s Second at 3 0 0\n", good, good))
	defer scene.destroy(&twice)
	testing.expect(t, ok, message)
	a, b := strings.index(said, "\ntable:\n  1 loose piece of leg"), strings.index(said, "\nSecond:\n  1 loose piece of leg 2")
	testing.expectf(t, a > 0 && b > a, "what comes late stands under its own name: %s", said)
	n := scene.find_node(&s, id)
	testing.expectf(t, n.name == "table" && len(app.group_parts(&s, id)) == 2, "named after its file, with its two parts: %s", n.name)
}

@(test)
a_script_imports_a_model_where_it_is_told :: proc(t: ^testing.T) {
	path := script(t, "brick.obj", "v 0 0 0\nv 1 0 0\nv 1 1 0\nv 0 1 0\nv 0 0 1\nv 1 0 1\nv 1 1 1\nv 0 1 1\nf 4 3 2 1\nf 5 6 7 8\nf 1 2 6 5\nf 3 4 8 7\nf 2 3 7 6\nf 1 5 8 4\n")
	s, said, message, ok := run(t, fmt.tprintf("new\nimport %s\nimport %s\nimport %s Wall at 5 2 1 turn 90\n", path, path, path))
	defer scene.destroy(&s)
	if !testing.expect(t, ok, message) do return
	testing.expect(t, strings.contains(said, "brick: 1 x 1 x 1, 12 triangles, closed, volume 1\n") && strings.contains(said, "brick 2: ") && strings.contains(said, "Wall: "), said)
	for n in s.nodes do if !n.hidden && n.name == "Wall" do testing.expect(t, n.xform.position == {5, 2, 1}, "it stands where it was put")
	for wrong in ([][2]string{{"import", "file"}, {"import no/such.glb", "no/such.glb"}, {"import q3dm1.bsp", "level"}, {fmt.tprintf("import %s A sides 3", path), "at or turn"}}) {
		other, _, why, good := run(t, wrong[0])
		defer scene.destroy(&other)
		testing.expectf(t, !good && strings.contains(why, wrong[1]), "%s: %s", wrong[0], why)
	}
}

@(test)
the_file_window_shows_sculta_scripts :: proc(t: ^testing.T) {
	shown := false
	for pattern in app.FILE_IMPORT_PATTERNS do if pattern == "sculta" do shown = true
	testing.expect(t, shown, "Import... leaves them out")
}
