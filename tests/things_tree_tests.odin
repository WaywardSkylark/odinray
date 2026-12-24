// SPDX-License-Identifier: GPL-2.0-or-later
// The Things shelf as a tree of looks: its rows, dragging materials and pictures onto things and
// into the scene, drops on the ground, and Edit opening the right tool.
package tests

import "core:fmt"
import "core:os"
import "core:sync"
import "core:testing"
import app "src:."
import "src:maths"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:sound"
import "src:texture"
import "src:trace"
import "src:ui"

@(private = "file")
W, H :: 640, 420

// Everything the shelf and the tools remember, put back at the end.
@(private = "file")
tree_begin :: proc() {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)   // always taken after it
	texture.texture_cache_clear()
	app.shelf_open, app.shelf_tree, app.shelf_query_len, app.shelf_scroll = true, true, 0, 0
}
@(private = "file")
tree_end :: proc() {
	if app.edit.on do app.edit_leave()
	app.shelf_tree, app.shelf_look, app.shelf_drag, app.shelf_over = false, {}, {}, {}
	app.panel_tab, app.surface_part, app.texture_kind, app.flat, app.sculpt_mode = panellayout.TAB_ADD, .Material, .Picture, {}, false
	app.light_part, app.level_part = .Sun, .Things
	delete(app.shelf_unfolded)
	app.shelf_unfolded = nil
	delete(app.selected_also)
	app.selected_also = nil
	app.library_close()
	texture.texture_cache_clear()
	sync.mutex_unlock(&PANEL_TEST_LOCK)
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}

@(private = "file")
test_picture :: proc(t: ^testing.T, name: string) -> string {
	path := test_temp_path(t, name)
	pixels: [4 * 4]u32
	for &p in pixels do p = 0x00C8C8C8
	testing.expect(t, app.save_png(path, pixels[:], 4, 4), "wrote a picture")
	return path
}

@(private = "file")
row_at :: proc(rows: []app.Shelf_Row, what: app.Shelf_What, node: scene.Node_ID) -> int {
	for r, i in rows do if r.what == what && (r.node.id if r.node != nil else 0) == node do return i
	return -1
}

@(private = "file")
draw :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, sel: scene.Node_ID, p: ui.Pointer) -> scene.Node_ID {
	c.pointer = p
	c.modal = c.open_id != 0
	out := app.draw_shelf(c, s, h, sel)
	ui.overlays(c)
	c.modal = false
	return out
}

@(private = "file")
row_xy :: proc(row: int) -> (x, y: int) { return 40, panellayout.SHELF_ROW_Y + row * panellayout.SHELF_ROW_STEP + 8 }

// Press on a row, move, let go at x, y.
@(private = "file")
drag_row :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, sel: scene.Node_ID, row, x, y: int) -> scene.Node_ID {
	px, py := row_xy(row)
	sel := draw(c, s, h, sel, {x = px, y = py, down = true, pressed = true})
	sel = draw(c, s, h, sel, {x = x, y = y, down = true})
	return draw(c, s, h, sel, {x = x, y = y, released = true})
}

