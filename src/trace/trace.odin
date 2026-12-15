// SPDX-License-Identifier: GPL-2.0-or-later
// The progressive raytracer: a coarse first look, then jittered passes on a small thread pool.
package trace

import "core:math"
import "core:mem"
import "core:math/linalg"
import "core:os"
import "core:sync"
import "core:thread"
import "src:maths"
import "src:scene"
import "src:texture"

Vec3 :: maths.Vec3
Ray  :: maths.Ray

// 32x32 tiles; the tile is the unit of work and of cancellation.
TILE :: 32

// A picture stops here by itself, so an idle scene does not keep the CPU busy.
MAX_PASSES :: 64

// The scene owns the pattern table and sky settings; these aliases keep the
// renderer code and the old setter call sites readable.
Pattern_Kind :: scene.Pattern_Kind
Material_Pattern :: scene.Pattern


// One shape of the render copy. Plain data: workers read it, nobody writes it.
Shape_Kind :: enum u8 { Sphere, Plane, Box, Cylinder, Cone, Torus, Heightfield, Mesh }

Flat_Shape :: struct {
	kind:   Shape_Kind,
	center: Vec3,
	// Sphere: x = radius. Box: full width/height/depth. Cylinder/Cone: x = radius,
	// y = height. Torus: x = major radius, y = tube radius.
	params: Vec3,
	hf:     Heightfield_Flat,
	mesh_id: scene.Mesh_ID,
	mesh_version: u64,
	mesh:   ^Mesh_Geometry,
	scale:  Vec3,
	rot:     quaternion128,
	inv_rot: quaternion128,
	color:   Vec3,
	emission: Vec3,
	local:   Vec3,
	mat:     int,
	pattern: Material_Pattern,
	roughness, metal, ior, transmission: f32,
}

Heightfield_Flat :: struct {
	res:       [2]int,
	samples:   []f32,
	size:      Vec3,
	block_max:   []f32,
	block_res:   [2]int,
	block64_max: []f32,
	block64_res: [2]int,
}

Height_Cache :: struct {
	samples:   rawptr,
	len:       int,
	hash:      u64,
	block_max:   []f32,
	block_res:   [2]int,
	block64_max: []f32,
	block64_res: [2]int,
	refs:        int,
}

AABB :: struct { min, max: Vec3 }

// A flat BVH: a leaf has left = right = -1 and points into `order`; an inner node
// has the two child indices. Workers read it, nobody writes it after the build.
BVH_Node :: struct {
	min, max:     Vec3,
	left, right:  int,
	start, count: int,
}

// A flat CSG tree. A leaf has op == .Leaf and one shape; an op node has children.
Flat_Node :: struct {
	source:   scene.Node_ID,
	op:       CSG_Kind,
	shape:    Flat_Shape,
	children: [dynamic]int,
	child_count: int,
	bounds:   AABB,
	infinite: bool,
}

CSG_Kind :: enum u8 { Leaf, Union, Difference, Intersection }

Flat_Scene :: struct {
	nodes:     []Flat_Node,
	roots:     []int,
	has_csg:   bool,   // when true, nodes/roots are the picture and shapes is empty
	csg_bvh:   []BVH_Node,
	csg_order: []int,
	csg_direct: []int,
	shapes:    []Flat_Shape,   // bounded shapes, in BVH leaves when bvh is on
	planes:    []Flat_Shape,   // unbounded: tested directly
	bvh:       []BVH_Node,
	order:     []int,
	use_bvh:   bool,
	has_sun:   bool,
	has_emitters: bool,
	diffuse_bounce: bool,
	has_glass: bool,
	lamp_samples: int,
	patterns: []Material_Pattern,
	sun_dir:   Vec3,
	sun_color: Vec3,
	sky:       scene.Sky,
	camera:    scene.Camera,
}

// What a ray found. Tests use this too, so the hit code has one home.
Hit :: struct {
	t:       f32,
	point:   Vec3,
	normal:  Vec3,
	shadow_normal: Vec3,   // geometric normal for the shadow-ray offset (heightfields)
	shadow_eps:    f32,
	uv:      [2]f32,
	picture: ^texture.Texture,   // mesh group texture, nil for untextured hits
	color:   Vec3,
	emission: Vec3,
	local:   Vec3,
	mat:     int,
	pattern: Material_Pattern,
	roughness, metal, ior, transmission: f32,
}

// Where a ray is inside a shape: entry at t0, exit at t1, with the outward normals.
// t0 can be negative when the ray starts inside; booleans keep the raw interval.
Span :: struct {
	t0, t1: f32,
	n0, n1: Vec3,
	ok:     bool,
}

// A torus can be two separate pieces along one ray; keeping that out of Span means
// the sphere, box and plane hit paths do not carry or zero the extra normals.
Torus_Span :: struct {
	a, b: Span,
	two:  bool,
}

// A plane is a half-space: one crossing, and whether the ray goes into the solid.
Plane_Span :: struct { t: f32, enters: bool, ok: bool }

// A read-only copy of what one picture needs. Workers never touch the live Scene.
Settle_Frame :: struct {
	samples: []u32,
	pass:    int,
	valid:   bool,
}

Snapshot :: struct {
	w, h:  int,
	scene: Flat_Scene,
	accum:   []Vec3,   // completed passes, owned by the main thread
	partial: []Vec3,   // the pass in flight, written only by workers
	edit:    u64,      // the edit_count this copy was made from
	height_cache: ^[dynamic]Height_Cache,
	mesh_cache:   ^[dynamic]Mesh_Cache,

	// The owner (step) holds one reference; every worker holds one more.
	refs:         int,
	next_retired: ^Snapshot,
}

// One pass, shared by the workers that are still finishing it. A new pass gets a new
// job, so an old worker can never write into the new pass's counters.
PassJob :: struct {
	snap:  ^Snapshot,
	edit:  u64,
	token: u64,    // cancellation token; changes on every restart, even a texture-cache clear
	live:  ^u64,   // the renderer's current token; workers load it atomically
	pass:  int,
	seed:  u64,   // jitter seed; for full passes this is the sample number, not the pass number
	sample: int,  // full-sample index, for the low-discrepancy sun disk
	block: int,
	total: int,

	next_tile:  int,   // atomic
	tiles_done: int,   // atomic
	refs:       int,   // owner + one per worker
	next_retired: ^PassJob,
}

Renderer :: struct {
	w, h:        int,   // trace resolution
	out_w, out_h: int,  // resolved resolution
	scale:       int,
	base_scale:  int,
	refine:      bool,
	refined:     bool,
	draft_passes: int,
	draft_samples: int,
	coarse:      bool,
	settle:      bool,
	lamp_samples: int,
	settled:     bool,
	settle_frames: [5]Settle_Frame,
	preview:     []u32,
	passes:      int,   // samples shown by resolve: one coarse look, or full passes
	full_samples: int,  // completed block=1 passes; the coarse looks do not count
	max_passes:  int,
	seed:        u64,
	diffuse_bounce: bool,
	has_glass: bool,
	seen_edit:   u64,
	tex_generation: u64,
	job_token:   u64,
	started:     bool,
	height_cache: [dynamic]Height_Cache,
	mesh_cache:   [dynamic]Mesh_Cache,
	bx0, bx1, by0, by1: []int,
	bwx, bwy: []f32,

	pool:     ^thread.Pool,
	workers:  int,
	edit_now: ^u64,   // stable address; workers read it, step writes it atomically

	// The current picture, copies waiting for their last worker, and one spare to reuse.
	snap:    ^Snapshot,
	retired: ^Snapshot,
	spare:   ^Snapshot,

	pass_job:      ^PassJob,
	retired_jobs:  ^PassJob,

	// Block sizes of the first passes: 128-ish, quarter, half, full.
	blocks:      [8]int,
	block_count: int,
	use_bvh:     bool,
}

// ---------------------------------------------------------------- small helpers

@(private)
mul4 :: proc(q: quaternion128, v: Vec3) -> Vec3 {
	return linalg.quaternion128_mul_vector3(q, v)
}

