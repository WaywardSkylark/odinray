// SPDX-License-Identifier: GPL-2.0-or-later
// Recipes: a model made from a starting shape and a few numbers (copies in a row, a circle or a
// grid, a smoothed shape, a pipe along points, a spring). The recipe stays with the mesh, so its
// numbers can be changed later and the faces are made again. It remembers a hash of the faces it
// made: once they are changed by hand the hash no longer fits and the recipe counts as over
// (undoing the change makes it fit again), so no editing tool has to know about recipes.
package scene

import "core:hash"
import "core:math"
import "core:math/linalg"
import "core:slice"
import "core:strings"

Recipe_Kind :: enum u8 { None, Row, Circle, Grid, Smooth, Pipe, Spring, Nodes }   // Nodes: a graph of the Shape nodes window

// The places of the numbers in Recipe.values, by kind. RECIPE_FIELDS has their names and limits.
ROW_COPIES, ROW_X, ROW_Y, ROW_Z :: 0, 1, 2, 3
CIRCLE_COPIES, CIRCLE_RADIUS, CIRCLE_RISE, CIRCLE_TURN :: 0, 1, 2, 3
GRID_ACROSS, GRID_DEEP, GRID_X, GRID_Z :: 0, 1, 2, 3
SMOOTH_LEVEL :: 0
PIPE_WIDTH, PIPE_SIDES, PIPE_THICK, PIPE_FLAT, PIPE_ROUND :: 0, 1, 2, 3, 4
SPCIRCLE_TURNS, SPCIRCLE_RADIUS, SPCIRCLE_HEIGHT, SPCIRCLE_WIDTH, SPCIRCLE_SIDES :: 0, 1, 2, 3, 4
RECIPE_VALUES :: 5

Recipe :: struct {
	kind:    Recipe_Kind,
	values:  [RECIPE_VALUES]f32,
	// What it starts from: a shape's points, corners and faces, or a pipe's drawn points alone.
	points:  [dynamic]Vec3,
	corners: [dynamic]Mesh_Corner,
	faces:   [dynamic]Mesh_Face,
	text:    string,   // of Nodes: the graph, which makes the shape on its own; owned
	made:    u64,   // mesh_faces_hash of what it made
	checked: u64,   // 1 + the Mesh.version `live` was worked out for; 0: not yet
	live:    bool,
}

Recipe_Field :: struct {
	name, tip:       string,
	low, high, step: f32,   // step: the change for each pixel dragged
	whole:           bool,
}

@(rodata)
RECIPE_FIELDS := [Recipe_Kind][RECIPE_VALUES]Recipe_Field{
	.None = {},
	.Row = {
		{"Copies", "How many in the row", 1, 200, 0.1, true},
		{"X apart", "How far each one is from the last, left to right", -1000, 1000, 0.02, false},
		{"Y apart", "How much higher each one is than the last", -1000, 1000, 0.02, false},
		{"Z apart", "How far each one is from the last, front to back", -1000, 1000, 0.02, false},
		{},
	},
	.Circle = {
		{"Copies", "How many round the circle", 1, 200, 0.1, true},
		{"Radius", "How far they are from the middle", 0, 1000, 0.02, false},
		{"Rise", "How much higher each one is than the last: spiral stairs", -1000, 1000, 0.01, false},
		{"Turn", "How far round they go, in degrees: 360 is once round", -7200, 7200, 1, false},
		{},
	},
	.Grid = {
		{"Across", "How many left to right", 1, 100, 0.1, true},
		{"Deep", "How many front to back", 1, 100, 0.1, true},
		{"X apart", "How far apart left to right", -1000, 1000, 0.02, false},
		{"Z apart", "How far apart front to back", -1000, 1000, 0.02, false},
		{},
	},
	.Smooth = {{"Level", "How round: each level makes four times the faces", 1, 3, 0.02, true}, {}, {}, {}, {}},
	.Pipe = {
		{"Width", "How wide it is", 0.01, 100, 0.01, false},
		{"Sides", "How many sides round it", 3, 32, 0.1, true},
		{"Thick", "How thick the flat ribbon is", 0.005, 100, 0.005, false},
		{"Flat", "A flat ribbon, like a road or a belt, in place of a round pipe", 0, 1, 1, true},
		{"Curved", "Curve smoothly through the points, or go straight from one to the next", 0, 1, 1, true},
	},
	.Spring = {
		{"Turns", "How many times it goes round", 0.25, 50, 0.02, false},
		{"Radius", "How far the wire is from the middle", 0.01, 1000, 0.01, false},
		{"Height", "How tall it is", 0, 1000, 0.02, false},
		{"Width", "How thick the wire is", 0.005, 100, 0.005, false},
		{"Sides", "How many sides round the wire", 3, 32, 0.1, true},
	},
	.Nodes = {},
}

