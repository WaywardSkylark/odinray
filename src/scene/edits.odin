// SPDX-License-Identifier: GPL-2.0-or-later
// Changing a node, with undo. An undo step holds one node's values before and after, never a copy of the scene.
package scene

import "core:math/linalg"
import "core:slice"
import "core:strings"
import "src:maths"

// What an edit can change about a node. Its name is not here yet.
Node_Values :: struct {
	parent:   Node_ID,
	xform:    Transform,
	kind:     Node_Kind,
	material: Material_ID,
	hidden:   bool,
	reference: bool,
	game_surface: Game_Surface,
	detail:   Shape_Detail,
}

// One changed 64x64 texture tile: pixels before and after a paint stroke.
Paint_Tile :: struct {
	x, y, w, h: int,
	before, after: []u8,
}

// One bone's pose before and after a pose drag: turn and move only, never a mesh copy.
Pose_Change :: struct {
	bone:        int,
	turn_before: quaternion128,
	turn_after:  quaternion128,
	move_before: Vec3,
	move_after:  Vec3,
}

// A terrain before or after a terrain-settings step. `samples` is nil unless that settings change
// replaced the sample grid (detail, flat, hills).
Terrain_State :: struct {
	res:       [2]int,
	size:      Vec3,
	seed:      u64,
	roughness: f32,
	sculpted:  bool,
	samples:   []f32,
}

// One undo step: a node's values, or (when is_material) a material's, or (when is_sky) the sky's, before and after.
Edit :: struct {
	node:          Node_ID,
	before, after: Node_Values,
	is_material:   bool,
	with_prev:     bool,   // part of one action with the step before it: they undo and redo together
	material:      Material_ID,
	material_before, material_after: Material,
	is_sky:        bool,
	sky_before, sky_after: Sky,
	is_sun:        bool,
	sun_before, sun_after: Light,
	is_render_mode: bool,
	render_before, render_after: Render_Mode,
	is_level:      bool,
	level_before, level_after: Level_Settings,
	is_budget:     bool,
	budget_before, budget_after: int,
	// A mesh step holds only the points it moved, so a big mesh does not make undo heavy.
	is_mesh:       bool,
	mesh:          Mesh_ID,
	points:        []u32,
	points_before, points_after: []Vec3,
	// A paint stroke holds only the 64x64 tiles it touched; the hook in src:paint writes them
	// into the painted texture, since scene does not import texture.
	is_paint: bool,
	paint_name: string,
	paint_tiles: []Paint_Tile,
	// A weight stroke holds only the points whose skins changed, never a copy of the mesh.
	is_weights:     bool,
	weight_points:  []u32,
	weights_before, weights_after: []Mesh_Skin,
	weights_created: bool,
	// A pose drag holds only the changed bones' turn/move before and after.
	is_pose:       bool,
	pose_changes:  []Pose_Change,
	// A terrain sculpt stroke holds only the changed sample indices and their before/after heights.
	is_terrain:      bool,
	terrain_node:    Node_ID,
	terrain_indices: []u32,
	terrain_before, terrain_after: []f32,
	terrain_sculpted_before, terrain_sculpted_after: bool,
	// A terrain settings step holds the settings and, when samples changed, both whole grids.
	is_terrain_shape: bool,
	terrain_shape_node: Node_ID,
	terrain_shape_before, terrain_shape_after: Terrain_State,
	// A mesh-shape step keeps only the changed slices of each Mesh array (see mesh_delta.odin).
	// mesh_before/mesh_after stay empty for older readers and weight/terrain checks.
	is_mesh_shape: bool,
	mesh_shape: Mesh_Shape_Delta,
	mesh_before, mesh_after: Mesh,
	is_name:       bool,
	name_before, name_after: string,
	is_tag:        bool,
	tag_before, tag_after: string,
}

// Steps [0, at) are done and can be undone; steps [at, len) were undone and can be redone.
History :: struct {
	edits:  [dynamic]Edit,
	at:     int,
	serial: u64,   // counts new steps; with `at`, tells whether anything changed since a save
}

history_destroy :: proc(h: ^History) {
	for e in h.edits do edit_free(e)
	delete(h.edits)
}

@(private)
edit_free :: proc(e: Edit) {
	delete(e.points)
	delete(e.points_before)
	delete(e.points_after)
	e := e
	mesh_shape_delta_destroy(&e.mesh_shape)
	mesh_destroy(&e.mesh_before)
	mesh_destroy(&e.mesh_after)
	delete(e.name_before)
	delete(e.name_after)
	delete(e.tag_before)
	delete(e.tag_after)
	delete(e.paint_name)
	delete(e.sky_before.image)
	delete(e.sky_after.image)
	for t in e.paint_tiles {
		delete(t.before)
		delete(t.after)
	}
	delete(e.paint_tiles)
	delete(e.weight_points)
	delete(e.weights_before)
	delete(e.weights_after)
	delete(e.pose_changes)
	delete(e.terrain_indices)
	delete(e.terrain_before)
	delete(e.terrain_after)
	delete(e.terrain_shape_before.samples)
	delete(e.terrain_shape_after.samples)
}

