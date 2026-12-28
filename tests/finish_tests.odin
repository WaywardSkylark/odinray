// SPDX-License-Identifier: GPL-2.0-or-later
// Painted finish: strokes, undo, the scene file, both renderers, the panel and Boxer's export.
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake3"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:meshio"
import "src:texture"
import "src:trace"
import "src:ui"

// A square sign of 2 by 2 facing +z with a grey 64 by 64 picture, or none.
@(private = "file")
sign :: proc(s: ^scene.Scene, picture := true) -> scene.Node_ID {
	s^ = scene.default_scene()
	for &n in s.nodes do n.hidden = true
	m: scene.Mesh
	append(&m.groups, strings.clone("plain"))
	append(&m.positions, scene.Vec3{-1, -1, 0}, scene.Vec3{1, -1, 0}, scene.Vec3{1, 1, 0}, scene.Vec3{-1, 1, 0})
	scene.mesh_add_face(&m, {0, 1, 2, 3}, [][2]f32{{0, 1}, {1, 1}, {1, 0}, {0, 0}})
	if picture {
		grey := make([]u8, 64 * 64 * 4)
		slice.fill(grey, 128)
		for i := 3; i < len(grey); i += 4 do grey[i] = 255
		texture.texture_register_painted("finish-sign.png", 64, 64, grey)
		append(&m.group_images, strings.clone("finish-sign.png"))
	}
	look := scene.add_material(s, {color = {0.8, 0.8, 0.8}, roughness = 0.6})
	return scene.add_node(s, "Sign", scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(s, m)}), {}, look)
}

@(private = "file")
mesh_of :: proc(s: ^scene.Scene, id: scene.Node_ID) -> (mesh: scene.Mesh_ID, m: ^scene.Mesh) {
	ref, _ := scene.mesh_of(scene.find_node(s, id))
	return ref, scene.find_mesh(s, ref)
}

// One stroke of the Finish brush, as the window makes it.
@(private = "file")
stroke :: proc(t: ^testing.T, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID, at: [2]f32, radius: f32) -> bool {
	mesh, _ := mesh_of(s, id)
	a, why := app.paint_press(s, h, scene.find_node(s, id), mesh, 0)
	if !testing.expect(t, a.on, why) do return false
	app.paint_dab(a, at, radius)
	app.paint_release(s, h, a)
	return true
}

@(private = "file")
Brush :: struct { kind: app.Paint_Kind, colour: bool, on: bit_set[scene.Finish], values: [scene.Finish]f32, soft: f32, pick: scene.Vec3, part: app.Surface_Part }

@(private = "file")
brush_now :: proc() -> Brush {
	return {app.paint_kind, app.finish_colour, app.finish_on, app.finish_values, app.paint_softness, app.paint_color, app.surface_part}
}

@(private = "file")
brush_set :: proc(b: Brush) {
	app.paint_kind, app.finish_colour, app.finish_on, app.finish_values, app.paint_softness, app.paint_color, app.surface_part =
		b.kind, b.colour, b.on, b.values, b.soft, b.pick, b.part
}

@(private = "file")
lock :: proc() {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	sync.mutex_lock(&PANEL_TEST_LOCK)
	texture.texture_cache_clear()
}

@(private = "file")
unlock :: proc() {
	texture.texture_cache_clear()
	sync.mutex_unlock(&PANEL_TEST_LOCK)
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}

@(private = "file")
texel :: proc(tex: ^texture.Texture, x, y: int) -> [4]u8 {
	i := (y * tex.width + x) * 4
	return {tex.pixels[i], tex.pixels[i + 1], tex.pixels[i + 2], tex.pixels[i + 3]}
}