@(test)
things_tree_rows :: proc(t: ^testing.T) {
	tree_begin()
	defer tree_end()
	s: scene.Scene
	defer scene.destroy(&s)
	bricks := scene.picture_intern("walls/bricks.png")
	both := scene.add_material(&s, {color = {1, 1, 1}, pattern = {kind = .Picture, scale = 1, picture = bricks}})
	own := scene.add_material(&s, {color = {1, 0, 0}})
	_ = scene.add_material(&s, app.MATERIAL_PRESETS[5])   // on nothing
	a := scene.add_node(&s, "A", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, both)
	b := scene.add_node(&s, "B", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, both)
	room := scene.mesh_box({1, 1, 1})
	delete(room.groups[0])
	room.groups[0] = fmt.aprint("base/wall_lit")
	append(&room.group_images, fmt.aprint("base/wall_lit"))
	append(&room.group_texture_paths, fmt.aprint("files/wall_plain.png"))
	level := scene.add_node(&s, "Level", scene.Shape(scene.Mesh_Ref{scene.add_mesh(&s, room)}), {}, own)
	lamp := scene.add_node(&s, "Lamp", scene.Node_Kind(scene.LAMP_DEFAULT), {}, both)

	rows := app.shelf_rows(&s, "")
	testing.expectf(t, len(rows) == 6 && rows[0].kids && !rows[3].kids, "four folded things, a lamp with nothing to show, and one unused material: %d", len(rows))
	testing.expect(t, rows[4].what == .Heading && rows[5].what == .Material && rows[5].node == nil && rows[5].label == "Gold", "the unused one is under a heading, by its preset's name")

	append(&app.shelf_unfolded, a, b, level, lamp)
	rows = app.shelf_rows(&s, "")
	pa, pb := row_at(rows, .Picture, a), row_at(rows, .Picture, b)
	testing.expect(t, pa == 2 && pb == 5 && rows[pa].label == "bricks.png" && rows[pa].depth == 2, "a thing, its material, its picture")
	testing.expect(t, rows[1].material == rows[4].material && rows[1].shared == 2 && rows[pa].shared == 2, "one material and picture on two things")
	sh := row_at(rows, .Shader, level)
	testing.expect(t, sh > 0 && rows[sh].label == "wall_lit" && rows[sh + 1].what == .Picture && rows[sh + 1].label == "wall_plain.png", "a level's shader, and the picture it shows")
	app.shelf_look = {what = .Material, node = a, material = both}
	testing.expect(t, app.look_chosen(rows[1]) && app.look_chosen(rows[4]), "picked under one, it shows under both")

	testing.expect(t, len(app.shelf_rows(&s, "lev")) == 1, "Find lists things only")
	app.shelf_tree = false
	testing.expect(t, len(app.shelf_rows(&s, "")) == 4, "switched off: things only")
}