// Rename a node as one undo step. Does nothing for an empty or unchanged name.
rename_step :: proc(s: ^Scene, h: ^History, id: Node_ID, name: string) {
	n := find_node(s, id)
	if n == nil || name == "" || name == n.name do return
	drop_undone(h)
	append(&h.edits, Edit{is_name = true, node = id, name_before = strings.clone(n.name), name_after = strings.clone(name)})
	h.at += 1
	rename_node(s, id, name)
}

@(private)
apply_tag :: proc(s: ^Scene, id: Node_ID, tag: string) {
	n := find_node(s, id)
	if n == nil do return
	delete(n.tag)
	n.tag = strings.clone(tag)
	touch(s)
}

// Change which tag a child attaches at (or "" for none) as one undo step.
set_tag :: proc(s: ^Scene, h: ^History, id: Node_ID, tag: string) {
	n := find_node(s, id)
	if n == nil || n.tag == tag do return
	drop_undone(h)
	append(&h.edits, Edit{is_tag = true, node = id, tag_before = strings.clone(n.tag), tag_after = strings.clone(tag)})
	h.at += 1
	apply_tag(s, id, tag)
}

// Tools that add or remove faces work like this: take a snapshot with mesh_edit_begin, change
// the mesh in place, then mesh_edit_commit stores only the slices changed as one undo step.
mesh_edit_begin :: proc(s: ^Scene, id: Mesh_ID) -> Mesh {
	m := find_mesh(s, id)
	return mesh_clone(m^) if m != nil else Mesh{}
}

// Record a mesh edit as one undo step. It takes before (from mesh_edit_begin) and frees it.
mesh_edit_commit :: proc(s: ^Scene, h: ^History, id: Mesh_ID, before: Mesh, dragging := false) {
	m := find_mesh(s, id)
	if m == nil {
		b := before
		mesh_destroy(&b)
		return
	}
	mesh_looks_trim(m)
	// While dragging, the first move pushes the step and later moves fold into its after side,
	// so the whole drag undoes as one sparse step.
	snapshot := before
	if dragging && h.at > 0 {
		last := &h.edits[h.at - 1]
		if last.is_mesh_shape && last.mesh == id {
			mesh_shape_merge_dragging(&last.mesh_shape, &snapshot, m)
			mesh_destroy(&snapshot)
			history_trim(h, UNDO_MESH_BUDGET)
			touch(s)
			return
		}
	}
	delta := mesh_shape_delta_make(&snapshot, m)
	mesh_destroy(&snapshot)
	drop_undone(h)
	append(&h.edits, Edit{is_mesh_shape = true, mesh = id, mesh_shape = delta})
	h.at += 1
	history_trim(h, UNDO_MESH_BUDGET)
	touch(s)
}

// Mesh-shape undo deltas may use this much memory; past it the oldest steps are forgotten.
UNDO_MESH_BUDGET :: 256 * 1024 * 1024

@(private)
weight_edit_bytes :: proc(e: Edit) -> int {
	return len(e.weight_points) * size_of(u32) + (len(e.weights_before) + len(e.weights_after)) * size_of(Mesh_Skin)
}

@(private)
pose_edit_bytes :: proc(e: Edit) -> int {
	return len(e.pose_changes) * size_of(Pose_Change)
}

@(private)
terrain_edit_bytes :: proc(e: Edit) -> int {
	return len(e.terrain_indices) * size_of(u32) + (len(e.terrain_before) + len(e.terrain_after)) * size_of(f32)
}

@(private)
terrain_shape_edit_bytes :: proc(e: Edit) -> int {
	return (len(e.terrain_shape_before.samples) + len(e.terrain_shape_after.samples)) * size_of(f32)
}

// Forget the oldest steps (a whole action at a time) while the mesh-shape deltas held for undo
// are over `budget` bytes. The newest action is always kept.
history_trim :: proc(h: ^History, budget: int) {
	total := 0
	for e in h.edits {
		if e.is_mesh_shape do total += mesh_shape_edit_bytes(e)
		if e.is_weights do total += weight_edit_bytes(e)
		if e.is_pose do total += pose_edit_bytes(e)
		if e.is_terrain do total += terrain_edit_bytes(e)
		if e.is_terrain_shape do total += terrain_shape_edit_bytes(e)
	}
	for total > budget {
		n := 1   // the oldest action: its first step and the steps that go with it
		for n < len(h.edits) && h.edits[n].with_prev do n += 1
		if n >= h.at do break
		for e in h.edits[:n] {
			if e.is_mesh_shape do total -= mesh_shape_edit_bytes(e)
			if e.is_weights do total -= weight_edit_bytes(e)
			if e.is_pose do total -= pose_edit_bytes(e)
			if e.is_terrain do total -= terrain_edit_bytes(e)
			if e.is_terrain_shape do total -= terrain_shape_edit_bytes(e)
			edit_free(e)
		}
		remove_range(&h.edits, 0, n)
		h.at -= n
	}
}

