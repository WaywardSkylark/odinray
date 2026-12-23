// SPDX-License-Identifier: GPL-2.0-or-later
// Triangle meshes: a BVH per scene.Mesh version, shared by snapshots and built on demand.
package trace

import "core:math"
import "core:math/linalg"
import "src:maths"
import "src:scene"
import "src:texture"

Mesh_Tri :: struct {
	v0, v1, v2: Vec3,
	n0, n1, n2: Vec3,
	uv0, uv1, uv2: [2]f32,
	face: Vec3,
	group: u16,   // index into Mesh_Geometry.textures
}

Mesh_Geometry :: struct {
	tris:        []Mesh_Tri,
	order:       []int,
	bvh:         []BVH_Node,
	bounds:      AABB,
	textures:    []^texture.Texture,   // one per mesh group; nil when missing
	cutoffs:     []f32,                // alpha cutoff per group; 0 means opaque
	cutoff_above: []bool,              // true: cut when alpha >= cutoff instead
	glows:       []Vec3,               // light given off per group (Mesh.group_emission)
	sharp:       []bool,               // per group: a tile sheet, each texel a hard square
	tex_generation: u64,               // texture cache generation this geometry belongs to
}

Mesh_Cache :: struct {
	mesh:    rawptr,
	version: u64,
	geom:    ^Mesh_Geometry,
	refs:    int,
}

@(private)
mesh_face_normal :: proc(a, b, c: Vec3) -> Vec3 {
	n := maths.cross(b - a, c - a)
	l := maths.length(n)
	return n / l if l > 1e-20 else Vec3{0, 1, 0}
}

@(private)
mesh_tri_bounds :: proc(t: Mesh_Tri) -> AABB {
	return AABB{
		{min(t.v0.x, min(t.v1.x, t.v2.x)), min(t.v0.y, min(t.v1.y, t.v2.y)), min(t.v0.z, min(t.v1.z, t.v2.z))},
		{max(t.v0.x, max(t.v1.x, t.v2.x)), max(t.v0.y, max(t.v1.y, t.v2.y)), max(t.v0.z, max(t.v1.z, t.v2.z))},
	}
}

@(private)
mesh_bvh_build :: proc(tris: []Mesh_Tri, order: []int, start, end: int, out: ^[dynamic]BVH_Node) -> int {
	lo := Vec3{1e30, 1e30, 1e30}
	hi := Vec3{-1e30, -1e30, -1e30}
	for k in start ..< end {
		b := mesh_tri_bounds(tris[order[k]])
		lo = {min(lo.x, b.min.x), min(lo.y, b.min.y), min(lo.z, b.min.z)}
		hi = {max(hi.x, b.max.x), max(hi.y, b.max.y), max(hi.z, b.max.z)}
	}
	self := len(out^)
	append(out, BVH_Node{min = lo, max = hi, left = -1, right = -1, start = start, count = end - start})
	if end - start <= 8 do return self
	axis := 0
	size := hi - lo
	if size.y > size.x do axis = 1
	if size.z > size[axis] do axis = 2
	split := (lo[axis] + hi[axis]) * 0.5
	left_i, right_i := start, end - 1
	for left_i <= right_i {
		a := tris[order[left_i]]
		ca := (a.v0[axis] + a.v1[axis] + a.v2[axis]) / 3
		if ca < split {
			left_i += 1
		} else {
			order[left_i], order[right_i] = order[right_i], order[left_i]
			right_i -= 1
		}
	}
	mid := left_i
	if mid == start || mid == end do mid = (start + end) / 2
	left := mesh_bvh_build(tris, order, start, mid, out)
	right := mesh_bvh_build(tris, order, mid, end, out)
	out^[self].left = left
	out^[self].right = right
	return self
}