RECIPE_MAX_CORNERS :: 800_000   // about 200,000 four-sided faces
RECIPE_TOO_BIG :: "That would make too many faces"
SPCIRCLE_STEPS :: 24   // pieces in one turn
CURVE_STEPS :: 8     // pieces between two drawn points

recipe_clone :: proc(r: Recipe) -> Recipe {
	out := r
	out.points, out.corners, out.faces = nil, nil, nil
	append(&out.points, ..r.points[:])
	append(&out.corners, ..r.corners[:])
	append(&out.faces, ..r.faces[:])
	out.text = strings.clone(r.text)
	return out
}

recipe_destroy :: proc(r: ^Recipe) {
	delete(r.points)
	delete(r.corners)
	delete(r.faces)
	delete(r.text)
	r^ = {}
}

@(private)
recipe_bytes :: proc(r: Recipe) -> int {
	return len(r.points) * size_of(Vec3) + len(r.corners) * size_of(Mesh_Corner) + len(r.faces) * size_of(Mesh_Face) + len(r.text)
}

// Keep each number inside its field's limits, and whole where it has to be.
recipe_clamp :: proc(kind: Recipe_Kind, values: [RECIPE_VALUES]f32) -> [RECIPE_VALUES]f32 {
	out := values
	for &v, i in out {
		f := RECIPE_FIELDS[kind][i]
		if math.is_nan(v) || math.is_inf(v) do v = f.low
		v = clamp(v, f.low, f.high)
		if f.whole do v = math.round(v)
	}
	return out
}

// A number that changes with the points, corners and faces.
mesh_faces_hash :: proc(m: Mesh) -> u64 {
	h := hash.fnv64a(slice.to_bytes(m.positions[:]))
	h = hash.fnv64a(slice.to_bytes(m.corners[:]), h)
	for f in m.faces {   // number by number: the struct has padding
		row := [4]u32{f.first, f.count, u32(f.group), u32(f.smooth)}
		h = hash.fnv64a(slice.to_bytes(row[:]), h)
	}
	return h
}

// Whether the mesh is still what its recipe made, so the recipe's numbers can be changed.
recipe_live :: proc(m: ^Mesh) -> bool {
	r := &m.recipe
	if r.kind == .None do return false
	if r.checked != m.version + 1 {
		r.live = len(m.bones) == 0 && len(m.frames) == 0 && mesh_faces_hash(m^) == r.made
		r.checked = m.version + 1
	}
	return r.live
}

@(private = "file")
copy_shape :: proc(out: ^Mesh, r: Recipe, turn: matrix[3, 3]f32, move: Vec3) {
	base, first := u32(len(out.positions)), u32(len(out.corners))
	for p in r.points do append(&out.positions, turn * p + move)
	for c in r.corners {
		c := c
		c.vertex += base
		append(&out.corners, c)
	}
	for f in r.faces {
		f := f
		f.first += first
		append(&out.faces, f)
	}
}

