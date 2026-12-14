// SPDX-License-Identifier: MIT
package tests

import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"

@(test)
an_md2_keeps_frames_names_and_skin :: proc(t: ^testing.T) {
	m := scene.mesh_box({20, 40, 10})
	defer scene.mesh_destroy(&m)
	append(&m.group_images, strings.clone("models/test/box.pcx"))
	moved: [dynamic]scene.Vec3
	for p in m.positions do append(&moved, p * 1.5 + {0, 5, 0})
	append(&m.frames, moved)
	append(&m.frame_names, strings.clone("still"), strings.clone("grown"))

	bytes, ok, message := meshio.write_md2(m, "box.md2")
	defer delete(bytes)
	testing.expectf(t, ok, "writes: %s", message)
	back, rok, rmessage := meshio.read_md2(bytes)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "reads back: %s", rmessage)
	if !rok do return
	testing.expect(t, len(back.faces) == 12, "six quads become twelve MD2 triangles")
	testing.expect(t, len(back.frames) == 1 && len(back.frames[0]) == len(back.positions), "both frames, every point")
	testing.expect(t, len(back.frame_names) == 2 && back.frame_names[1] == "grown", "frame names")
	testing.expect(t, len(back.groups) == 1 && back.group_images[0] == "", "one blank MD2 skin")
	lo, hi := scene.mesh_bounds(back)
	testing.expectf(t, linalg.length(lo - scene.Vec3{-10, -20, -5}) < 0.1 && linalg.length(hi - scene.Vec3{10, 20, 5}) < 0.1, "points come back in Y-up axes: %v %v", lo, hi)
}

@(test)
damaged_md2_files_are_refused_without_a_crash :: proc(t: ^testing.T) {
	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	bytes, ok, _ := meshio.write_md2(m, "box")
	defer delete(bytes)
	testing.expect(t, ok, "writes")
	for cut in ([?]int{0, 3, 50, 67, 68, 100, len(bytes) / 2, len(bytes) - 1}) {
		back, rok, message := meshio.read_md2(bytes[:cut])
		testing.expectf(t, !rok && message != "", "a file cut at %d bytes is refused", cut)
		scene.mesh_destroy(&back)
	}
	bad := make([]u8, len(bytes))
	defer delete(bad)
	copy(bad, bytes)
	bad[40] = 99   // frame count
	back, rok, _ := meshio.read_md2(bad)
	testing.expect(t, !rok, "counts past the limits are refused")
	scene.mesh_destroy(&back)
}