@(test)
things_tree_clicks_and_drags :: proc(t: ^testing.T) {
	tree_begin()
	defer tree_end()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	file := test_picture(t, "tree-drag.png")
	defer os.remove(file)
	red := scene.add_material(&s, {color = {1, 0, 0}, pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(file)}})
	blue := scene.add_material(&s, {color = {0, 0, 1}})
	spare := scene.add_material(&s, {color = {0, 1, 0}})
	a := scene.add_node(&s, "A", scene.Shape(scene.Box{size = {1, 1, 1}}), {50, 0, 0}, red)
	b := scene.add_node(&s, "B", scene.Shape(scene.Box{size = {1, 1, 1}}), {-50, 0, 0}, blue)
	ground := scene.add_node(&s, "Ground", scene.Shape(scene.Plane{}), {}, blue)
	append(&app.shelf_unfolded, a)
	fb := make([]u32, W * H)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = W, h = H}
	// Rows: A, its material, its picture, B, Ground, the heading, the spare material.

	// A click selects the thing and opens the look; nothing in the scene changes.
	x, y := row_xy(1)
	sel := draw(&c, &s, &h, 0, {x = x, y = y, down = true, pressed = true})
	sel = draw(&c, &s, &h, sel, {x = x, y = y, released = true})
	testing.expect(t, sel == a && app.panel_tab == panellayout.TAB_SURFACE && app.surface_part == .Material && h.at == 0, "a material's row opens it")

	// Over B's row the drag lights it up, and letting go gives B the same material.
	x, y = row_xy(1)
	sel = draw(&c, &s, &h, sel, {x = x, y = y, down = true, pressed = true})
	bx, by := row_xy(3)
	sel = draw(&c, &s, &h, sel, {x = bx, y = by, down = true})
	edge := fb[(panellayout.SHELF_ROW_Y + 3 * panellayout.SHELF_ROW_STEP) * W + 60]
	testing.expect(t, edge == ui.COLORS.accent, "the row that would take it is lit")
	sel = draw(&c, &s, &h, sel, {x = bx, y = by, released = true})
	testing.expect(t, sel == b && scene.find_node(&s, b).material == red && h.at == 1, "B has A's material")
	scene.undo(&s, &h)
	testing.expect(t, scene.find_node(&s, b).material == blue, "one undo step")

	// The picture alone: it goes on B and keeps B's colour. Ground, which had the same material, is left as it was.
	sel = drag_row(&c, &s, &h, sel, 2, bx, by)
	own := s.materials[scene.find_node(&s, b).material]
	testing.expect(t, own.color == {0, 0, 1} && same_path(scene.picture_name(own.pattern.picture), file), "the picture goes on B, in B's colour")
	testing.expect(t, scene.find_node(&s, ground).material == blue && s.materials[blue].pattern.kind == .None, "and on B alone")
	// The same picture on the ground: there is a material just like that already.
	scene.find_node(&s, a).material = blue   // so that Ground still shares it
	count := len(s.materials)
	ok, _ := app.look_drop(&s, &h, {what = .Picture, node = a, material = red, group = -1, key = s.materials[red].pattern.picture}, ground)
	testing.expect(t, ok && len(s.materials) == count && scene.find_node(&s, ground).material == scene.find_node(&s, b).material, "it is used again, not copied")
	scene.find_node(&s, a).material = red
	scene.undo(&s, &h)
	scene.undo(&s, &h)
	testing.expect(t, h.at == 0 && scene.find_node(&s, b).material == blue && len(scene.material_pictures(&s.materials[blue])) == 0, "one undo step each")

	// Over the view, what would take it is ringed, the ground too; a click's ring still skips the ground.
	s.camera = {target = {0, 0, 0}, distance = 10, yaw = 0.5, pitch = 0.3, fov_y = 0.785}
	view := raster.target_make(W, H)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	low := H - 60
	over := app.drop_target(&s, &view, W / 2, low)
	testing.expect(t, over == ground && app.hover_target(&s, &view, W / 2, low) == 0, "the ground would take it")
	testing.expect(t, app.drop_target(&s, &view, W / 2, 2) == 0 && app.drop_target(&s, &view, -1, 0) == 0, "the sky would not")
	raster.draw(&view, &s, 0, over)
	ring := 0
	for p in view.color do if p == raster.HOVER_RING do ring += 1
	testing.expectf(t, ring > 100, "it has a ring along its edge, %d pixels", ring)
	c.pointer = {x = W / 2, y = H / 2}
	app.shelf_drag.moving = true
	app.draw_drop_name(&c, &s, over)
	testing.expect(t, fb[(H / 2 - 16) * W + W / 2 + 8] == ui.COLORS.accent, "and its name by the pointer")
	app.shelf_drag = {}

	// Let go in the view: the ground takes it, though a click there still picks nothing.
	s.camera = {target = {0, 0, 0}, distance = 10, yaw = 0.5, pitch = 0.8, fov_y = 0.785}
	vx, vy := W / 2, H / 2
	ray := scene.camera_ray(s.camera, f32(vx) / W, f32(vy) / H, f32(W) / H)
	clicked, _ := trace.pick(&s, ray)
	_, under, _ := trace.pick_part(&s, ray, planes = true)
	testing.expectf(t, clicked == 0 && under == ground, "a click skips the ground, a drop reaches it: %v %v", clicked, under)
	testing.expect(t, !app.ui_covers(vx, vy, W, H), "the point is in the view")
	sel = drag_row(&c, &s, &h, sel, 6, vx, vy)
	testing.expect(t, sel == ground && scene.find_node(&s, ground).material == spare && h.at == 1, "the ground has the spare material")
	testing.expect(t, app.material_unused(&s, blue) == false && app.shelf_rows(&s, "")[len(app.shelf_rows(&s, "")) - 1].what == .Thing, "and nothing is unused now")
	scene.undo(&s, &h)

	// A spare one picked is worked on in Surface with nothing selected, and can be deleted.
	sel = draw(&c, &s, &h, 0, {})
	x, y = row_xy(6)
	sel = draw(&c, &s, &h, sel, {x = x, y = y, down = true, pressed = true})
	sel = draw(&c, &s, &h, sel, {x = x, y = y, released = true})
	stand_in := app.look_node(&s, sel)
	testing.expect(t, sel == 0 && stand_in != nil && stand_in.material == spare, "Surface shows the spare material")
	sel = draw(&c, &s, &h, sel, {x = x, y = y, right_pressed = true})
	testing.expect(t, c.open_id == app.ID_LOOK_MENU, "its own menu")
	c.pending_id, c.pending_choice, c.open_id = app.ID_LOOK_MENU, 1, 0
	sel = draw(&c, &s, &h, sel, {})
	testing.expect(t, s.materials[spare].gone && app.look_node(&s, sel) == nil, "Delete takes it off the list")
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect(t, len(kept.materials) == 2 && kept.nodes[1].material == 1, "and out of the saved scene")
	scene.undo(&s, &h)
	testing.expect(t, !s.materials[spare].gone, "undo brings it back")
}

