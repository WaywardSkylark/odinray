// SPDX-License-Identifier: GPL-2.0-or-later
package trace

import "core:mem"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "src:maths"
import "src:scene"

// The node's shape in world space. Only Sphere and Plane are in this milestone.
@(private)
flat_shape :: proc(n: scene.Node, s: ^scene.Scene) -> (Flat_Shape, bool) {
	return flat_shape_x(n, n.xform, s)
}

@(private)
flat_shape_x :: proc(n: scene.Node, xform: scene.Transform, s: ^scene.Scene) -> (Flat_Shape, bool) {
	sh: Flat_Shape
	sh.center = xform.position
	sh.scale = safe_scale(xform.scale)
	sh.rot = linalg.normalize(xform.rotation)
	sh.inv_rot = conj(sh.rot)
	mi := int(n.material)
	sh.mat = mi
	sh.node = u32(n.id)
	if mi >= 0 && mi < len(s.materials) {
		m := &s.materials[mi]
		sh.color = m.color
		sh.emission = m.emission
		sh.roughness = m.roughness
		sh.metal = m.metal
		sh.ior = m.ior
		sh.transmission = m.transmission
		if m.graph.out[.Glow] > 0 do sh.emission = {}   // it differs from place to place: seen at hits, no lamp
	} else {
		sh.color = {0.8, 0.8, 0.8}
	}
	kind := n.kind
	#partial switch k in kind {
	case scene.Shape:
		#partial switch shape in k {
		case scene.Sphere:
			sh.kind = .Sphere
			sh.params.x = shape.radius
			return sh, true
		case scene.Plane:
			sh.kind = .Plane
			return sh, true
		case scene.Box:
			sh.kind = .Box
			sh.params = shape.size
			return sh, true
		case scene.Cylinder:
			sh.kind = .Cylinder
			sh.params.x = shape.radius
			sh.params.y = shape.height
			return sh, true
		case scene.Cone:
			sh.kind = .Cone
			sh.params.x = shape.radius
			sh.params.y = shape.height
			return sh, true
		case scene.Torus:
			sh.kind = .Torus
			sh.params.x = shape.major
			sh.params.y = shape.minor
			return sh, true
		case scene.Mesh_Ref:
			// A mesh with no faces (an imported level's trigger brush) has nothing to hit, and its
			// empty bounds would spoil the whole scene's bounds tree.
			m := scene.find_mesh(s, shape.mesh)
			if m == nil || len(m.faces) == 0 do return sh, false
			sh.kind = .Mesh
			sh.mesh_id = shape.mesh
			sh.mesh_version = m.version
			return sh, true
		case scene.Heightfield:
			sh.kind = .Heightfield
			sh.hf.res = shape.res
			sh.hf.samples = shape.samples
			sh.hf.size = shape.size
			sh.params = shape.size
			return sh, true
		}
	}
	return sh, false
}

// ---------------------------------------------------------------- the read-only copy

@(private)
apply_patterns :: proc(fs: ^Flat_Scene) {
	use :: proc(fs: ^Flat_Scene, sh: ^Flat_Shape) {
		if sh.mat < 0 || sh.mat >= len(fs.graph_materials) || fs.graph_materials[sh.mat].graph.count == 0 do return
		over := max(sh.hf.size.x, sh.hf.size.z) if sh.kind == .Heightfield else 0
		fs.graphs[sh.node] = {sh.mat, sh.rot, over}
	}
	for &sh in fs.shapes {
		if sh.mat >= 0 && sh.mat < len(fs.patterns) do sh.pattern = fs.patterns[sh.mat]
		if sh.kind == .Heightfield do sh.pattern = scene.terrain_pattern(sh.pattern, {size = sh.hf.size})
		use(fs, &sh)
	}
	for &sh in fs.planes {
		if sh.mat >= 0 && sh.mat < len(fs.patterns) do sh.pattern = fs.patterns[sh.mat]
		use(fs, &sh)
	}
	for &n in fs.nodes {
		if n.op == .Leaf && n.shape.mat >= 0 && n.shape.mat < len(fs.patterns) do n.shape.pattern = fs.patterns[n.shape.mat]
		if n.op == .Leaf do use(fs, &n.shape)
	}
}

