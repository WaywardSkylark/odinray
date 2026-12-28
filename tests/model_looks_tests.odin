// SPDX-License-Identifier: GPL-2.0-or-later
// A model with several looks: kept, undone, cleaned up, joined, drawn and exported.
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:editlayout"
import "src:meshio"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:texture"
import "src:trace"
import "src:ui"

@(private = "file")
Run :: struct { s: scene.Scene, h: scene.History, sc: app.Script }

@(private = "file")
run :: proc(t: ^testing.T, r: ^Run, text: string) -> bool {
	r.s = scene.default_scene()
	r.sc = {s = &r.s, h = &r.h, w = 640, h_px = 360}
	message, ok := app.script_run(&r.sc, "script", text)
	return testing.expect(t, ok, message)
}

@(private = "file")
run_end :: proc(r: ^Run) {
	app.script_destroy(&r.sc)
	scene.history_destroy(&r.h)
	scene.destroy(&r.s)
}

@(private = "file")
thing :: proc(s: ^scene.Scene, name: string) -> (^scene.Node, ^scene.Mesh) {
	for &n in s.nodes do if !n.hidden && n.name == name {
		id, _ := scene.mesh_of(&n)
		return &n, scene.find_mesh(s, id)
	}
	return nil, nil
}

// The colour of the look on the face whose middle is nearest to `at`, in the mesh's own space.
@(private = "file")
color_at :: proc(s: ^scene.Scene, n: ^scene.Node, m: ^scene.Mesh, at: scene.Vec3) -> scene.Vec3 {
	best := max(f32)
	out: scene.Vec3
	for f in m.faces {
		mid: scene.Vec3
		for c in m.corners[f.first:][:f.count] do mid += m.positions[c.vertex] / f32(f.count)
		d := mid - at
		if far := d.x * d.x + d.y * d.y + d.z * d.z; far < best do best, out = far, s.materials[scene.face_material(n, m, int(f.group))].color
	}
	return out
}

RED :: scene.Vec3{1, 0, 0}
GREEN :: scene.Vec3{0, 1, 0}
BLUE :: scene.Vec3{0, 0, 1}

// A red box with a green top and a glowing blue front.
@(private = "file")
BOX :: `new
add box A 1 1 1
look A 1 0 0
pick A faces facing 0 1 0
look faces 0 1 0 rough 0.25 metal 1
pick A faces facing 0 0 1
look faces 0 0 1 glow 0 0 3
`

@(test)
picked_faces_wear_looks_that_are_saved_and_undone :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	if !run(t, &r, BOX) do return
	n, m := thing(&r.s, "A")
	testing.expect(t, color_at(&r.s, n, m, {0, 0.5, 0}) == GREEN && color_at(&r.s, n, m, {0, 0, 0.5}) == BLUE && color_at(&r.s, n, m, {0.5, 0, 0}) == RED, "each face has its look")
	testing.expect(t, len(scene.node_looks(&r.s, n)) == 3 && len(m.groups) == 3, "three looks in three groups")

	// The same look again is the same group, and the thing's own look puts faces back.
	message, ok := app.script_run(&r.sc, "script", "add box B 1 1 1\nwear B A\npick A faces facing 0 0 1\nwear faces B")
	testing.expect(t, ok, message)
	n, m = thing(&r.s, "A")
	testing.expect(t, len(scene.node_looks(&r.s, n)) == 2 && len(m.groups) == 3 && len(m.group_look) == 2, "the look no face has is gone")
	scene.undo(&r.s, &r.h)
	testing.expect(t, color_at(&r.s, n, m, {0, 0, 0.5}) == BLUE, "one undo brings it back")
	scene.redo(&r.s, &r.h)
	scene.undo(&r.s, &r.h)

	path := test_temp_path(t, "looks.odinray")
	testing.expect(t, meshio.save_scene_meshes(&r.s, path) && scenefile.save(path, &r.s), "it saves")
	back: scene.Scene
	defer scene.destroy(&back)
	opened, said := scenefile.load(path, &back)
	defer delete(said)
	if !testing.expect(t, opened && said == "", said) do return
	bn, bm := thing(&back, "A")
	testing.expect(t, color_at(&back, bn, bm, {0, 0.5, 0}) == GREEN && color_at(&back, bn, bm, {0, 0, 0.5}) == BLUE && color_at(&back, bn, bm, {0.5, 0, 0}) == RED, "and opens the same")

	for scene.undo(&r.s, &r.h) {}
	testing.expect(t, thing_missing(&r.s, "A"), "every step can be undone")
}

