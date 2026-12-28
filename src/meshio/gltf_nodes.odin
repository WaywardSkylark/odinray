// SPDX-License-Identifier: GPL-2.0-or-later
// A material made of nodes, worked out into pictures over a model's own picture layout, which is all
// glTF has. A model gets a new layout for them: its old one may repeat or lie over itself, and then
// one place on a picture would need two colours.
package meshio

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"
import "src:texture"

NODES_PICTURE :: 1024   // pixels a side

Nodes_Channel :: enum u8 { Colour, Metal_Rough, Bumps, Glow }

// What the glTF material says: a picture (PNG, temp memory) where something changes over the model,
// and a number to go with it.
Nodes_Bake :: struct {
	pictures:         [Nodes_Channel][]u8,
	made:             bool,   // whether there are any pictures
	color, glow:      scene.Vec3,
	metal, roughness: f32,
}

// Whether an output of the graph is different from place to place.
@(private = "file")
nodes_vary :: proc(m: ^scene.Material, out: scene.Graph_Out) -> bool {
	g := &m.graph
	if g.out[out] == 0 do return out == .Colour && m.pattern.kind != .None
	varies: [scene.GRAPH_MAX]bool
	for &n, i in g.nodes[:g.count] {
		varies[i] = n.kind == .Picture || n.kind == .Pattern
		for input in n.inputs[:scene.graph_inputs(n.kind)] do if input.node > 0 && varies[input.node - 1] do varies[i] = true
	}
	return varies[g.out[out] - 1]
}