// The faces a recipe makes: a mesh of points, corners and faces alone. The message says why not.
recipe_build :: proc(r: Recipe) -> (out: Mesh, message: string) {
	v := recipe_clamp(r.kind, r.values)
	ONE :: matrix[3, 3]f32{1, 0, 0, 0, 1, 0, 0, 0, 1}
	copies := 1
	#partial switch r.kind {
	case .Row, .Circle: copies = int(v[0])
	case .Grid:       copies = int(v[GRID_ACROSS]) * int(v[GRID_DEEP])
	case .Smooth:     copies = 1 << (2 * uint(v[SMOOTH_LEVEL]))   // every corner becomes a face of four, then four of those
	}
	if len(r.corners) * copies > RECIPE_MAX_CORNERS do return {}, RECIPE_TOO_BIG
	switch r.kind {
	case .None, .Nodes:   // shapenodes.mesh_from_text makes the second
		return {}, "Nothing to make"
	case .Row:
		for i in 0 ..< copies do copy_shape(&out, r, ONE, Vec3{v[ROW_X], v[ROW_Y], v[ROW_Z]} * f32(i))
	case .Grid:
		// Centred, so the model's own place is the middle of the grid.
		half := Vec3{(v[GRID_ACROSS] - 1) * v[GRID_X], 0, (v[GRID_DEEP] - 1) * v[GRID_Z]} / 2
		for z in 0 ..< int(v[GRID_DEEP]) do for x in 0 ..< int(v[GRID_ACROSS]) {
			copy_shape(&out, r, ONE, Vec3{f32(x) * v[GRID_X], 0, f32(z) * v[GRID_Z]} - half)
		}
	case .Circle:
		// Once round or more, the last stops one step short of the first; an arc has one at each end.
		gaps := copies if abs(v[CIRCLE_TURN]) >= 360 else max(copies - 1, 1)
		for i in 0 ..< copies {
			turn := linalg.matrix3_rotate_f32(math.to_radians(v[CIRCLE_TURN]) * f32(i) / f32(gaps), {0, 1, 0})
			copy_shape(&out, r, turn, turn * Vec3{v[CIRCLE_RADIUS], 0, 0} + Vec3{0, v[CIRCLE_RISE] * f32(i), 0})
		}
	case .Smooth:
		copy_shape(&out, r, ONE, {})
		mesh_weld(&out, 1e-5)   // a glTF model has its points once for each face: smoothed so, it would come apart
		for &f in out.faces do f.smooth = true
		for _ in 0 ..< int(v[SMOOTH_LEVEL]) do mesh_smooth(&out)
	case .Pipe:
		path := curve_through(r.points[:]) if v[PIPE_ROUND] != 0 else r.points[:]
		if v[PIPE_FLAT] != 0 {
			w, h := v[PIPE_WIDTH] / 2, v[PIPE_THICK] / 2
			mesh_sweep(&out, path, {{w, -h}, {w, h}, {-w, h}, {-w, -h}}, false)
		} else {
			mesh_sweep(&out, path, circle_outline(v[PIPE_WIDTH] / 2, int(v[PIPE_SIDES])), true)
		}
	case .Spring:
		steps := max(int(math.ceil(v[SPCIRCLE_TURNS] * SPCIRCLE_STEPS)), 2)
		path := make([]Vec3, steps + 1, context.temp_allocator)
		for &p, i in path {
			t := f32(i) / f32(steps)
			a := t * v[SPCIRCLE_TURNS] * math.TAU
			p = {v[SPCIRCLE_RADIUS] * math.cos(a), v[SPCIRCLE_HEIGHT] * t, v[SPCIRCLE_RADIUS] * math.sin(a)}
		}
		mesh_sweep(&out, path, circle_outline(v[SPCIRCLE_WIDTH] / 2, int(v[SPCIRCLE_SIDES])), true)
	}
	if len(out.faces) == 0 {
		mesh_destroy(&out)
		return {}, "Draw at least two points, apart from each other" if r.kind == .Pipe else "Nothing to make"
	}
	return out, ""
}

@(private = "file")
circle_outline :: proc(radius: f32, sides: int) -> [][2]f32 {
	out := make([][2]f32, sides, context.temp_allocator)
	for &p, i in out {
		a := math.TAU * f32(i) / f32(sides)
		p = {radius * math.cos(a), radius * math.sin(a)}
	}
	return out
}

// A smooth curve through every point (Catmull-Rom). Temp memory.
@(private = "file")
curve_through :: proc(points: []Vec3) -> []Vec3 {
	n := len(points)
	if n < 3 do return points
	out := make([dynamic]Vec3, context.temp_allocator)
	for i in 0 ..< n - 1 {
		b, c := points[i], points[i + 1]
		a := points[i - 1] if i > 0 else b * 2 - c
		d := points[i + 2] if i + 2 < n else c * 2 - b
		for k in 0 ..< CURVE_STEPS {
			t := f32(k) / CURVE_STEPS
			append(&out, 0.5 * (b * 2 + (c - a) * t + (a * 2 - b * 5 + c * 4 - d) * t * t + (b * 3 - a - c * 3 + d) * t * t * t))
		}
	}
	append(&out, points[n - 1])
	return out[:]
}