@(private)
visible_node :: proc(s: ^scene.Scene, n: scene.Node) -> bool {
	if n.hidden || n.reference do return false
	for up := n.parent; up != 0; {
		p := scene.find_node(s, up)
		if p == nil do break
		if p.hidden do return false
		up = p.parent
	}
	return true
}

@(private)
flatten_plain :: proc(s: ^scene.Scene) -> [dynamic]Flat_Shape {
	out: [dynamic]Flat_Shape
	for &n in s.nodes {
		if !visible_node(s, n) do continue
		if _, is_group := n.kind.(scene.Group); is_group do continue
		if _, is_op := n.kind.(scene.CSG_Op); is_op do continue
		x := scene.node_world_xform(s, &n)
		sh, ok := flat_shape_x(n, x, s)
		if ok do append(&out, sh)
	}
	return out
}

@(private)
flatten_meshes :: proc(s: ^scene.Scene) -> [dynamic]Flat_Shape {
	out: [dynamic]Flat_Shape
	for &n in s.nodes {
		if !visible_node(s, n) do continue
		shape, is_shape := n.kind.(scene.Shape)
		if !is_shape do continue
		if _, is_mesh := shape.(scene.Mesh_Ref); !is_mesh do continue
		// Meshes are not boolean operands: skip a mesh parented under a CSG op
		// rather than drawing it uncut inside the boolean.
		in_boolean := false
		for up := n.parent; up != 0; {
			p := scene.find_node(s, up)
			if p == nil do break
			if _, is_op := p.kind.(scene.CSG_Op); is_op && !p.reference {
				in_boolean = true
				break
			}
			up = p.parent
		}
		if in_boolean do continue
		x := scene.node_world_xform(s, &n)
		sh, ok := flat_shape_x(n, x, s)
		if ok do append(&out, sh)
	}
	return out
}

