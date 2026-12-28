// SPDX-License-Identifier: GPL-2.0-or-later
// The progressive raytracer: a coarse first look, then jittered passes on a small thread pool.
package trace

import "core:math/linalg"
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
	part:   Mesh_Part,
	mesh:   ^Mesh_Geometry,
	scale:  Vec3,
	rot:     quaternion128,
	inv_rot: quaternion128,
	color:   Vec3,
	emission: Vec3,
	local:   Vec3,
	mat:     int,
	node:    u32,   // the scene node this shape came from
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
	has_csg:   bool,   // when true, nodes/roots hold the booleans; the shapes outside them are in shapes and planes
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
	emitters:  []^Flat_Shape,   // the glowing shapes, then the glowing parts of booleans
	diffuse_bounce: bool,
	bake:      bool,   // lightmap bake: the sky arrives only through rays that escape (see bake_prepare)
	no_shadows: bool,  // Prelight without shadows: the sun and lamps reach every point that faces them
	has_glass: bool,
	lamp_samples: int,
	lamp_exhaustive: bool,   // sample every lamp (tests and reference); false = importance sampled
	lamps:    []Flat_Lamp,   // Lamp nodes, sampled at every diffuse hit
	patterns: []Material_Pattern,
	graphs:   map[[2]u32]Graph_Use,   // by scene node and material, only for materials with a graph
	graph_materials: []scene.Material,   // the scene's, copied when one of them has a graph
	sun_dir:   Vec3,
	sun_color: Vec3,
	sky:       scene.Sky,
	sky_pic:   texture.Sky_Picture,   // the snapshot's own copy of the sky's pictures
	sky_soft:  [SKY_SOFT_H][SKY_SOFT_W]Vec3,   // the picture blurred, for the light it gives: see sky_soften
	camera:    scene.Camera,
}

// What a hit needs to work out its node's material graph.
Graph_Use :: struct {
	mat:  int,
	rot:  quaternion128,
	over: f32,   // a terrain's size, 0 for other shapes
}

// A Lamp node in world space: where it is, the way a spot points, and its colour, brightness, size and cone.
Flat_Lamp :: struct {
	pos, aim: Vec3,
	lamp:     scene.Lamp,
	// Cheap importance-sampling weight terms, filled once when the snapshot is made.
	power:    f32,   // brightness times the brightest colour channel
	radius2:  f32,
	cos_inner, cos_outer: f32,
	spot_on:  bool,
}

// What a ray found. Tests use this too, so the hit code has one home.
Hit :: struct {
	t:       f32,
	point:   Vec3,
	normal:  Vec3,
	shadow_normal: Vec3,   // geometric surface normal for shadow/glass offsets (heightfields, meshes)
	shadow_eps:    f32,
	uv:      [2]f32,
	picture: ^texture.Texture,   // mesh group texture, nil for untextured hits
	mask:    ^texture.Texture,   // the group's painted finish, nil for none
	glow:    Vec3,               // painted glow: seen over the light the surface sends back
	color:   Vec3,
	emission: Vec3,
	local:   Vec3,
	mat:     int,   // the material hit; set with node
	node:    u32,   // the scene node hit, for the outline's id picture; set where the nearest hit is chosen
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
Snapshot :: struct {
	w, h:  int,
	scene: Flat_Scene,
	accum:   []Vec3,   // completed passes, owned by the main thread
	partial: []Vec3,   // the pass in flight, written only by workers
	ids:     []u32,    // the node under each pixel's centre, 0 for sky; filled by the first full pass when the outline is on
	tiles:   []Tile,   // how many passes each tile has, and its noise (tiles.odin)
	seen:    [][3]u16, // the picture when a tile's noise was last measured, as shown, times 65535
	guides:  []Guide,  // the noise filter's (clean.odin), empty until it is wanted: what each pixel shows,
	noise:   []f32,    // how noisy it still is,
	work:    [2][]Vec3,
	shown:   []Vec3,   // and the last filtered picture, owned by the main thread
	edit:    u64,      // the edit_count this copy was made from
	generation: u64,   // the scene identity this copy was made from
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
	pixel_seed: u64,   // the same in every full pass: a pixel's passes are spread together
	block: int,
	total: int,

	clean_first, clean_rounds: int,   // the rounds of clean_tile after the pass, 0 for none
	max_passes: int,
	trace_ns, clean_ns: i64,   // atomic: the workers' time on each
	wake:  sync.Futex,     // changes when a round is done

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
	settle:      bool,   // tiles with no noise left to see stop
	lamp_samples: int,
	lamp_exhaustive: bool,
	finished:    bool,
	preview:     []u32,
	passes:      int,   // samples shown by resolve: one coarse look, or full passes
	full_samples: int,  // completed block=1 passes; the coarse looks do not count. A tile may have more or fewer (tiles.odin)
	max_passes:  int,
	clean:       bool,   // filter the noise out of a picture that isn't finished yet
	shown_pass:  int,    // the pass whose filtered picture is in snap.shown, 0 for none
	traced_ns, pass_ns, clean_ns: i64,   // the workers' time on passes since the last filtering, on the last pass, and on that filtering
	seed:        u64,
	diffuse_bounce: bool,
	has_glass: bool,
	seen_edit:   u64,
	seen_generation: u64,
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