@(test)
one_stroke_paints_colour_and_finish_as_one_step :: proc(t: ^testing.T) {
	lock()
	defer unlock()
	was := brush_now()
	defer brush_set(was)
	s: scene.Scene
	h: scene.History
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	id := sign(&s)
	brush_set({kind = .Finish, colour = true, on = {.Rough, .Metal}, values = {.Shade = 0, .Rough = 0.2, .Metal = 1, .Glow = 1}, pick = {1, 0, 0}})
	if !stroke(t, &s, &h, id, {0.25, 0.25}, 0.1) do return

	_, m := mesh_of(&s, id)
	colours, mask := texture.texture_lookup(m.group_images[0]), texture.load_mesh_mask(m, 0)
	if !testing.expect(t, mask != nil && mask.width == 64, "the finish is as big as a small picture") do return
	testing.expect_value(t, texel(mask, 16, 16), [4]u8{255, 51, 255, 0})   // plain numbers: 0.2 is 51, not through the sRGB curve
	testing.expect_value(t, texel(mask, 48, 48), [4]u8{255, 153, 0, 0})    // elsewhere as the look has it
	testing.expect_value(t, texel(colours, 16, 16), [4]u8{255, 0, 0, 255})
	testing.expect_value(t, texel(colours, 48, 48), [4]u8{128, 128, 128, 255})

	testing.expect(t, scene.undo(&s, &h), "a step to undo")
	_, m = mesh_of(&s, id)
	testing.expect(t, h.at == 0 && !scene.mesh_has_finish(m^), "one undo takes the colour and the finish away")
	testing.expect_value(t, texel(texture.texture_lookup(m.group_images[0]), 16, 16), [4]u8{128, 128, 128, 255})
	testing.expect(t, scene.redo(&s, &h), "and redo")
	_, m = mesh_of(&s, id)
	mask = texture.load_mesh_mask(m, 0)
	testing.expect(t, mask != nil && texel(mask, 16, 16) == {255, 51, 255, 0}, "brings both back")

	mesh, _ := mesh_of(&s, id)
	testing.expect(t, scene.finish_remove_step(&s, &h, mesh), "Remove finish")
	_, m = mesh_of(&s, id)
	testing.expect(t, !scene.mesh_has_finish(m^), "takes it away")
	scene.undo(&s, &h)
	_, m = mesh_of(&s, id)
	testing.expect(t, scene.mesh_has_finish(m^), "and one undo brings it back")

	app.finish_colour, app.finish_on = false, {}
	a, why := app.paint_press(&s, &h, scene.find_node(&s, id), mesh, 0)
	testing.expect(t, !a.on && why != "", "with nothing ticked the brush says so")
}