@(private)
make_snapshot :: proc(w, h: int, s: ^scene.Scene, edit: u64, spare: ^Snapshot, use_bvh: bool, diffuse_bounce: bool, cache: ^[dynamic]Height_Cache, lamp_samples := 1, mesh_cache: ^[dynamic]Mesh_Cache = nil, lamp_exhaustive := false) -> ^Snapshot {
	snap := spare
	if snap == nil {
		snap = new(Snapshot)
		snap.w = w
		snap.h = h
		snap.accum = make([]Vec3, w * h)
		snap.partial = make([]Vec3, w * h)
		snap.ids = make([]u32, w * h)
	} else {
		// A spare avoids 5 MB of allocation when dragging restarts every frame. partial
		// does not need clearing: start_pass copies accum over it before any worker runs.
		if snap.mesh_cache != nil do free_meshes(&snap.scene, snap.mesh_cache)
		mem.set(&snap.accum[0], 0, len(snap.accum) * size_of(Vec3))
	}
	snap.refs = 1
	snap.edit = edit
	snap.generation = s.generation
	snap.height_cache = cache
	snap.mesh_cache = mesh_cache
	snap.next_retired = nil
	snap.scene.has_emitters = false
	snap.scene.has_glass = false
	snap.scene.diffuse_bounce = diffuse_bounce
	snap.scene.lamp_samples = lamp_samples
	snap.scene.lamp_exhaustive = lamp_exhaustive
	delete(snap.scene.lamps)
	lamps := make([dynamic]Flat_Lamp)
	for &n in s.nodes {
		lamp, is_lamp := n.kind.(scene.Lamp)
		if !is_lamp || lamp.brightness <= 0 || n.reference || !visible_node(s, n) do continue
		xf := scene.node_world_xform(s, &n)
		spot_on := lamp.spot > 0
		cos_outer, cos_inner := f32(1), f32(1)
		if spot_on {
			sp := min(lamp.spot, f32(math.PI))
			cos_outer = math.cos(sp)
			cos_inner = math.cos(sp * 0.75)
		}
		power := lamp.brightness * max(lamp.color.x, max(lamp.color.y, lamp.color.z))
		append(&lamps, Flat_Lamp{
			pos = xf.position, aim = scene.lamp_aim(xf.rotation), lamp = lamp,
			power = power, radius2 = lamp.radius * lamp.radius,
			cos_inner = cos_inner, cos_outer = cos_outer, spot_on = spot_on,
		})
	}
	snap.scene.lamps = lamps[:]
	delete(snap.scene.patterns)
	snap.scene.patterns = make([]Material_Pattern, len(s.materials))
	for m, i in s.materials do snap.scene.patterns[i] = m.pattern
	delete(snap.scene.graph_materials)
	snap.scene.graph_materials = nil
	for &m in s.materials do if m.graph.count > 0 {
		snap.scene.graph_materials = slice.clone(s.materials[:])
		break
	}
	free_heightfields(&snap.scene, cache)

	flat := flatten_plain(s)
	defer delete(flat)
	bounded := 0
	plane_count := 0
	for sh in flat {
		if sh.kind == .Plane {
			plane_count += 1
		} else {
			bounded += 1
		}
	}
	// Small scenes are faster with a direct loop, and the brute-force benchmark
	// wants the same shape list as the pre-BVH path.
	eff_bvh := use_bvh && bounded >= 4
	delete(snap.scene.shapes)
	delete(snap.scene.planes)
	delete(snap.scene.bvh)
	delete(snap.scene.order)
	for &n in snap.scene.nodes do delete(n.children)
	delete(snap.scene.nodes)
	delete(snap.scene.roots)
	delete(snap.scene.csg_bvh)
	delete(snap.scene.csg_order)
	delete(snap.scene.csg_direct)
	snap.scene.csg_bvh = nil
	snap.scene.csg_order = nil
	snap.scene.csg_direct = nil
	snap.scene.nodes = nil
	snap.scene.roots = nil
	snap.scene.has_csg = false
	csg_nodes, csg_roots := build_csg(s)
	if len(csg_nodes) > 0 {
		snap.scene.nodes = csg_nodes
		snap.scene.roots = csg_roots
		snap.scene.has_csg = true
		if use_bvh && len(csg_roots) >= 8 {
			cb := build_csg_bvh(csg_nodes, csg_roots)
			snap.scene.csg_bvh = cb.bvh
			snap.scene.csg_order = cb.order
			snap.scene.csg_direct = cb.direct
		}
		snap.scene.use_bvh = false
		mesh_shapes := flatten_meshes(s)
		snap.scene.shapes = make([]Flat_Shape, len(mesh_shapes))
		for sh, i in mesh_shapes do snap.scene.shapes[i] = sh
		delete(mesh_shapes)
		snap.scene.planes = nil
		snap.scene.bvh = nil
		snap.scene.order = nil
		snap.scene.has_sun = false
		if len(s.lights) > 0 {
			snap.scene.has_sun = true
			snap.scene.sun_dir = maths.normalize(s.lights[0].dir)
			snap.scene.sun_color = s.lights[0].color
		}
		snap.scene.sky = s.sky
		snapshot_sky_image(&snap.scene, s.sky)
		snap.scene.camera = s.camera
		for n in snap.scene.nodes {
			if n.op != .Leaf do continue
			if n.shape.emission.x > 0 || n.shape.emission.y > 0 || n.shape.emission.z > 0 do snap.scene.has_emitters = true
			if n.shape.transmission > 0 do snap.scene.has_glass = true
		}
		for sh in snap.scene.shapes {
			if sh.emission.x > 0 || sh.emission.y > 0 || sh.emission.z > 0 do snap.scene.has_emitters = true
			if sh.transmission > 0 do snap.scene.has_glass = true
		}
		apply_patterns(&snap.scene)
		own_heightfields(&snap.scene, cache)
		own_meshes(&snap.scene, s, mesh_cache)
		return snap
	}
	if eff_bvh {
		snap.scene.shapes = make([]Flat_Shape, bounded)
		snap.scene.planes = make([]Flat_Shape, plane_count)
	} else {
		snap.scene.shapes = make([]Flat_Shape, bounded + plane_count)
	}
	i, pi := 0, 0
	for sh in flat {
		if sh.kind == .Plane && eff_bvh {
			snap.scene.planes[pi] = sh
			pi += 1
		} else {
			snap.scene.shapes[i] = sh
			i += 1
		}
	}
	snap.scene.use_bvh = eff_bvh
	snap.scene.has_sun = false
	if len(s.lights) > 0 {
		snap.scene.has_sun = true
		snap.scene.sun_dir = maths.normalize(s.lights[0].dir)
		snap.scene.sun_color = s.lights[0].color
	}
	snap.scene.sky = s.sky
	snapshot_sky_image(&snap.scene, s.sky)
	snap.scene.camera = s.camera
	for sh in snap.scene.shapes {
		if sh.emission.x > 0 || sh.emission.y > 0 || sh.emission.z > 0 do snap.scene.has_emitters = true
		if sh.transmission > 0 do snap.scene.has_glass = true
	}
	for sh in snap.scene.planes {
		if sh.emission.x > 0 || sh.emission.y > 0 || sh.emission.z > 0 do snap.scene.has_emitters = true
		if sh.transmission > 0 do snap.scene.has_glass = true
	}
	apply_patterns(&snap.scene)
	own_heightfields(&snap.scene, cache)
	own_meshes(&snap.scene, s, mesh_cache)
	// After the meshes are attached: a mesh's box comes from its data, and without it every
	// mesh got an empty box and the tree hid them all.
	if eff_bvh do snap.scene.bvh, snap.scene.order = build_bvh(snap.scene.shapes)
	return snap
}