// Run a closed outline (counter-clockwise, seen looking back along the way) along a path, with a
// flat cap at each end. Bends are mitred, so the shape keeps its width round them. A path with no
// length adds nothing.
@(private = "file")
mesh_sweep :: proc(m: ^Mesh, along: []Vec3, outline: [][2]f32, smooth: bool) {
	path := make([dynamic]Vec3, context.temp_allocator)
	for p in along do if len(path) == 0 || linalg.length(p - path[len(path) - 1]) > 1e-4 do append(&path, p)
	n, sides := len(path), len(outline)
	if n < 2 || sides < 3 do return
	round: f32
	low, high := outline[0], outline[0]
	for p, i in outline {
		round += linalg.length(outline[(i + 1) % sides] - p)
		low, high = linalg.min(low, p), linalg.max(high, p)
	}

	base := u32(len(m.positions))
	dir := linalg.normalize(path[1] - path[0])
	across := linalg.cross(Vec3{0, 1, 0}, dir)   // level, so a ribbon drawn on the ground lies flat
	across = linalg.normalize(across) if linalg.length(across) > 1e-3 else Vec3{1, 0, 0}
	for p, i in path {
		next := linalg.normalize(path[i + 1] - p) if i + 1 < n else dir
		plane := dir + next
		plane = linalg.normalize(plane) if linalg.length(plane) > 1e-3 else dir
		slope := linalg.dot(dir, plane)
		up := linalg.cross(dir, across)
		for o in outline {
			off := across * o.x + up * o.y
			// Slide it along the way onto the bend's middle plane; a hairpin is left square instead.
			if slope > 0.35 do off -= dir * (linalg.dot(off, plane) / slope)
			append(&m.positions, p + off)
		}
		if linalg.dot(dir, next) > -0.999 do across = linalg.quaternion_mul_vector3(linalg.quaternion_between_two_vector3(dir, next), across)
		across = linalg.normalize(across - next * linalg.dot(across, next))   // no drift over a long path
		dir = next
	}
	way: f32
	for i in 0 ..< n - 1 {
		after := way + linalg.length(path[i + 1] - path[i])
		u := f32(0)
		for p, k in outline {
			q := (k + 1) % sides
			u2 := u + linalg.length(outline[q] - p)
			a, b := base + u32(i * sides), base + u32((i + 1) * sides)
			uvs := [4][2]f32{{u, way} / round, {u2, way} / round, {u2, after} / round, {u, after} / round}
			mesh_add_face(m, {a + u32(k), a + u32(q), b + u32(q), b + u32(k)}, uvs[:], 0, smooth)
			u = u2
		}
		way = after
	}
	ring := make([]u32, sides, context.temp_allocator)
	uvs := make([][2]f32, sides, context.temp_allocator)
	for start in ([2]bool{true, false}) {
		for k in 0 ..< sides {
			at := sides - 1 - k if start else k
			ring[k] = base + u32(at if start else (n - 1) * sides + at)
			uvs[k] = (outline[at] - low) / round
		}
		mesh_add_face(m, ring, uvs, 0, false)
	}
}

// The numbers a recipe starts with, to suit the size of what it is used on.
recipe_start_values :: proc(kind: Recipe_Kind, size: Vec3) -> (v: [RECIPE_VALUES]f32) {
	tidy :: proc(x: f32) -> f32 { return max(math.round(x * 10) / 10, 0.1) }
	switch kind {
	case .None, .Nodes:
	case .Row:    v = {4, tidy(size.x * 1.5), 0, 0, 0}
	case .Circle:   v = {8, tidy(max(size.x, size.z) * 2), 0, 360, 0}
	case .Grid:   v = {3, 3, tidy(size.x * 1.5), tidy(size.z * 1.5), 0}
	case .Smooth: v = {2, 0, 0, 0, 0}
	case .Pipe:   v = {0.4, 12, 0.05, 0, 1}
	case .Spring: v = {5, 0.6, 2, 0.16, 8}
	}
	return recipe_clamp(kind, v)
}