@(private = "file")
thing_missing :: proc(s: ^scene.Scene, name: string) -> bool {
	n, _ := thing(s, name)
	return n == nil
}

@(test)
a_scene_with_one_look_a_thing_has_no_look_lines :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	if !run(t, &r, "new\nadd box A 1 1 1\nlook A 1 0 0\ntriangles A\n") do return
	text := scenefile.write(&r.s)
	defer delete(text)
	testing.expect(t, !strings.contains(text, "  look "), text)
}

@(test)
looks_nothing_uses_are_forgotten :: proc(t: ^testing.T) {
	for last in ([]string{"pick A faces facing 0 1 0\ndelete\n", "pick A edges within -0.5 0.5 0.5 0.5 0.5 0.5\ndissolve\npick A faces facing 0 1 0\nwear faces A\n"}) {
		r: Run
		defer run_end(&r)
		if !run(t, &r, fmt.tprintf("%s%s", BOX, last)) do return
		n, m := thing(&r.s, "A")
		used := 0
		for look, g in m.group_look do if look != 0 {
			found := false
			for f in m.faces do if int(f.group) == g do found = true
			testing.expectf(t, found, "a look is left on group %d, which has no face, after %q", g, last)
			used += 1
		}
		testing.expectf(t, used + 1 >= len(scene.node_looks(&r.s, n)), "%d looks are known", used)
	}

	// A material nothing wears is left out of a saved scene: the others keep their faces.
	r: Run
	defer run_end(&r)
	if !run(t, &r, fmt.tprintf("%spick A faces facing 0 1 0\nlook faces 0 1 0\nadd box Z 1 1 1\nlook Z 0.5 0.5 0.5\nremove Z\n", BOX)) do return
	n, m := thing(&r.s, "A")
	gone := r.s.materials[0]
	gone.gone = true
	r.s.materials[0] = gone   // the lowest number: every other one moves
	kept := scene.without_removed(&r.s)
	defer scene.destroy(&kept)
	kn, km := thing(&kept, "A")
	testing.expectf(t, len(kept.materials) < len(r.s.materials), "materials went, %d of %d are left", len(kept.materials), len(r.s.materials))
	testing.expect(t, color_at(&kept, kn, km, {0, 0.5, 0}) == GREEN && color_at(&kept, kn, km, {0, 0, 0.5}) == BLUE && color_at(&kept, kn, km, {0.5, 0, 0}) == RED, "the looks have their new numbers")
	testing.expect(t, color_at(&r.s, n, m, {0, 0.5, 0}) == GREEN, "the scene itself is as it was")
}

@(test)
a_join_keeps_each_parts_look :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	if !run(t, &r, fmt.tprintf("%sadd box B 1 1 1 at 3 0 0\nlook B 1 1 0\nadd box C 1 1 1 at 6 0 0\nwear C A\njoin A B C\n", BOX)) do return
	n, m := thing(&r.s, "A")
	testing.expect(t, color_at(&r.s, n, m, {3, 0.5, 0}) == {1, 1, 0} && color_at(&r.s, n, m, {0, 0.5, 0}) == GREEN && color_at(&r.s, n, m, {6, 0.5, 0}) == RED, "each part looks as it did")
	testing.expect(t, len(scene.node_looks(&r.s, n)) == 4, "the look two of them share is one")
	for g, i in m.groups do for other in m.groups[:i] do testing.expectf(t, g != other, "two groups are called %s", g)
}