@(private)
build_mesh_geometry :: proc(m: ^scene.Mesh) -> ^Mesh_Geometry {
	g := new(Mesh_Geometry)
	pts := scene.mesh_points(m^)   // the animation frame on show
	smooth := make([]Vec3, len(m.positions))
	for f in m.faces {
		if f.count < 3 do continue
		n := scene.mesh_face_direction(m^, pts, f)   // all corners: robust to points added mid-edge
		for i in 0 ..< int(f.count) {
			v := m.corners[f.first + u32(i)].vertex
			if f.smooth do smooth[v] += n
		}
	}
	for &n in smooth do n = maths.normalize(n) if maths.length(n) > 1e-20 else Vec3{0, 1, 0}

	n_tri := 0
	max_tris := 0
	for f in m.faces do if f.count >= 3 {
		n_tri += int(f.count) - 2
		max_tris = max(max_tris, int(f.count) - 2)
	}
	g.tris = make([]Mesh_Tri, n_tri)
	tri_buf := make([]u32, max_tris * 3)
	defer delete(tri_buf)
	at := 0
	for f in m.faces {
		if f.count < 3 do continue
		tn := scene.mesh_face_triangles(m^, pts, f, tri_buf)
		for ti in 0 ..< tn {
			c0 := m.corners[tri_buf[ti * 3]]
			c1 := m.corners[tri_buf[ti * 3 + 1]]
			c2 := m.corners[tri_buf[ti * 3 + 2]]
			p0 := pts[c0.vertex]; p1 := pts[c1.vertex]; p2 := pts[c2.vertex]
			fn := mesh_face_normal(p0, p1, p2)
			n0 := smooth[c0.vertex] if f.smooth else fn
			n1 := smooth[c1.vertex] if f.smooth else fn
			n2 := smooth[c2.vertex] if f.smooth else fn
			g.tris[at] = Mesh_Tri{p0, p1, p2, n0, n1, n2, c0.uv, c1.uv, c2.uv, fn, f.group}
			at += 1
		}
	}
	g.tris = g.tris[:at]
	// Load each group's picture once for this geometry; missing pictures stay nil.
	g.textures = make([]^texture.Texture, len(m.groups))
	g.cutoffs = make([]f32, len(m.groups))
	g.cutoff_above = make([]bool, len(m.groups))
	g.glows = make([]Vec3, len(m.groups))
	g.sharp = make([]bool, len(m.groups))
	for gi in 0 ..< len(m.groups) {
		g.sharp[gi] = m.groups[gi] == scene.TILES_GROUP
		if gi < len(m.group_alpha_cutoff) do g.cutoffs[gi] = m.group_alpha_cutoff[gi]
		if gi < len(m.group_alpha_invert) do g.cutoff_above[gi] = m.group_alpha_invert[gi]
		if gi < len(m.group_emission) do g.glows[gi] = m.group_emission[gi]
		has_img := gi < len(m.group_images) && m.group_images[gi] != ""
		has_path := gi < len(m.group_texture_paths) && m.group_texture_paths[gi] != ""
		if !has_img && !has_path do continue
		tex, tok, _ := texture.load_mesh_group(m, gi)
		if tok do g.textures[gi] = tex
	}
	g.order = make([]int, len(g.tris))
	for i in 0 ..< len(g.tris) do g.order[i] = i
	g.bounds = AABB{{1e30, 1e30, 1e30}, {-1e30, -1e30, -1e30}}
	delete(smooth)
	if len(g.tris) > 0 {
		bvh_dyn: [dynamic]BVH_Node
		_ = mesh_bvh_build(g.tris, g.order, 0, len(g.tris), &bvh_dyn)
		g.bvh = bvh_dyn[:]
		for t in g.tris {
			b := mesh_tri_bounds(t)
			g.bounds.min = {min(g.bounds.min.x, b.min.x), min(g.bounds.min.y, b.min.y), min(g.bounds.min.z, b.min.z)}
			g.bounds.max = {max(g.bounds.max.x, b.max.x), max(g.bounds.max.y, b.max.y), max(g.bounds.max.z, b.max.z)}
		}
	}
	return g
}