@(private)
div3 :: proc(v, d: Vec3) -> Vec3 {
	return Vec3{v.x / d.x, v.y / d.y, v.z / d.z}
}

@(private)
dot :: proc(a, b: Vec3) -> f32 { return maths.dot(a, b) }

@(private)
normalize_or :: proc(v: Vec3, fallback: Vec3) -> Vec3 {
	l := maths.length(v)
	if l < 1e-12 do return fallback
	return v / l
}

@(private)
safe_scale :: proc(s: Vec3) -> Vec3 {
	eps :: 1e-8
	return Vec3{
		s.x if abs(s.x) > eps else 1,
		s.y if abs(s.y) > eps else 1,
		s.z if abs(s.z) > eps else 1,
	}
}

@(private)
shape_bounds :: proc(sh: Flat_Shape) -> AABB {
	if sh.kind == .Sphere {
		r := sh.params.x * Vec3{abs(sh.scale.x), abs(sh.scale.y), abs(sh.scale.z)}
		return AABB{sh.center - r, sh.center + r}
	}
	half: Vec3
	switch sh.kind {
	case .Box:      half = sh.params * 0.5
	case .Cylinder, .Cone: half = {sh.params.x, sh.params.y * 0.5, sh.params.x}
	case .Mesh:
		if sh.mesh == nil do return {}
		b := sh.mesh.bounds
		lo := Vec3{1e30, 1e30, 1e30}; hi := Vec3{-1e30, -1e30, -1e30}
		for i in 0 ..< 8 {
			p := Vec3{b.min.x if i&1==0 else b.max.x, b.min.y if i&2==0 else b.max.y, b.min.z if i&4==0 else b.max.z}
			q := sh.center + mul4(sh.rot, p * sh.scale)
			lo = {min(lo.x,q.x),min(lo.y,q.y),min(lo.z,q.z)}
			hi = {max(hi.x,q.x),max(hi.y,q.y),max(hi.z,q.z)}
		}
		return AABB{lo, hi}
	case .Torus:    half = {sh.params.x + sh.params.y, sh.params.y, sh.params.x + sh.params.y}
	case .Sphere:   half = {sh.params.x, sh.params.x, sh.params.x}
	case .Plane:    return {}
	case .Heightfield: return heightfield_bounds(sh)
	}
	lo := Vec3{1e30, 1e30, 1e30}
	hi := Vec3{-1e30, -1e30, -1e30}
	signs := [2]f32{-1, 1}
	for sx in signs {
		for sy in signs {
			for sz in signs {
				p := mul4(sh.rot, Vec3{half.x * sx, half.y * sy, half.z * sz} * sh.scale) + sh.center
				lo = {min(lo.x, p.x), min(lo.y, p.y), min(lo.z, p.z)}
				hi = {max(hi.x, p.x), max(hi.y, p.y), max(hi.z, p.z)}
			}
		}
	}
	return AABB{lo, hi}
}

@(private)
aabb_union :: proc(a, b: AABB) -> AABB {
	return AABB{
		{min(a.min.x, b.min.x), min(a.min.y, b.min.y), min(a.min.z, b.min.z)},
		{max(a.max.x, b.max.x), max(a.max.y, b.max.y), max(a.max.z, b.max.z)},
	}
}

// Partition around a median, not a full sort: the build only needs a balanced split.
@(private)
select_median :: proc(order: []int, centroids: []Vec3, axis, k: int) {
	lo, hi := 0, len(order) - 1
	for lo < hi {
		pivot := centroids[order[(lo + hi) / 2]][axis]
		i, j := lo, hi
		for i <= j {
			for i <= hi && centroids[order[i]][axis] < pivot do i += 1
			for j >= lo && centroids[order[j]][axis] > pivot do j -= 1
			if i <= j {
				order[i], order[j] = order[j], order[i]
				i += 1
				j -= 1
			}
		}
		if k <= j {
			hi = j
		} else if k >= i {
			lo = i
		} else {
			return
		}
	}
}

@(private)
build_bvh_node :: proc(shapes: []Flat_Shape, order: []int, centroids: []Vec3, boxes: []AABB, start, end: int, nodes: ^[dynamic]BVH_Node) -> int {
	bounds := boxes[order[start]]
	for k in start + 1 ..< end do bounds = aabb_union(bounds, boxes[order[k]])
	self := len(nodes^)
	append(nodes, BVH_Node{min = bounds.min, max = bounds.max, left = -1, right = -1, start = start, count = end - start})
	if end - start <= 4 do return self

	size := bounds.max - bounds.min
	axis := 0
	if size.y > size.x do axis = 1
	if size.z > size[axis] do axis = 2
	mid := start + (end - start) / 2
	select_median(order[start:end], centroids, axis, mid - start)
	left := build_bvh_node(shapes, order, centroids, boxes, start, mid, nodes)
	right := build_bvh_node(shapes, order, centroids, boxes, mid, end, nodes)
	nodes^[self].left = left
	nodes^[self].right = right
	nodes^[self].count = 0
	return self
}

@(private)
build_bvh :: proc(shapes: []Flat_Shape) -> (nodes: []BVH_Node, order: []int) {
	if len(shapes) == 0 do return
	order = make([]int, len(shapes))
	centroids := make([]Vec3, len(shapes))
	boxes := make([]AABB, len(shapes))
	for i in 0 ..< len(shapes) {
		order[i] = i
		centroids[i] = shapes[i].center
		boxes[i] = shape_bounds(shapes[i])
	}
	dyn: [dynamic]BVH_Node
	_ = build_bvh_node(shapes, order, centroids, boxes, 0, len(shapes), &dyn)
	delete(centroids)
	delete(boxes)
	nodes = dyn[:]
	return
}

@(private)
aabb_hit :: proc(b: AABB, r: Ray, t_max: f32) -> bool {
	t0 := f32(1e-4)
	t1 := t_max
	for i in 0 ..< 3 {
		o := r.origin[i]
		d := r.dir[i]
		if abs(d) < 1e-12 {
			if o < b.min[i] || o > b.max[i] do return false
			continue
		}
		inv := 1 / d
		ta := (b.min[i] - o) * inv
		tb := (b.max[i] - o) * inv
		if ta > tb {
			ta, tb = tb, ta
		}
		t0 = max(t0, ta)
		t1 = min(t1, tb)
		if t0 > t1 do return false
	}
	return true
}

@(private)
hit_bvh :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	if len(fs.bvh) == 0 do return {}, false
	stack: [64]int
	sp := 0
	stack[sp] = 0
	sp += 1
	best: Hit
	found := false
	best_t := f32(1e30)
	for sp > 0 {
		sp -= 1
		ni := stack[sp]
		node := fs.bvh[ni]
		if !aabb_hit(AABB{node.min, node.max}, r, best_t) do continue
		if node.left < 0 {
			for k in node.start ..< node.start + node.count {
				h, ok := hit_flat(fs.shapes[fs.order[k]], r, t_min)
				if ok && h.t < best_t {
					best = h
					best_t = h.t
					found = true
				}
			}
		} else {
			if sp + 2 <= len(stack) {
				stack[sp] = node.left
				sp += 1
				stack[sp] = node.right
				sp += 1
			}
		}
	}
	return best, found
}

@(private)
occluded_bvh :: proc(fs: ^Flat_Scene, r: Ray) -> bool {
	if len(fs.bvh) == 0 do return false
	stack: [64]int
	sp := 0
	stack[sp] = 0
	sp += 1
	for sp > 0 {
		sp -= 1
		node := fs.bvh[stack[sp]]
		if !aabb_hit(AABB{node.min, node.max}, r, 1e30) do continue
		if node.left < 0 {
			for k in node.start ..< node.start + node.count {
				_, ok := hit_flat(fs.shapes[fs.order[k]], r, 1e-4)
				if ok do return true
			}
		} else if sp + 2 <= len(stack) {
			stack[sp] = node.left
			sp += 1
			stack[sp] = node.right
			sp += 1
		}
	}
	return false
}

