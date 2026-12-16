// SPDX-License-Identifier: GPL-2.0-or-later
// The Look tab: the selected object's material.
package main

import "src:scene"
import "src:ui"

look_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: PANEL_X
	W :: PANEL_W - 2 * X
	// Shapes can share a material: changing it changes all of them.
	m := s.materials[n.material]
	glow := max(m.emission.x, m.emission.y, m.emission.z) / max(m.color.x, m.color.y, m.color.z, 0.001)
	m.color = ui.color_field(c, 60, X, 138, W, "Colour", m.color)
	y := 138 + ui.COLOR_FIELD_H + 4
	m.roughness = ui.slider(c, 64, X, y, W, 18, "Rough", m.roughness, 0, 1)
	m.metal = ui.slider(c, 65, X, y + 20, W, 18, "Metal", m.metal, 0, 1)
	m.transmission = ui.slider(c, 66, X, y + 40, W, 18, "Glass", m.transmission, 0, 1)
	glow = ui.slider(c, 67, X, y + 60, W, 18, "Glow", glow, 0, 10)
	m.emission = m.color * glow
	if m.transmission > 0 && m.ior < 1 do m.ior = 1.5   // glass needs a bending strength
	if m.pattern.kind != .None do m.pattern.scale = ui.slider(c, 68, X, y + 80, W, 18, "Size", m.pattern.scale, 0.05, 4)
	kind := scene.Pattern_Kind(ui.dropdown(c, 80, X, y + 100, W, 18, {"Plain", "Checker", "Stripes", "Noise", "Terrain", "Zigzag"}, int(m.pattern.kind)))
	if kind != m.pattern.kind {
		m.pattern.kind = kind
		if m.pattern.scale <= 0 do m.pattern.scale = 1
		if m.pattern.color_b == {} do m.pattern.color_b = m.color * 0.3   // a second colour that shows
		if kind == .Terrain && m.pattern.color_c == {} do m.pattern = {kind, {0.42, 0.4, 0.38}, {0.95, 0.95, 0.97}, 1, 2.4, 4.6, 0.22}
	}
	scene.set_material(s, history, n.material, m, dragging = c.pointer.down && !c.pointer.pressed)   // one drag, one undo step
	shared := 0
	for other in s.nodes do if other.material == n.material && !other.hidden do shared += 1
	if shared > 1 && ui.button(c, 86, X, y + 122, W, 18, "Own copy") {
		// The copy stays in the material list after an undo; unused materials cost nothing.
		v := scene.node_values(n)
		v.material = scene.add_material(s, m)
		scene.set_node(s, history, n.id, v, false)
	}
	return selected
}