// Glow is alpha, and mostly 0: what is under it has to come through the scene's PNG and the export's TGA.
@(test)
a_finish_goes_through_the_scene_file_and_the_export :: proc(t: ^testing.T) {
	lock()
	defer unlock()
	was := brush_now()
	defer brush_set(was)
	s: scene.Scene
	h: scene.History
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	id := sign(&s)
	dir := test_temp_path(t)
	path := fmt.tprintf("%s/room.odinray", dir)
	files :: proc(t: ^testing.T, s: ^scene.Scene, id: scene.Node_ID, game: quake3.Game) -> [dynamic]quake3.Zip_Entry {
		n := scene.find_node(s, id)
		_, m := mesh_of(s, id)
		s.level.game = app.GAME_BOXER if game == .Boxer else 2
		looks := app.export_looks(s, n, m)
		out, ok, why := quake3.build_model(quake3.model_to_export(m^, looks, 1, game), looks, "models/sign", true, game, false)
		testing.expect(t, ok, why)
		return out
	}
	same :: proc(a, b: []quake3.Zip_Entry) -> bool {
		if len(a) != len(b) do return false
		for e, i in a do if e.name != b[i].name || !slice.equal(e.data, b[i].data) do return false
		return true
	}
	plain := files(t, &s, id, .Quake3)
	defer quake3.player_entries_free(&plain)
	before := files(t, &s, id, .Boxer)
	defer quake3.player_entries_free(&before)
	for e in before do testing.expect(t, !strings.contains(e.name, "mask") && !strings.contains(string(e.data), "_mask"), "no mask without a finish")
	text := scenefile.write(&s)
	testing.expect(t, !strings.contains(text, "mask"), "nor in the scene")
	delete(text)

	brush_set({kind = .Finish, on = {.Shade, .Rough, .Metal, .Glow}, values = {.Shade = 0.4, .Rough = 0.2, .Metal = 0.6, .Glow = 1}})
	if !stroke(t, &s, &h, id, {0.25, 0.25}, 0.1) do return
	app.finish_on, app.finish_values[.Rough] = {.Rough}, 0.8
	if !stroke(t, &s, &h, id, {0.75, 0.75}, 0.1) do return
	_, m := mesh_of(&s, id)
	want := slice.clone(texture.load_mesh_mask(m, 0).pixels, context.temp_allocator)

	testing.expect(t, meshio.save_scene_meshes(&s, path) && scenefile.save(path, &s), "the scene is saved")
	texture.texture_cache_clear()
	again: scene.Scene
	defer scene.destroy(&again)
	ok, said := scenefile.load(path, &again)
	defer delete(said)
	if !testing.expect(t, ok, said) do return
	other: scene.Node_ID
	for n in again.nodes do if n.name == "Sign" do other = n.id
	_, m = mesh_of(&again, other)
	mask := texture.load_mesh_mask(m, 0)
	if !testing.expect(t, mask != nil, "with its finish") do return
	testing.expect(t, slice.equal(mask.pixels, want), "every byte of it, also where nothing glows")

	boxer := files(t, &again, other, .Boxer)
	defer quake3.player_entries_free(&boxer)
	found, named := false, false
	for e in boxer {
		if e.name == "models/sign_mask.tga" {
			found = true
			tga := fmt.tprintf("%s/mask.tga", dir)
			testing.expect(t, os.write_entire_file(tga, e.data) == nil)
			tex, tok, _ := texture.texture_load(tga)
			testing.expect(t, tok && slice.equal(tex.pixels, want), "the export's mask holds the same bytes")
		}
		named |= strings.contains(string(e.data), "q3map_material paint 0.6 models/sign_mask.tga\n")
	}
	testing.expect(t, found && named, "Boxer's shader names it after the roughness")
	quake := files(t, &again, other, .Quake3)
	defer quake3.player_entries_free(&quake)
	testing.expect(t, same(quake[:], plain[:]), "Quake III's files are what they were without it")
}