@(test)
library_drops_on_the_things_tree :: proc(t: ^testing.T) {
	tree_begin()
	defer tree_end()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	grey := scene.add_material(&s, {color = {0.5, 0.5, 0.5}})
	box := scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1, 1, 1}}), {}, grey)
	lamp := scene.add_node(&s, "Lamp", scene.Node_Kind(scene.LAMP_DEFAULT), {}, grey)
	file := test_picture(t, "tree-store.png")
	defer os.remove(file)
	item := app.Library_Item{path = file, name = "tree-store", kind = .Picture}

	app.shelf_tree = false
	testing.expect(t, app.library_store(&s, &h, item) && app.shelf_tree, "kept, and the tree shows it")
	rows := app.shelf_rows(&s, "")
	testing.expect(t, len(rows) == 5 && rows[4].what == .Picture && rows[4].label == "tree-store.png" && h.at == 1, "listed as not used, in one undo step")
	testing.expect(t, scene.find_node(&s, box).material == grey && s.materials[grey].pattern.kind == .None, "and on nothing")
	testing.expect(t, app.library_store(&s, &h, item) && h.at == 1, "a second time it is there already")

	// Saved and opened again it is still there; undone, it is neither listed nor saved.
	s.camera.distance, s.camera.fov_y = 5, 0.785
	path := test_temp_path(t, "tree-store.odinray")
	defer os.remove(path)
	kept := scene.without_removed(&s)
	defer scene.destroy(&kept)
	testing.expect(t, scenefile.save(path, &kept), "saved")
	back: scene.Scene
	defer scene.destroy(&back)
	ok, why := scenefile.load(path, &back)
	testing.expectf(t, ok && len(app.shelf_rows(&back, "")) == 5, "an unused picture is saved with the scene: %s", why)
	scene.undo(&s, &h)
	after := scene.without_removed(&s)
	defer scene.destroy(&after)
	testing.expect(t, len(app.shelf_rows(&s, "")) == 2 && len(after.materials) == 1, "one undo and it is gone")
	scene.redo(&s, &h)
	testing.expect(t, len(app.shelf_rows(&s, "")) == 5, "and redo brings it back")

	testing.expect(t, app.takes_look(scene.find_node(&s, box)) && !app.takes_look(scene.find_node(&s, lamp)), "a lamp takes no picture")
	id, put := app.library_add(&s, &h, item, {}, box)
	testing.expect(t, put && id == box && s.materials[grey].pattern.kind == .Picture, "dropped on the box it is on the box")

	// A new shape's own material goes with it when it is undone.
	n := h.at
	made := app.add_stamp_shape(&s, &h, 0)
	testing.expect(t, made != 0 && scene.undo(&s, &h) && h.at == n && s.materials[len(s.materials) - 1].gone, "adding a shape is one undo step, material and all")
}