// Throw away the steps that had been undone: a new edit replaces them.
@(private)
drop_undone :: proc(h: ^History) {
	h.serial += 1   // every new step comes through here first
	for i in h.at ..< len(h.edits) do edit_free(h.edits[i])
	resize(&h.edits, h.at)
}

// Move points of a mesh and remember how to undo it. `to` holds one position per entry of
// `points`. While `dragging`, a move of the same points folds into the last step.
// An animated model's other frames move each point by the same offset as frame 0.
move_mesh_points :: proc(s: ^Scene, h: ^History, id: Mesh_ID, points: []u32, to: []Vec3, dragging := false) -> bool {
	m := find_mesh(s, id)
	if m == nil || len(points) == 0 || len(points) != len(to) do return false
	for p in points do if int(p) >= len(m.positions) do return false
	drop_undone(h)
	last := h.at - 1
	if dragging && last >= 0 && h.edits[last].is_mesh && h.edits[last].mesh == id && slice.equal(h.edits[last].points, points) {
		copy(h.edits[last].points_after, to)
	} else {
		before := make([]Vec3, len(points))
		for p, i in points do before[i] = m.positions[p]
		append(&h.edits, Edit{is_mesh = true, mesh = id, points = slice.clone(points), points_before = before, points_after = slice.clone(to)})
		h.at += 1
	}
	set_mesh_points(m, points, to)
	touch(s)
	return true
}

@(private)
set_mesh_points :: proc(m: ^Mesh, points: []u32, to: []Vec3) {
	for &f in m.frames do for p, i in points do if int(p) < len(f) do f[p] += to[i] - m.positions[p]
	for p, i in points do m.positions[p] = to[i]
	m.version += 1
	mesh_pose_refresh(m)
}

@(private)
apply_mesh_points :: proc(s: ^Scene, e: Edit, to: []Vec3) {
	m := find_mesh(s, e.mesh)
	if m == nil do return
	set_mesh_points(m, e.points, to)
	touch(s)
}

@(private)
apply_weights :: proc(s: ^Scene, e: Edit, after: bool) {
	m := find_mesh(s, e.mesh)
	if m == nil do return
	if !after && e.weights_created {
		clear(&m.skin)
	} else {
		created := false
		weight_skin_ensure_len(m, &created)
		vals := e.weights_after if after else e.weights_before
		for p, i in e.weight_points {
			pi := int(p)
			if pi >= 0 && pi < len(m.skin) && i < len(vals) do m.skin[pi] = vals[i]
		}
	}
	m.version += 1
	mesh_pose_refresh(m)
	touch(s)
}

@(private)
apply_terrain :: proc(s: ^Scene, e: Edit, after: bool) {
	n := find_node(s, e.terrain_node)
	hf, is_hf := terrain_node_hf(n)
	if !is_hf do return
	values := e.terrain_after if after else e.terrain_before
	w := hf.res[0]
	min_x, min_z := 0, 0
	max_x, max_z := 0, 0
	has_box := false
	for idx, i in e.terrain_indices {
		si := int(idx)
		if si < 0 || si >= len(hf.samples) || i >= len(values) do continue
		hf.samples[si] = values[i]
		x := si % w
		z := si / w
		if !has_box {
			min_x, max_x = x, x
			min_z, max_z = z, z
			has_box = true
		} else {
			min_x = min(min_x, x)
			max_x = max(max_x, x)
			min_z = min(min_z, z)
			max_z = max(max_z, z)
		}
	}
	hf.sculpted = e.terrain_sculpted_after if after else e.terrain_sculpted_before
	hf.version += 1
	if has_box do terrain_mark_dirty(&hf, min_x, min_z, max_x, max_z)
	n.kind = Shape(hf)
	touch(s)
}

@(private)
apply_terrain_shape :: proc(s: ^Scene, e: Edit, after: bool) {
	n := find_node(s, e.terrain_shape_node)
	hf, is_hf := terrain_node_hf(n)
	if !is_hf do return
	st := e.terrain_shape_after if after else e.terrain_shape_before
	if st.samples != nil {
		new_samples := slice.clone(st.samples)
		retire_samples(s, hf.samples)
		hf.samples = new_samples
		hf.res = st.res
		terrain_mark_full_dirty(&hf)
	}
	hf.size = st.size
	hf.seed = st.seed
	hf.roughness = st.roughness
	hf.sculpted = st.sculpted
	hf.version += 1
	n.kind = Shape(hf)
	touch(s)
}

