// SPDX-License-Identifier: GPL-2.0-or-later
// Game-agnostic level description built from a scene: convex solids, spawn points and lights.
// A game package turns this into its own map and data files; the scene and its types stay
// unaware of any particular game format.
package levels

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strings"
import "src:maths"
import "src:scene"

DEFAULT_MAX_TERRAIN_CELLS :: 8   // per axis: a 129 x 129 grid becomes 8 x 8 cells (128 prisms)
MAX_SOLID_FACES :: 64
TERRAIN_BASE :: f32(-1)          // scene units below the terrain's zero height

Material :: struct {
	color:        scene.Vec3,
	pattern:      scene.Pattern,
	changed_look: bool,   // an edited look supersedes an imported shader
	roughness:    f32,
	transmission: f32,   // how see-through: 0 solid, 1 clear glass; each game shows what it can
	metal:        f32,   // 1 for chrome/gold and other mirror-like materials
	graph:        scene.Graph,   // its nodes, when it has any; colour and metal are then their averages
	own:          Own_Texture,   // in place of a pattern: a texture the game has already
	glows:        bool,   // it gives off light
	model:        bool,   // its picture is a model's own: tinted by the colour, as the renderer does
}

// A texture that stays in the game's files: a level only says its name.
Own_Texture :: struct {
	name:  string,    // as a level of that game writes it; kept for the run
	size:  [2]int,    // texels
	scale: f32,       // it covers twice this many odinray units, as a pattern's tile does
}

Face :: struct {
	normal: scene.Vec3,
	point:  scene.Vec3,
	skin:   int,   // 0, or 1 + its place in Level.skins: a picture of the model's own
}

// A convex solid, given by its outward face planes in world space.
Solid :: struct {
	faces:      [MAX_SOLID_FACES]Face,
	face_count: int,
	material:   int,   // index into Level.materials, or -1 for a solid with no material
	surface:    scene.Game_Surface,   // game collision/surface type, applied to every face
	start:      scene.Vec3,   // where its material's pattern starts, a tile's middle there
	detail:     bool,   // part of a model: solid, but not worth a game's working out what can be seen past it
}

Spawn :: struct {
	position: scene.Vec3,
	forward:  scene.Vec3,   // horizontal unit vector
}

Level_Item :: struct {
	kind:     scene.Item_Kind,
	position: scene.Vec3,
}

// A jump pad: its floor centre and where the player should land (at standing height).
Jump :: struct {
	position: scene.Vec3,
	landing:  scene.Vec3,
}

// A teleporter: its floor centre, and where it sends the player (at standing height), facing
// `forward`, a horizontal unit vector.
Teleport :: struct {
	position:    scene.Vec3,
	destination: scene.Vec3,
	forward:     scene.Vec3,
}

Point_Light :: struct {
	position:   scene.Vec3,
	color:      scene.Vec3,   // hue with the largest component at 1
	brightness: f32,          // largest emission component
	aim:        scene.Vec3,   // a spot lamp's way, with spot its cone's half-angle in radians
	spot:       f32,          // 0: all round
}

Sun :: struct {
	dir:   scene.Vec3,   // unit vector pointing from the scene toward the light
	color: scene.Vec3,
}

// A curved primitive recorded alongside its brush solid so patch-capable targets (Quake III
// and OpenArena) can emit rounded patch meshes while Quake and Quake II keep brushes.
Curve_Kind :: enum { Sphere, Cylinder, Cone }

Curve :: struct {
	kind:      Curve_Kind,
	transform: scene.Transform,   // world transform of the scene node
	radius:    f32,
	height:    f32,               // 0 for a sphere
	material:  int,               // index into Level.materials
	solid:     int,               // index in Level.solids for the curve's brush, or -1 if none
	surface:   scene.Game_Surface,
}

Skipped_Counts :: struct {
	spheres, tori, booleans, meshes, planes: int,
	unlinked: int,   // jump pads and teleporters whose arrival is gone
	start_place: bool,   // no player start, and no floor with room for one
}