// Put a recipe (now the mesh's own) and the faces it makes into a mesh. The mesh keeps its groups
// and pictures. When it can't be made the mesh stays as it was, and the message says why.
recipe_apply :: proc(m: ^Mesh, recipe: Recipe) -> string {
	r := recipe
	r.values = recipe_clamp(r.kind, r.values)
	made, message := recipe_build(r)
	if message != "" {
		recipe_destroy(&r)
		return message
	}
	recipe_put(m, r, made)
	return ""
}

// The same with the faces already made; both become the mesh's own.
recipe_put :: proc(m: ^Mesh, recipe: Recipe, faces: Mesh) {
	r, made := recipe, faces
	m.positions, made.positions = made.positions, m.positions
	m.corners, made.corners = made.corners, m.corners
	m.faces, made.faces = made.faces, m.faces
	mesh_destroy(&made)
	recipe_destroy(&m.recipe)
	m.version += 1
	r.made, r.checked = mesh_faces_hash(m^), 0
	m.recipe = r
}

// Start a recipe on a mesh, as one undo step. Row, Circle and Grid take each other's place on the
// one thing that is copied; anything else starts from the faces as they are now.
recipe_start :: proc(s: ^Scene, h: ^History, id: Mesh_ID, kind: Recipe_Kind) -> string {
	m := find_mesh(s, id)
	if m == nil do return "Click a thing first"
	if len(m.bones) > 0 || len(m.frames) > 0 || len(m.keys) > 0 do return "An animated model can't be built on"
	COPIES :: bit_set[Recipe_Kind]{.Row, .Circle, .Grid}
	r: Recipe
	if recipe_live(m) && kind in COPIES && m.recipe.kind in COPIES {
		if m.recipe.kind == kind do return ""
		r = recipe_clone(m.recipe)
	} else {
		append(&r.points, ..m.positions[:])
		append(&r.corners, ..m.corners[:])
		append(&r.faces, ..m.faces[:])
		for &c in r.corners do c.light_uv, c.color = {}, {}   // light baked for the one thing is wrong for its copies
	}
	r.kind = kind
	low, high := Vec3(math.F32_MAX), Vec3(-math.F32_MAX)
	for p in r.points do low, high = linalg.min(low, p), linalg.max(high, p)
	r.values = recipe_start_values(kind, high - low)
	before := mesh_edit_begin(s, id)
	if message := recipe_apply(m, r); message != "" {
		mesh_destroy(&before)
		return message
	}
	delete(m.lightmap)
	m.lightmap = ""
	mesh_edit_commit(s, h, id, before)
	return ""
}

// Change a live recipe's numbers, and a pipe's points when given, as one undo step; while
// `dragging`, changes fold into the last step.
recipe_change :: proc(s: ^Scene, h: ^History, id: Mesh_ID, values: [RECIPE_VALUES]f32, points: []Vec3 = nil, dragging := false) -> string {
	m := find_mesh(s, id)
	if m == nil || !recipe_live(m) do return "Edited by hand: its numbers are fixed now"
	values := recipe_clamp(m.recipe.kind, values)
	if values == m.recipe.values && (points == nil || slice.equal(points, m.recipe.points[:])) do return ""
	r := recipe_clone(m.recipe)
	r.values = values
	if points != nil && r.kind == .Pipe {
		clear(&r.points)
		append(&r.points, ..points)
	}
	before := mesh_edit_begin(s, id)
	if message := recipe_apply(m, r); message != "" {
		mesh_destroy(&before)
		return message
	}
	mesh_edit_commit(s, h, id, before, dragging)
	return ""
}

// Let go of the recipe and keep the faces it made, as one undo step.
recipe_keep :: proc(s: ^Scene, h: ^History, id: Mesh_ID) {
	m := find_mesh(s, id)
	if m == nil || m.recipe.kind == .None do return
	before := mesh_edit_begin(s, id)
	recipe_destroy(&m.recipe)
	m.version += 1
	mesh_edit_commit(s, h, id, before)
}
