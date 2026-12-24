// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:math"
import "core:math/linalg"
import "core:strings"
import "core:testing"
import "src:shapenodes"

uv_point :: proc(s: shapenodes.Shape, f: shapenodes.Face, c: int) -> [3]f64 {
	p := s.points[f.corner[c % f.count]]
	return {p.x, p.y, p.z}
}

// Every primitive: finite, not mirrored seen from outside, and upright on every side that is not flat.
@(test)
shapenodes_shape_uv_is_upright_and_not_mirrored :: proc(t: ^testing.T) {
	Case :: struct { kind: string, params: []TParam }
	for k in ([]Case{
		{"box", {pnum("width", 2), pnum("height", 3), pnum("depth", 4)}},
		{"ball", {pnum("radius", 1.5), pnum("detail", 3)}},
		{"ball", {pnum("radius", 1.5), pnum("detail", 8)}},
		{"tube", {pnum("bottom_radius", 2), pnum("top_radius", 1), pnum("height", 3), pnum("sides", 7)}},
		{"tube", {pnum("bottom_radius", 0.01), pnum("top_radius", 0.01), pnum("height", 3), pnum("sides", 3)}},
		{"tube", {pnum("bottom_radius", 2), pnum("top_radius", 0), pnum("height", 3), pnum("sides", 7)}},
		{"tube", {pnum("bottom_radius", 0), pnum("top_radius", 2), pnum("height", 3), pnum("sides", 7)}},
		{"grid", {pnum("width", 5), pnum("depth", 3), pnum("columns", 4), pnum("rows", 2)}},
	}) {
		s := shape_compute_ok(t, k.kind, k.params)
		defer shapenodes.shape_destroy(&s)
		for f, i in s.faces {
			area := 0.0
			for c in 0 ..< f.count {
				a, b := f.uv[c], f.uv[(c + 1) % f.count]
				testing.expectf(t, finite_f64(a.x) && finite_f64(a.y), "%s face %d: finite", k.kind, i)
				area += (a.x * b.y - b.x * a.y) / 2
				rise := uv_point(s, f, c + 1).y - uv_point(s, f, c).y
				if math.abs(rise) > 1e-9 do testing.expectf(t, (b.y - a.y) * rise > 0, "%s face %d: v grows upwards", k.kind, i)
			}
			testing.expectf(t, area > 0, "%s face %d: writing is mirrored, area %v", k.kind, i, area)
		}
	}
}

// On a box and a grid every edge is as long on the texture as it is in space.
@(test)
shapenodes_shape_uv_scale_is_length :: proc(t: ^testing.T) {
	box := shape_compute_ok(t, "box", []TParam{pnum("width", 2), pnum("height", 3), pnum("depth", 4)})
	defer shapenodes.shape_destroy(&box)
	grid := shape_compute_ok(t, "grid", []TParam{pnum("width", 5), pnum("depth", 3), pnum("columns", 4), pnum("rows", 2)})
	defer shapenodes.shape_destroy(&grid)
	for s in ([]shapenodes.Shape{box, grid}) do for f in s.faces do for c in 0 ..< f.count {
		expect_f64_close(t, linalg.length(f.uv[(c + 1) % f.count] - f.uv[c]), linalg.length(uv_point(s, f, c + 1) - uv_point(s, f, c)), 1e-12, "edge length")
	}
	// The grid's cells join: a point has one coordinate.
	at := make([]shapenodes.UV, len(grid.points))
	defer delete(at)
	for f in grid.faces do for c in 0 ..< f.count do at[f.corner[c]] = f.uv[c]
	for f in grid.faces do for c in 0 ..< f.count do testing.expect_value(t, f.uv[c], at[f.corner[c]])
	text := shapenodes.shape_to_obj(grid)
	defer delete(text)
	testing.expect_value(t, strings.count(text, "\nvt "), len(grid.points))   // equal ones written once
}

// Around a tube or a ball the texture closes: the coordinates at one point differ by whole repeats.
@(test)
shapenodes_shape_uv_seam_closes :: proc(t: ^testing.T) {
	Case :: struct { kind: string, params: []TParam, sides: int, repeats, up: f64 }
	for k in ([]Case{
		// A tube of four sides, each 4 wide: like a box, 16 around.
		{"tube", {pnum("bottom_radius", math.SQRT_TWO * 2), pnum("top_radius", math.SQRT_TWO * 2), pnum("height", 3), pnum("sides", 4)}, 4, 16, 3},
		// By the wider end; its sides lean in by 3 over a height of 4.
		{"tube", {pnum("bottom_radius", math.SQRT_TWO), pnum("top_radius", math.SQRT_TWO * 4), pnum("height", 4), pnum("sides", 4)}, 4, 32, 5},
		{"tube", {pnum("bottom_radius", 0), pnum("top_radius", 0.01), pnum("height", 3), pnum("sides", 5)}, 5, 1, 3},
		{"ball", {pnum("radius", 2), pnum("detail", 64)}, 64 * 64, 13, 2 * math.PI},
	}) {
		s := shape_compute_ok(t, k.kind, k.params)
		defer shapenodes.shape_destroy(&s)
		first := make(map[int]shapenodes.UV)
		defer delete(first)
		lo, hi := shapenodes.UV{1e9, 1e9}, shapenodes.UV{-1e9, -1e9}
		for f in s.faces[:k.sides] do for c in 0 ..< f.count {
			uv := f.uv[c]
			lo, hi = linalg.min(lo, uv), linalg.max(hi, uv)
			p := uv_point(s, f, c)
			if math.abs(p.x) + math.abs(p.z) < 1e-9 do continue   // a tip or a pole
			old := first[f.corner[c]] or_else uv
			first[f.corner[c]] = old
			testing.expectf(t, uv.y == old.y && math.abs((uv.x - old.x) - math.round(uv.x - old.x)) < 1e-9, "%s: %v and %v at one point", k.kind, uv, old)
		}
		testing.expectf(t, lo.x == 0 && hi.x == k.repeats, "%s: %v to %v around, want %v", k.kind, lo.x, hi.x, k.repeats)
		testing.expectf(t, lo.y == 0 && math.abs(hi.y - k.up) < 0.01, "%s: %v to %v up, want %v", k.kind, lo.y, hi.y, k.up)
	}
}