Describe_Options :: struct {
	keep_roughness: bool,   // affects whether surfaces can share a game material
	max_terrain_cells: int,   // 0 uses DEFAULT_MAX_TERRAIN_CELLS
}

Level :: struct {
	materials:       [dynamic]Material,
	solids:          [dynamic]Solid,
	skins:           [dynamic]Skin,     // the models' own pictures on the solids' faces
	skins_unread:    [dynamic]string,   // the ones that can't be read
	skins_used:      bool,              // by the game written: see use_skins
	curves:          [dynamic]Curve,
	spawns:          [dynamic]Spawn,
	items:           [dynamic]Level_Item,
	jumps:           [dynamic]Jump,
	teleports:       [dynamic]Teleport,
	lights:          [dynamic]Point_Light,
	sun:             Sun,
	have_sun:        bool,
	surfaces_used:   [scene.Game_Surface]int,   // exported solids per non-solid game surface
	background_color: scene.Vec3,
	background_horizon: scene.Vec3,
	sky:             scene.Sky,
	have_bounds:     bool,
	have_geometry:   bool,
	lo, hi:          scene.Vec3,   // world-space bounds of solids, spawns and lights
	skipped:         Skipped_Counts,
	skipped_message: string,
	props:           [dynamic]Prop,
	props_written:   int,   // of them, how many the export kept as they are
	models_left_out: string,   // the part of it about models, for a game with a message of its own
	terrain_prisms:  int,
	asset_dir:       string,   // set by an export from the level's file name; see asset_dir()
}

// A model that can't be made of solids, for a game that takes models as they are. The mesh is one
// part at the size and turn it has in the level, around `middle`.
Prop :: struct {
	why:      string,   // "Tree (it isn't closed: 14 open edges)"
	mesh:     scene.Mesh,
	middle:   scene.Vec3,
	start:    scene.Vec3,   // as a solid's
	material: int,
	surface:  scene.Game_Surface,
	pictures: [dynamic]u32,      // by its faces' group: 0 for the material (the first), else a picture of its own
	unread:   [dynamic]string,   // its pictures that can't be read
}

destroy_level :: proc(l: ^Level) {
	delete(l.materials)
	delete(l.solids)
	delete(l.skins)
	for name in l.skins_unread do delete(name)
	delete(l.skins_unread)
	delete(l.sky.image)
	delete(l.curves)
	delete(l.spawns)
	delete(l.items)
	delete(l.jumps)
	delete(l.teleports)
	delete(l.lights)
	delete(l.skipped_message)
	delete(l.models_left_out)
	for &p in l.props {
		scene.mesh_destroy(&p.mesh)
		delete(p.why)
		delete(p.pictures)
		for name in p.unread do delete(name)
		delete(p.unread)
	}
	delete(l.props)
}

@(private)
xf_point :: proc(xf: scene.Transform, local: scene.Vec3) -> scene.Vec3 {
	return xf.position + linalg.quaternion_mul_vector3(xf.rotation, local * xf.scale)
}

// The world transform of the arrival `id`, if it is an arrival still in the scene.
@(private)
arrival_xform :: proc(s: ^scene.Scene, id: scene.Node_ID) -> (scene.Transform, bool) {
	n := scene.find_node(s, id)
	if n == nil || n.reference || node_hidden(s, n) do return {}, false
	if _, ok := n.kind.(scene.Arrival); !ok do return {}, false
	return scene.node_world_xform(s, n), true
}

@(private)
node_hidden :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	if n.hidden || n.reference do return true
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := scene.find_node(s, cur)
		if p == nil do break
		if p.hidden do return true
		cur = p.parent
	}
	return false
}

@(private)
under_boolean :: proc(s: ^scene.Scene, n: ^scene.Node) -> bool {
	cur := n.parent
	for _ in 0 ..< len(s.nodes) {
		if cur == 0 do break
		p := scene.find_node(s, cur)
		if p == nil do break
		if _, is_op := p.kind.(scene.CSG_Op); is_op do return true
		cur = p.parent
	}
	return false
}