@(test)
both_renderers_and_the_picker_see_each_look :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	if !run(t, &r, BOX) do return
	n, _ := thing(&r.s, "A")
	rays := [?]struct { r: scene.Ray, color: scene.Vec3 }{
		{{origin = {0, 5, 0}, dir = {0, -1, 0}}, GREEN}, {{origin = {0, 0, 5}, dir = {0, 0, -1}}, BLUE}, {{origin = {5, 0, 0}, dir = {-1, 0, 0}}, RED},
	}
	for c in rays {
		hit, ok := trace.hit_scene(&r.s, c.r)
		testing.expectf(t, ok && r.s.materials[hit.mat].color == c.color, "looking along %v it is %v", c.r.dir, c.color)
		_, id, _ := trace.pick_part(&r.s, c.r)
		testing.expect(t, id == n.id, "a click finds the thing whichever face it is on")
	}
	r.s.camera = {target = {0, 0, 0}, yaw = 0.7, pitch = 0.6, distance = 4, fov_y = 0.8}
	v := raster.target_make(160, 90)
	defer raster.target_destroy(&v)
	raster.draw(&v, &r.s)
	seen: [3]int   // pixels where one of red, green, blue is far above the others
	for p in v.color {
		rgb := [3]int{int(p >> 16 & 255), int(p >> 8 & 255), int(p & 255)}
		for k in 0 ..< 3 do if rgb[k] > 2 * rgb[(k + 1) % 3] + 20 && rgb[k] > 2 * rgb[(k + 2) % 3] + 20 do seen[k] += 1
	}
	testing.expectf(t, seen[0] > 100 && seen[1] > 100 && seen[2] > 100, "the view shows red, green and blue faces: %v pixels", seen)
}

@(test)
each_look_is_exported_by_itself :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	r: Run
	defer run_end(&r)
	if !run(t, &r, fmt.tprintf("%sexport A %s/a.md3\nexport A %s/a.glb\nexport A %s/a.obj\n", BOX, dir, dir, dir)) do return
	message, ok := app.script_write(&r.sc)
	testing.expect(t, ok, message)
	read :: proc(t: ^testing.T, path: string) -> string {
		data, err := os.read_entire_file(path, context.temp_allocator)
		testing.expectf(t, err == nil, "%s is there", path)
		return string(data)
	}
	m, good, why := quake.read_md3(transmute([]u8)read(t, fmt.tprintf("%s/a.md3", dir)))
	defer scene.mesh_destroy(&m)
	testing.expectf(t, good && len(m.groups) == 3 && len(m.group_images) == 3, "one surface a look, got %v %s", m.groups[:], why)
	for a, i in m.group_images do for b in m.group_images[:i] do testing.expect(t, a != b, "each with its own picture")
	for k in 1 ..= 3 do testing.expect(t, os.exists(fmt.tprintf("%s/a_%d.tga", dir, k)), "which is written")

	glb := read(t, fmt.tprintf("%s/a.glb", dir))
	for want in ([]string{"\"baseColorFactor\":[1,0,0,1]", "\"baseColorFactor\":[0,1,0,1]", "\"baseColorFactor\":[0,0,1,1]", "\"metallicFactor\":1,\"roughnessFactor\":0.25", "\"emissiveStrength\":3"}) {
		testing.expectf(t, strings.contains(glb, want), "the glTF says %s", want)
	}
	mtl := read(t, fmt.tprintf("%s/a.odinray.mtl", dir))
	for want in ([]string{"Kd 1 0 0", "Kd 0 1 0", "Kd 0 0 1"}) do testing.expectf(t, strings.contains(mtl, want), "the OBJ's materials say %s", want)
}