@(private)
apply_pose_changes :: proc(s: ^Scene, e: Edit, after: bool) {
	m := find_mesh(s, e.mesh)
	if m == nil do return
	for c in e.pose_changes {
		if c.bone < 0 || c.bone >= len(m.bones) do continue
		if after {
			m.bones[c.bone].turn = c.turn_after
			m.bones[c.bone].move = c.move_after
		} else {
			m.bones[c.bone].turn = c.turn_before
			m.bones[c.bone].move = c.move_before
		}
	}
	m.version += 1
	if m.shown < 0 {
		clear(&m.posed)
	} else {
		mesh_pose_refresh(m)
	}
	touch(s)
}

find_node :: proc(s: ^Scene, id: Node_ID) -> ^Node {
	i := int(id) - 1   // ids are positions until nodes can be deleted
	if i < 0 || i >= len(s.nodes) do return nil
	return &s.nodes[i]
}

// The selection, or 0 when undo or redo has removed (hidden) that node.
live_selection :: proc(s: ^Scene, id: Node_ID) -> Node_ID {
	n := find_node(s, id)
	return id if n != nil && !n.hidden else 0
}

node_values :: proc(n: ^Node) -> Node_Values {
	return Node_Values{
		parent       = n.parent,
		xform        = n.xform,
		kind         = n.kind,
		material     = n.material,
		hidden       = n.hidden,
		reference    = n.reference,
		game_surface = n.game_surface,
		detail       = n.detail,
	}
}

// Node_Values holds unions and a slice, which Odin will not compare with ==.
same_values :: proc(a, b: Node_Values) -> bool {
	return a.parent == b.parent && a.xform == b.xform && a.material == b.material && a.hidden == b.hidden &&
		a.reference == b.reference && a.game_surface == b.game_surface && a.detail == b.detail && same_kind(a.kind, b.kind)
}

@(private)
same_kind :: proc(a, b: Node_Kind) -> bool {
	switch ka in a {
	case Shape:
		kb, ok := b.(Shape)
		return ok && same_shape(ka, kb)
	case CSG_Op:
		kb, ok := b.(CSG_Op)
		return ok && ka == kb
	case Group:
		_, ok := b.(Group)
		return ok
	case Player_Start:
		_, ok := b.(Player_Start)
		return ok
	case Item:
		kb, ok := b.(Item)
		return ok && ka == kb
	case Jump_Pad:
		kb, ok := b.(Jump_Pad)
		return ok && ka == kb
	case Teleporter:
		kb, ok := b.(Teleporter)
		return ok && ka == kb
	case Arrival:
		_, ok := b.(Arrival)
		return ok
	case Lamp:
		kb, ok := b.(Lamp)
		return ok && ka == kb
	}
	return b == nil
}

@(private)
same_shape :: proc(a, b: Shape) -> bool {
	switch sa in a {
	case Sphere:
		sb, ok := b.(Sphere)
		return ok && sa == sb
	case Box:
		sb, ok := b.(Box)
		return ok && sa == sb
	case Cylinder:
		sb, ok := b.(Cylinder)
		return ok && sa == sb
	case Torus:
		sb, ok := b.(Torus)
		return ok && sa == sb
	case Cone:
		sb, ok := b.(Cone)
		return ok && sa == sb
	case Plane:
		_, ok := b.(Plane)
		return ok
	case Heightfield:   // the same samples, not equal ones: undo steps share terrain data
		sb, ok := b.(Heightfield)
		return ok && sa.res == sb.res && sa.size == sb.size && raw_data(sa.samples) == raw_data(sb.samples)
	case Mesh_Ref:
		sb, ok := b.(Mesh_Ref)
		return ok && sa.mesh == sb.mesh
	}
	return b == nil
}

@(private)
apply :: proc(s: ^Scene, id: Node_ID, v: Node_Values) {
	n := find_node(s, id)
	if n == nil do return
	// Heights put back by an older step replace a copy undo made: keep that copy until the end.
	if now, was_hf := as_heightfield(n^); was_hf {
		if shape, is_shape := v.kind.(Shape); is_shape {
			if next, is_hf := shape.(Heightfield); is_hf && raw_data(next.samples) != raw_data(now.samples) do retire_samples(s, now.samples)
		}
	}
	n.parent, n.xform, n.kind, n.material, n.hidden = v.parent, v.xform, v.kind, v.material, v.hidden
	n.reference = v.reference
	n.game_surface = v.game_surface
	n.detail = v.detail
	touch(s)
}

// Change a node and remember how to undo it. A new edit throws away whatever had been undone.
// While `dragging`, edits to the same node fold into the last step, so one drag is one undo.
set_node :: proc(s: ^Scene, h: ^History, id: Node_ID, v: Node_Values, dragging := false) -> bool {
	n := find_node(s, id)
	if n == nil do return false
	before := node_values(n)
	if same_values(before, v) do return true
	drop_undone(h)
	if last := h.at - 1; dragging && last >= 0 && !h.edits[last].is_material && !h.edits[last].is_sky && !h.edits[last].is_sun && !h.edits[last].is_render_mode && !h.edits[last].is_level && !h.edits[last].is_budget && !h.edits[last].is_mesh && !h.edits[last].is_mesh_shape && !h.edits[last].is_paint && !h.edits[last].is_weights && !h.edits[last].is_pose && !h.edits[last].is_terrain && !h.edits[last].is_terrain_shape && !h.edits[last].is_name && !h.edits[last].is_tag && h.edits[last].node == id {
		h.edits[last].after = v
	} else {
		append(&h.edits, Edit{node = id, before = before, after = v})
		h.at += 1
	}
	apply(s, id, v)
	return true
}

