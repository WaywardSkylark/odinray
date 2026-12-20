// SPDX-License-Identifier: GPL-2.0-or-later
// The Look tab: the selected object's material.
package main

import "core:fmt"
import "core:path/filepath"
import "src:maths"
import "src:scene"
import "src:texture"
import "src:ui"
import "src:panellayout"

look_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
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
	m.roughness = ui.slider(c, 64, X, y, W, 18, "Matte", m.roughness, 0, 1)
	ui.tooltip(c, X, y, W, 18, "0 is polished and shiny, 1 is dull")
	m.metal = ui.slider(c, 65, X, y + 20, W, 18, "Metal", m.metal, 0, 1)
	m.transmission = ui.slider(c, 66, X, y + 40, W, 18, "Clear", m.transmission, 0, 1)
	ui.tooltip(c, X, y + 40, W, 18, "How see-through it is, like glass")
	glow = ui.slider(c, 67, X, y + 60, W, 18, "Glow", glow, 0, 10)
	ui.tooltip(c, X, y + 60, W, 18, "Makes it give off light")
	m.emission = m.color * glow
	if m.transmission > 0 && m.ior < 1 do m.ior = 1.5   // glass needs a bending strength
	// The pattern, then its Size under it. The slider is drawn first so the dropdown's list
	// opens over it.
	if m.pattern.kind != .None do m.pattern.scale = ui.slider(c, 68, X, y + 100, W, 18, "Size", m.pattern.scale, 0.05, 4)
	kind := scene.Pattern_Kind(ui.dropdown(c, 80, X, y + 80, W, 18, {"Plain", "Checker", "Stripes", "Noise", "Terrain", "Zigzag", "Picture"}, int(m.pattern.kind)))
	ui.tooltip(c, X, y + 80, W, 18, "A pattern on top of the colour; Size under it scales it")
	if kind != m.pattern.kind {
		m.pattern.kind = kind
		if m.pattern.scale <= 0 do m.pattern.scale = 1
		if m.pattern.color_b == {} do m.pattern.color_b = m.color * 0.3   // a second colour that shows
		if kind == .Terrain && m.pattern.color_c == {} do m.pattern = {kind, {0.42, 0.4, 0.38}, {0.95, 0.95, 0.97}, 1, 2.4, 4.6, 0.22, 0}
	}
	// A picture on the material, in place of a pattern: from a file, or drawn here.
	pic_w, draw_w := 62, 44   // room for each label; None takes the rest
	draw_new := false
	if ui.button(c, 320, X, y + 122, pic_w, 18, "Picture...") do request_file_dialog(.Material_Picture, "")
	ui.tooltip(c, X, y + 122, pic_w, 18, "Put a picture from a file on it; Size sets how big it shows")
	if ui.button(c, 321, X + pic_w + 2, y + 122, draw_w, 18, "Draw...") {
		// A picture drawn here already is opened again; anything else gets a new one.
		if m.pattern.kind != .Picture || !texture.texture_is_painted(scene.picture_name(m.pattern.picture)) {
			m.pattern = {kind = .Picture, scale = m.pattern.scale if m.pattern.scale > 0 else 1, picture = look_new_picture(m.color)}
		}
		draw_new = true
	}
	ui.tooltip(c, X + pic_w + 2, y + 122, draw_w, 18, "Draw its picture: a new one, 64 by 64 pixels, or the one drawn here before")
	none_x := X + pic_w + draw_w + 4
	if ui.button(c, 322, none_x, y + 122, X + W - ui.SHADOW - none_x, 18, "None", nil, m.pattern.kind == .Picture) do m.pattern.kind = .None
	ui.tooltip(c, none_x, y + 122, X + W - ui.SHADOW - none_x, 18, "Take the picture off")
	scene.set_material(s, history, n.material, m, dragging = (c.pointer.down && !c.pointer.pressed || ui.color_picking(c)) && !draw_new)   // one drag or picker, one undo step
	if draw_new && flat_open_material(s, int(n.material)) {
		show_tool(panellayout.TAB_PAINT)   // the editor uses the Paint drawer's colour and brush
		paint_kind = .Picture
	}
	shared := 0
	for other in s.nodes do if other.material == n.material && !other.hidden do shared += 1
	if shared > 1 && ui.button(c, 86, X, y + 142, W, 18, "Own copy") {
		// The copy stays in the material list after an undo; unused materials cost nothing.
		v := scene.node_values(n)
		v.material = scene.add_material(s, m)
		scene.set_node(s, history, n.id, v, false)
	}
	return selected
}

// Put the picture in file `path` on the node's material, in place of its pattern (one undo step).
look_set_picture :: proc(s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, path: string) -> (ok: bool, message: string) {
	if int(n.material) < 0 || int(n.material) >= len(s.materials) do return false, "it has no material"
	if _, lok, lmsg := texture.texture_load(path); !lok do return false, lmsg
	full, err := filepath.abs(path, context.temp_allocator)
	if err != nil do full = path
	m := s.materials[n.material]
	m.pattern = {kind = .Picture, scale = m.pattern.scale if m.pattern.scale > 0 else 1, picture = scene.picture_intern(full)}
	scene.set_material(s, history, n.material, m, false)
	return true, ""
}

// A new painted picture in the material's colour, ready to draw on; its number.
look_new_picture :: proc(colour: scene.Vec3) -> u32 {
	name: string
	for i := 1; ; i += 1 {
		name = fmt.tprintf("picture-%d.png", i)
		if texture.texture_lookup(name) == nil do break
	}
	pixels := make([]u8, 64 * 64 * 4)
	for i := 0; i < len(pixels); i += 4 {
		for k in 0 ..< 3 do pixels[i + k] = u8(maths.to_srgb8(colour[k]))
		pixels[i + 3] = 255
	}
	texture.texture_register_painted(name, 64, 64, pixels)
	return scene.picture_intern(name)
}

// The Look tab's ready-made materials. The first name is the dropdown's resting label.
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
