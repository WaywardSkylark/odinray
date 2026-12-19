// SPDX-License-Identifier: GPL-2.0-or-later
// Shared Quake III curved-patch data: quadratic Bezier control grids, evaluation to triangles,
// and patchDef2 text writing. Positions are Quake world units; UVs are raw texture coordinates.
package quake3

import "core:strings"
import "src:games/quake"
import "src:levels"
import "src:scene"

PATCH_TESS_SEGMENTS :: 4
PATCH_MAX_SIZE :: 31

Patch_Point :: struct {
	pos: scene.Vec3,
	uv:  [2]f32,
	luv: [2]f32,   // where its baked light is (an imported BSP's lightmap atlas, in atlas pixels)
}

// row-major control grid: point (row r, column c) is points[r * width + c]. width is the
// u (column) count and height the v (row) count, matching BSP drawverts and patchDef2 lines.
Patch_Grid :: struct {
	width, height: int,
	points:        []Patch_Point,
}

Patch_Tess :: struct {
	positions: []scene.Vec3,
	uvs:       [][2]f32,
	luvs:      [][2]f32,
	triangles: [][3]u32,
}

destroy_patch_grid :: proc(g: ^Patch_Grid) {
	if g.points != nil do delete(g.points)
	g^ = {}
}

destroy_patch_tess :: proc(t: ^Patch_Tess) {
	delete(t.positions)
	delete(t.uvs)
	delete(t.luvs)
	delete(t.triangles)
	t^ = {}
}

patch_valid_dims :: proc(width, height: int) -> bool {
	return width >= 3 && height >= 3 && width <= PATCH_MAX_SIZE && height <= PATCH_MAX_SIZE &&
		(width % 2) == 1 && (height % 2) == 1
}

@(private)
patch_quad_weights :: proc(t: f32) -> (w0, w1, w2: f32) {
	u := 1 - t
	return u * u, 2 * t * u, t * t
}

@(private)
patch_tri_ok :: proc(a, b, c: scene.Vec3) -> bool {
	ab := b - a
	ac := c - a
	n := scene.Vec3{
		ab.y * ac.z - ab.z * ac.y,
		ab.z * ac.x - ab.x * ac.z,
		ab.x * ac.y - ab.y * ac.x,
	}
	return n.x * n.x + n.y * n.y + n.z * n.z > 1e-12
}

// Evaluate the quadratic tensor-product Bezier spans of a control grid into a triangle mesh.
// Each 3x3 control sub-grid is one quadratic Bezier patch; adjacent spans share sample rows and
// columns. Triangle winding is CCW seen from the patch's front (stored-normal) side.
tessellate_patch :: proc(grid: ^Patch_Grid, segments := PATCH_TESS_SEGMENTS) -> (tess: Patch_Tess, ok: bool) {
	if grid == nil || segments < 1 || !patch_valid_dims(grid.width, grid.height) do return
	if len(grid.points) < grid.width * grid.height do return
	width, height := grid.width, grid.height
	spans_u := (width - 1) / 2
	spans_v := (height - 1) / 2
	samples_u := spans_u * segments + 1
	samples_v := spans_v * segments + 1
	positions := make([]scene.Vec3, samples_u * samples_v, context.allocator)
	uvs := make([][2]f32, samples_u * samples_v, context.allocator)
	luvs := make([][2]f32, samples_u * samples_v, context.allocator)
	defer {
		if !ok {
			delete(positions)
			delete(uvs)
			delete(luvs)
		}
	}
	for iv in 0 ..< samples_v {
		sv := 0
		tv := f32(0)
		if iv == samples_v - 1 {
			sv = spans_v - 1
			tv = 1
		} else {
			sv = iv / segments
			tv = f32(iv - sv * segments) / f32(segments)
		}
		bv0, bv1, bv2 := patch_quad_weights(tv)
		bv := [3]f32{bv0, bv1, bv2}
		for iu in 0 ..< samples_u {
			su := 0
			tu := f32(0)
			if iu == samples_u - 1 {
				su = spans_u - 1
				tu = 1
			} else {
				su = iu / segments
				tu = f32(iu - su * segments) / f32(segments)
			}
			bu0, bu1, bu2 := patch_quad_weights(tu)
			bu := [3]f32{bu0, bu1, bu2}
			pos: scene.Vec3
			uv, luv: [2]f32
			for a in 0 ..< 3 {
				r := sv * 2 + a
				for b in 0 ..< 3 {
					c := su * 2 + b
					p := grid.points[r * width + c]
					w := bv[a] * bu[b]
					pos += p.pos * w
					uv += p.uv * w
					luv += p.luv * w
				}
			}
			positions[iv * samples_u + iu] = pos
			uvs[iv * samples_u + iu] = uv
			luvs[iv * samples_u + iu] = luv
		}
	}
	tris: [dynamic][3]u32
	tris.allocator = context.allocator
	for iv in 0 ..< samples_v - 1 {
		for iu in 0 ..< samples_u - 1 {
			a := u32(iv * samples_u + iu)
			b := u32(iv * samples_u + iu + 1)
			c := u32((iv + 1) * samples_u + iu)
			d := u32((iv + 1) * samples_u + iu + 1)
			if patch_tri_ok(positions[a], positions[b], positions[c]) do append(&tris, [3]u32{a, b, c})
			if patch_tri_ok(positions[b], positions[d], positions[c]) do append(&tris, [3]u32{b, d, c})
		}
	}
	tess = Patch_Tess{positions = positions, uvs = uvs, luvs = luvs, triangles = tris[:]}
	return tess, true
}

// Write one patchDef2 worldspawn primitive. Caller supplies the material index (into the
// shader table), the level's asset folder and the surface variant; the texture token is the
// one brushes use.
write_patch_def2 :: proc(b: ^strings.Builder, grid: ^Patch_Grid, material: int, dir: string = levels.ASSET_DIR_DEFAULT, surface: scene.Game_Surface = .Solid) {
	if grid == nil do return
	strings.write_string(b, "{\npatchDef2\n{\n")
	strings.write_string(b, q3_material_surface_map_name(dir, material, surface))
	strings.write_string(b, "\n( ")
	strings.write_int(b, grid.width)
	strings.write_byte(b, ' ')
	strings.write_int(b, grid.height)
	strings.write_string(b, " 0 0 0 )\n(\n")
	for c in 0 ..< grid.width {
		strings.write_string(b, "( ")
		for r in 0 ..< grid.height {
			p := grid.points[r * grid.width + c]
			strings.write_string(b, "( ")
			quake.wvec3(b, p.pos)
			strings.write_byte(b, ' ')
			quake.wfloat(b, p.uv[0])
			strings.write_byte(b, ' ')
			quake.wfloat(b, p.uv[1])
			strings.write_string(b, " ) ")
		}
		strings.write_string(b, ")\n")
	}
	strings.write_string(b, ")\n}\n}\n")
}