// Change a node's game surface as one undo step. An unchanged surface is not an edit.
set_game_surface :: proc(s: ^Scene, h: ^History, id: Node_ID, surface: Game_Surface) -> bool {
	n := find_node(s, id)
	if n == nil do return false
	v := node_values(n)
	v.game_surface = surface
	return set_node(s, h, id, v)
}

// Mark a node as a reference as one undo step. An unchanged mark is not an edit.
set_reference :: proc(s: ^Scene, h: ^History, id: Node_ID, on: bool) -> bool {
	n := find_node(s, id)
	if n == nil do return false
	v := node_values(n)
	v.reference = on
	return set_node(s, h, id, v)
}

// Change a material and remember how to undo it; like set_node, a drag folds into one step.
set_material :: proc(s: ^Scene, h: ^History, id: Material_ID, m: Material, dragging := false) -> bool {
	if int(id) < 0 || int(id) >= len(s.materials) do return false
	before := s.materials[id]
	if before == m do return true
	drop_undone(h)
	if last := h.at - 1; dragging && last >= 0 && h.edits[last].is_material && h.edits[last].material == id {
		h.edits[last].material_after = m
	} else {
		append(&h.edits, Edit{is_material = true, material = id, material_before = before, material_after = m})
		h.at += 1
	}
	s.materials[id] = m
	touch(s)
	return true
}

// Add a material as one undo step: undoing it leaves its number taken, but it is gone.
add_material_step :: proc(s: ^Scene, h: ^History, m: Material) -> Material_ID {
	if h == nil do return add_material(s, m)
	absent := m
	absent.gone = true
	id := add_material(s, absent)
	set_material(s, h, id, m)
	return id
}

// Add a node with a new material of its own as one undo step.
add_node_with_look :: proc(s: ^Scene, h: ^History, name: string, kind: Node_Kind, position: Vec3, m: Material) -> Node_ID {
	from := h.at
	id := add_node_step(s, h, name, kind, position, add_material_step(s, h, m))
	one_action(h, from)
	return id
}

// Change the sky and remember how to undo it; a drag folds into one step.
set_sky :: proc(s: ^Scene, h: ^History, sky: Sky, dragging := false) -> bool {
	if s.sky == sky do return true
	drop_undone(h)
	after := sky
	after.image = strings.clone(sky.image)   // each step, and the scene, owns its picture's name
	if last := h.at - 1; dragging && last >= 0 && h.edits[last].is_sky {
		delete(h.edits[last].sky_after.image)
		h.edits[last].sky_after = after
	} else {
		before := s.sky
		before.image = strings.clone(s.sky.image)
		append(&h.edits, Edit{is_sky = true, sky_before = before, sky_after = after})
		h.at += 1
	}
	apply_sky(s, after)
	return true
}

@(private)
apply_sky :: proc(s: ^Scene, sky: Sky) {
	image := s.sky.image
	s.sky = sky
	if image == sky.image do s.sky.image = image
	else {
		delete(image)
		s.sky.image = strings.clone(sky.image)
	}
	touch(s)
}

// Aim the scene's sun and remember how to undo it. A zero direction is refused; a drag folds
// consecutive sun changes into one step. Scenes always have one sun, so an empty lights list
// gets the default sun first and the step covers lights[0] before and after.
set_sun :: proc(s: ^Scene, h: ^History, dir, color: Vec3, dragging := false) -> bool {
	l := maths.length(dir)
	if !(l > 1e-12) do return false
	if len(s.lights) == 0 {
		append(&s.lights, Light{dir = maths.normalize(Vec3{0.5, 0.8, 0.3}), color = {1, 0.97, 0.9}})
	}
	after := Light{dir = dir / l, color = color}
	before := s.lights[0]
	if before == after do return true
	drop_undone(h)
	if last := h.at - 1; dragging && last >= 0 && h.edits[last].is_sun {
		h.edits[last].sun_after = after
	} else {
		append(&h.edits, Edit{is_sun = true, sun_before = before, sun_after = after})
		h.at += 1
	}
	s.lights[0] = after
	touch(s)
	return true
}

// Change the Level drawer's saved choices as one undo step; nothing to draw again.
set_level_settings :: proc(s: ^Scene, h: ^History, level: Level_Settings) {
	if s.level == level do return
	drop_undone(h)
	append(&h.edits, Edit{is_level = true, level_before = s.level, level_after = level})
	h.at += 1
	s.level = level
}