// `xf` is where the model stands: patterns lie by the way a surface faces in the world. The mesh
// that comes back is a copy with the new layout when there are pictures (`owned`: destroy it),
// else m itself.
@(private)
bake_nodes :: proc(m: scene.Mesh, material: scene.Material, xf: scene.Transform) -> (out: scene.Mesh, owned: bool, bake: Nodes_Bake, message: string) {
	mat := material
	flat := scene.material_surface(&mat, {}, {0, 1, 0})
	bake = {color = flat.color, glow = flat.glow, metal = flat.metal, roughness = flat.roughness}
	want: bit_set[Nodes_Channel]
	if nodes_vary(&mat, .Colour) do want += {.Colour}
	if nodes_vary(&mat, .Metal) || nodes_vary(&mat, .Roughness) do want += {.Metal_Rough}
	if mat.graph.out[.Bumps] > 0 do want += {.Bumps}
	if nodes_vary(&mat, .Glow) do want += {.Glow}
	if want == {} do return m, false, bake, ""

	out = scene.mesh_clone(m)
	if !scene.mesh_unwrap(&out, 0.01) {
		scene.mesh_destroy(&out)
		return m, false, bake, "the model is too finely cut for its material's nodes to be made into pictures"
	}
	// The model's own pictures lie on the old layout, so they go into the new ones.
	images := make([]^texture.Texture, len(m.groups), context.temp_allocator)
	unlit := make([]^texture.Texture, len(m.groups), context.temp_allocator)
	m_copy := m
	for &image, g in images {
		name := texture.resolve_mesh_group_image(&m_copy, g)
		if name == "" && g < len(m.group_images) do name = m.group_images[g]
		if name != "" do image, _, _ = texture.texture_load(name)
		if image != nil do want += {.Colour}
		if g < len(m.group_fullbright) && m.group_fullbright[g] != "" do unlit[g], _, _ = texture.texture_load(m.group_fullbright[g])
		if unlit[g] != nil do want += {.Glow}
	}

	N :: NODES_PICTURE
	colours: [Nodes_Channel][][4]f32
	for ch in want do colours[ch] = make([][4]f32, N * N)
	defer for list in colours do delete(list)
	covered := make([]u8, N * N)   // 0 nothing yet; else the pass that filled it
	defer delete(covered)
	max_corners := 0
	for f in m.faces do max_corners = max(max_corners, int(f.count))
	tris := make([]u32, max(0, max_corners - 2) * 3, context.temp_allocator)
	place :: proc(xf: scene.Transform, p: scene.Vec3) -> scene.Vec3 { return linalg.quaternion_mul_vector3(xf.rotation, p * xf.scale) }
	brightest := f32(1)
	for f, fi in m.faces {
		local_normal := scene.mesh_face_normal(m, fi)
		normal := linalg.normalize0(linalg.quaternion_mul_vector3(xf.rotation, local_normal / xf.scale))
		count := scene.mesh_face_triangles(m, m.positions[:], f, tris)
		for t in 0 ..< count {
			c := [3]u32{tris[t * 3], tris[t * 3 + 1], tris[t * 3 + 2]}
			p, uv, old: [3][3]f32
			for k in 0 ..< 3 {
				p[k] = m.positions[m.corners[c[k]].vertex]
				uv[k].xy = out.corners[c[k]].uv * N
				old[k].xy = m.corners[c[k]].uv
			}
			e1, e2 := uv[1].xy - uv[0].xy, uv[2].xy - uv[0].xy
			area := e1.x * e2.y - e1.y * e2.x
			if abs(area) < 1e-9 do continue
			// The ways the picture runs over the triangle: across, and up (its rows go down).
			w1, w2 := place(xf, p[1] - p[0]), place(xf, p[2] - p[0])
			across, up := (w1 * e2.y - w2 * e1.y) / area, -(w2 * e1.x - w1 * e2.x) / area
			across = linalg.normalize0(across - normal * linalg.dot(normal, across))
			up = linalg.normalize0(up - normal * linalg.dot(normal, up))
			lean_x, lean_y := scene.picture_axes(normal)
			lean_x, lean_y = linalg.quaternion_mul_vector3(xf.rotation, lean_x), linalg.quaternion_mul_vector3(xf.rotation, lean_y)
			lean_x = linalg.normalize0(lean_x - normal * linalg.dot(normal, lean_x))
			lean_y = linalg.normalize0(lean_y - normal * linalg.dot(normal, lean_y))
			x0 := clamp(int(min(uv[0].x, uv[1].x, uv[2].x) - 1), 0, N - 1)
			x1 := clamp(int(max(uv[0].x, uv[1].x, uv[2].x) + 1), 0, N - 1)
			y0 := clamp(int(min(uv[0].y, uv[1].y, uv[2].y) - 1), 0, N - 1)
			y1 := clamp(int(max(uv[0].y, uv[1].y, uv[2].y) + 1), 0, N - 1)
			for y in y0 ..= y1 do for x in x0 ..= x1 {
				d := [2]f32{f32(x) + 0.5, f32(y) + 0.5} - uv[0].xy
				b1, b2 := (d.x * e2.y - d.y * e2.x) / area, (e1.x * d.y - e1.y * d.x) / area
				if b1 < -1e-4 || b2 < -1e-4 || b1 + b2 > 1.0001 do continue
				at := p[0] + (p[1] - p[0]) * b1 + (p[2] - p[0]) * b2
				s := scene.material_surface(&mat, at, normal)
				i := y * N + x
				covered[i] = 1
				alpha := f32(1)
				g := int(f.group)
				old_uv := (old[0] + (old[1] - old[0]) * b1 + (old[2] - old[0]) * b2).xy
				if g < len(images) && images[g] != nil {
					c := texture.sample(images[g], old_uv)
					s.color *= c.xyz
					alpha = c.w
				}
				if g < len(unlit) && unlit[g] != nil do s.glow += texture.sample(unlit[g], old_uv).xyz
				if .Colour in want do colours[.Colour][i] = {s.color.x, s.color.y, s.color.z, alpha}
				if .Metal_Rough in want do colours[.Metal_Rough][i] = {0, s.roughness, s.metal, 1}
				if .Glow in want {
					colours[.Glow][i] = {s.glow.x, s.glow.y, s.glow.z, 1}
					brightest = max(brightest, s.glow.x, s.glow.y, s.glow.z)
				}
				if .Bumps in want {
					lean := lean_x * s.bumps.x + lean_y * s.bumps.y
					n := linalg.normalize0(scene.Vec3{linalg.dot(lean, across), linalg.dot(lean, up), max(s.bumps.z, 0.01)})
					colours[.Bumps][i] = {n.x * 0.5 + 0.5, n.y * 0.5 + 0.5, n.z * 0.5 + 0.5, 1}
				}
			}
		}
	}
	// Spread the edges outward, so nothing dark shows at a seam when the picture is seen smaller.
	for pass in u8(2) ..= 5 do for y in 0 ..< N do for x in 0 ..< N {
		i := y * N + x
		if covered[i] != 0 do continue
		for d in ([4][2]int{{-1, 0}, {1, 0}, {0, -1}, {0, 1}}) {
			nx, ny := x + d.x, y + d.y
			if nx < 0 || ny < 0 || nx >= N || ny >= N do continue
			j := ny * N + nx
			if covered[j] == 0 || covered[j] == pass do continue
			for ch in want do colours[ch][i] = colours[ch][j]
			covered[i] = pass
			break
		}
	}
	pixels := make([]u8, N * N * 4)
	defer delete(pixels)
	for ch in want {
		for c, i in colours[ch] {
			for k in 0 ..< 3 {
				switch ch {
				case .Colour:               pixels[i * 4 + k] = u8(maths.to_srgb8(c[k]))
				case .Glow:                 pixels[i * 4 + k] = u8(maths.to_srgb8(c[k] / brightest))
				case .Metal_Rough, .Bumps:  pixels[i * 4 + k] = u8(math.round(clamp(c[k], 0, 1) * 255))
				}
			}
			pixels[i * 4 + 3] = u8(math.round(clamp(c.w, 0, 1) * 255)) if covered[i] != 0 else 255
		}
		tex := texture.Texture{width = N, height = N, pixels = pixels}
		png, ok := texture.texture_png(&tex, quick = true)
		if !ok {
			scene.mesh_destroy(&out)
			return m, false, bake, "the pictures of its material's nodes could not be made"
		}
		bake.pictures[ch] = png
	}
	// A picture says it all: its number leaves it as it is.
	bake.made = true
	if .Colour in want do bake.color = {1, 1, 1}
	if .Metal_Rough in want do bake.metal, bake.roughness = 1, 1
	if .Glow in want do bake.glow = brightest
	return out, true, bake, fmt.tprintf("its material's nodes became %d picture%s of %d x %d on a new layout", card(want), "" if card(want) == 1 else "s", N, N)
}

// The model with a material that has nodes. The message says what became of them.
save_glb_nodes :: proc(path: string, m: scene.Mesh, material: scene.Material, xf: scene.Transform, looks: []scene.Material = nil) -> (ok: bool, message: string) {
	made, owned, bake, note := bake_nodes(m, material, xf)
	defer if owned do scene.mesh_destroy(&made)
	ok, message = save_glb(path, made, bake.color, &bake, looks = looks)
	return ok, note if ok else message
}