@(test)
edit_opens_the_right_tool :: proc(t: ^testing.T) {
	tree_begin()
	defer tree_end()
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	file := test_picture(t, "tree-edit.png")
	defer os.remove(file)
	m := scene.add_material(&s, {color = {1, 1, 1}, pattern = {kind = .Picture, scale = 1, picture = scene.picture_intern(file)}})
	c: ui.Context
	open :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, name: string, kind: scene.Node_Kind) -> int {
		if app.edit.on do app.edit_leave()
		app.panel_tab = panellayout.TAB_ADD
		id := scene.add_node(s, name, kind, {}, 0)
		app.thing_do(c, s, h, .Edit, id)
		return app.panel_tab
	}
	testing.expect(t, open(&c, &s, &h, "Lamp", scene.LAMP_DEFAULT) == panellayout.TAB_SKY && app.light_part == .Lamps, "a lamp: Light > Lamps")
	app.level_part = .Export
	testing.expect(t, open(&c, &s, &h, "Start", scene.Player_Start{}) == panellayout.TAB_LEVEL && app.level_part == .Things, "a start: Level > Things")
	testing.expect(t, open(&c, &s, &h, "Pad", scene.Jump_Pad{}) == panellayout.TAB_LEVEL, "a pad too")
	testing.expect(t, open(&c, &s, &h, "Ground", scene.Shape(scene.Plane{})) == panellayout.TAB_SHAPE && !app.edit.on, "a plane: Shape")
	heights := scene.Heightfield{res = {2, 2}, size = {4, 1, 4}, samples = make([]f32, 4)}
	testing.expect(t, open(&c, &s, &h, "Hills", scene.Shape(heights)) == panellayout.TAB_SHAPE && app.sculpt_mode, "a terrain: Sculpt")
	rigged := scene.mesh_box({1, 1, 1})
	append(&rigged.bones, scene.Mesh_Bone{name = fmt.aprint("root"), parent = -1})
	testing.expect(t, open(&c, &s, &h, "Robot", scene.Shape(scene.Mesh_Ref{scene.add_mesh(&s, rigged)})) == panellayout.TAB_RIG && !app.edit.on, "a rigged model: Rig")
	testing.expect(t, open(&c, &s, &h, "Box", scene.Shape(scene.Box{size = {1, 1, 1}})) == panellayout.TAB_SHAPE && app.edit.on && h.at == 1, "a shape: Edit shape")

	// A material: Surface > Material. A picture from a file: Edit flat, on a copy.
	at := h.at
	app.look_edit(&s, &h, {what = .Material, material = m, group = -1})
	testing.expect(t, !app.edit.on && app.surface_part == .Material && h.at == at, "a material opens")
	app.look_edit(&s, &h, {what = .Picture, material = m, group = -1, key = s.materials[m].pattern.picture})
	name := scene.picture_name(s.materials[m].pattern.picture)
	testing.expect(t, app.flat_shown() && texture.texture_is_painted(name) && h.at == at + 1, "a picture opens in Edit flat, as a copy")
	scene.undo(&s, &h)
	testing.expect(t, same_path(scene.picture_name(s.materials[m].pattern.picture), file), "undo puts the file's back")
}

@(test)
things_tree_is_remembered :: proc(t: ^testing.T) {
	tree_begin()
	defer tree_end()
	path := test_temp_path(t, "tree-settings.txt")
	defer os.remove(path)
	app.folds_settings_path = path
	defer app.folds_settings_path = ""
	app.shelf_tree = false
	app.set_shelf_tree(true)
	settings, ok := sound.read_settings(path)
	testing.expect(t, ok && settings.things_tree, "on is written")
	app.set_shelf_tree(false)
	settings, ok = sound.read_settings(path)
	testing.expect(t, ok && !settings.things_tree, "and off")
}