// Set the scene's triangle budget as one undo step. Clamped to 0..TRIANGLE_BUDGET_MAX;
// setting the value it already has is true and makes no step.
set_triangle_budget :: proc(s: ^Scene, h: ^History, budget: int) -> bool {
	value := clamp(budget, TRIANGLE_BUDGET_OFF, TRIANGLE_BUDGET_MAX)
	if s.triangle_budget == value do return true
	drop_undone(h)
	append(&h.edits, Edit{is_budget = true, budget_before = s.triangle_budget, budget_after = value})
	h.at += 1
	s.triangle_budget = value
	touch(s)
	return true
}

// Switch between the artistic and the game look, as one undo step.
set_render_mode :: proc(s: ^Scene, h: ^History, mode: Render_Mode) {
	if s.render_mode == mode do return
	drop_undone(h)
	append(&h.edits, Edit{is_render_mode = true, render_before = s.render_mode, render_after = mode})
	h.at += 1
	s.render_mode = mode
	touch(s)
}

@(private)
Paint_Tile_Apply_Proc :: #type proc(name: string, tiles: []Paint_Tile, after: bool)

@(private)
paint_tile_apply: Paint_Tile_Apply_Proc

set_paint_tile_apply :: proc(hook: Paint_Tile_Apply_Proc) {
	paint_tile_apply = hook
}

@(private)
apply_paint :: proc(s: ^Scene, e: Edit, after: bool) {
	if paint_tile_apply != nil do paint_tile_apply(e.paint_name, e.paint_tiles, after)
	if m := find_mesh(s, e.mesh); m != nil do m.version += 1
	touch(s)
}

// Record a finished paint stroke as one undo step. `tiles` and its pixel buffers move to history.
push_paint_edit :: proc(s: ^Scene, h: ^History, id: Mesh_ID, name: string, tiles: []Paint_Tile) {
	if id != 0 && find_mesh(s, id) == nil {   // 0: a material's picture, which belongs to no model
		for t in tiles {
			delete(t.before)
			delete(t.after)
		}
		delete(tiles)
		return
	}
	drop_undone(h)
	append(&h.edits, Edit{is_paint = true, mesh = id, paint_name = strings.clone(name), paint_tiles = tiles})
	h.at += 1
	if m := find_mesh(s, id); m != nil do m.version += 1
	touch(s)
}

undo :: proc(s: ^Scene, h: ^History) -> bool {
	if h.at == 0 do return false
	h.at -= 1
	e := h.edits[h.at]
	if e.is_name {
		rename_node(s, e.node, e.name_before)
	} else if e.is_tag {
		apply_tag(s, e.node, e.tag_before)
	} else if e.is_paint {
		apply_paint(s, e, false)
	} else if e.is_mesh_shape {
		apply_mesh_shape_delta(s, e.mesh, &e.mesh_shape, false)
	} else if e.is_mesh {
		apply_mesh_points(s, e, e.points_before)
	} else if e.is_weights {
		apply_weights(s, e, false)
	} else if e.is_pose {
		apply_pose_changes(s, e, false)
	} else if e.is_terrain {
		apply_terrain(s, e, false)
	} else if e.is_terrain_shape {
		apply_terrain_shape(s, e, false)
	} else if e.is_sky {
		apply_sky(s, e.sky_before)
	} else if e.is_sun {
		s.lights[0] = e.sun_before
		touch(s)
	} else if e.is_render_mode {
		s.render_mode = e.render_before
		touch(s)
	} else if e.is_level {
		s.level = e.level_before
	} else if e.is_budget {
		s.triangle_budget = e.budget_before
		touch(s)
	} else if e.is_material {
		s.materials[e.material] = e.material_before
		touch(s)
	} else {
		apply(s, e.node, e.before)
	}
	if e.with_prev do undo(s, h)
	return true
}

redo :: proc(s: ^Scene, h: ^History) -> bool {
	if h.at >= len(h.edits) do return false
	e := h.edits[h.at]
	if e.is_name {
		rename_node(s, e.node, e.name_after)
	} else if e.is_tag {
		apply_tag(s, e.node, e.tag_after)
	} else if e.is_paint {
		apply_paint(s, e, true)
	} else if e.is_mesh_shape {
		apply_mesh_shape_delta(s, e.mesh, &e.mesh_shape, true)
	} else if e.is_mesh {
		apply_mesh_points(s, e, e.points_after)
	} else if e.is_weights {
		apply_weights(s, e, true)
	} else if e.is_pose {
		apply_pose_changes(s, e, true)
	} else if e.is_terrain {
		apply_terrain(s, e, true)
	} else if e.is_terrain_shape {
		apply_terrain_shape(s, e, true)
	} else if e.is_sky {
		apply_sky(s, e.sky_after)
	} else if e.is_sun {
		s.lights[0] = e.sun_after
		touch(s)
	} else if e.is_level {
		s.level = e.level_after
	} else if e.is_render_mode {
		s.render_mode = e.render_after
		touch(s)
	} else if e.is_budget {
		s.triangle_budget = e.budget_after
		touch(s)
	} else if e.is_material {
		s.materials[e.material] = e.material_after
		touch(s)
	} else {
		apply(s, e.node, e.after)
	}
	h.at += 1
	if h.at < len(h.edits) && h.edits[h.at].with_prev do redo(s, h)
	return true
}