@(private)
free_snapshot :: proc(s: ^Snapshot) {
	free_heightfields(&s.scene, s.height_cache)
	free_meshes(&s.scene, s.mesh_cache)
	delete(s.scene.patterns)
	delete(s.scene.graphs)
	delete(s.scene.graph_materials)
	delete(s.scene.lamps)
	delete(s.scene.sky_tex.pixels)
	delete(s.scene.shapes)
	delete(s.scene.planes)
	delete(s.scene.bvh)
	delete(s.scene.order)
	for &n in s.scene.nodes do delete(n.children)
	delete(s.scene.nodes)
	delete(s.scene.roots)
	delete(s.scene.csg_bvh)
	delete(s.scene.csg_order)
	delete(s.scene.csg_direct)
	delete(s.accum)
	delete(s.partial)
	delete(s.ids)
	free(s)
}

// One ray against a live scene, for tests and future picking. It builds a tiny
// read-only copy, so it follows the same hit and light code as the renderer.
hit_scene :: proc(s: ^scene.Scene, r: Ray) -> (Hit, bool) {
	cache: [dynamic]Height_Cache
	meshes: [dynamic]Mesh_Cache
	defer free_height_cache(&cache)
	defer free_mesh_cache(&meshes)
	snap := make_snapshot(1, 1, s, s.edit_count, nil, true, false, &cache, 1, &meshes)
	defer free_snapshot(snap)
	return hit_copy(&snap.scene, r, 1e-4)
}

sample_seed :: proc(s: ^scene.Scene, r: Ray, seed: u64) -> Vec3 {
	cache: [dynamic]Height_Cache
	meshes: [dynamic]Mesh_Cache
	defer free_height_cache(&cache)
	defer free_mesh_cache(&meshes)
	snap := make_snapshot(1, 1, s, s.edit_count, nil, false, false, &cache, 1, &meshes)
	defer free_snapshot(snap)
	rng := maths.rng_seed(seed)
	return radiance(&snap.scene, r, &rng, 0)
}

sample :: proc(s: ^scene.Scene, r: Ray) -> Vec3 {
	return sample_seed(s, r, 0)
}