@(private)
include_point :: proc(l: ^Level, p: scene.Vec3) {
	if !l.have_bounds {
		l.lo, l.hi, l.have_bounds = p, p, true
		return
	}
	l.lo = {min(l.lo.x, p.x), min(l.lo.y, p.y), min(l.lo.z, p.z)}
	l.hi = {max(l.hi.x, p.x), max(l.hi.y, p.y), max(l.hi.z, p.z)}
}

// Add a convex polygon face. n is the Newell normal of the polygon; it is turned away from the
// solid's centroid so any winding (and mirrored scales) still give outward planes.
@(private)
add_face :: proc(l: ^Level, solid: ^Solid, pts: []scene.Vec3, centroid: scene.Vec3, surface := scene.Game_Surface.Solid) {
	if len(pts) < 3 do return
	solid.surface = surface
	n: scene.Vec3
	fc: scene.Vec3
	for p in pts {
		include_point(l, p)
		fc += p
	}
	fc /= f32(len(pts))
	for i in 0 ..< len(pts) {
		a := pts[i]
		c := pts[(i + 1) % len(pts)]
		n.x += (a.y - c.y) * (a.z + c.z)
		n.y += (a.z - c.z) * (a.x + c.x)
		n.z += (a.x - c.x) * (a.y + c.y)
	}
	if maths.dot(n, fc - centroid) < 0 do n = -n
	length := maths.length(n)
	if length < 1e-9 do return
	n /= length
	if solid.face_count >= len(solid.faces) do return
	solid.faces[solid.face_count] = Face{normal = n, point = fc}
	solid.face_count += 1
	l.have_geometry = true
}

@(private)
record_solid :: proc(l: ^Level, solid: Solid) {
	if solid.face_count <= 0 do return
	append(&l.solids, solid)
	if solid.surface != .Solid do l.surfaces_used[solid.surface] += 1
}

@(private)
add_box :: proc(l: ^Level, xf: scene.Transform, size: scene.Vec3, material: int, surface := scene.Game_Surface.Solid) {
	h := size * 0.5
	local := [8]scene.Vec3{
		{-h.x, -h.y, -h.z}, { h.x, -h.y, -h.z}, { h.x,  h.y, -h.z}, {-h.x,  h.y, -h.z},
		{-h.x, -h.y,  h.z}, { h.x, -h.y,  h.z}, { h.x,  h.y,  h.z}, {-h.x,  h.y,  h.z},
	}
	q: [8]scene.Vec3
	centroid: scene.Vec3
	for c, i in local {
		q[i] = xf_point(xf, c)
		centroid += q[i]
	}
	centroid /= 8
	faces := [6][4]int{
		{0, 1, 2, 3}, {4, 5, 6, 7},
		{0, 1, 5, 4}, {3, 2, 6, 7},
		{0, 4, 7, 3}, {1, 2, 6, 5},
	}
	solid: Solid
	solid.material = material
	for f in faces {
		pts: [4]scene.Vec3
		for k in 0 ..< 4 do pts[k] = q[f[k]]
		add_face(l, &solid, pts[:], centroid, surface)
	}
	record_solid(l, solid)
}

@(private)
add_cylinder :: proc(l: ^Level, xf: scene.Transform, radius, height: f32, material: int, surface := scene.Game_Surface.Solid, sides := scene.SHAPE_DETAIL_DEFAULT_SEGMENTS) {
	n := clamp(sides, 3, MAX_SOLID_FACES - 2)
	bottom := make([dynamic]scene.Vec3, 0, n, context.temp_allocator)
	top := make([dynamic]scene.Vec3, 0, n, context.temp_allocator)
	centroid: scene.Vec3
	for i in 0 ..< n {
		a := math.PI * 2 * f32(i) / f32(n)
		lb := scene.Vec3{radius * math.cos(a), -height * 0.5, radius * math.sin(a)}
		lt := scene.Vec3{radius * math.cos(a),  height * 0.5, radius * math.sin(a)}
		append(&bottom, xf_point(xf, lb))
		append(&top, xf_point(xf, lt))
		centroid += bottom[i] + top[i]
	}
	centroid /= f32(n * 2)
	solid: Solid
	solid.material = material
	for i in 0 ..< n {
		j := (i + 1) % n
		pts := [4]scene.Vec3{bottom[i], bottom[j], top[j], top[i]}
		add_face(l, &solid, pts[:], centroid, surface)
	}
	add_face(l, &solid, bottom[:], centroid, surface)
	add_face(l, &solid, top[:], centroid, surface)
	record_solid(l, solid)
}

