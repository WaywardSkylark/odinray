// SPDX-License-Identifier: GPL-2.0-or-later
// Triangle counting and the scene's polygon budget.
package scene

import "core:fmt"
import "core:strings"

TRIANGLE_BUDGET_OFF :: 0
TRIANGLE_BUDGET_MAX :: 1_000_000_000

Triangle_Counts :: struct {
	total, selected: int,
}

@(private)
polycount_heightfield_stride :: proc(hf: Heightfield) -> int {
	if hf.res[0] < 2 || hf.res[1] < 2 do return 1
	for stride in 1 ..< max(hf.res[0], hf.res[1]) {
		nx := (hf.res[0] - 1 + stride - 1) / stride
		nz := (hf.res[1] - 1 + stride - 1) / stride
		if nx * nz * 2 <= 20000 do return stride
	}
	return max(hf.res[0], hf.res[1])
}

@(private)
polycount_heightfield_cells :: proc(hf: Heightfield, stride: int) -> (nx, nz: int) {
	nx = (hf.res[0] - 1 + stride - 1) / stride
	nz = (hf.res[1] - 1 + stride - 1) / stride
	return
}

@(private)
polycount_shape_triangles :: proc(s: ^Scene, shape: Shape, detail: Shape_Detail) -> int {
	if mr, is_mesh := shape.(Mesh_Ref); is_mesh {
		m := find_mesh(s, mr.mesh)
		if m == nil do return 0
		total := 0
		for f in m.faces {
			n := int(f.count) - 2
			if n > 0 do total += n
		}
		return total
	}
	return shape_triangle_count_detail(shape, detail)
}

@(private)
polycount_parent_hidden :: proc(s: ^Scene, n: ^Node) -> bool {
	p := n.parent
	steps := 0
	for p != 0 && steps <= len(s.nodes) {
		parent := find_node(s, p)
		if parent == nil do return false
		if parent.hidden do return true
		p = parent.parent
		steps += 1
	}
	return false
}

@(private)
polycount_node_visible :: proc(s: ^Scene, n: ^Node) -> bool {
	return n != nil && !n.hidden && !polycount_parent_hidden(s, n)
}

// The triangles a shape node draws with its own detail, or 0 when hidden, a reference or not a shape.
// Both the title bar count and the raster viewport use this, so their numbers always agree.
node_shape_triangles :: proc(s: ^Scene, n: ^Node) -> int {
	if n == nil || n.reference || !polycount_node_visible(s, n) do return 0
	shape, ok := n.kind.(Shape)
	if !ok do return 0
	return polycount_shape_triangles(s, shape, n.detail)
}

@(private)
polycount_is_descendant :: proc(s: ^Scene, n: ^Node, ancestor: Node_ID) -> bool {
	p := n.parent
	steps := 0
	for p != 0 && steps <= len(s.nodes) {
		if p == ancestor do return true
		parent := find_node(s, p)
		if parent == nil do return false
		p = parent.parent
		steps += 1
	}
	return false
}

// The triangles the node draws: its own shape, or for a group or CSG node every visible shape
// below it. Hidden nodes, and anything under a hidden parent, draw nothing; a reference node's
// own geometry is left out, while its children are counted normally.
node_triangle_count :: proc(s: ^Scene, id: Node_ID) -> int {
	root := find_node(s, id)
	if root == nil || !polycount_node_visible(s, root) do return 0
	if shape, ok := root.kind.(Shape); ok {
		if root.reference do return 0
		return polycount_shape_triangles(s, shape, root.detail)
	}
	is_container := false
	#partial switch _ in root.kind {
	case Group, CSG_Op:
		is_container = true
	}
	if !is_container do return 0
	total := 0
	for &n in s.nodes {
		if n.reference || !polycount_node_visible(s, &n) || !polycount_is_descendant(s, &n, id) do continue
		if shape, ok := n.kind.(Shape); ok {
			total += polycount_shape_triangles(s, shape, n.detail)
		}
	}
	return total
}

// The whole visible scene's triangles, and those of `selected` (0 when nothing is selected).
triangle_counts :: proc(s: ^Scene, selected: Node_ID) -> Triangle_Counts {
	out: Triangle_Counts
	for &n in s.nodes {
		if n.reference || !polycount_node_visible(s, &n) do continue
		if shape, ok := n.kind.(Shape); ok {
			out.total += polycount_shape_triangles(s, shape, n.detail)
		}
	}
	out.selected = node_triangle_count(s, selected)
	return out
}

// The warning for a triangle budget, or "" when the budget is off or both counts fit. The caller
// owns the returned string when it is not "".
triangle_budget_warning :: proc(total, selected, budget: int, allocator := context.allocator) -> string {
	if budget <= 0 do return ""
	if total > budget {
		return fmt.aprintf("%d triangles is over the %d triangle budget.", total, budget, allocator = allocator)
	}
	if selected > budget {
		return fmt.aprintf("Selected thing has %d triangles, over the %d triangle budget.", selected, budget, allocator = allocator)
	}
	return ""
}

// Count the scene and warn about its budget. The caller owns the returned string when not "".
triangle_budget_message :: proc(s: ^Scene, selected: Node_ID, allocator := context.allocator) -> string {
	c := triangle_counts(s, selected)
	return triangle_budget_warning(c.total, c.selected, s.triangle_budget, allocator)
}

// Read a budget typed by the user: empty, "off", "Off" or "none" is off (0); otherwise a
// nonnegative decimal integer up to TRIANGLE_BUDGET_MAX.
parse_triangle_budget :: proc(text: string) -> (budget: int, ok: bool) {
	t := strings.trim_space(text)
	if t == "" || t == "off" || t == "Off" || t == "none" {
		return 0, true
	}
	n := 0
	for i in 0 ..< len(t) {
		c := t[i]
		if c < '0' || c > '9' do return 0, false
		d := int(c - '0')
		if n > (TRIANGLE_BUDGET_MAX - d) / 10 do return 0, false
		n = n * 10 + d
	}
	return n, true
}