@(private)
prune_mesh_cache :: proc(cache: ^[dynamic]Mesh_Cache) {
	for i := len(cache^) - 1; i >= 0; i -= 1 {
		if cache^[i].refs <= 0 {
			release_mesh_geometry(cache^[i].geom)
			unordered_remove(&cache^, i)
		}
	}
}

@(private)
release_mesh_geometry :: proc(g: ^Mesh_Geometry) {
	delete(g.tris); delete(g.order); delete(g.bvh); delete(g.textures); delete(g.cutoffs); delete(g.cutoff_above); delete(g.glows); delete(g.sharp); free(g)
}

@(private)
free_mesh_cache :: proc(cache: ^[dynamic]Mesh_Cache) {
	for c in cache^ do release_mesh_geometry(c.geom)
	delete(cache^)
	cache^ = nil
}

@(private)
release_mesh :: proc(cache: ^[dynamic]Mesh_Cache, geom: ^Mesh_Geometry) {
	if cache == nil || geom == nil do return
	for &c in cache^ do if c.geom == geom { c.refs -= 1; return }
}

@(private)
free_meshes :: proc(fs: ^Flat_Scene, cache: ^[dynamic]Mesh_Cache) {
	for &sh in fs.shapes do if sh.kind == .Mesh do release_mesh(cache, sh.mesh)
	for &sh in fs.planes do if sh.kind == .Mesh do release_mesh(cache, sh.mesh)
	for &n in fs.nodes do if n.op == .Leaf && n.shape.kind == .Mesh do release_mesh(cache, n.shape.mesh)
}

@(private)
mesh_attach :: proc(sh: ^Flat_Shape, sc: ^scene.Scene, cache: ^[dynamic]Mesh_Cache) {
	if sh.kind != .Mesh do return
	m := scene.find_mesh(sc, sh.mesh_id)
	if m == nil do return
	gen := texture.texture_cache_generation()
	for &c in cache^ {
		if c.mesh == rawptr(m) && c.version == m.version && c.geom.tex_generation == gen {
			c.refs += 1
			sh.mesh = c.geom
			return
		}
	}
	g := build_mesh_geometry(m)
	g.tex_generation = gen
	prune_mesh_cache(cache)
	append(cache, Mesh_Cache{mesh = rawptr(m), version = m.version, geom = g, refs = 1})
	sh.mesh = g
}

@(private)
own_meshes :: proc(fs: ^Flat_Scene, sc: ^scene.Scene, cache: ^[dynamic]Mesh_Cache) {
	for &sh in fs.shapes do mesh_attach(&sh, sc, cache)
	for &sh in fs.planes do mesh_attach(&sh, sc, cache)
	for &n in fs.nodes do if n.op == .Leaf do mesh_attach(&n.shape, sc, cache)
}


// The nearest triangle a ray (in the model's own space) meets from t_min on and before t_max, and
// where on it; -1 for none. With `any` the first one found will do.
@(private)
mesh_walk :: proc(g: ^Mesh_Geometry, lr: Ray, t_min, t_max: f32, any := false) -> (best: f32, best_tri: int, bu, bv: f32) {
	best, best_tri = t_max, -1
	b := box_ray(lr)
	walk: Walk = ---
	walk_start(&walk, g.bvh, b, best)
	for {
		node := &g.bvh[walk_next(&walk, best) or_break]
		if node.left < 0 {
			for k in node.start ..< node.start + node.count {
				tri := &g.tris[g.order[k]]
				e1 := tri.v1 - tri.v0; e2 := tri.v2 - tri.v0
				pv := maths.cross(lr.dir, e2)
				det := dot(e1, pv)
				if abs(det) < 1e-12 do continue
				inv := 1 / det
				tv := lr.origin - tri.v0
				u := dot(tv, pv) * inv
				if u < -1e-4 || u > 1 + 1e-4 do continue
				qv := maths.cross(tv, e1)
				v := dot(lr.dir, qv) * inv
				if v < -1e-4 || u + v > 1 + 1e-4 do continue
				t := dot(e2, qv) * inv
				if t >= t_min && t < best {
					grp := int(tri.group)
					if grp < len(g.cutoffs) && g.cutoffs[grp] > 0 && grp < len(g.textures) && g.textures[grp] != nil {
						w := 1 - u - v
						uv := tri.uv0 * w + tri.uv1 * u + tri.uv2 * v
						alpha := texture.sample(g.textures[grp], uv)[3]
						above := grp < len(g.cutoff_above) && g.cutoff_above[grp]
						if (alpha >= g.cutoffs[grp]) if above else (alpha < g.cutoffs[grp]) do continue
					}
					best = t; best_tri = g.order[k]; bu = u; bv = v
					if any do return
				}
			}
		} else {
			walk_into(&walk, g.bvh, node, b, best)
		}
	}
	return
}