@(private)
add_cone :: proc(l: ^Level, xf: scene.Transform, radius, height: f32, material: int, surface := scene.Game_Surface.Solid, sides := scene.SHAPE_DETAIL_DEFAULT_SEGMENTS) {
	n := clamp(sides, 3, MAX_SOLID_FACES - 1)
	base := make([dynamic]scene.Vec3, 0, n, context.temp_allocator)
	centroid: scene.Vec3
	for i in 0 ..< n {
		a := math.PI * 2 * f32(i) / f32(n)
		local := scene.Vec3{radius * math.cos(a), -height * 0.5, radius * math.sin(a)}
		append(&base, xf_point(xf, local))
		centroid += base[i]
	}
	apex := xf_point(xf, {0, height * 0.5, 0})
	centroid = (centroid + apex) / f32(n + 1)
	solid: Solid
	solid.material = material
	for i in 0 ..< n {
		j := (i + 1) % n
		pts := [3]scene.Vec3{base[i], base[j], apex}
		add_face(l, &solid, pts[:], centroid, surface)
	}
	add_face(l, &solid, base[:], centroid, surface)
	record_solid(l, solid)
}

@(private)
add_prism :: proc(l: ^Level, top_arg, bottom_arg: [3]scene.Vec3, material: int, surface := scene.Game_Surface.Solid) {
	top := top_arg
	bottom := bottom_arg
	centroid: scene.Vec3
	for p in top do centroid += p
	for p in bottom do centroid += p
	centroid /= 6
	solid: Solid
	solid.material = material
	add_face(l, &solid, top[:], centroid, surface)
	add_face(l, &solid, bottom[:], centroid, surface)
	for i in 0 ..< 3 {
		j := (i + 1) % 3
		pts := [4]scene.Vec3{top[i], top[j], bottom[j], bottom[i]}
		add_face(l, &solid, pts[:], centroid, surface)
	}
	record_solid(l, solid)
}

// Only the top surface is raytraced, so the solid terrain is a slab of triangular prisms down
// to a fixed base.  Large height grids are sampled down to max_terrain_cells per axis so the
// description stays compact enough for real-time level formats.
@(private)
add_terrain :: proc(l: ^Level, xf: scene.Transform, sh: scene.Heightfield, material: int, max_cells: int, surface := scene.Game_Surface.Solid) {
	resx, resz := sh.res[0], sh.res[1]
	if resx < 2 || resz < 2 || len(sh.samples) < resx * resz do return
	cells := max_cells
	if cells <= 0 do cells = DEFAULT_MAX_TERRAIN_CELLS
	cells = max(cells, 1)
	stride_x := (resx - 2 + cells) / cells
	stride_z := (resz - 2 + cells) / cells
	if stride_x < 1 do stride_x = 1
	if stride_z < 1 do stride_z = 1
	nx := (resx - 1 + stride_x - 1) / stride_x
	nz := (resz - 1 + stride_z - 1) / stride_z
	for j in 0 ..< nz {
		iz0 := j * stride_z
		iz1 := min(iz0 + stride_z, resz - 1)
		for i in 0 ..< nx {
			ix0 := i * stride_x
			ix1 := min(ix0 + stride_x, resx - 1)
			if ix1 <= ix0 || iz1 <= iz0 do continue
			h00 := sh.samples[iz0 * resx + ix0] * sh.size.y
			h10 := sh.samples[iz0 * resx + ix1] * sh.size.y
			h01 := sh.samples[iz1 * resx + ix0] * sh.size.y
			h11 := sh.samples[iz1 * resx + ix1] * sh.size.y
			x0 := (f32(ix0) / f32(resx - 1) - 0.5) * sh.size.x
			x1 := (f32(ix1) / f32(resx - 1) - 0.5) * sh.size.x
			z0 := (f32(iz0) / f32(resz - 1) - 0.5) * sh.size.z
			z1 := (f32(iz1) / f32(resz - 1) - 0.5) * sh.size.z
			p00 := xf_point(xf, {x0, h00, z0})
			p10 := xf_point(xf, {x1, h10, z0})
			p01 := xf_point(xf, {x0, h01, z1})
			p11 := xf_point(xf, {x1, h11, z1})
			b00 := xf_point(xf, {x0, TERRAIN_BASE, z0})
			b10 := xf_point(xf, {x1, TERRAIN_BASE, z0})
			b01 := xf_point(xf, {x0, TERRAIN_BASE, z1})
			b11 := xf_point(xf, {x1, TERRAIN_BASE, z1})
			add_prism(l, {p00, p10, p11}, {b00, b10, b11}, material, surface)
			add_prism(l, {p00, p11, p01}, {b00, b11, b01}, material, surface)
			l.terrain_prisms += 2
		}
	}
}

