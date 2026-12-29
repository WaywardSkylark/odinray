// SPDX-License-Identifier: GPL-2.0-or-later
// Surface's Material part: the selected object's material.
package main

import "core:fmt"
import "core:path/filepath"
import "core:slice"
import "core:strings"
import "src:games"
import "src:maths"
import "src:scene"
import "src:texture"
import "src:ui"
import "src:panellayout"

look_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	CY :: panellayout.SURFACE_Y
	// Shapes can share a material: changing it changes all of them.
	m := s.materials[n.material]
	// A ready-made material in one pick, on the colour field's top row beside its swatch; the
	// controls below fine-tune it.
	if pick := ui.dropdown(c, 87, X, CY, W - 44, 14, MATERIAL_PRESET_NAMES[:], 0); pick > 0 {
		m = MATERIAL_PRESETS[pick - 1]
	}
	ui.tooltip(c, X, CY, W - 44, 14, "Start from a ready-made material")
	glow := max(m.emission.x, m.emission.y, m.emission.z) / max(m.color.x, m.color.y, m.color.z, 0.001)
	m.color = ui.color_field(c, 60, X, CY, W, "", m.color)
	y := CY + ui.COLOR_FIELD_H + 4
	finished := has_finish(s, n)
	FINISH_RULES :: "Does nothing where a finish is painted on: see Paint, Finish"
	m.roughness = ui.slider(c, 64, X, y, W, 18, "Matte", m.roughness, 0, 1)
	ui.tooltip(c, X, y, W, 18, "0 is polished and shiny, 1 is dull" if !finished else FINISH_RULES)
	m.metal = ui.slider(c, 65, X, y + 20, W, 18, "Metal", m.metal, 0, 1)
	if finished do ui.tooltip(c, X, y + 20, W, 18, FINISH_RULES)
	m.transmission = ui.slider(c, 66, X, y + 40, W, 18, "Clear", m.transmission, 0, 1)
	ui.tooltip(c, X, y + 40, W, 18, "How see-through it is, like glass")
	glow = ui.slider(c, 67, X, y + 60, W, 18, "Glow", glow, 0, 10)
	ui.tooltip(c, X, y + 60, W, 18, "Makes it give off light")
	m.emission = m.color * glow
	if m.transmission > 0 && m.ior < 1 do m.ior = 1.5   // glass needs a bending strength
	// The pattern, then its Size under it. The slider is drawn first so the dropdown's list
	// opens over it. A picture is in the Picture part, with its own Size: a button goes there.
	if m.pattern.kind == .Picture {
		if ui.button(c, 327, X, y + 80, W, 18, "Pattern: a picture...") do textures_show(.Picture)
		ui.tooltip(c, X, y + 80, W, 18, "It has a picture on it: change it, or take it off, in the Picture part")
	} else {
		if m.pattern.kind != .None do m.pattern.scale = ui.slider(c, 68, X, y + 100, W, 18, "Size", m.pattern.scale, 0.05, 4)
		kind := scene.Pattern_Kind(ui.dropdown(c, 80, X, y + 80, W, 18, {"Plain", "Checker", "Stripes", "Noise", "Terrain", "Zigzag"}, int(m.pattern.kind)))
		ui.tooltip(c, X, y + 80, W, 18, "A pattern on top of the colour; Size under it scales it")
		look_set_pattern(&m, kind)
	}
	scene.set_material(s, history, n.material, m, dragging = c.pointer.down && !c.pointer.pressed || ui.color_picking(c))   // one drag or picker, one undo step
	shared := 0
	for &other in s.nodes do if !other.hidden && scene.node_wears(s, &other, n.material) do shared += 1
	if shared > 1 && ui.button(c, 86, X, y + 122, W, 18, "Own copy") {
		from := history.at
		thing := scene.find_node(s, n.id)
		v := scene.node_values(thing)
		own := scene.add_material_step(s, history, m)
		if thing.material == n.material {
			v.material = own
			scene.set_node(s, history, n.id, v, false)
		} else {   // only some of its faces wear it
			scene.look_swap_step(s, history, thing, n.material, own)
			shelf_look.material = own
		}
		scene.one_action(history, from)
	}
	return selected
}

// Change the material's pattern to `kind`, with a second colour that shows.
look_set_pattern :: proc(m: ^scene.Material, kind: scene.Pattern_Kind) {
	if kind != m.pattern.kind {
		m.pattern.kind = kind
		if m.pattern.scale <= 0 do m.pattern.scale = 1
		if m.pattern.color_b == {} do m.pattern.color_b = m.color * 0.3   // a second colour that shows
		if kind == .Terrain && m.pattern.color_c == {} do m.pattern = {kind, {0.42, 0.4, 0.38}, {0.95, 0.95, 0.97}, 1, 2.4, 4.6, 0.22, 0, false}
	}
}

// Put the picture in file `path` on the node's material, in place of its pattern (one undo step).
look_set_picture :: proc(s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, path: string) -> (ok: bool, message: string) {
	if int(n.material) < 0 || int(n.material) >= len(s.materials) do return false, "it has no material"
	picture: u32
	picture, ok, message = look_picture_id(path)
	if !ok do return
	scene.set_material(s, history, n.material, look_with_picture(s.materials[n.material], picture), false)
	return true, ""
}

