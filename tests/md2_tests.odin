// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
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

	bytes, ok, message := quake.write_md2(m, "box.md2")
	defer delete(bytes)
	testing.expectf(t, ok, "writes: %s", message)
	back, rok, rmessage := quake.read_md2(bytes)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "reads back: %s", rmessage)
	if !rok do return
	testing.expect(t, len(back.faces) == 12, "six quads become twelve MD2 triangles")
	testing.expect(t, len(back.frames) == 1 && len(back.frames[0]) == len(back.positions), "both frames, every point")
	testing.expect(t, len(back.frame_names) == 2 && back.frame_names[1] == "grown", "frame names")
	testing.expect(t, len(back.groups) == 1 && back.group_images[0] == "models/test/box.pcx", "the skin's path is kept")
	volume: f32
	for f in back.faces {
		a := back.positions[back.corners[f.first].vertex]
		for k in 1 ..< f.count - 1 {
			b := back.positions[back.corners[f.first + k].vertex]
			c := back.positions[back.corners[f.first + k + 1].vertex]
			volume += linalg.dot(a, linalg.cross(b, c)) / 6
		}
	}
	testing.expectf(t, volume > 0, "MD2 triangles keep outward winding, volume %v", volume)
	lo, hi := scene.mesh_bounds(back)
	testing.expectf(t, linalg.length(lo - scene.Vec3{-10, -20, -5}) < 0.1 && linalg.length(hi - scene.Vec3{10, 20, 5}) < 0.1, "points come back in Y-up axes: %v %v", lo, hi)
}

@(test)
quake_models_loaded_through_meshio_set_import_scale :: proc(t: ^testing.T) {
	tmp := os.temp_directory(context.temp_allocator) or_else ""
	root := strings.concatenate({tmp, "/odinray-quake-import-scale"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	mdl_path := strings.concatenate({root, "/box.mdl"}, context.temp_allocator)
	md2_path := strings.concatenate({root, "/box.md2"}, context.temp_allocator)
	md3_path := strings.concatenate({root, "/box.md3"}, context.temp_allocator)
	defer os.remove(mdl_path); defer os.remove(md2_path); defer os.remove(md3_path)
	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	testing.expect(t, meshio.save_mesh(mdl_path, m), "MDL saves")
	testing.expect(t, meshio.save_mesh(md2_path, m), "MD2 saves")
	testing.expect(t, meshio.save_mesh(md3_path, m), "MD3 saves")
	for path in ([3]string{mdl_path, md2_path, md3_path}) {
		loaded, ok, message := meshio.load_mesh(path)
		testing.expectf(t, ok, "%s loads: %s", path, message)
		if !ok do continue
		testing.expectf(t, abs(loaded.import_scale - 1.0 / 32.0) < 1e-6, "%s sets import_scale to 1/32, got %v", path, loaded.import_scale)
		scene.mesh_destroy(&loaded)
	}
}

@(test)
damaged_md2_files_are_refused_without_a_crash :: proc(t: ^testing.T) {
	m := scene.mesh_box({8, 8, 8})
	defer scene.mesh_destroy(&m)
	bytes, ok, _ := quake.write_md2(m, "box")
	defer delete(bytes)
	testing.expect(t, ok, "writes")
	for cut in ([?]int{0, 3, 50, 67, 68, 100, len(bytes) / 2, len(bytes) - 1}) {
		back, rok, message := quake.read_md2(bytes[:cut])
		testing.expectf(t, !rok && message != "", "a file cut at %d bytes is refused", cut)
		scene.mesh_destroy(&back)
	}
	bad := make([]u8, len(bytes))
	defer delete(bad)
	copy(bad, bytes)
	bad[40] = 99   // frame count
	back, rok, _ := quake.read_md2(bad)
	testing.expect(t, !rok, "counts past the limits are refused")
	scene.mesh_destroy(&back)
	offset_bad := make([]u8, len(bytes))
	defer delete(offset_bad)
	copy(offset_bad, bytes)
	for i in 56 ..< 60 do offset_bad[i] = 0xFF   // frame offset far past the file
	back, rok, _ = quake.read_md2(offset_bad)
	testing.expect(t, !rok, "a bad frame offset is refused without a crash")
	scene.mesh_destroy(&back)
}