// A stable hash for one block of one pass: the jitter does not depend on tile order.
@(private)
hash3 :: proc(a, b, c: u64) -> u64 {
	x := a + 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	x ~= b + 0xD1B54A32D192ED03
	x = (x ~ (x >> 31)) * 0x9E3779B97F4A7C15
	x ~= c + 0x2545F4914F6CDD1D
	x = (x ~ (x >> 29)) * 0xBF58476D1CE4E5B9
	return x
}

// ---------------------------------------------------------------- hits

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
	if mi >= 0 && mi < len(s.materials) {
		m := s.materials[mi]
		sh.color = m.color
		sh.emission = m.emission
		sh.roughness = m.roughness
		sh.metal = m.metal
		sh.ior = m.ior
		sh.transmission = m.transmission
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
			sh.kind = .Mesh
			sh.mesh_id = shape.mesh
			if m := scene.find_mesh(s, shape.mesh); m != nil do sh.mesh_version = m.version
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

// A ray in the shape's own space. The direction is not normalized, so t stays the world t.
@(private)
to_local :: proc(sh: Flat_Shape, r: Ray) -> Ray {
	o := mul4(sh.inv_rot, r.origin - sh.center)
	d := mul4(sh.inv_rot, r.dir)
	return Ray{div3(o, sh.scale), div3(d, sh.scale)}
}

@(private)
sphere_normal_at :: proc(sh: Flat_Shape, lr: Ray, t: f32) -> Vec3 {
	p := lr.origin + lr.dir * t
	return normalize_or(mul4(sh.rot, div3(normalize_or(p / sh.params.x, {0, 1, 0}), sh.scale)), {0, 1, 0})
}

@(private)
span_normals_sphere :: proc(sh: Flat_Shape, lr: Ray, t0, t1: f32) -> (Vec3, Vec3) {
	p0 := lr.origin + lr.dir * t0
	p1 := lr.origin + lr.dir * t1
	n0 := normalize_or(mul4(sh.rot, div3(normalize_or(p0 / sh.params.x, {0, 1, 0}), sh.scale)), {0, 1, 0})
	n1 := normalize_or(mul4(sh.rot, div3(normalize_or(p1 / sh.params.x, {0, 1, 0}), sh.scale)), {0, 1, 0})
	return n0, n1
}

span_sphere :: proc(sh: Flat_Shape, r: Ray) -> Span {
	lr := to_local(sh, r)
	a := dot(lr.dir, lr.dir)
	if a < 1e-12 do return {}
	b := 2 * dot(lr.origin, lr.dir)
	c := dot(lr.origin, lr.origin) - sh.params.x * sh.params.x
	disc := b * b - 4 * a * c
	if disc < 0 do return {}
	sq := math.sqrt(disc)
	t0 := (-b - sq) / (2 * a)
	t1 := (-b + sq) / (2 * a)
	if t1 < 0 do return {}
	n0, n1 := span_normals_sphere(sh, lr, t0, t1)
	return Span{t0 = t0, t1 = t1, n0 = n0, n1 = n1, ok = true}
}

@(private)
span_normals_box :: proc(sh: Flat_Shape, axis: int, sign: f32) -> Vec3 {
	n: Vec3
	n[axis] = sign
	return normalize_or(mul4(sh.rot, div3(n, sh.scale)), {0, 1, 0})
}

span_box :: proc(sh: Flat_Shape, r: Ray) -> Span {
	lr := to_local(sh, r)
	half := sh.params * 0.5
	t_enter := f32(-1e30)
	t_leave := f32(1e30)
	enter_axis, exit_axis := 0, 0
	enter_sign, exit_sign := f32(1), f32(1)

	for i in 0 ..< 3 {
		o := lr.origin[i]
		d := lr.dir[i]
		h := half[i]
		if abs(d) < 1e-8 {
			if abs(o) > h do return {}
			continue
		}
		t1 := (-h - o) / d
		t2 := (h - o) / d
		if t1 > t2 {
			t1, t2 = t2, t1
		}
		if t1 > t_enter {
			t_enter = t1
			enter_axis = i
			enter_sign = -1 if d > 0 else 1
		}
		if t2 < t_leave {
			t_leave = t2
			exit_axis = i
			exit_sign = 1 if d > 0 else -1
		}
		if t_enter > t_leave do return {}
	}
	if t_leave < 0 do return {}
	return Span{
		t0 = t_enter,
		t1 = t_leave,
		n0 = span_normals_box(sh, enter_axis, enter_sign),
		n1 = span_normals_box(sh, exit_axis, exit_sign),
		ok = true,
	}
}

@(private)
hit_sphere :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	a := dot(lr.dir, lr.dir)
	if a < 1e-12 do return {}, false
	b := 2 * dot(lr.origin, lr.dir)
	c := dot(lr.origin, lr.origin) - sh.params.x * sh.params.x
	disc := b * b - 4 * a * c
	if disc < 0 do return {}, false
	sq := math.sqrt(disc)
	t := (-b - sq) / (2 * a)
	if t < t_min do t = (-b + sq) / (2 * a)
	if t < t_min do return {}, false
	return Hit{t = t, point = maths.ray_at(r, t), normal = sphere_normal_at(sh, lr, t), color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * t, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

span_plane :: proc(sh: Flat_Shape, r: Ray) -> Plane_Span {
	n := normalize_or(mul4(sh.rot, {0, 1, 0}), {0, 1, 0})
	den := dot(r.dir, n)
	if abs(den) < 1e-8 do return {}
	t := dot(sh.center - r.origin, n) / den
	return Plane_Span{t = t, enters = den < 0, ok = true}
}

@(private)
hit_plane :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	n := normalize_or(mul4(sh.rot, {0, 1, 0}), {0, 1, 0})
	den := dot(r.dir, n)
	if abs(den) < 1e-8 do return {}, false
	t := dot(sh.center - r.origin, n) / den
	if t < t_min do return {}, false
	if den > 0 do n = -n
	return Hit{t = t, point = maths.ray_at(r, t), normal = n, color = sh.color, emission = sh.emission, local = to_local(sh, Ray{r.origin, r.dir}).origin + to_local(sh, Ray{r.origin, r.dir}).dir * t, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

@(private)
hit_box :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	half := sh.params * 0.5
	t_enter := f32(-1e30)
	t_leave := f32(1e30)
	enter_axis, exit_axis := 0, 0
	enter_sign, exit_sign := f32(1), f32(1)
	for i in 0 ..< 3 {
		o := lr.origin[i]
		d := lr.dir[i]
		h := half[i]
		if abs(d) < 1e-8 {
			if abs(o) > h do return {}, false
			continue
		}
		t1 := (-h - o) / d
		t2 := (h - o) / d
		if t1 > t2 do t1, t2 = t2, t1
		if t1 > t_enter {
			t_enter = t1
			enter_axis = i
			enter_sign = -1 if d > 0 else 1
		}
		if t2 < t_leave {
			t_leave = t2
			exit_axis = i
			exit_sign = 1 if d > 0 else -1
		}
		if t_enter > t_leave do return {}, false
	}
	t := t_enter
	axis, sign := enter_axis, enter_sign
	if t < t_min {
		t = t_leave
		axis, sign = exit_axis, exit_sign
	}
	if t < t_min do return {}, false
	n_local: Vec3
	n_local[axis] = sign
	n := normalize_or(mul4(sh.rot, div3(n_local, sh.scale)), {0, 1, 0})
	lr2 := to_local(sh, r)
	return Hit{t = t, point = maths.ray_at(r, t), normal = n, color = sh.color, emission = sh.emission, local = lr2.origin + lr2.dir * t, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

span_cylinder :: proc(sh: Flat_Shape, r: Ray) -> Span {
	lr := to_local(sh, r)
	rr := sh.params.x * sh.params.x
	half := sh.params.y * 0.5

	a := lr.dir.x * lr.dir.x + lr.dir.z * lr.dir.z
	b := 2 * (lr.origin.x * lr.dir.x + lr.origin.z * lr.dir.z)
	c := lr.origin.x * lr.origin.x + lr.origin.z * lr.origin.z - rr
	side0, side1 := f32(-1e30), f32(1e30)
	if a < 1e-12 {
		if c > 0 do return {}
	} else {
		disc := b * b - 4 * a * c
		if disc < 0 do return {}
		sq := math.sqrt(disc)
		side0 = (-b - sq) / (2 * a)
		side1 = (-b + sq) / (2 * a)
	}

	cap0, cap1 := f32(-1e30), f32(1e30)
	if abs(lr.dir.y) < 1e-12 {
		if abs(lr.origin.y) > half do return {}
	} else {
		cap0 = (-half - lr.origin.y) / lr.dir.y
		cap1 = (half - lr.origin.y) / lr.dir.y
		if cap0 > cap1 {
			cap0, cap1 = cap1, cap0
		}
	}

	t0 := max(side0, cap0)
	t1 := min(side1, cap1)
	if t0 > t1 || t1 < 0 do return {}

	on_cap0 := abs(t0 - cap0) < 1e-4
	on_cap1 := abs(t1 - cap1) < 1e-4
	n0, n1: Vec3
	if on_cap0 {
		n0 = normalize_or(mul4(sh.rot, div3(Vec3{0, -1 if lr.dir.y > 0 else 1, 0}, sh.scale)), {0, 1, 0})
	} else {
		p := lr.origin + lr.dir * t0
		n0 = normalize_or(mul4(sh.rot, div3(normalize_or({p.x, 0, p.z}, {1, 0, 0}) / sh.params.x, sh.scale)), {1, 0, 0})
	}
	if on_cap1 {
		n1 = normalize_or(mul4(sh.rot, div3(Vec3{0, 1 if lr.dir.y > 0 else -1, 0}, sh.scale)), {0, 1, 0})
	} else {
		p := lr.origin + lr.dir * t1
		n1 = normalize_or(mul4(sh.rot, div3(normalize_or({p.x, 0, p.z}, {1, 0, 0}) / sh.params.x, sh.scale)), {1, 0, 0})
	}
	return Span{t0 = t0, t1 = t1, n0 = n0, n1 = n1, ok = true}
}

@(private)
hit_cylinder :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	sp := span_cylinder(sh, r)
	if !sp.ok do return {}, false
	if sp.t0 >= t_min {
		return Hit{t = sp.t0, point = maths.ray_at(r, sp.t0), normal = sp.n0, color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * sp.t0, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
	}
	if sp.t1 >= t_min {
		return Hit{t = sp.t1, point = maths.ray_at(r, sp.t1), normal = sp.n1, color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * sp.t1, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
	}
	return {}, false
}

@(private)
cubic_largest_real :: proc(a, b, c, d: f64) -> f64 {
	if abs(a) < 1e-18 {
		if abs(b) < 1e-18 do return 0
		disc := c * c - 4 * b * d
		if disc < 0 do return -c / (2 * b)
		sq := math.sqrt(disc)
		return max((-c - sq) / (2 * b), (-c + sq) / (2 * b))
	}
	p := b / a
	q := c / a
	r := d / a
	A := q - p * p / 3
	B := 2 * p * p * p / 27 - p * q / 3 + r
	shift := -p / 3
	if abs(A) < 1e-18 do return math.cbrt(-B) + shift
	disc := B * B / 4 + A * A * A / 27
	if disc > 0 {
		sq := math.sqrt(disc)
		return math.cbrt(-B / 2 + sq) + math.cbrt(-B / 2 - sq) + shift
	}
	m := 2 * math.sqrt(-A / 3)
	theta := math.acos(clamp(3 * B / (A * m), -1, 1)) / 3
	best := f64(-1e300)
	for k in 0 ..< 3 {
		y := m * math.cos(theta - 2 * math.PI * f64(k) / 3) + shift
		if y > best do best = y
	}
	return best
}

// Ferrari's closed form in f64. Double roots (torus grazing rays) fall out of the
// quadratics' zero discriminants instead of needing a sign change.
quartic_roots :: proc(a, b, c, d, e: f64, out: ^[4]f32) -> int {
	if abs(a) < 1e-18 do return 0
	A := b / a
	B := c / a
	C := d / a
	D := e / a
	p := B - 3 * A * A / 8
	q := C - A * B / 2 + A * A * A / 8
	r := D - A * C / 4 + A * A * B / 16 - 3 * A * A * A * A / 256
	shift := -A / 4

	roots: [4]f64
	n := 0
	add :: proc(roots: ^[4]f64, n: ^int, x: f64) {
		if n^ < 4 {
			roots^[n^] = x
			n^ += 1
		}
	}
	add_quad :: proc(roots: ^[4]f64, n: ^int, b1, c1: f64) {
		disc := b1 * b1 - 4 * c1
		if disc < -1e-9 * (1 + abs(b1) + abs(c1)) do return
		sq := math.sqrt(max(disc, 0))
		add(roots, n, (-b1 - sq) / 2)
		add(roots, n, (-b1 + sq) / 2)
	}
	if abs(q) < 1e-12 {
		disc := p * p - 4 * r
		if disc < 0 do return 0
		sq := math.sqrt(disc)
		y0 := (-p - sq) / 2
		y1 := (-p + sq) / 2
		if y0 >= 0 {
			s := math.sqrt(y0)
			add(&roots, &n, -s)
			add(&roots, &n, s)
		}
		if y1 >= 0 && abs(y1 - y0) > 1e-12 {
			s := math.sqrt(y1)
			add(&roots, &n, -s)
			add(&roots, &n, s)
		}
	} else {
		y := cubic_largest_real(1, -p, -4 * r, 4 * p * r - q * q)
		R2 := y - p
		if R2 < 0 do return 0
		R := math.sqrt(R2)
		if R < 1e-12 do return 0
		add_quad(&roots, &n, R, y / 2 - q / (2 * R))
		add_quad(&roots, &n, -R, y / 2 + q / (2 * R))
	}
	for i in 0 ..< n do roots[i] += shift
	for i in 0 ..< n {
		t := roots[i]
		// The seed is only approximate; Newton removes its cancellation error.
		for _ in 0 ..< 2 {
			f := (((t + A) * t + B) * t + C) * t + D
			fp := ((4 * t + 3 * A) * t + 2 * B) * t + C
			if abs(fp) < 1e-12 do break
			dt := f / fp
			t -= dt
			if abs(dt) < 1e-12 do break
		}
		roots[i] = t
	}
	// sort
	for i in 1 ..< n {
		j := i
		for j > 0 && roots[j - 1] > roots[j] {
			roots[j - 1], roots[j] = roots[j], roots[j - 1]
			j -= 1
		}
	}
	// dedupe to f32 precision
	m := 0
	for i in 0 ..< n {
		if m == 0 || abs(roots[i] - roots[m - 1]) > 1e-6 * (1 + abs(roots[i])) {
			roots[m] = roots[i]
			m += 1
		}
	}
	for i in 0 ..< m do out^[i] = f32(roots[i])
	return m
}

@(private)
torus_normal :: proc(sh: Flat_Shape, p: Vec3) -> Vec3 {
	s := dot(p, p) + sh.params.x * sh.params.x - sh.params.y * sh.params.y
	g := p * (4 * s) - Vec3{8 * sh.params.x * sh.params.x * p.x, 0, 8 * sh.params.x * sh.params.x * p.z}
	return normalize_or(mul4(sh.rot, div3(g, sh.scale)), {0, 1, 0})
}

span_torus :: proc(sh: Flat_Shape, r: Ray) -> Torus_Span {
	lr := to_local(sh, r)
	R := f64(sh.params.x)
	r2 := f64(sh.params.y) * f64(sh.params.y)
	K := R * R - r2
	ox, oy, oz := f64(lr.origin.x), f64(lr.origin.y), f64(lr.origin.z)
	dx, dy, dz := f64(lr.dir.x), f64(lr.dir.y), f64(lr.dir.z)
	G := dx * dx + dy * dy + dz * dz
	H := 2 * (ox * dx + oy * dy + oz * dz)
	O := ox * ox + oy * oy + oz * oz
	dxz := dx * dx + dz * dz
	oxz := ox * dx + oz * dz
	pxz := ox * ox + oz * oz

	a := G * G
	b := 2 * G * H
	c := H * H + 2 * G * (O + K) - 4 * R * R * dxz
	d := 2 * H * (O + K) - 8 * R * R * oxz
	e := (O + K) * (O + K) - 4 * R * R * pxz

	roots: [4]f32
	n := quartic_roots(a, b, c, d, e, &roots)
	if n == 0 do return {}

	// Pair the roots; the tube is inside where F < 0.
	pieces: [2]Span
	count := 0
	for i := 0; i + 1 < n; i += 2 {
		t0 := roots[i]
		t1 := roots[i + 1]
		mid := f64((t0 + t1) / 2)
		g := G * mid * mid + H * mid + O
		mx := ox + dx * mid
		mz := oz + dz * mid
		fm := (g + K) * (g + K) - 4 * R * R * (mx * mx + mz * mz)
		if fm > 0 do continue
		if t1 < 0 do continue
		p0 := lr.origin + lr.dir * t0
		p1 := lr.origin + lr.dir * t1
		pieces[count] = Span{t0 = t0, t1 = t1, n0 = torus_normal(sh, p0), n1 = torus_normal(sh, p1), ok = true}
		count += 1
		if count == 2 do break
	}
	// A tangent ray leaves double roots with F > 0 between them: keep each as a
	// zero-width touch, so grazing rays still shade.
	if count == 0 {
		for i in 0 ..< min(n, 2) {
			p := lr.origin + lr.dir * roots[i]
			nrm := torus_normal(sh, p)
			pieces[count] = Span{t0 = roots[i], t1 = roots[i], n0 = nrm, n1 = nrm, ok = true}
			count += 1
		}
	}
	if count == 0 do return {}
	return Torus_Span{a = pieces[0], b = pieces[1], two = count == 2}
}

@(private)
hit_torus :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	lr := to_local(sh, r)
	tsp := span_torus(sh, r)
	if !tsp.a.ok do return {}, false
	best := f32(1e30)
	norm: Vec3
	if tsp.a.t0 >= t_min {
		best = tsp.a.t0
		norm = tsp.a.n0
	} else if tsp.a.t1 >= t_min {
		best = tsp.a.t1
		norm = tsp.a.n1
	}
	if tsp.two {
		if tsp.b.t0 >= t_min && tsp.b.t0 < best {
			best = tsp.b.t0
			norm = tsp.b.n0
		} else if tsp.b.t0 < t_min && tsp.b.t1 >= t_min && tsp.b.t1 < best {
			best = tsp.b.t1
			norm = tsp.b.n1
		}
	}
	if best >= 1e29 do return {}, false
	return Hit{t = best, point = maths.ray_at(r, best), normal = norm, color = sh.color, emission = sh.emission, local = lr.origin + lr.dir * best, pattern = sh.pattern, roughness = sh.roughness, metal = sh.metal, ior = sh.ior, transmission = sh.transmission}, true
}

@(private)
hit_flat :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	if sh.kind == .Sphere do return hit_sphere(sh, r, t_min)
	if sh.kind == .Plane do return hit_plane(sh, r, t_min)
	if sh.kind == .Box do return hit_box(sh, r, t_min)
	return hit_other(sh, r, t_min)
}

@(private)
hit_other :: proc(sh: Flat_Shape, r: Ray, t_min: f32) -> (Hit, bool) {
	if sh.kind == .Cylinder do return hit_cylinder(sh, r, t_min)
	if sh.kind == .Cone do return hit_cone(sh, r, t_min)
	if sh.kind == .Mesh do return hit_mesh(sh, r, t_min)
	if sh.kind == .Torus do return hit_torus(sh, r, t_min)
	return {}, false
}

@(private)
hit_direct :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	best: Hit
	found := false
	for sh in fs.shapes {
		h: Hit
		ok: bool
		switch sh.kind {
		case .Sphere: h, ok = hit_sphere(sh, r, t_min)
		case .Plane:  h, ok = hit_plane(sh, r, t_min)
		case .Box:    h, ok = hit_box(sh, r, t_min)
		case .Cylinder, .Cone, .Torus, .Mesh: h, ok = hit_other(sh, r, t_min)
		case .Heightfield: h, ok = hit_heightfield(sh, r, t_min)
		}
		if ok && (!found || h.t < best.t) {
			best = h
			found = true
		}
	}
	return best, found
}

@(private)
shadow_direct :: proc(fs: ^Flat_Scene, r: Ray) -> bool {
	for sh in fs.shapes {
		h: Hit
		ok: bool
		switch sh.kind {
		case .Sphere: h, ok = hit_sphere(sh, r, 1e-4)
		case .Plane:  h, ok = hit_plane(sh, r, 1e-4)
		case .Box:    h, ok = hit_box(sh, r, 1e-4)
		case .Cylinder, .Cone, .Torus, .Mesh: h, ok = hit_other(sh, r, 1e-4)
		case .Heightfield: h, ok = hit_heightfield(sh, r, 1e-4)
		}
		if ok && h.t < 1e30 do return true
	}
	return false
}

@(private)
hit_copy :: proc(fs: ^Flat_Scene, r: Ray, t_min: f32) -> (Hit, bool) {
	if fs.has_csg {
		best, found := csg_hit(fs, r, t_min)
		for sh in fs.shapes {
			h, ok := hit_flat(sh, r, t_min)
			if ok && (!found || h.t < best.t) {
				best = h
				found = true
			}
		}
		return best, found
	}
	if !fs.use_bvh do return hit_direct(fs, r, t_min)
	best, found := hit_bvh(fs, r, t_min)
	for sh in fs.planes {
		h, ok := hit_flat(sh, r, t_min)
		if ok && (!found || h.t < best.t) {
			best = h
			found = true
		}
	}
	return best, found
}

// ---------------------------------------------------------------- lighting

// A shadow ray can pass through transmissive surfaces, tinted by their colour.
// No refraction or caustics: the direction is unchanged, only the colour is carried.
@(private)
shadow_vis :: proc(fs: ^Flat_Scene, p, n: Vec3, eps: f32, dir: Vec3) -> Vec3 {
	vis := Vec3{1, 1, 1}
	o := p + n * eps
	for _ in 0 ..< 4 {
		h, ok := hit_copy(fs, Ray{o, dir}, 1e-4)
		if !ok do break
		if h.transmission <= 0 do return {0, 0, 0}
		vis *= h.color
		o = h.point + dir * 1e-4
	}
	return vis
}

@(private)
in_shadow :: proc(fs: ^Flat_Scene, p, n: Vec3, eps: f32, dir: Vec3) -> bool {
	v := shadow_vis(fs, p, n, eps, dir)
	return v.x + v.y + v.z <= 0
}

// A shadow ray starts this far above the surface. It follows the coordinate size,
// because f32 loses precision far from the origin, but stays small enough for a
// one-centimetre object at x = 5000.
surface_offset :: proc(p: Vec3) -> f32 {
	return 0.0001 + 0.0000005 * max(abs(p.x), max(abs(p.y), abs(p.z)))
}

// A small path tracer. Direct sun light keeps plain scenes clean; the sky is only
// reached through diffuse bounces, and metal/glass add reflection and refraction.
MAX_BOUNCES :: 4
SUN_RADIUS  :: f32(0.02)
SKY_GAIN    :: f32(0.22)

@(private)
reflected :: proc(d, n: Vec3) -> Vec3 { return d - n * (2 * dot(d, n)) }

@(private)
random_unit :: proc(rng: ^maths.Rng) -> Vec3 {
	z := maths.rng_f32(rng) * 2 - 1
	a := maths.rng_f32(rng) * 2 * math.PI
	r := math.sqrt(max(0, 1 - z * z))
	return Vec3{r * math.cos(a), r * math.sin(a), z}
}

@(private)
fresnel_schlick :: proc(cos_theta, f0: f32) -> f32 {
	return f0 + (1 - f0) * math.pow(1 - clamp(cos_theta, 0, 1), 5)
}

@(private)
sun_sample :: proc(fs: ^Flat_Scene, sample: u64) -> Vec3 {
	// A small cone around the sun direction; the same direction is used for N.L and
	// the shadow ray, so penumbrae are real rather than a softening of the term.
	// Two golden-ratio sequences walk the disk over the 64 passes without noise.
	up := Vec3{0, 1, 0} if abs(fs.sun_dir.y) < 0.999 else Vec3{1, 0, 0}
	t := maths.normalize(maths.cross(up, fs.sun_dir))
	b := maths.cross(fs.sun_dir, t)
	f := f64(sample)
	u1 := f32(f * 0.7548776662466927 - math.floor(f * 0.7548776662466927))
	u2 := f32(f * 0.5698402909980532 - math.floor(f * 0.5698402909980532))
	a := u2 * 2 * math.PI
	r := math.tan(SUN_RADIUS) * math.sqrt(u1)
	return maths.normalize(fs.sun_dir + t * (r * math.cos(a)) + b * (r * math.sin(a)))
}

// Cosine-weighted sky irradiance on a diffuse surface, from four fixed directions.
// This is the old sky ambient's job, but it comes from the sky gradient and still
// costs no random sample; the stochastic path then only carries object colour.
@(private)
sky_diffuse :: proc(fs: ^Flat_Scene, n: Vec3) -> Vec3 {
	up := Vec3{0, 1, 0} if abs(n.y) < 0.999 else Vec3{1, 0, 0}
	t := maths.normalize(maths.cross(up, n))
	b := maths.cross(n, t)
	z := math.sqrt(f32(0.5))
	r := math.sqrt(f32(0.5))
	sum := Vec3{}
	for k in 0 ..< 4 {
		phi := math.PI * 0.5 * f32(k) + math.PI * 0.25
		d := maths.normalize(t * (r * math.cos(phi)) + b * (r * math.sin(phi)) + n * z)
		sum += sky_color_at(fs, d)
	}
	return sum * (SKY_GAIN / 4)
}

// Returns the radiance along one camera ray. Recursion is capped by MAX_BOUNCES;
// there is no Russian roulette yet.

// ---------------------------------------------------------------- the read-only copy

@(private)
apply_patterns :: proc(fs: ^Flat_Scene) {
	for &sh in fs.shapes {
		if sh.mat >= 0 && sh.mat < len(fs.patterns) do sh.pattern = fs.patterns[sh.mat]
	}
	for &sh in fs.planes {
		if sh.mat >= 0 && sh.mat < len(fs.patterns) do sh.pattern = fs.patterns[sh.mat]
	}
	for &n in fs.nodes {
		if n.op == .Leaf && n.shape.mat >= 0 && n.shape.mat < len(fs.patterns) do n.shape.pattern = fs.patterns[n.shape.mat]
	}
}

@(private)
visible_node :: proc(s: ^scene.Scene, n: scene.Node) -> bool {
	if n.hidden do return false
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
			if _, is_op := p.kind.(scene.CSG_Op); is_op {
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
make_snapshot :: proc(w, h: int, s: ^scene.Scene, edit: u64, spare: ^Snapshot, use_bvh: bool, diffuse_bounce: bool, cache: ^[dynamic]Height_Cache, lamp_samples := 1, mesh_cache: ^[dynamic]Mesh_Cache = nil) -> ^Snapshot {
	snap := spare
	if snap == nil {
		snap = new(Snapshot)
		snap.w = w
		snap.h = h
		snap.accum = make([]Vec3, w * h)
		snap.partial = make([]Vec3, w * h)
	} else {
		// A spare avoids 5 MB of allocation when dragging restarts every frame. partial
		// does not need clearing: start_pass copies accum over it before any worker runs.
		if snap.mesh_cache != nil do free_meshes(&snap.scene, snap.mesh_cache)
		mem.set(&snap.accum[0], 0, len(snap.accum) * size_of(Vec3))
	}
	snap.refs = 1
	snap.edit = edit
	snap.height_cache = cache
	snap.mesh_cache = mesh_cache
	snap.next_retired = nil
	snap.scene.has_emitters = false
	snap.scene.has_glass = false
	snap.scene.diffuse_bounce = diffuse_bounce
	snap.scene.lamp_samples = lamp_samples
	delete(snap.scene.patterns)
	snap.scene.patterns = make([]Material_Pattern, len(s.materials))
	for m, i in s.materials do snap.scene.patterns[i] = m.pattern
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
	if eff_bvh {
		snap.scene.bvh, snap.scene.order = build_bvh(snap.scene.shapes)
	}
	snap.scene.has_sun = false
	if len(s.lights) > 0 {
		snap.scene.has_sun = true
		snap.scene.sun_dir = maths.normalize(s.lights[0].dir)
		snap.scene.sun_color = s.lights[0].color
	}
	snap.scene.sky = s.sky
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
	return snap
}

@(private)
free_snapshot :: proc(s: ^Snapshot) {
	free_heightfields(&s.scene, s.height_cache)
	free_meshes(&s.scene, s.mesh_cache)
	delete(s.scene.patterns)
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
	free(s)
}

@(private)
add_pass_blocks :: proc(r: ^Renderer, coarse: bool) {
	if !coarse {
		r.blocks[0] = 1
		r.block_count = 1
		return
	}
	maxdim := max(r.w, r.h)
	first := min(128, max(1, maxdim / 4))
	res := [4]int{first, max(1, maxdim / 4), max(1, maxdim / 2), maxdim}
	last := 1 << 30
	r.block_count = 0
	for v in res {
		if v <= 0 do continue
		b := (maxdim + v - 1) / v
		if b < 1 do b = 1
		if b > last do continue
		if r.block_count > 0 && r.blocks[r.block_count - 1] == b do continue
		if r.block_count >= len(r.blocks) do break
		r.blocks[r.block_count] = b
		r.block_count += 1
		last = b
	}
	if r.block_count == 0 {
		r.blocks[0] = 1
		r.block_count = 1
	}
}

@(private)
free_pass_jobs :: proc(r: ^Renderer) {
	p := &r.retired_jobs
	for p^ != nil {
		if sync.atomic_load(&p^.refs) == 0 {
			dead := p^
			p^ = dead.next_retired
			free(dead)
		} else {
			p = &p^.next_retired
		}
	}
}

// A new pass and its workers. The workers pull tiles from an atomic counter, so the
// owner adds only one small task per worker, no matter how many tiles there are.
@(private)
start_pass :: proc(r: ^Renderer, index: int) {
	block := 1
	if index < r.block_count do block = r.blocks[index]
	tx := (r.w + TILE - 1) / TILE
	ty := (r.h + TILE - 1) / TILE

	job := new(PassJob)
	job.snap = r.snap
	job.edit = r.snap.edit
	job.token = sync.atomic_load(r.edit_now)
	job.live = r.edit_now
	job.pass = index
	job.block = block
	job.seed = hash3(r.seed, u64(index), 0) if block > 1 else hash3(r.seed, u64(r.full_samples), 1)
	job.sample = index if block > 1 else r.full_samples
	job.total = tx * ty
	job.refs = 1
	r.pass_job = job

	// A coarse look replaces the picture, and the first full pass starts from zero.
	// Later full passes add to a copy of the completed picture; the end swaps, in O(1).
	if len(r.snap.accum) > 0 {
		if block > 1 || r.full_samples == 0 {
			mem.set(&r.snap.partial[0], 0, len(r.snap.partial) * size_of(Vec3))
		} else {
			mem.copy(&r.snap.partial[0], &r.snap.accum[0], len(r.snap.accum) * size_of(Vec3))
		}
	}
	for _ in 0 ..< r.workers {
		sync.atomic_add(&job.refs, 1)
		sync.atomic_add(&r.snap.refs, 1)
		thread.pool_add_task(r.pool, context.allocator, pass_task, rawptr(job), index)
	}
	sync.atomic_sub(&job.refs, 1)   // the owner's reference
}

// ---------------------------------------------------------------- workers

@(private)
pass_task :: proc(task: thread.Task) {
	job := cast(^PassJob)task.data
	snap := job.snap
	for sync.atomic_load(job.live) == job.token {
		i := sync.atomic_add(&job.next_tile, 1)
		if i >= job.total do break
		render_tile(job, snap, i)
		sync.atomic_add(&job.tiles_done, 1)
	}
	sync.atomic_sub(&job.refs, 1)
	sync.atomic_sub(&snap.refs, 1)
}

@(private)
render_tile :: proc(job: ^PassJob, snap: ^Snapshot, index: int) {
	fs := &snap.scene
	aspect := f32(snap.w) / f32(snap.h)
	tx := (snap.w + TILE - 1) / TILE
	x0 := (index % tx) * TILE
	y0 := (index / tx) * TILE
	x1 := min(x0 + TILE, snap.w)
	y1 := min(y0 + TILE, snap.h)
	block := job.block
	if block < 1 do block = 1

	if block == 1 {
		for y in y0 ..< y1 {
			if sync.atomic_load(job.live) != job.token do return
			for x in x0 ..< x1 {
				rng := maths.rng_seed(hash3(job.seed, u64(x), u64(y)))
				jx := f32(x) + maths.rng_f32(&rng)
				jy := f32(y) + maths.rng_f32(&rng)
				ray := scene.camera_ray(fs.camera, jx / f32(snap.w), jy / f32(snap.h), aspect)
				snap.partial[y * snap.w + x] += radiance(fs, ray, &rng, u64(job.sample))
			}
		}
		return
	}

	// A coarse look is one ray per block: every pixel of the block gets that colour.
	by := (y0 / block) * block
	for by < y1 {
		if sync.atomic_load(job.live) != job.token do return
		bh := min(block, snap.h - by)
		bx := (x0 / block) * block
		for bx < x1 {
			bw := min(block, snap.w - bx)
			ry0 := max(y0, by)
			ry1 := min(y1, by + bh)
			rx0 := max(x0, bx)
			rx1 := min(x1, bx + bw)
			if rx0 < rx1 && ry0 < ry1 {
				rng := maths.rng_seed(hash3(job.seed, u64(bx), u64(by)))
				jx := f32(bx) + maths.rng_f32(&rng) * f32(bw)
				jy := f32(by) + maths.rng_f32(&rng) * f32(bh)
				ray := scene.camera_ray(fs.camera, jx / f32(snap.w), jy / f32(snap.h), aspect)
				c := radiance(fs, ray, &rng, u64(job.sample))
				for yy in ry0 ..< ry1 {
					for xx in rx0 ..< rx1 do snap.partial[yy * snap.w + xx] += c
				}
			}
			bx += block
		}
		by += block
	}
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

// ---------------------------------------------------------------- the public surface

Quality :: enum { Draft, Normal, Fine }

quality_options :: proc(q: Quality) -> (scale: int, refine: bool, max_passes: int, lamp_samples: int, diffuse_bounce: bool) {
	switch q {
	case .Draft:  return 2, false, 16, 1, false
	case .Normal: return 1, false, MAX_PASSES, 1, false
	case .Fine:   return 1, false, 128, 2, false   // four lamp samples took 200 s on the lamp example for little gain
	}
	return 1, false, MAX_PASSES, 1, false
}

make_renderer_quality :: proc(w, h: int, q: Quality) -> Renderer {
	scale, refine, passes, lamps, diffuse := quality_options(q)
	settle := q == .Normal
	return make_renderer(w, h, true, true, passes, 0, diffuse, scale, refine, 4, settle, lamps)
}

make_renderer :: proc(w, h: int, coarse := true, bvh := true, max_passes := MAX_PASSES, seed: u64 = 0, diffuse_bounce := false, scale := 1, refine := false, draft_passes := 4, settle := true, lamp_samples := 1) -> Renderer {
	s := scale
	if s != 2 && s != 4 do s = 1
	tw := max(1, w / s)
	th := max(1, h / s)
	r := Renderer{w = tw, h = th, out_w = w, out_h = h, scale = s, base_scale = s}
	r.workers = max(1, os.get_processor_core_count() - 1)
	r.use_bvh = bvh
	r.max_passes = max_passes
	r.seed = seed
	r.diffuse_bounce = diffuse_bounce
	r.refine = refine
	r.draft_passes = max(1, draft_passes)
	r.coarse = coarse
	r.settle = settle
	r.lamp_samples = 1 if lamp_samples != 2 && lamp_samples != 4 else lamp_samples
	r.spare = new(Snapshot)
	r.spare.w = tw
	r.spare.h = th
	r.spare.accum = make([]Vec3, tw * th)
	r.spare.partial = make([]Vec3, tw * th)
	// Touch both buffers once here, not on the first frame inside step.
	mem.set(&r.spare.accum[0], 0, len(r.spare.accum) * size_of(Vec3))
	mem.set(&r.spare.partial[0], 0, len(r.spare.partial) * size_of(Vec3))
	r.edit_now = new(u64)
	r.tex_generation = texture.texture_cache_generation()
	r.pool = new(thread.Pool)
	thread.pool_init(r.pool, context.allocator, r.workers)
	thread.pool_start(r.pool)
	add_pass_blocks(&r, coarse)
	if s > 1 {
		r.bx0 = make([]int, w); r.bx1 = make([]int, w); r.bwx = make([]f32, w)
		ratio_x := f32(tw) / f32(w)
		ratio_y := f32(th) / f32(h)
		for x in 0 ..< w {
			fx := (f32(x) + 0.5) * ratio_x - 0.5
			x0 := clamp(int(math.floor(fx)), 0, tw - 1)
			r.bx0[x] = x0
			r.bx1[x] = min(x0 + 1, tw - 1)
			r.bwx[x] = clamp(fx - f32(x0), 0, 1)
		}
		r.by0 = make([]int, h); r.by1 = make([]int, h); r.bwy = make([]f32, h)
		for y in 0 ..< h {
			fy := (f32(y) + 0.5) * ratio_y - 0.5
			y0 := clamp(int(math.floor(fy)), 0, th - 1)
			r.by0[y] = y0
			r.by1[y] = min(y0 + 1, th - 1)
			r.bwy[y] = clamp(fy - f32(y0), 0, 1)
		}
	}
	return r
}

destroy :: proc(r: ^Renderer) {
	if r.edit_now != nil do sync.atomic_store(r.edit_now, ~u64(0))
	if r.snap != nil {
		sync.atomic_sub(&r.snap.refs, 1)
		r.snap.next_retired = r.retired
		r.retired = r.snap
		r.snap = nil
	}
	if r.pool != nil {
		thread.pool_finish(r.pool)
		thread.pool_destroy(r.pool)
		free(r.pool)
		r.pool = nil
	}
	for r.retired != nil {
		s := r.retired
		r.retired = s.next_retired
		free_snapshot(s)
	}
	for r.retired_jobs != nil {
		j := r.retired_jobs
		r.retired_jobs = j.next_retired
		free(j)
	}
	if r.pass_job != nil {
		free(r.pass_job)
		r.pass_job = nil
	}
	if r.spare != nil {
		free_snapshot(r.spare)
		r.spare = nil
	}
	free_height_cache(&r.height_cache)
	free_mesh_cache(&r.mesh_cache)
	delete(r.preview)
	for &f in r.settle_frames do delete(f.samples)
	delete(r.bx0); delete(r.bx1); delete(r.bwx)
	delete(r.by0); delete(r.by1); delete(r.bwy)
	if r.edit_now != nil {
		free(r.edit_now)
		r.edit_now = nil
	}
}

// How many full-resolution samples are in the picture (the coarse looks are not counted).
samples :: proc(r: ^Renderer) -> int { return r.full_samples }

@(private)
settle_check :: proc(r: ^Renderer) -> bool {
	if !r.settle || r.scale != 1 || r.full_samples < 8 || r.snap == nil do return false
	nx := (r.w + 3) / 4
	ny := (r.h + 3) / 4
	cur := &r.settle_frames[r.full_samples % 5]
	if len(cur.samples) != nx * ny {
		delete(cur.samples)
		cur.samples = make([]u32, nx * ny)
	}
	inv := 1 / f32(r.full_samples)
	for sy in 0 ..< ny {
		for sx in 0 ..< nx {
			cur.samples[sy * nx + sx] = maths.pack_rgb(r.snap.accum[(sy * 4) * r.w + sx * 4] * inv)
		}
	}
	cur.pass = r.full_samples
	cur.valid = true
	old := &r.settle_frames[(r.full_samples - 4) % 5]
	if !old.valid || old.pass != r.full_samples - 4 do return false
	differ := 0
	for p, i in cur.samples {
		q := old.samples[i]
		if abs(int(p >> 16 & 0xff) - int(q >> 16 & 0xff)) > 1 ||
		   abs(int(p >> 8 & 0xff) - int(q >> 8 & 0xff)) > 1 ||
		   abs(int(p & 0xff) - int(q & 0xff)) > 1 {
			differ += 1
		}
	}
	return differ * 1000 < len(cur.samples)
}

progress :: proc(r: ^Renderer) -> f32 {
	if r.settled do return 1
	if r.refine && r.base_scale > 1 {
		if !r.refined {
			return 0.5 * min(1, f32(r.full_samples) / f32(r.draft_passes))
		}
		return 0.5 + 0.5 * min(1, f32(r.full_samples) / f32(max(r.max_passes, 1)))
	}
	return min(1, f32(r.full_samples) / f32(max(r.max_passes, 1)))
}

done :: proc(r: ^Renderer) -> bool {
	if r.refine && !r.refined && r.scale > 1 do return false
	return r.started && (r.settled || r.full_samples >= r.max_passes) && r.pass_job == nil
}

// Completed tasks stay in the pool until popped; pop them so the list does not grow.
@(private)
collect_done :: proc(r: ^Renderer) {
	for {
		_, ok := thread.pool_pop_done(r.pool)
		if !ok do break
	}
}

@(private)
free_retired :: proc(r: ^Renderer) {
	p := &r.retired
	for p^ != nil {
		if sync.atomic_load(&p^.refs) == 0 {
			dead := p^
			p^ = dead.next_retired
			if r.spare == nil && dead.w == r.w && dead.h == r.h {
				if dead.mesh_cache != nil do free_meshes(&dead.scene, dead.mesh_cache)
				dead.mesh_cache = nil
				r.spare = dead
			} else {
				free_snapshot(dead)
			}
		} else {
			p = &p^.next_retired
		}
	}
	prune_mesh_cache(&r.mesh_cache)
}

// Call once a frame. Starts a new picture when the scene changed, collects what is
// finished, and advances to the next pass. It hands out at most one task per worker.
step :: proc(r: ^Renderer, s: ^scene.Scene) -> bool {
	if r.pool == nil do return false

	changed := false
	gen := texture.texture_cache_generation()
	tex_changed := r.tex_generation != gen
	if tex_changed {
		r.tex_generation = gen
		// Only a geometry that actually holds ^Texture pointers must restart; scenes with
		// no textured mesh (and tests clearing the cache elsewhere) keep rendering.
		has_tex := false
		for c in r.mesh_cache {
			for t in c.geom.textures do if t != nil {
				has_tex = true
				break
			}
			if has_tex do break
		}
		if !has_tex do tex_changed = false
	}
	restarted := !r.started || r.seen_edit != s.edit_count || tex_changed
	if restarted {
		if r.refine && r.base_scale > 1 && r.seen_edit != s.edit_count && (r.scale != r.base_scale || r.refined) {
			if r.spare != nil {
				free_snapshot(r.spare)
				r.spare = nil
			}
			delete(r.preview)
			r.preview = nil
			r.scale = r.base_scale
			r.w = max(1, r.out_w / r.base_scale)
			r.h = max(1, r.out_h / r.base_scale)
			r.refined = false
			r.passes = 0
			r.full_samples = 0
			add_pass_blocks(r, r.coarse)
		}
		r.started = true
		r.seen_edit = s.edit_count
		r.passes = 0
		r.full_samples = 0
		r.settled = false
		for &f in r.settle_frames do f.valid = false

		old := r.snap
		r.job_token += 1
		sync.atomic_store(r.edit_now, r.job_token)
		r.snap = make_snapshot(r.w, r.h, s, s.edit_count, r.spare, r.use_bvh, r.diffuse_bounce, &r.height_cache, r.lamp_samples, &r.mesh_cache)
		r.spare = nil
		if old != nil {
			sync.atomic_sub(&old.refs, 1)
			old.next_retired = r.retired
			r.retired = old
		}
		if r.pass_job != nil {
			r.pass_job.next_retired = r.retired_jobs
			r.retired_jobs = r.pass_job
			r.pass_job = nil
		}
		start_pass(r, 0)
		changed = true
		// A whole pass can finish between start_pass and the check below, so the call
		// that restarts deliberately does not publish or advance a pass. The next step
		// does; passes == 0 right after an edit is then guaranteed, not timing-dependent.
	}

	collect_done(r)
	free_retired(r)
	free_pass_jobs(r)

	job := r.pass_job
	if !restarted && job != nil && sync.atomic_load(&job.tiles_done) >= job.total && sync.atomic_load(&job.refs) == 0 {
		r.snap.accum, r.snap.partial = r.snap.partial, r.snap.accum
		if job.block > 1 {
			r.passes = 1   // a coarse look replaces the previous one
		} else {
			r.full_samples += 1
			r.passes = r.full_samples
			if r.full_samples == 1 && r.preview != nil {
				delete(r.preview)
				r.preview = nil
			}
			if settle_check(r) do r.settled = true
		}
		job.next_retired = r.retired_jobs
		r.retired_jobs = job
		r.pass_job = nil
		draft_done := r.refine && !r.refined && r.scale > 1 && r.full_samples >= min(r.draft_passes, r.max_passes)
		if r.full_samples < r.max_passes && !draft_done && !r.settled {
			start_pass(r, job.pass + 1)
		}
		changed = true
	}
	if r.refine && !r.refined && r.scale > 1 && r.full_samples >= min(r.draft_passes, r.max_passes) && r.pass_job == nil {
		// Keep the draft visible until the first full-resolution pass lands.
		if len(r.preview) != r.out_w * r.out_h {
			delete(r.preview)
			r.preview = make([]u32, r.out_w * r.out_h)
		}
		resolve(r, r.preview)
		r.draft_samples = r.full_samples
		r.refined = true
		r.settled = false
		for &f in r.settle_frames do f.valid = false
		if r.spare != nil {
			free_snapshot(r.spare)
			r.spare = nil
		}
		r.w = r.out_w
		r.h = r.out_h
		r.scale = 1
		r.passes = 0
		r.full_samples = 0
		r.started = false
		// Jump straight to the full-resolution pass; the preview covers the gap.
		r.blocks[0] = 1
		r.block_count = 1
		return step(r, s)
	}
	return changed
}

// Write what there is so far as 0x00RRGGBB pixels.
resolve :: proc(r: ^Renderer, out: []u32) {
	if r.snap == nil {
		for &p in out do p = 0
		return
	}
	if len(out) < r.out_w * r.out_h do return
	if r.refined && r.scale == 1 && r.full_samples == 0 && r.preview != nil {
		copy(out[:r.out_w * r.out_h], r.preview)
		return
	}
	inv := 1 / f32(max(r.passes, 1))
	tw, th := r.w, r.h
	if r.scale == 1 {
		for y in 0 ..< r.out_h {
			for x in 0 ..< r.out_w {
				out[y * r.out_w + x] = maths.pack_rgb(r.snap.accum[y * tw + x] * inv)
			}
		}
		return
	}
	for y in 0 ..< r.out_h {
		y0, y1 := r.by0[y], r.by1[y]
		wy := r.bwy[y]
		for x in 0 ..< r.out_w {
			x0, x1 := r.bx0[x], r.bx1[x]
			wx := r.bwx[x]
			c00 := r.snap.accum[y0 * tw + x0]
			c10 := r.snap.accum[y0 * tw + x1]
			c01 := r.snap.accum[y1 * tw + x0]
			c11 := r.snap.accum[y1 * tw + x1]
			c := (c00 * (1 - wx) + c10 * wx) * (1 - wy) + (c01 * (1 - wx) + c11 * wx) * wy
			out[y * r.out_w + x] = maths.pack_rgb(c * inv)
		}
	}
}