@(private)
horizontal :: proc(v: scene.Vec3) -> scene.Vec3 {
	f := scene.Vec3{v.x, 0, v.z}
	length := maths.length(f)
	if length < 1e-5 do return {1, 0, 0}
	return f / length
}

@(private)
spawn_facing :: proc(xf: scene.Transform) -> scene.Vec3 {
	fwd := linalg.quaternion_mul_vector3(xf.rotation, scene.Vec3{1, 0, 0})
	return horizontal(fwd)
}

SPAWN_CLEARANCE :: f32(1)   // odinray units kept between a spawn and solid content

// Whether a player at p would start in or touching a solid or a sphere.
@(private)
spawn_blocked :: proc(l: ^Level, p: scene.Vec3) -> bool {
	for &sol in l.solids {
		if sol.surface == .No_Collision do continue
		inside := sol.face_count > 0
		for f in sol.faces[:sol.face_count] {
			if linalg.dot(p - f.point, f.normal) >= SPAWN_CLEARANCE {
				inside = false
				break
			}
		}
		if inside do return true
	}
	for c in l.curves {
		if c.kind != .Sphere do continue   // cylinders and cones also have a solid
		sc := c.transform.scale
		r := c.radius * max(abs(sc.x), abs(sc.y), abs(sc.z))
		if linalg.length(p - c.transform.position) < r + SPAWN_CLEARANCE do return true
	}
	return false
}

@(private)
camera_facing :: proc(s: ^scene.Scene) -> scene.Vec3 {
	return horizontal(s.camera.target - scene.camera_eye(s.camera))
}

@(private)
// area: the glowing surface area; a shape of unknown area (plane, terrain, torus, mesh) gives
// its emission's own brightness.
collect_light :: proc(l: ^Level, position, emission: scene.Vec3, area: f32 = 0) {
	mx := max(emission.x, max(emission.y, emission.z))
	if mx <= 1e-5 do return
	append(&l.lights, Point_Light{
		position = position,
		color = emission / mx,
		brightness = mx * area * LIGHT_PER_AREA if area > 0 else mx,
	})
}

// "models left out: Tree (it isn't closed: 14 open edges), ..." or "".
models_message :: proc(left_out: []string) -> string {
	SHOWN :: 4
	if len(left_out) == 0 do return ""
	names := strings.join(left_out[:min(len(left_out), SHOWN)], ", ", context.temp_allocator)
	if len(left_out) <= SHOWN do return fmt.aprintf("models left out: %s", names)
	return fmt.aprintf("models left out: %s and %d more", names, len(left_out) - SHOWN)
}

@(private)
add_to_models_message :: proc(l: ^Level, more: string) {
	if more == "" do return
	models := l.models_left_out
	l.models_left_out = strings.join({models, more} if models != "" else {more}, "; ")
	delete(models)
}

