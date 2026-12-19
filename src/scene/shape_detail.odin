// SPDX-License-Identifier: GPL-2.0-or-later
// Per-node tessellation detail for the round primitives and a triangle-budget fitter.
package scene

import "core:math"

SHAPE_DETAIL_DEFAULT_SEGMENTS :: 24
SHAPE_DETAIL_MIN_SEGMENTS :: 3
SHAPE_DETAIL_MAX_SEGMENTS :: 512

// Round shapes only. 0 means SHAPE_DETAIL_DEFAULT_SEGMENTS, as in old scenes.
Shape_Detail :: struct {
	segments: int,
}

shape_detail_applies :: proc(shape: Shape) -> bool {
	switch _ in shape {
	case Sphere, Cylinder, Cone, Torus: return true
	case Box, Plane, Heightfield, Mesh_Ref:
	}
	return false
}

shape_detail_segments :: proc(detail: Shape_Detail) -> int {
	s := detail.segments
	if s == 0 do return SHAPE_DETAIL_DEFAULT_SEGMENTS
	return clamp(s, SHAPE_DETAIL_MIN_SEGMENTS, SHAPE_DETAIL_MAX_SEGMENTS)
}

// The actual loop counts for a round shape at `segments` (also clamped and defaulted).
shape_detail_counts :: proc(shape: Shape, segments: int) -> (segments_used, rings_used: int) {
	s := shape_detail_segments(Shape_Detail{segments = segments})
	switch _ in shape {
	case Sphere:
		return s, max(2, int(math.round(f32(s) * 2.0 / 3.0)))
	case Torus:
		return s, max(3, int(math.round(f32(s) * 0.5)))
	case Cylinder, Cone:
		return s, 0
	case Box, Plane, Heightfield, Mesh_Ref:
	}
	return s, 0
}

// Triangles one shape draws with `detail`. Mesh_Ref needs a scene lookup, so node_shape_triangles
// resolves it; here it contributes no standalone count.
shape_triangle_count_detail :: proc(shape: Shape, detail: Shape_Detail) -> int {
	segments := shape_detail_segments(detail)
	switch sh in shape {
	case Sphere:
		s, r := shape_detail_counts(shape, segments)
		return 2 * s * (r - 1)   // pole rows are triangle fans, not full quad rows
	case Cylinder:
		s, _ := shape_detail_counts(shape, segments)
		return 4 * s - 4   // side quads plus two (sides - 2) n-gon caps
	case Cone:
		s, _ := shape_detail_counts(shape, segments)
		return 2 * s - 2   // side triangles plus one (sides - 2) base n-gon
	case Torus:
		s, r := shape_detail_counts(shape, segments)
		return s * r * 2
	case Box:
		return 6 * 2
	case Plane:
		return 2
	case Heightfield:
		if sh.res[0] < 2 || sh.res[1] < 2 do return 0
		nx, nz := polycount_heightfield_cells(sh, polycount_heightfield_stride(sh))
		return nx * nz * 2
	case Mesh_Ref:
		return 0
	}
	return 0
}

// Fit a round shape's segments to a triangle budget: the largest triangle count at or under
// `budget`, ties going to the smaller segment count. Below the minimum, use the minimum.
target_shape_segments :: proc(shape: Shape, budget: int) -> (segments: int, triangles: int) {
	if !shape_detail_applies(shape) {
		return SHAPE_DETAIL_DEFAULT_SEGMENTS, shape_triangle_count_detail(shape, Shape_Detail{segments = SHAPE_DETAIL_DEFAULT_SEGMENTS})
	}
	best_segments := SHAPE_DETAIL_MIN_SEGMENTS
	best_triangles := shape_triangle_count_detail(shape, Shape_Detail{segments = SHAPE_DETAIL_MIN_SEGMENTS})
	if best_triangles > budget do return best_segments, best_triangles
	for s in (SHAPE_DETAIL_MIN_SEGMENTS + 1) ..= SHAPE_DETAIL_MAX_SEGMENTS {
		tri := shape_triangle_count_detail(shape, Shape_Detail{segments = s})
		if tri <= budget && tri > best_triangles {
			best_segments = s
			best_triangles = tri
		}
	}
	return best_segments, best_triangles
}

// Change a round shape's tessellation detail as one undo step. Non-shapes and fixed shapes are
// left alone, and an unchanged effective detail is a no-op that succeeds.
set_shape_segments :: proc(s: ^Scene, h: ^History, id: Node_ID, segments: int) -> bool {
	n := find_node(s, id)
	if n == nil do return false
	if shape, ok := n.kind.(Shape); !ok || !shape_detail_applies(shape) do return true
	want := shape_detail_segments(Shape_Detail{segments = segments})
	if shape_detail_segments(n.detail) == want do return true
	v := node_values(n)
	v.detail = Shape_Detail{segments = want}
	return set_node(s, h, id, v)
}
