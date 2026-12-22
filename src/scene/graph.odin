// SPDX-License-Identifier: GPL-2.0-or-later
// Material graphs: a material's colour, metal, roughness, bumps and glow worked out from a few
// nodes. What no node feeds comes from the material's own settings, so a material without a graph
// is as it always was. The graph is kept inside the material, a plain value like the rest of it.
package scene

import "core:math"

GRAPH_MAX :: 16

// Picture and Pattern keep their settings in `pattern`; Colour and Number in the first input.
Graph_Kind :: enum u8 { Colour, Number, Picture, Pattern, Mix, Multiply, Add }

// Mix takes inputs 0 and 1 by the amount in 2; Multiply and Add take 0 and 1; Pattern lies on 0.
Graph_Input :: struct {
	node:  u8,     // the node it takes from, counted from 1; 0 takes `value`
	value: Vec3,   // a number is the same in all three
}

Graph_Node :: struct {
	kind:    Graph_Kind,
	inputs:  [3]Graph_Input,
	pattern: Pattern,
	at:      [2]f32,   // where the node stands in the node view
}

Graph_Out :: enum u8 { Colour, Metal, Roughness, Bumps, Glow }

// A node takes only from nodes before it, so a graph has no loops and one pass works it out.
Graph :: struct {
	nodes: [GRAPH_MAX]Graph_Node,
	count: int,
	out:   [Graph_Out]u8,   // the node that feeds each, counted from 1; 0 leaves the material's setting
}

// A material at one point of a surface.
Surface :: struct {
	color, glow:      Vec3,
	metal, roughness: f32,
	bumps:            Vec3,   // the way the surface leans, across and up its picture and out; 0 for not at all
}

graph_inputs :: proc(kind: Graph_Kind) -> int {
	switch kind {
	case .Colour, .Number, .Pattern: return 1
	case .Picture:                   return 0
	case .Mix:                       return 3
	case .Multiply, .Add:            return 2
	}
	return 0
}

// Whether every link goes to a node before the one that takes it.
graph_sound :: proc(g: ^Graph) -> bool {
	if g.count < 0 || g.count > GRAPH_MAX do return false
	for &n, i in g.nodes[:g.count] do for input in n.inputs do if int(input.node) > i do return false
	for from in g.out do if int(from) > g.count do return false
	return true
}

// A colour as a number: how bright it is. A grey keeps its value.
brightness :: proc(c: Vec3) -> f32 {
	if c.x == c.y && c.y == c.z do return c.x
	return 0.2126 * c.x + 0.7152 * c.y + 0.0722 * c.z
}

// A material at a shape-local point with a world-space normal, as pattern_color takes them. `over`
// is the size of the terrain it lies on, 0 for other shapes (see terrain_pattern).
material_surface :: proc(m: ^Material, local, normal: Vec3, over := f32(0)) -> Surface {
	laid :: proc(p: Pattern, over: f32) -> Pattern {
		return terrain_pattern(p, {size = {over, 0, over}}) if over > 0 else p
	}
	g := &m.graph
	out := Surface{glow = m.emission, metal = m.metal, roughness = m.roughness}
	values: [GRAPH_MAX]Vec3
	for &n, i in g.nodes[:g.count] {
		v: [3]Vec3
		for input, k in n.inputs do v[k] = values[input.node - 1] if input.node > 0 else input.value
		switch n.kind {
		case .Colour, .Number: values[i] = v[0]
		case .Picture:         values[i] = pattern_color({1, 1, 1}, laid(n.pattern, over), local, normal)
		case .Pattern:         values[i] = pattern_color(v[0], laid(n.pattern, over), local, normal)
		case .Mix:             values[i] = v[0] + (v[1] - v[0]) * clamp(brightness(v[2]), 0, 1)
		case .Multiply:        values[i] = v[0] * v[1]
		case .Add:             values[i] = v[0] + v[1]
		}
	}
	if from := g.out[.Colour]; from > 0 do out.color = values[from - 1]
	else do out.color = pattern_color(m.color, laid(m.pattern, over), local, normal)
	if from := g.out[.Metal]; from > 0 do out.metal = clamp(brightness(values[from - 1]), 0, 1)
	if from := g.out[.Roughness]; from > 0 do out.roughness = clamp(brightness(values[from - 1]), 0, 1)
	if from := g.out[.Glow]; from > 0 do out.glow = values[from - 1]
	if from := g.out[.Bumps]; from > 0 {
		// A normal picture holds plain numbers, but pictures are read as colours: undo that.
		for k in 0 ..< 3 {
			c := clamp(values[from - 1][k], 0, 1)
			out.bumps[k] = 2 * (12.92 * c if c <= 0.0031308 else 1.055 * math.pow(c, 1 / 2.4) - 0.055) - 1
		}
	}
	return out
}

// The two ways a picture runs over a surface, across and up, in the shape's own space, for the way
// the surface faces: the axes picture_uv lays it along.
picture_axes :: proc(normal: Vec3) -> (across, up: Vec3) {
	a := Vec3{abs(normal.x), abs(normal.y), abs(normal.z)}
	if a.y >= a.x && a.y >= a.z do return {1, 0, 0}, {0, 0, -1}
	if a.x >= a.z do return {0, 0, 1}, {0, 1, 0}
	return {1, 0, 0}, {0, 1, 0}
}

// Every picture a material uses, to read or change (temp memory).
material_pictures :: proc(m: ^Material) -> []^Pattern {
	list := make([dynamic]^Pattern, 0, 4, context.temp_allocator)
	if m.pattern.kind == .Picture do append(&list, &m.pattern)
	for &n in m.graph.nodes[:m.graph.count] do if n.kind == .Picture do append(&list, &n.pattern)
	return list[:]
}