// Name the models a game leaves out after all, in place of the ones that can't be solids.
name_models_left_out :: proc(l: ^Level, left_out: []string) {
	delete(l.models_left_out)
	delete(l.skipped_message)
	l.models_left_out = models_message(left_out)
	add_to_models_message(l, unread_message(l))
	l.skipped_message = skipped_message(l.skipped, l.models_left_out)
}

@(private)
skipped_message :: proc(sk: Skipped_Counts, models := "") -> string {
	parts: [dynamic]string
	parts.allocator = context.temp_allocator
	add :: proc(parts: ^[dynamic]string, n: int, name: string) {
		if n <= 0 do return
		append(parts, fmt.tprintf("%d %s", n, name))
	}
	add(&parts, sk.tori, "torus")
	add(&parts, sk.booleans, "boolean")
	add(&parts, sk.unlinked, "jump pad or teleporter with no arrival")
	models := models
	if sk.start_place {
		NONE :: "no floor near where the camera looks has room for a player: the start is above everything"
		models = NONE if models == "" else fmt.tprintf("%s; %s", models, NONE)
	}
	if len(parts) == 0 do return strings.clone(models) if models != "" else ""
	b := strings.builder_make(context.allocator)
	if models != "" do fmt.sbprintf(&b, "%s; ", models)
	strings.write_string(&b, "skipped: ")
	for p, i in parts {
		if i > 0 do strings.write_string(&b, ", ")
		strings.write_string(&b, p)
	}
	return strings.to_string(b)
}