@(private)
hit_mesh :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	g := sh.mesh
	if g == nil || len(g.tris) == 0 do return {}, false
	lr := to_local(sh, r)
	best, best_tri, bu, bv := mesh_walk(g, lr, t_min, 1e30)
	if best_tri < 0 do return {}, false
	tri := g.tris[best_tri]
	w := 1 - bu - bv
	nl := maths.normalize(tri.n0 * w + tri.n1 * bu + tri.n2 * bv)
	if maths.length(nl) < 1e-12 do nl = tri.face
	uv := tri.uv0 * w + tri.uv1 * bu + tri.uv2 * bv
	point := maths.ray_at(r, best)
	picture: ^texture.Texture
	if int(tri.group) < len(g.textures) do picture = g.textures[tri.group]
	if picture != nil && int(tri.group) < len(g.sharp) && g.sharp[tri.group] && picture.width > 0 && picture.height > 0 {
		// The middle of the texel the point is in, so the blend reads that texel alone.
		size := [2]f32{f32(picture.width), f32(picture.height)}
		uv = (linalg.floor(uv * size) + 0.5) / size
	}
	glow := g.glows[tri.group] if int(tri.group) < len(g.glows) else {}
	geo_normal := normalize_or(mul4(sh.rot, div3(tri.face, sh.scale)), tri.face)
	return Hit{
		t = best, point = point, normal = normalize_or(mul4(sh.rot, div3(nl, sh.scale)), nl),
		shadow_normal = geo_normal,
		uv = uv, picture = picture, color = sh.color, emission = sh.emission + glow,
		local = lr.origin + lr.dir * best, pattern = sh.pattern,
		roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission,
	}, true
}

@(private)
mesh_surface :: proc(sh: Flat_Shape, rng: ^maths.Rng) -> (hit: Hit, area: f32, ok: bool) {
	g := sh.mesh
	if g == nil || len(g.tris) == 0 do return {}, 0, false
	total := f32(0)
	for t in g.tris {
		n := maths.cross(t.v1 - t.v0, t.v2 - t.v0)
		total += maths.length(n) * 0.5
	}
	if total <= 1e-20 do return {}, 0, false
	u := maths.rng_f32(rng) * total
	acc := f32(0)
	tri := g.tris[0]
	for t in g.tris {
		a := maths.length(maths.cross(t.v1 - t.v0, t.v2 - t.v0)) * 0.5
		if u <= acc + a { tri = t; break }
		acc += a
	}
	maths.rng_pair(rng)
	r1 := math.sqrt(maths.rng_f32(rng)); r2 := maths.rng_f32(rng)
	w0 := 1 - r1; w1 := r1 * (1 - r2); w2 := r1 * r2
	p := tri.v0 * w0 + tri.v1 * w1 + tri.v2 * w2
	n := maths.normalize(tri.n0 * w0 + tri.n1 * w1 + tri.n2 * w2)
	uv := tri.uv0 * w0 + tri.uv1 * w1 + tri.uv2 * w2
	hit.point = sh.center + mul4(sh.rot, p * sh.scale)
	hit.normal = normalize_or(mul4(sh.rot, div3(n, sh.scale)), n)
	hit.uv = uv
	return hit, total * abs(sh.scale.x * sh.scale.y * sh.scale.z), true
}