// The look list of the Edit panel: it shows what the picked faces wear, and a choice is one undo step.
@(test)
the_edit_panel_gives_picked_faces_a_look :: proc(t: ^testing.T) {
	sync.mutex_lock(&PANEL_TEST_LOCK)   // edit mode is program-wide
	defer sync.mutex_unlock(&PANEL_TEST_LOCK)
	r: Run
	defer run_end(&r)
	if !run(t, &r, BOX) do return
	n, m := thing(&r.s, "A")
	front := r.sc.picks[0]   // picked last
	app.edit_enter(&r.s, n.id)
	defer app.edit_leave()
	app.edit.kind = .Face
	append(&app.edit.selected, front)
	defer {
		delete(app.edit.selected)
		app.edit.selected = {}
	}
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	panel :: proc(c: ^ui.Context, r: ^Run) { _ = app.edit_panel(c, &r.s, &r.h, panellayout.CONTENT_X, panellayout.CONTENT_W) }
	panel(&c, &r)
	testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)
	swatch := fb[(editlayout.ROW_Y[4] + 9) * 640 + panellayout.CONTENT_X + 9]
	testing.expectf(t, swatch & 0xFFFFFF == 0x0000FF, "the swatch is blue: %06x", swatch)

	// The list: New look, then the thing's own.
	c.pending_id, c.pending_choice = 150, 1
	panel(&c, &r)
	testing.expect(t, color_at(&r.s, n, m, {0, 0, 0.5}) == RED, "the front has the thing's own look")
	testing.expect(t, scene.undo(&r.s, &r.h) && color_at(&r.s, n, m, {0, 0, 0.5}) == BLUE, "one undo takes it back")
	c.pending_id, c.pending_choice = 150, 0
	materials := len(r.s.materials)
	panel(&c, &r)
	testing.expect(t, len(r.s.materials) == materials + 1 && !app.edit.on, "a new look opens in Surface")
	n, _ = thing(&r.s, "A")
	shown := app.look_node(&r.s, n.id)
	testing.expect(t, int(shown.material) == materials && n.material != shown.material, "which works on that look, not on the thing's own")
}

@(test)
a_thing_whose_mesh_is_missing_is_not_traced :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	scene.add_node(&s, "Lost", scene.Shape(scene.Mesh_Ref{mesh = 99}), {}, 0)
	_, hit := trace.hit_scene(&s, {origin = {0, 5, 0}, dir = {0, -1, 0}})
	testing.expect(t, !hit, "there is nothing to hit")
}

// Opened while the model can't be read, a scene keeps the model's looks: saved again, it says the same.
@(test)
looks_outlast_a_model_that_cannot_be_read :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	if !run(t, &r, BOX) do return
	path := test_temp_path(t, "looks.odinray")
	if !testing.expect(t, meshio.save_scene_meshes(&r.s, path), "the mesh is saved") do return
	whole := scenefile.write(&r.s)
	defer delete(whole)
	_, m := thing(&r.s, "A")
	MODEL :: texture.GAME_FILE + "nogame,models/a.md3"
	text, replaced := strings.replace_all(whole, m.source, MODEL, context.temp_allocator)
	testing.expect(t, replaced, "the scene names the model")

	s: scene.Scene
	defer scene.destroy(&s)
	ok, said := scenefile.read(text, &s)
	defer delete(said)
	n, box := thing(&s, "A")
	if !testing.expect(t, ok && box != nil && box.stand_in, said) do return
	testing.expect(t, len(scene.node_looks(&s, n)) == 1, "the box shows the thing's own look")

	lines :: proc(text: string) -> []string {
		out := make([dynamic]string, context.temp_allocator)
		rest := text
		for line in strings.split_lines_iterator(&rest) do if strings.has_prefix(line, "  look ") do append(&out, line)
		return out[:]
	}
	again := scenefile.write(&s)
	defer delete(again)
	testing.expect(t, len(lines(text)) == 2 && slice.equal(lines(again), lines(text)), again)

	// As the window saves it: without what was removed, the first material among it, so the numbers move.
	green := scene.group_look(box^, len(box.groups) - 2) - 1
	testing.expect(t, scene.node_wears(&s, n, scene.Material_ID(green)), "its materials are in use")
	for &material, i in s.materials do if !scene.node_wears(&s, n, scene.Material_ID(i)) || u32(i) == green do material.gone = true
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	_, kept_box := thing(&kept, "A")
	seen: [2]bool
	for look in kept_box.group_look do if look != 0 {
		color := kept.materials[look - 1].color
		seen[0] |= color == GREEN
		seen[1] |= color == BLUE
	}
	testing.expect(t, seen == {true, true} && len(kept.materials) < len(s.materials), "both looks are saved under their new numbers")

	// Changed by hand, the box is the scene's own: the model's looks go.
	h: scene.History
	defer scene.history_destroy(&h)
	id, _ := scene.mesh_of(n)
	before := scene.mesh_edit_begin(&s, id)
	box.positions[0] *= 2
	box.version += 1
	scene.mesh_edit_commit(&s, &h, id, before)
	testing.expect(t, len(box.group_look) == 0, "no look is left that no face wears")
}