// Make every step since `from` (a value of h.at taken before them) one action for undo and redo.
one_action :: proc(h: ^History, from: int) {
	for i in from + 1 ..< h.at do h.edits[i].with_prev = true
}

// Where a ray crosses the horizontal plane at height y: dragging slides a node across that plane.
// Fails when the ray is nearly level with the plane or points away from it.
ray_at_height :: proc(r: maths.Ray, y: f32) -> (point: Vec3, ok: bool) {
	if abs(r.dir.y) < 0.02 do return
	t := (y - r.origin.y) / r.dir.y
	if t <= 0 do return
	return maths.ray_at(r, t), true
}

// Add a node as one undo step: undoing it hides the node, redoing shows it again.
add_node_step :: proc(s: ^Scene, h: ^History, name: string, kind: Node_Kind, position: Vec3, material: Material_ID) -> Node_ID {
	id := add_node(s, name, kind, position, material)
	after := node_values(find_node(s, id))
	before := after
	before.hidden = true
	drop_undone(h)
	append(&h.edits, Edit{node = id, before = before, after = after})
	h.at += 1
	return id
}

// shortcut: a removed node is only hidden, so ids stay positions and undo is a plain value edit;
// saving leaves hidden nodes out. Upgrade to real deletion if scenes get large.
// Removing a boolean or group removes what is inside it too, as one undo step.
remove_node :: proc(s: ^Scene, h: ^History, id: Node_ID) -> bool {
	if find_node(s, id) == nil do return false
	from := h.at
	hide :: proc(s: ^Scene, h: ^History, id: Node_ID) {
		v := node_values(find_node(s, id))
		v.hidden = true
		set_node(s, h, id, v)
		for i in 0 ..< len(s.nodes) do if s.nodes[i].parent == id && !s.nodes[i].hidden do hide(s, h, s.nodes[i].id)
		// A jump pad or teleporter takes its arrival with it.
		if t := link_target(find_node(s, id)^); t != 0 && find_node(s, t) != nil && !find_node(s, t).hidden do hide(s, h, t)
	}
	hide(s, h, id)
	one_action(h, from)
	return true
}

// Combine two top-level nodes into a boolean: a joined with, cut by, or overlapped with b.
// The new node sits where a was and both keep their place in the world. One undo step.
// Returns 0 when the two can't be combined.
combine :: proc(s: ^Scene, h: ^History, a, b: Node_ID, op: CSG_Op, name: string) -> Node_ID {
	na, nb := find_node(s, a), find_node(s, b)
	if na == nil || nb == nil || a == b || na.parent != 0 || nb.parent != 0 || na.hidden || nb.hidden do return 0
	from := h.at
	b := b
	// A boolean's first child in node order is the one that gets cut. When b comes first, a copy
	// of it placed at the end takes its part and the original is removed.
	if op == .Difference && b < a {
		copy_id := add_node_step(s, h, nb.name, nb.kind, nb.xform.position, nb.material)
		v := node_values(find_node(s, copy_id))
		v.xform = find_node(s, b).xform
		set_node(s, h, copy_id, v)
		remove_node(s, h, b)
		b = copy_id
		na = find_node(s, a)
	}
	origin := na.xform.position
	id := add_node_step(s, h, name, op, origin, na.material)   // may move s.nodes: look a and b up again
	for child in ([2]Node_ID{a, b}) {
		v := node_values(find_node(s, child))
		v.parent = id
		v.xform.position -= origin
		set_node(s, h, child, v)
	}
	one_action(h, from)
	return id
}