// Put a picture on this thing alone: when others have its material too, it gets a material of its
// own, or one there is already that is just what it would become (one undo step).
look_drop_picture :: proc(s: ^scene.Scene, history: ^scene.History, id: scene.Node_ID, path: string) -> (ok: bool, message: string) {
	n := scene.find_node(s, id)
	shared := false
	for &other in s.nodes do if other.id != id && takes_look(&other) && scene.node_wears(s, &other, n.material) do shared = true
	if !shared do return look_set_picture(s, history, n, path)
	picture: u32
	picture, ok, message = look_picture_id(path)
	if !ok do return
	m := look_with_picture(s.materials[n.material], picture)
	from := history.at
	v := scene.node_values(n)
	found := false
	for other, i in s.materials do if !found && other == m do v.material, found = scene.Material_ID(i), true
	if !found do v.material = scene.add_material_step(s, history, m)
	scene.set_node(s, history, id, v, false)
	scene.one_action(history, from)
	return true, ""
}

@(private = "file")
look_with_picture :: proc(m: scene.Material, picture: u32) -> scene.Material {
	m := m
	m.pattern = {kind = .Picture, scale = m.pattern.scale if m.pattern.scale > 0 else 1, picture = picture}
	return m
}

// The number of the picture in file `path` (or painted here, or in a model's or game's file), when it can be read.
look_picture_id :: proc(path: string) -> (id: u32, ok: bool, message: string) {
	if _, lok, lmsg := texture.texture_load(path); !lok do return 0, false, lmsg
	full, err := filepath.abs(path, context.temp_allocator)
	if err != nil || games.is_ref(path) || texture.is_game_picture(path) || strings.has_prefix(path, "data:") || texture.texture_is_painted(path) do full = path
	return scene.picture_intern(full), true, ""
}

// Edit flat on a material's picture. One from a file is copied first, so the file is never touched
// (one undo step puts it back).
look_edit_flat :: proc(s: ^scene.Scene, history: ^scene.History, material: scene.Material_ID) -> (ok: bool, message: string) {
	if int(material) >= len(s.materials) || s.materials[material].pattern.kind != .Picture do return false, "it has no picture of its own"
	m := s.materials[material]
	name := scene.picture_name(m.pattern.picture)
	if !texture.texture_is_painted(name) {
		tex, read, why := texture.texture_load(name)
		if !read do return false, why
		copied := look_picture_free_name()
		texture.texture_register_painted(copied, tex.width, tex.height, slice.clone(tex.pixels))
		m.pattern.picture = scene.picture_intern(copied)
		scene.set_material(s, history, material, m)
	}
	return flat_open_material(s, int(material)), ""
}

// A name no painted picture has yet.
look_picture_free_name :: proc() -> string {
	for i := 1; ; i += 1 {
		name := fmt.tprintf("picture-%d.png", i)
		if texture.texture_lookup(name) == nil do return name
	}
}

// A new painted picture in the material's colour, ready to draw on; its number.
look_new_picture :: proc(colour: scene.Vec3) -> u32 {
	name := look_picture_free_name()
	pixels := make([]u8, 64 * 64 * 4)
	for i := 0; i < len(pixels); i += 4 {
		for k in 0 ..< 3 do pixels[i + k] = u8(maths.to_srgb8(colour[k]))
		pixels[i + 3] = 255
	}
	texture.texture_register_painted(name, 64, 64, pixels)
	return scene.picture_intern(name)
}

// Surface > Material's ready-made materials. The first name is the dropdown's resting label.
MATERIAL_PRESET_NAMES := [?]string{"Preset...", "Plastic", "Rubber", "Ceramic", "Chrome", "Steel", "Gold", "Bronze", "Copper", "Glass", "Obsidian", "Car paint", "Lamp"}
MATERIAL_PRESETS := [?]scene.Material{
	{color = {0.8, 0.15, 0.12}, roughness = 0.35, ior = 1.5},             // Plastic: a glossy coat over colour
	{color = {0.08, 0.08, 0.08}, roughness = 0.9},                        // Rubber
	{color = {0.92, 0.91, 0.88}, roughness = 0.15, ior = 1.5},            // Ceramic
	{color = {0.95, 0.95, 0.96}, roughness = 0.02, metal = 1},            // Chrome
	{color = {0.6, 0.61, 0.63}, roughness = 0.3, metal = 1},              // Steel
	{color = {1, 0.77, 0.34}, roughness = 0.15, metal = 1},               // Gold
	{color = {0.8, 0.5, 0.25}, roughness = 0.28, metal = 1},              // Bronze
	{color = {0.95, 0.6, 0.45}, roughness = 0.2, metal = 1},              // Copper
	{color = {0.97, 0.99, 1}, roughness = 0, ior = 1.5, transmission = 1},  // Glass
	{color = {0.015, 0.012, 0.02}, roughness = 0.03, ior = 1.55},         // Obsidian: black under a mirror coat
	{color = {0.1, 0.2, 0.6}, roughness = 0.05, ior = 1.5},               // Car paint
	{color = {1, 0.95, 0.85}, roughness = 1, emission = {6, 5.7, 5.1}},   // Lamp
}
#assert(len(MATERIAL_PRESET_NAMES) == len(MATERIAL_PRESETS) + 1)