// Turn a scene into a plain level description.  Hidden nodes and shapes inside booleans are
// left out; unsupported shape kinds are counted in skipped_message.
describe_scene :: proc(s: ^scene.Scene, options := Describe_Options{}) -> Level {
	l: Level
	l.materials.allocator = context.allocator
	l.solids.allocator = context.allocator
	l.curves.allocator = context.allocator
	l.spawns.allocator = context.allocator
	l.items.allocator = context.allocator
	l.jumps.allocator = context.allocator
	l.teleports.allocator = context.allocator
	l.lights.allocator = context.allocator
	l.background_color = s.sky.top
	l.background_horizon = s.sky.horizon
	l.sky = s.sky
	l.sky.image = strings.clone(s.sky.image)
	glows := make([]scene.Vec3, len(s.materials), context.temp_allocator)
	for &m, i in s.materials {
		append(&l.materials, Material{color = m.color, pattern = m.pattern, roughness = m.roughness if options.keep_roughness else 0, transmission = m.transmission, metal = m.metal, graph = m.graph})
		glows[i] = m.emission
		if m.graph.count > 0 do glows[i] = graph_average(&l.materials[i], m)
		l.materials[i].glows = max(glows[i].x, glows[i].y, glows[i].z) > 1e-5
	}
	planes: [dynamic]Plane_Info
	planes.allocator = context.allocator
	defer delete(planes)
	pending_lights: [dynamic]Pending_Light
	pending_lights.allocator = context.allocator
	defer delete(pending_lights)

	left_out := make([dynamic]string, context.temp_allocator)   // each model that can't be made of solids, and why
	for &n in s.nodes {
		if n.reference || node_hidden(s, &n) || n.game_surface == .Left_Out do continue
		if _, is_op := n.kind.(scene.CSG_Op); is_op {
			if !under_boolean(s, &n) do l.skipped.booleans += 1
			continue
		}
		if under_boolean(s, &n) do continue
		xf := scene.node_world_xform(s, &n)
		first_solid, first_prop := len(l.solids), len(l.props)
		defer if s.level.shape_patterns {
			for &solid in l.solids[first_solid:] do solid.start = xf.position
			for &prop in l.props[first_prop:] do prop.start = xf.position
		}
		kind := n.kind
		switch k in kind {
		case scene.Shape:
			segments := scene.shape_detail_segments(n.detail)
			is_default_detail := segments == scene.SHAPE_DETAIL_DEFAULT_SEGMENTS
			orig_mi := int(n.material)
			emission: scene.Vec3
			emits := false
			if orig_mi >= 0 && orig_mi < len(s.materials) {
				emission = glows[orig_mi]
				emits = max(emission.x, max(emission.y, emission.z)) > 1e-5
			}
			mi := orig_mi
			if mi < 0 || mi >= len(l.materials) do mi = 0
			surface := n.game_surface
			switch sh in k {
			case scene.Box:
				before := len(l.solids)
				add_box(&l, xf, sh.size, mi, surface)
				if emits do append(&pending_lights, Pending_Light{kind = .Box, xf = xf, emission = emission, size = sh.size, solid = before if len(l.solids) > before else -1})
			case scene.Cylinder:
				before := len(l.solids)
				export_sides := 16 if is_default_detail else segments
				add_cylinder(&l, xf, sh.radius, sh.height, mi, surface, export_sides)
				solid := before if len(l.solids) > before else -1
				append(&l.curves, Curve{kind = .Cylinder, transform = xf, radius = sh.radius, height = sh.height, material = mi, solid = solid, surface = surface})
				if emits do append(&pending_lights, Pending_Light{kind = .Cylinder, xf = xf, emission = emission, radius = sh.radius, height = sh.height, solid = solid})
			case scene.Cone:
				before := len(l.solids)
				export_sides := 16 if is_default_detail else segments
				add_cone(&l, xf, sh.radius, sh.height, mi, surface, export_sides)
				solid := before if len(l.solids) > before else -1
				append(&l.curves, Curve{kind = .Cone, transform = xf, radius = sh.radius, height = sh.height, material = mi, solid = solid, surface = surface})
				if emits do append(&pending_lights, Pending_Light{kind = .Cone, xf = xf, emission = emission, radius = sh.radius, height = sh.height, solid = solid})
			case scene.Heightfield:
				add_terrain(&l, xf, sh, mi, options.max_terrain_cells, surface)
				if emits do append(&pending_lights, Pending_Light{kind = .Other, xf = xf, emission = emission, solid = -1})
			case scene.Sphere:
				before := len(l.solids)
				// A glowing sphere is a lamp: its light entity sits at the centre, and a brush around it
				// would leave the whole level unlit, so it keeps no brush.
				around := SPHERE_AROUND
				rings := SPHERE_RINGS
				if !is_default_detail {
					around, rings = scene.shape_detail_counts(k, segments)
				}
				if !emits do add_sphere(&l, xf, sh.radius, mi, surface, around, rings)
				append(&l.curves, Curve{kind = .Sphere, transform = xf, radius = sh.radius, height = 0, material = mi, solid = before if len(l.solids) > before else -1, surface = surface})
				if emits do append(&pending_lights, Pending_Light{kind = .Sphere, xf = xf, emission = emission, radius = sh.radius, solid = -1})
			case scene.Torus:
				l.skipped.tori += 1
				if emits do append(&pending_lights, Pending_Light{kind = .Other, xf = xf, emission = emission, solid = -1})
			case scene.Mesh_Ref:
				before := len(l.solids)
				why := "its model is missing"
				model := scene.find_mesh(s, sh.mesh)
				if model != nil && model.stand_in && model.version == model.saved do model = nil   // changed by hand, it is the scene's own
				if model != nil do why = add_model(&l, xf, model, mi, surface)
				if why != "" {
					l.skipped.meshes += 1
					why = fmt.tprintf("%s (%s)", n.name, why)
					append(&left_out, why)
					if model == nil {
						append(&l.props, Prop{why = strings.clone(why)})
					} else {
						append(&l.props, make_prop(xf, model, mi, surface, why))
						prop := &l.props[len(l.props) - 1]
						for v in prop.mesh.positions do include_point(&l, prop.middle + v)
					}
				}
				// a light inside its own solid would light nothing: over the model then
				if emits {
					if len(l.solids) > before && spawn_blocked(&l, xf.position) do xf.position.y = l.hi.y + SPAWN_CLEARANCE
					append(&pending_lights, Pending_Light{kind = .Other, xf = xf, emission = emission, solid = -1})
				}
			case scene.Plane:
				append(&planes, Plane_Info{xf = xf, material = mi, surface = surface})
				if emits do append(&pending_lights, Pending_Light{kind = .Other, xf = xf, emission = emission, solid = -1})
			}
		case scene.Player_Start:
			append(&l.spawns, Spawn{position = xf.position, forward = spawn_facing(xf)})
		case scene.Item:
			append(&l.items, Level_Item{kind = k.kind, position = xf.position})
		case scene.Jump_Pad:
			if at, ok := arrival_xform(s, k.landing); ok {
				append(&l.jumps, Jump{position = xf.position, landing = at.position})
			} else {
				l.skipped.unlinked += 1
			}
		case scene.Teleporter:
			if at, ok := arrival_xform(s, k.destination); ok {
				append(&l.teleports, Teleport{position = xf.position, destination = at.position, forward = spawn_facing(at)})
			} else {
				l.skipped.unlinked += 1
			}
		case scene.Arrival:   // written with its jump pad or teleporter
		case scene.Lamp:
			mx := max(k.color.x, k.color.y, k.color.z)
			if mx > 1e-5 && k.brightness > 0 {
				append(&l.lights, Point_Light{position = xf.position, color = k.color / mx, brightness = k.brightness * mx * LAMP_LIGHT,
					aim = scene.lamp_aim(xf.rotation), spot = k.spot})
			}
		case scene.Group:
		case scene.CSG_Op:
		}
	}
	// Projected plane slabs cover authored solids, curves, spawns, items and lights; the made-up
	// start below does not stretch a lone plane away from its own origin. Pending
	// lights use their shape centres here; their resolved positions stay within the slab margin.
	content_lo, content_hi := l.lo, l.hi
	have_content := l.have_bounds
	for c in l.curves do plane_include_curve(&content_lo, &content_hi, &have_content, c)
	for sp in l.spawns do plane_include(&content_lo, &content_hi, &have_content, sp.position)
	for it in l.items do plane_include(&content_lo, &content_hi, &have_content, it.position)
	for j in l.jumps {
		plane_include(&content_lo, &content_hi, &have_content, j.position)
		plane_include(&content_lo, &content_hi, &have_content, j.landing)
	}
	for t in l.teleports {
		plane_include(&content_lo, &content_hi, &have_content, t.position)
		plane_include(&content_lo, &content_hi, &have_content, t.destination)
	}
	for li in l.lights do plane_include(&content_lo, &content_hi, &have_content, li.position)
	for pl in pending_lights do plane_include(&content_lo, &content_hi, &have_content, pl.xf.position)
	// Spawns and items are part of the content bounds even when there is no solid geometry. Add floor
	// slabs first so a glowing solid resting on a plane sees the slab as blocked ground.
	for sp in l.spawns do include_point(&l, sp.position)
	for it in l.items do include_point(&l, it.position)
	for j in l.jumps {
		include_point(&l, j.position)
		include_point(&l, j.landing)
	}
	for t in l.teleports {
		include_point(&l, t.position)
		include_point(&l, t.destination)
	}
	add_plane_slabs(&l, planes[:], content_lo, content_hi, have_content, s.level.shape_patterns)
	if len(l.spawns) == 0 {
		at, found := start_place(&l, s.camera.target)
		if !found {
			// inside something the bot compilers have no open space to start from: over everything then
			at = s.camera.target
			if have_content do at.y = content_hi.y + SPAWN_CLEARANCE
			l.skipped.start_place = true
		}
		append(&l.spawns, Spawn{position = at, forward = camera_facing(s)})
		include_point(&l, at)
	}
	resolve_pending_lights(&l, pending_lights[:])
	for li in l.lights do include_point(&l, li.position)

	if len(s.lights) > 0 {
		light := s.lights[0]
		dir_len := maths.length(light.dir)
		mx := max(light.color.x, max(light.color.y, light.color.z))
		if dir_len > 1e-9 && mx > 0 {
			l.sun = Sun{dir = light.dir / dir_len, color = light.color}
			l.have_sun = true
		}
	}
	l.models_left_out = models_message(left_out[:])
	l.skipped_message = skipped_message(l.skipped, l.models_left_out)
	return l
}