// The scene as it should be saved: removed (hidden) nodes left out, ids and parents renumbered,
// and every parent before its children (the scene file needs that; a boolean made in the window
// comes after the shapes it holds). Children keep their order. The result is a separate scene;
// free it with destroy. Materials that are gone are left out too.
without_removed :: proc(s: ^Scene) -> Scene {
	out := Scene{camera = s.camera, sky = s.sky, render_mode = s.render_mode, level = s.level, triangle_budget = s.triangle_budget, edit_count = s.edit_count, generation = s.generation}
	out.sky.image = strings.clone(s.sky.image)   // each scene owns its own path
	append(&out.lights, ..s.lights[:])
	for m in s.meshes do append(&out.meshes, mesh_clone(m))
	old_ids: [dynamic]Node_ID   // old_ids[k]: the id node k+1 of out had in s
	defer delete(old_ids)
	keep :: proc(s: ^Scene, out: ^Scene, old_ids: ^[dynamic]Node_ID, n: Node, parent: Node_ID) {
		append(old_ids, n.id)
		kept := n
		kept.id = Node_ID(len(out.nodes) + 1)
		kept.parent = parent
		kept.name = strings.clone(n.name)
		kept.tag = strings.clone(n.tag)
		if hf, ok := as_heightfield(n); ok {   // the copy is destroyed on its own
			hf.samples = slice.clone(hf.samples)
			kept.kind = Shape(hf)
		}
		append(&out.nodes, kept)
		for child in s.nodes do if child.parent == n.id && !child.hidden do keep(s, out, old_ids, child, kept.id)
	}
	for n in s.nodes {
		if n.hidden do continue
		// A root, or a node whose parent was removed: that becomes "no parent".
		if p := find_node(s, n.parent); p == nil || p.hidden do keep(s, &out, &old_ids, n, 0)
	}
	new_materials := make([]Material_ID, len(s.materials), context.temp_allocator)
	used := make([]bool, len(s.materials), context.temp_allocator)
	for &m in out.meshes do mesh_looks_trim(&m)
	for &n in out.nodes {
		if int(n.material) < len(used) do used[n.material] = true
		for id in node_looks(&out, &n) do if int(id) < len(used) do used[id] = true
		if ref, is_mesh := mesh_of(&n); is_mesh {
			if m := find_mesh(&out, ref); m != nil && mesh_waits(m) do for look in m.group_look do if look != 0 && int(look - 1) < len(used) do used[look - 1] = true
		}
	}
	for m, i in s.materials {
		if m.gone && !used[i] do continue
		new_materials[i] = Material_ID(len(out.materials))
		append(&out.materials, m)
		out.materials[len(out.materials) - 1].gone = false
	}
	for &n in out.nodes do if int(n.material) < len(new_materials) do n.material = new_materials[n.material]
	for &m in out.meshes do mesh_looks_renumber(&m, new_materials)
	// A jump pad's or teleporter's arrival is renumbered too; one that was removed becomes none.
	for &n in out.nodes {
		old := link_target(n)
		if old == 0 do continue
		new_id := Node_ID(0)
		for id, k in old_ids do if id == old { new_id = Node_ID(k + 1); break }
		#partial switch &k in n.kind {
		case Jump_Pad:   k.landing = new_id
		case Teleporter: k.destination = new_id
		}
	}
	return out
}

// Where a child is in the world, given its parent's transform (the parent's scale stretches the
// child's offset; a parent that is both turned and unevenly scaled is only approximated).
compose :: proc(parent, child: Transform) -> Transform {
	return {
		position = parent.position + linalg.quaternion_mul_vector3(parent.rotation, child.position * parent.scale),
		rotation = linalg.normalize(linalg.quaternion_mul_quaternion(parent.rotation, child.rotation)),
		scale    = parent.scale * child.scale,
	}
}

// Whether a thing can go into a new group: a free-standing thing other than the ground plane.
can_group :: proc(n: ^Node) -> bool {
	if n == nil || n.hidden || n.parent != 0 do return false
	if shape, is_shape := n.kind.(Shape); is_shape {
		if _, is_plane := shape.(Plane); is_plane do return false
	}
	return true
}

// Put things under a new plain group at their middle, so they move, turn and scale as one while
// each stays an ordinary thing of its own. Things that cannot be grouped are left out; fewer than
// two that can, and nothing happens (returns 0). One undo step; Take apart undoes it.
group_nodes :: proc(s: ^Scene, h: ^History, ids: []Node_ID) -> Node_ID {
	members := make([dynamic]Node_ID, context.temp_allocator)
	middle: Vec3
	for id in ids {
		n := find_node(s, id)
		if !can_group(n) do continue
		dup := false
		for m in members do if m == id do dup = true
		if dup do continue
		append(&members, id)
		middle += n.xform.position
	}
	if len(members) < 2 do return 0
	middle /= f32(len(members))
	from := h.at
	group := add_node_step(s, h, "Group", Node_Kind(Group{}), middle, find_node(s, members[0]).material)
	for id in members {
		v := node_values(find_node(s, id))
		v.parent = group
		v.xform.position -= middle   // the group is unturned and unscaled, so this keeps it in place
		set_node(s, h, id, v)
	}
	one_action(h, from)
	return group
}

// Undo a boolean or group by hand: its children become free-standing where they are, and the
// node itself is removed. One undo step. Fails for a plain shape or a node inside another.
take_apart :: proc(s: ^Scene, h: ^History, id: Node_ID) -> bool {
	n := find_node(s, id)
	if n == nil || n.hidden || n.parent != 0 do return false
	if _, is_shape := n.kind.(Shape); is_shape do return false
	from := h.at
	outer := n.xform
	for i in 0 ..< len(s.nodes) do if s.nodes[i].parent == id && !s.nodes[i].hidden {
		v := node_values(&s.nodes[i])
		v.parent = 0
		v.xform = compose(outer, v.xform)
		set_node(s, h, s.nodes[i].id, v)
	}
	v := node_values(find_node(s, id))
	v.hidden = true
	set_node(s, h, id, v)
	one_action(h, from)
	return true
}