@(test)
the_view_and_the_raytracer_show_a_finish :: proc(t: ^testing.T) {
	lock()
	defer unlock()
	was := brush_now()
	defer brush_set(was)
	s: scene.Scene
	h: scene.History
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	id := sign(&s)
	s.camera = {target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.8}
	W, H :: 80, 80
	view :: proc(s: ^scene.Scene) -> []u32 {
		v := raster.target_make(W, H)
		defer raster.target_destroy(&v)
		raster.draw(&v, s)
		return slice.clone(v.color[:], context.temp_allocator)
	}
	light :: proc(p: u32) -> int { return int(p >> 16 & 255) + int(p >> 8 & 255) + int(p & 255) }
	on_sign :: proc(x, y: int) -> int { return y * W + x }
	// Where the sign's top left and bottom right quarters are, whichever side the eye is on.
	at :: proc(t: ^testing.T, s: ^scene.Scene, id: scene.Node_ID, uv: [2]f32) -> int {
		n := scene.find_node(s, id)
		best, near := 0, f32(9)
		for y in 0 ..< H do for x in 0 ..< W do if got, _, hit := raster.pick_mesh_uv(s, n, x, y, W, H); hit {
			if d := abs(got.x - uv.x) + abs(got.y - uv.y); d < near do best, near = on_sign(x, y), d
		}
		testing.expect(t, near < 0.1, "the sign is in the view")
		return best
	}
	a, b := at(t, &s, id, {0.25, 0.25}), at(t, &s, id, {0.75, 0.75})
	bare := view(&s)

	brush_set({kind = .Finish, on = {.Glow}, values = {.Shade = 0, .Rough = 0.2, .Metal = 1, .Glow = 1}})
	if !stroke(t, &s, &h, id, {0.25, 0.25}, 0.15) do return
	glowing := view(&s)
	testing.expectf(t, light(glowing[a]) > light(bare[a]) + 60, "a painted glow is brighter: %06x to %06x", bare[a], glowing[a])
	for k in ([3]uint{0, 8, 16}) {
		x, y := int(bare[b] >> k & 255), int(glowing[b] >> k & 255)
		testing.expectf(t, abs(x - y) <= 2, "elsewhere a new finish changes nothing: %06x and %06x", bare[b], glowing[b])
	}
	app.finish_on = {.Shade}
	if !stroke(t, &s, &h, id, {0.75, 0.75}, 0.15) do return
	shaded := view(&s)
	testing.expectf(t, light(shaded[b]) < light(bare[b]) - 60, "a painted corner is darker: %06x to %06x", bare[b], shaded[b])

	// The raytracer's picture of the same view.
	traced :: proc(s: ^scene.Scene) -> []u32 {
		r := trace.make_renderer(W, H, false, true, 16)
		defer trace.destroy(&r)
		for !trace.done(&r) do trace.step(&r, s)
		out := make([]u32, W * H, context.temp_allocator)
		trace.resolve(&r, out)
		return out
	}
	painted := traced(&s)
	for scene.undo(&s, &h) {}
	clean := traced(&s)
	testing.expectf(t, light(painted[a]) > light(clean[a]) + 40, "the raytracer sees the glow: %06x to %06x", clean[a], painted[a])
	testing.expectf(t, light(painted[b]) < light(clean[b]) - 40, "and the shade: %06x to %06x", clean[b], painted[b])
}

@(test)
the_finish_panel_ticks_values_and_removes :: proc(t: ^testing.T) {
	lock()
	defer unlock()
	was := brush_now()
	defer brush_set(was)
	@(static) s: scene.Scene
	@(static) h: scene.History
	@(static) id: scene.Node_ID
	s, h = {}, {}
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	id = sign(&s)
	brush_set({kind = .Finish, colour = true, on = {.Rough}, values = {.Shade = 1, .Rough = 0.5, .Metal = 1, .Glow = 1}, part = .Paint})
	fb := make([]u32, 640 * 360)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 640, h = 360, pointer = {x = -1, y = -1}}
	draw :: proc(c: ^ui.Context) { app.surface_tab(c, &s, &h, id, scene.find_node(&s, id)) }
	press :: proc(c: ^ui.Context, x, y: int) {
		c.pointer = {x = x, y = y, down = true, pressed = true}
		draw(c)
		c.pointer = {x = x, y = y, released = true}
		draw(c)
	}
	draw(&c)
	testing.expectf(t, c.labels_cut == 0, "%q is cut", c.label_cut)
	x := panellayout.content_x(c.w) + 8
	row := ui.COLOR_FIELD_H / 5
	press(&c, x, panellayout.PAINT_COLOR_Y + 2 * row + 5)
	testing.expectf(t, app.finish_on == {.Rough, .Metal}, "a click ticks Metal: %v", app.finish_on)
	press(&c, x, panellayout.PAINT_COLOR_Y + 5)
	testing.expect(t, !app.finish_colour, "and takes Colour's tick away")
	if !stroke(t, &s, &h, id, {0.5, 0.5}, 0.2) do return
	testing.expect(t, app.has_finish(&s, scene.find_node(&s, id)), "painted")
	press(&c, x + 30, panellayout.PAINT_CARD_Y + panellayout.PAINT_CARD_H - panellayout.PAINT_FIX_H)
	testing.expect(t, !app.has_finish(&s, scene.find_node(&s, id)), "Remove finish removes it")
}
