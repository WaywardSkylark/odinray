// SPDX-License-Identifier: GPL-2.0-or-later
// Edit mode: change a mesh's own points, edges and faces in the viewport.
//
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:strings"
import "core:strconv"
import "core:math/linalg"
import "core:slice"
import "src:maths"
import "src:meshio"
import "src:raster"
import "src:paint"
import "src:scene"
import "src:ui"
import "src:snapping"
import "src:editlayout"
import "src:panellayout"
import "src:numeric"
import "src:sound"

EDIT_WIRE :: 0x2A3038
EDIT_POINT :: 0x101418
EDIT_PICKED :: 0xFFD23F   // the panel's highlight yellow
EDIT_HOVER :: 0x0018E0FF    // bright cyan: distinct from picked yellow, outlined dark on light shapes
EDIT_XRAY :: 0x00A8F0FF     // low-opacity face wash for x-ray

Edit_State :: struct {
	on:       bool,
	xray:     bool,
	node:     scene.Node_ID,
	kind:     scene.Mesh_Element,
	selected: [dynamic]int,   // indices of the current kind
	changed:  bool,           // the overlay must be drawn again
	// A drag of the selection, on a plane through the grabbed point that faces the camera.
	grabbing: bool,
	moved:    bool,           // this drag has made its undo step
	points:   [dynamic]u32,
	start:    [dynamic]maths.Vec3,
	grab:     maths.Vec3,
	facing:   maths.Vec3,
	axis:     int,            // 0 moves freely across the screen; 1, 2, 3 only along world X, Y, Z
	move:     maths.Vec3,     // world move so far, for the status line
	num_moved: bool,           // the current numeric-field drag has made its undo step
	// Shift+drag from empty space: everything inside the rectangle is added to the picks.
	boxing:       bool,
	box_a, box_b: [2]int,
	pointer_x:    int,
	pointer_y:    int,
	owner:        rawptr,          // the scene being edited (^scene.Scene), so leaving can restore the pose
}

edit: Edit_State
edit_message: string        // for the status line, set by the panel; main shows it and clears it
edit_message_buf: [200]u8
export_armed: string        // the existing file a second Save as OBJ will replace
export_armed_buf: [200]u8

// Write the mesh as "<name>.obj" in the current folder. Replacing an existing file takes a second
// press, like saving a scene.
export_mesh :: proc(m: ^scene.Mesh, name: string) -> string {
	clean, _ := strings.replace_all(name if name != "" else "mesh", "/", "_", context.temp_allocator)
	clean, _ = strings.replace_all(clean, "\\", "_", context.temp_allocator)
	path, path_ok, why := export_path(.Model, fmt.tprintf("%s.obj", clean))
	if !path_ok do return fmt.bprintf(edit_message_buf[:], "%s", why)
	if os.exists(path) && path != export_armed {
		export_armed = string(export_armed_buf[:copy(export_armed_buf[:], path)])
		return fmt.bprintf(edit_message_buf[:], "%s exists: press Save OBJ again to replace it", path)
	}
	export_armed = ""
	// Pictures painted since the last save go beside the OBJ, so it does not lose them.
	out := m^
	images, images_ok := paint.paint_export_images(out, path[:len(path) - len(".obj")])
	out.group_images = images
	ok := meshio.save_obj(path, out)
	if ok && !images_ok do return fmt.bprintf(edit_message_buf[:], "wrote %s, but not all its pictures (a file in the way?)", path)
	return fmt.bprintf(edit_message_buf[:], "%s %s", "wrote" if ok else "COULD NOT WRITE", path)
}

// A copy of the edited node carrying its place in the world (its parents' moves included), so
// picking, drawing and dragging line up with what the viewport shows. Read-only.
edit_placed: scene.Node

// The node (as placed in the world) and mesh being edited, or nil when there is nothing to edit.
edit_target :: proc(s: ^scene.Scene) -> (^scene.Node, ^scene.Mesh) {
	n := scene.find_node(s, edit.node)
	if n == nil || n.hidden do return nil, nil
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return nil, nil
	ref, is_mesh := shape.(scene.Mesh_Ref)
	if !is_mesh do return nil, nil
	m := scene.find_mesh(s, ref.mesh)
	if m == nil do return nil, nil
	edit_placed = n^
	edit_placed.xform = scene.node_world_xform(s, n)
	return &edit_placed, m
}

is_mesh_node :: proc(n: ^scene.Node) -> bool {
	if n == nil do return false
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return false
	_, is_mesh := shape.(scene.Mesh_Ref)
	return is_mesh
}

// True for a mesh, and for a plain shape that has a mesh form.
can_edit_shape :: proc(n: ^scene.Node) -> bool {
	if n == nil do return false
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return false
	#partial switch _ in shape {
	case scene.Mesh_Ref, scene.Box, scene.Sphere, scene.Cylinder, scene.Cone, scene.Torus: return true
	}
	return false
}

// A plain shape becomes a mesh of the same form, as one undo step, so its faces can be edited.
// True when the node is (now) a mesh.
make_editable :: proc(s: ^scene.Scene, history: ^scene.History, id: scene.Node_ID) -> bool {
	n := scene.find_node(s, id)
	if n == nil || n.hidden do return false
	if is_mesh_node(n) do return true
	shape, is_shape := n.kind.(scene.Shape)
	if !is_shape do return false
	m, ok := scene.mesh_from_shape(shape, n.detail)
	if !ok do return false
	// After an undo the mesh stays in the list unused; an unused mesh costs nothing and is not saved.
	mesh := scene.add_mesh(s, m)
	v := scene.node_values(n)
	v.kind = scene.Shape(scene.Mesh_Ref{mesh = mesh})
	scene.set_node(s, history, id, v)
	return true
}

edit_enter :: proc(s: ^scene.Scene, id: scene.Node_ID) {
	edit.on, edit.node, edit.changed = true, id, true
	if !drawer_open do set_folds(drawer = true, tray = tray_open, shelf = shelf_open)   // its tools are in the drawer
	edit.xray = false
	edit.owner = rawptr(s)
	// Editing changes frame 0, so that is the frame on show.
	if n := scene.find_node(s, id); n != nil {
		if ref, is_mesh := mesh_ref_of(n); is_mesh {
			scene.mesh_show_frame(s, ref.mesh, 0)
			if m := scene.find_mesh(s, ref.mesh); m != nil {
				if scene.recipe_live(m) do edit_message = fmt.bprintf(edit_message_buf[:], "Changing its points by hand fixes its Build numbers; undo brings them back.")
				// A posed mesh shows its rest shape while its weights and points are edited.
				if len(m.bones) > 0 || scene.mesh_is_posed(m^) {
					m.shown = -1
					clear(&m.posed)   // the pose comes back when editing ends
					m.version += 1
					scene.touch(s)
				}
			}
		}
	}
	clear(&edit.selected)
}

edit_leave :: proc() {
	edit.on, edit.grabbing, edit.changed = false, false, true
	edit.xray = false
	edit.num_moved = false
	// Picked faces stay known after leaving, for Paint's "Prelight picked".
	clear(&prelight_picks)
	if edit.kind == .Face && len(edit.selected) > 0 && edit.owner != nil {
		if n := scene.find_node((^scene.Scene)(edit.owner), edit.node); n != nil {
			if ref, is_mesh := mesh_ref_of(n); is_mesh {
				if m := scene.find_mesh((^scene.Scene)(edit.owner), ref.mesh); m != nil do prelight_picks_keep(ref.mesh, len(m.faces), edit.selected[:])
			}
		}
	}
	clear(&edit.selected)
	if edit.owner != nil {
		owner := (^scene.Scene)(edit.owner)
		if n := scene.find_node(owner, edit.node); n != nil {
			if ref, is_mesh := mesh_ref_of(n); is_mesh {
				if m := scene.find_mesh(owner, ref.mesh); m != nil {
					m.shown = 0
					scene.mesh_pose_update(m)
					scene.touch(owner)
				}
			}
		}
		edit.owner = nil
	}
}

edit_destroy :: proc() {
	delete(edit.selected)
	delete(edit.points)
	delete(edit.start)
}

// After an undo the mesh may have fewer faces or points: forget selections that no longer exist.
edit_clean :: proc(m: ^scene.Mesh) {
	count := scene.mesh_element_count(m^, edit.kind)
	for i := len(edit.selected) - 1; i >= 0; i -= 1 {
		if edit.selected[i] >= count do unordered_remove(&edit.selected, i)
	}
}

to_world :: proc(n: ^scene.Node, p: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(n.xform.rotation, p * n.xform.scale) + n.xform.position
}

// A change of world position as a change of the mesh's own numbers.
to_local_offset :: proc(n: ^scene.Node, d: maths.Vec3) -> maths.Vec3 {
	return linalg.quaternion_mul_vector3(linalg.quaternion_inverse(n.xform.rotation), d) / n.xform.scale
}

// The element of the current kind under a framebuffer pixel, or -1.
edit_pick :: proc(s: ^scene.Scene, n: ^scene.Node, px, py, w, h: int) -> int {
	switch edit.kind {
	case .Point: return raster.pick_mesh_point(s, n, px, py, w, h, 5)
	case .Edge:  return raster.pick_mesh_edge(s, n, px, py, w, h, 4)
	case .Face:  return raster.pick_mesh_face(s, n, px, py, w, h)   // the nearest, X-ray or not: Shift+drag reaches hidden faces
	}
	return -1
}

// The edge of `face` nearest the click pixel, as a global starting corner index (-1 if off screen).
edit_face_edge_near_pixel :: proc(s: ^scene.Scene, n: ^scene.Node, m: ^scene.Mesh, face, px, py, w, h: int) -> int {
	if face < 0 || face >= len(m.faces) do return -1
	f := m.faces[face]
	count := int(f.count)
	if count < 3 do return -1
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, f32(w) / f32(max(h, 1))), scene.camera_view(s.camera))
	point := raster.Vec2{f32(px) + 0.5, f32(py) + 0.5}
	best := -1
	best_d: f32
	for k in 0 ..< count {
		a := m.corners[int(f.first) + k].vertex
		b := m.corners[int(f.first) + (k + 1) % count].vertex
		pa, _, oka := raster.project(vp, to_world(n, m.positions[int(a)]), w, h)
		pb, _, okb := raster.project(vp, to_world(n, m.positions[int(b)]), w, h)
		if !oka || !okb do continue
		ab := pb - pa
		denom := ab.x * ab.x + ab.y * ab.y
		t := clamp(((point.x - pa.x) * ab.x + (point.y - pa.y) * ab.y) / denom, 0, 1) if denom > 1e-9 else f32(0)
		q := pa + ab * t
		d := (point.x - q.x) * (point.x - q.x) + (point.y - q.y) * (point.y - q.y)
		if best < 0 || d < best_d {
			best, best_d = int(f.first) + k, d
		}
	}
	return best
}

// A press in the viewport. Returns true when it grabbed the selection, so the drag moves it and
// does not turn the camera.
edit_press :: proc(s: ^scene.Scene, px, py, w, h: int, shift: bool, ray: scene.Ray, double_click := false) -> bool {
	n, m := edit_target(s)
	if n == nil do return false
	hit := edit_pick(s, n, px, py, w, h)
	edit.changed = true
	if hit < 0 {
		if shift {
			edit.boxing, edit.box_a, edit.box_b = true, {px, py}, {px, py}
			return true
		}
		clear(&edit.selected)
		return false
	}
	if double_click && hit >= 0 && (edit.kind == .Edge || edit.kind == .Face) {
		loop: [dynamic]int
		defer delete(loop)
		if edit.kind == .Edge {
			_ = scene.mesh_edge_loop(m, hit, &loop)
		} else {
			corner := edit_face_edge_near_pixel(s, n, m, hit, px, py, w, h)
			if corner < 0 || !scene.mesh_face_loop(m, hit, corner, &loop) do clear(&loop)
		}
		if len(loop) == 0 do append(&loop, hit)
		if !shift do clear(&edit.selected)
		edit_add_picks(loop[:])
		edit.changed = true
		return false   // a double-click picks the loop; it does not start dragging it
	}
	at, found := slice.linear_search(edit.selected[:], hit)
	switch {
	case shift && found:
		ordered_remove(&edit.selected, at)   // Shift+click on a picked element puts it back
		return false
	case shift:
		append(&edit.selected, hit)
	case !found:
		clear(&edit.selected)
		append(&edit.selected, hit)
	}
	// Grab: remember where every point of the selection starts.
	clear(&edit.points)
	clear(&edit.start)
	for i in edit.selected do scene.mesh_element_points(m^, edit.kind, i, &edit.points)
	middle: maths.Vec3
	picked: [dynamic]u32
	defer delete(picked)
	scene.mesh_element_points(m^, edit.kind, hit, &picked)
	for p in picked do middle += to_world(n, m.positions[p])
	edit.grab = middle / f32(max(len(picked), 1))
	for p in edit.points do append(&edit.start, m.positions[p])
	edit.facing = linalg.normalize(s.camera.target - ray.origin)
	edit.move = {}
	edit.grabbing, edit.moved, edit.axis = true, false, view_options.axis
	return true
}

edit_drag :: proc(s: ^scene.Scene, history: ^scene.History, ray: scene.Ray, snap: bool = false) {
	n, m := edit_target(s)
	if n == nil || len(edit.points) == 0 do return
	world: maths.Vec3
	if edit.axis != 0 {
		// The point on the axis line through the grabbed point that comes nearest the pointer's ray.
		a: maths.Vec3
		a[edit.axis - 1] = 1
		d := linalg.normalize(ray.dir)
		w0 := ray.origin - edit.grab
		ad := linalg.dot(a, d)
		if 1 - ad * ad < 1e-6 do return   // looking straight down the axis: no way to tell how far
		t := (linalg.dot(w0, a) - ad * linalg.dot(w0, d)) / (1 - ad * ad)
		world = a * t
	} else {
		denom := linalg.dot(ray.dir, edit.facing)
		if math.abs(denom) < 1e-6 do return
		t := linalg.dot(edit.grab - ray.origin, edit.facing) / denom
		if t <= 0 do return
		world = ray.origin + ray.dir * t - edit.grab
	}
	if snap {
		lo, hi := scene.mesh_bounds(m^)
		size := max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
		scale := max(abs(n.xform.scale.x), max(abs(n.xform.scale.y), abs(n.xform.scale.z)))
		step := snapping.snap_step(size * scale)
		world = snapping.snap_move({world.x, world.y, world.z}, step, edit.axis)
	}
	edit.move = world
	offset := to_local_offset(n, world)
	to := make([]maths.Vec3, len(edit.points), context.temp_allocator)
	for p, i in edit.start do to[i] = p + offset
	ref := n.kind.(scene.Shape).(scene.Mesh_Ref)
	scene.move_mesh_points(s, history, ref.mesh, edit.points[:], to, dragging = edit.moved)
	edit.moved = true
}

// Where a point of the edited mesh lands on screen, and whether it is in front of the camera.
// Only what the viewport shows counts: a part behind another surface is not seen, so not boxed.
@(private)
edit_screen :: proc(view: ^raster.Target, vp: maths.Mat4, n: ^scene.Node, p: maths.Vec3, depth_test: bool = true) -> ([2]f32, bool) {
	q := to_world(n, p)
	clip := linalg.matrix_mul_vector(vp, [4]f32{q.x, q.y, q.z, 1})
	if clip.w <= 1e-6 do return {}, false
	at := [2]f32{(clip.x / clip.w * 0.5 + 0.5) * f32(view.w), (0.5 - clip.y / clip.w * 0.5) * f32(view.h)}
	x, y := int(at.x), int(at.y)
	if x < 0 || y < 0 || x >= view.w || y >= view.h do return {}, false
	if depth_test && !raster.mesh_edit_depth_visible(view, y * view.w + x, 1 / clip.w) do return {}, false
	return at, true
}

// The rectangle is let go: pick every element of the current kind whose middle is inside it.
edit_box_finish :: proc(s: ^scene.Scene, view: ^raster.Target) {
	w, h := view.w, view.h
	edit.boxing, edit.changed = false, true
	n, m := edit_target(s)
	if n == nil do return
	lo := [2]f32{f32(min(edit.box_a.x, edit.box_b.x)), f32(min(edit.box_a.y, edit.box_b.y))}
	hi := [2]f32{f32(max(edit.box_a.x, edit.box_b.x)), f32(max(edit.box_a.y, edit.box_b.y))}
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, f32(w) / f32(h)), scene.camera_view(s.camera))
	add :: proc(i: int) {
		if _, found := slice.linear_search(edit.selected[:], i); !found do append(&edit.selected, i)
	}
	inside :: proc(p: [2]f32, lo, hi: [2]f32) -> bool { return p.x >= lo.x && p.x <= hi.x && p.y >= lo.y && p.y <= hi.y }
	switch edit.kind {
	case .Point:
		for p, i in m.positions do if q, ok := edit_screen(view, vp, n, p, !edit.xray); ok && inside(q, lo, hi) do add(i)
	case .Edge:
		seen := make(map[[2]u32]bool, context.temp_allocator)
		for f in m.faces do for k in 0 ..< f.count {
			a := m.corners[f.first + k].vertex
			b := m.corners[f.first + (k + 1) % f.count].vertex
			key := [2]u32{min(a, b), max(a, b)}
			if key in seen do continue
			seen[key] = true
			if q, ok := edit_screen(view, vp, n, (m.positions[a] + m.positions[b]) * 0.5, !edit.xray); ok && inside(q, lo, hi) do add(int(f.first + k))
		}
	case .Face:
		for f, i in m.faces {
			middle: maths.Vec3
			for k in f.first ..< f.first + f.count do middle += m.positions[m.corners[k].vertex]
			if q, ok := edit_screen(view, vp, n, middle / f32(f.count), !edit.xray); ok && inside(q, lo, hi) do add(i)
		}
	}
}

// Bounds of picked points/edges/faces, or the whole mesh when nothing is picked, in world space.
edit_focus_bounds :: proc(s: ^scene.Scene) -> (lo, hi: maths.Vec3, ok: bool) {
	n, m := edit_target(s)
	if n == nil do return
	add_point :: proc(p: maths.Vec3, lo, hi: ^maths.Vec3, ok: ^bool) {
		if !ok^ { lo^, hi^, ok^ = p, p, true } else {
			lo^ = {min(lo^.x, p.x), min(lo^.y, p.y), min(lo^.z, p.z)}
			hi^ = {max(hi^.x, p.x), max(hi^.y, p.y), max(hi^.z, p.z)}
		}
	}
	if len(edit.selected) > 0 {
		for i in edit.selected {
			pts: [dynamic]u32
			scene.mesh_element_points(m^, edit.kind, i, &pts)
			for p in pts do add_point(to_world(n, m.positions[p]), &lo, &hi, &ok)
			delete(pts)
		}
	} else {
		for p in scene.mesh_points(m^) do add_point(to_world(n, p), &lo, &hi, &ok)
	}
	return
}

// The wire, the points (when picking points) and the selection, over the viewport picture.
edit_overlay :: proc(view: ^raster.Target, s: ^scene.Scene) {
	n, m := edit_target(s)
	if n == nil do return
	edit_clean(m)
	hover := -1
	if !edit.grabbing && !edit.boxing && edit.pointer_x >= 0 && edit.pointer_x < view.w &&
	   edit.pointer_y >= 0 && edit.pointer_y < view.h && !ui_covers(edit.pointer_x, edit.pointer_y, view.w, view.h) {
		hover = edit_pick(s, n, edit.pointer_x, edit.pointer_y, view.w, view.h)
		if hover >= 0 {
			_, selected := slice.linear_search(edit.selected[:], hover)
			if selected do hover = -1   // the picked yellow already shows it
		}
	}
	if edit.xray do raster.draw_mesh_faces_xray(view, s, n, EDIT_XRAY, 0.14)
	if edit.kind == .Face do raster.draw_mesh_faces_tint(view, s, n, edit.selected[:], EDIT_PICKED, edit.xray, 0.45)   // under the wire
	if hover >= 0 && edit.kind == .Face do raster.draw_mesh_hover(view, s, n, .Face, hover, EDIT_HOVER, EDIT_POINT, 0x00101820, edit.xray)
	raster.draw_mesh_wire(view, s, n, EDIT_WIRE, edit.xray)
	if edit.boxing {   // the rectangle being dragged out, drawn over everything
		x0, x1 := clamp(min(edit.box_a.x, edit.box_b.x), 0, view.w - 1), clamp(max(edit.box_a.x, edit.box_b.x), 0, view.w - 1)
		y0, y1 := clamp(min(edit.box_a.y, edit.box_b.y), 0, view.h - 1), clamp(max(edit.box_a.y, edit.box_b.y), 0, view.h - 1)
		for x in x0 ..= x1 do view.color[y0 * view.w + x], view.color[y1 * view.w + x] = EDIT_PICKED, EDIT_PICKED
		for y in y0 ..= y1 do view.color[y * view.w + x0], view.color[y * view.w + x1] = EDIT_PICKED, EDIT_PICKED
	}
	if hover >= 0 && edit.kind != .Face do raster.draw_mesh_hover(view, s, n, edit.kind, hover, EDIT_HOVER, EDIT_POINT, 0x00101820, edit.xray)
	if edit.kind == .Point do raster.draw_mesh_points(view, s, n, EDIT_POINT, edit.selected[:], EDIT_PICKED, edit.xray)
	aspect := f32(view.w) / f32(view.h)
	cam_view := scene.camera_view(s.camera)
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, aspect), cam_view)
	line :: proc(view: ^raster.Target, vp, cam_view: maths.Mat4, n: ^scene.Node, m: ^scene.Mesh, a, b: u32) {
		raster.mesh_edit_world_line(view, vp, cam_view, to_world(n, m.positions[a]), to_world(n, m.positions[b]), EDIT_PICKED, 2, !edit.xray)
	}
	for i in edit.selected {
		switch edit.kind {
		case .Point:   // drawn by draw_mesh_points above
		case .Edge:
			pts: [dynamic]u32
			scene.mesh_element_points(m^, .Edge, i, &pts)
			if len(pts) == 2 do line(view, vp, cam_view, n, m, pts[0], pts[1])
			delete(pts)
		case .Face:
			f := m.faces[i]
			for k in 0 ..< f.count {
				a := m.corners[f.first + k].vertex
				b := m.corners[f.first + (k + 1) % f.count].vertex
				line(view, vp, cam_view, n, m, a, b)
			}
		}
	}
}

// The unique mesh points touched by the current picked elements, in selection order.
edit_picked_indices :: proc(m: ^scene.Mesh) -> (indices: [dynamic]u32) {
	for i in edit.selected {
		pts: [dynamic]u32
		scene.mesh_element_points(m^, edit.kind, i, &pts)
		for p in pts {
			if int(p) >= len(m.positions) do continue
			found := false
			for q in indices do if q == p { found = true; break }
			if !found do append(&indices, p)
		}
		delete(pts)
	}
	return
}

// Move every picked point by the same world offset, as one mesh undo step (or merging into the
// current drag when `dragging`).
edit_offset_picked :: proc(s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, m: ^scene.Mesh, points: []u32, delta: maths.Vec3, dragging: bool) {
	if len(points) == 0 do return
	ref, is_mesh := n.kind.(scene.Shape).(scene.Mesh_Ref)
	if !is_mesh do return
	local := to_local_offset(n, delta)
	to := make([]maths.Vec3, len(points), context.temp_allocator)
	for p, i in points do to[i] = m.positions[int(p)] + local
	scene.move_mesh_points(s, history, ref.mesh, points, to, dragging = dragging)
	edit.changed = true
}

// Commit an active edit-panel X/Y/Z text edit before a click can change the selection.  The
// value is the absolute world coordinate of the old picks' middle, so the move applies to the
// selection that was being edited when the field was focused.
edit_commit_number :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History) {
	if !c.number_focus || c.focus_id < 170 || c.focus_id > 172 do return
	n, m := edit_target(s)
	if n != nil {
		pts := edit_picked_indices(m)
		defer delete(pts)
		world := make([]maths.Vec3, len(pts), context.temp_allocator)
		for p, i in pts do world[i] = to_world(n, m.positions[int(p)])
		if mid, ok := numeric.middle(world); ok && !c.number_fresh {
			if value, parsed := strconv.parse_f32(string(c.number_buf[:c.number_len])); parsed {
				delta := numeric.delta(mid, int(c.focus_id) - 169, clamp(value, -1000, 1000))
				if delta.x != 0 || delta.y != 0 || delta.z != 0 {
					edit_offset_picked(s, history, n, m, pts[:], delta, dragging = false)
				}
			}
		}
	}
	ui.clear_number_focus(c)
}

edit_replace_selection :: proc(result: []int) {
	clear(&edit.selected)
	append(&edit.selected, ..result)
}

// Add picks not already picked, in linear time (a whole connected piece can be many thousands).
edit_add_picks :: proc(result: []int) {
	top := 0
	for i in edit.selected do top = max(top, i + 1)
	for i in result do top = max(top, i + 1)
	have := make([]bool, top, context.temp_allocator)
	for i in edit.selected do if i >= 0 do have[i] = true
	for i in result do if i >= 0 && !have[i] {
		have[i] = true
		append(&edit.selected, i)
	}
}

edit_grow :: proc(s: ^scene.Scene) {
	n, m := edit_target(s)
	if n == nil || len(edit.selected) == 0 do return
	result: [dynamic]int
	defer delete(result)
	if scene.mesh_grow_selection(m, edit.kind, edit.selected[:], &result) {
		edit_replace_selection(result[:])
		edit.changed = true
	}
}

edit_shrink :: proc(s: ^scene.Scene) {
	n, m := edit_target(s)
	if n == nil || len(edit.selected) == 0 do return
	result: [dynamic]int
	defer delete(result)
	if scene.mesh_shrink_selection(m, edit.kind, edit.selected[:], &result) {
		edit_replace_selection(result[:])
		edit.changed = true
	}
}

edit_connected :: proc(s: ^scene.Scene, px, py, w, h: int, add: bool) {
	n, m := edit_target(s)
	if n == nil || px < 0 || py < 0 || py >= h || ui_covers(px, py, w, h) do return
	hit := edit_pick(s, n, px, py, w, h)
	if hit < 0 do return
	result: [dynamic]int
	defer delete(result)
	if !scene.mesh_connected_selection(m, edit.kind, hit, &result) do return
	if add do edit_add_picks(result[:])
	else do edit_replace_selection(result[:])
	edit.changed = true
}

// The panel while editing: what to pick, and the face tools. Returns false when the user is done.
// The Delete key and the Delete / Dissolve buttons: picked faces are deleted, picked edges
// dissolved, as one undo step. Points have no such tool, so nothing happens to them.
edit_delete_picks :: proc(s: ^scene.Scene, history: ^scene.History) {
	n, m := edit_target(s)
	if n == nil || m == nil || len(edit.selected) == 0 do return
	ref := n.kind.(scene.Shape).(scene.Mesh_Ref)
	switch edit.kind {
	case .Point:
		return
	case .Face:
		before := scene.mesh_edit_begin(s, ref.mesh)
		if scene.mesh_delete_faces(m, edit.selected[:]) do sound.play(.Delete)   // one rebuild for all picked faces
		scene.mesh_edit_commit(s, history, ref.mesh, before)
	case .Edge:
		before := scene.mesh_edit_begin(s, ref.mesh)
		if !scene.mesh_dissolve_edges(m, edit.selected[:]) {
			scene.mesh_destroy(&before)
			edit_message = "Dissolve needs edges with a different face on each side"
			return
		}
		scene.mesh_edit_commit(s, history, ref.mesh, before)
		sound.play(.Delete)
	}
	clear(&edit.selected)
	edit.changed = true
}

edit_panel :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, X, W: int) -> bool {
	CY :: panellayout.CONTENT_Y
	px, py := c.pointer.x, c.pointer.y
	if ui.pointer_held(c) do px, py = -1, -1   // a menu or box over the view: nothing under it lights up
	if edit.pointer_x != px || edit.pointer_y != py {
		edit.pointer_x, edit.pointer_y = px, py
		edit.changed = true
	}
	n, m := edit_target(s)
	if n == nil do return false
	if len(edit.selected) == 0 && c.number_focus do ui.clear_number_focus(c)
	kind := scene.Mesh_Element(ui.tabs(c, 120, X, CY + 2, W, {"Points", "Edges", "Faces"}, int(edit.kind)))
	if kind != edit.kind {
		edit.kind = kind
		clear(&edit.selected)
		edit.changed = true
	}
	if len(edit.selected) > 0 {
		names := FACE_ACTION_NAMES
		if edit.kind == .Face && face_last.action != .None {
			// After a face action: do it again on the faces picked now (the . key too).
			label := fmt.tprintf("Again: %s (.)", names[face_last.action])
			if ui.block_button(c, 149, {X, editlayout.PICK_HINT_Y - 1, W, 12}, label) do edit_again(s, history, m, n)
			ui.tooltip(c, X, editlayout.PICK_HINT_Y - 1, W, 12, "Do the last face action again, here")
		} else {
			ui.label(c, X, editlayout.PICK_HINT_Y, "Click picks, Shift adds", true)
		}
		pts := edit_picked_indices(m)
		defer delete(pts)
		world := make([]maths.Vec3, len(pts), context.temp_allocator)
		for p, i in pts do world[i] = to_world(n, m.positions[int(p)])
		if mid, ok := numeric.middle(world); ok {
			if c.pointer.pressed do edit.num_moved = false
			fw, gap, fy, fh := editlayout.FIELD_W, editlayout.FIELD_GAP, editlayout.PICK_FIELDS_Y, editlayout.PICK_FIELDS_H
			new_x := ui.drag_number(c, 170, X, fy, fw, fh, "X", mid.x, -1000, 1000, 0.02)
			new_y := ui.drag_number(c, 171, X + fw + gap, fy, fw, fh, "Y", mid.y, -1000, 1000, 0.02)
			new_z := ui.drag_number(c, 172, X + 2 * (fw + gap), fy, fw, fh, "Z", mid.z, -1000, 1000, 0.02)
			changes := [3][2]f32{{new_x, mid.x}, {new_y, mid.y}, {new_z, mid.z}}
			for change, i in changes {
				if change[0] == change[1] do continue
				delta := numeric.delta(mid, i + 1, change[0])
				drag := c.pointer.down && c.active == 170 + i && edit.num_moved
				edit_offset_picked(s, history, n, m, pts[:], delta, dragging = drag)
				if c.pointer.down && c.active == 170 + i do edit.num_moved = true
			}
			ui.tooltip(c, X, fy, fw, fh, "Middle of the picked points; type or drag the label")
			if c.pointer.released do edit.num_moved = false
		}
	} else {
		ui.label(c, X, CY + 26, "Click picks, Shift adds", true)
		ui.label(c, X, CY + 38, "or boxes, drag moves", true)
		ui.label(c, X, editlayout.HINT_Y, "X Y Z: drag on one axis", true)
	}
	ref := n.kind.(scene.Shape).(scene.Mesh_Ref)
	if edit.kind == .Face && len(edit.selected) > 0 {
		half := (W - 2) / 2
		// Out by half the face's own size, so it shows at any scale; drag it on from there.
		if ui.button(c, 121, X, editlayout.ROW_Y[0], half, 18, "Extrude") do edit_face_action(s, history, m, ref.mesh, .Extrude)
		if ui.button(c, 122, X + half + 2, editlayout.ROW_Y[0], W - half - 2, 18, "Inset") do edit_face_action(s, history, m, ref.mesh, .Inset)
		if ui.button(c, 131, X + half + 2, editlayout.ROW_Y[1], W - half - 2, 18, "Flip") do edit_face_action(s, history, m, ref.mesh, .Flip)
		ui.tooltip(c, X + half + 2, editlayout.ROW_Y[1], W - half - 2, 18, "Turn the faces round to look the other way")
		if ui.button(c, 123, X, editlayout.ROW_Y[1], half, 18, "Delete") do edit_delete_picks(s, history)
		// One button: rounded shading if any picked face is flat, otherwise back to flat.
		any_flat := false
		for f in edit.selected do if !m.faces[f].smooth do any_flat = true
		if ui.button(c, 128, X, editlayout.ROW_Y[2], half, 18, "Smooth" if any_flat else "Flat") {
			before := scene.mesh_edit_begin(s, ref.mesh)
			for f in edit.selected do m.faces[f].smooth = any_flat
			m.version += 1
			scene.mesh_edit_commit(s, history, ref.mesh, before)
		}
		ui.tooltip(c, X, editlayout.ROW_Y[2], half, 18, "Shade the faces as one rounded surface" if any_flat else "Shade each face flat again")
		if ui.button(c, 133, X + half + 2, editlayout.ROW_Y[2], W - half - 2, 18, "Subdivide") do edit_face_action(s, history, m, ref.mesh, .Subdivide)
		ui.tooltip(c, X + half + 2, editlayout.ROW_Y[2], W - half - 2, 18, "Split each face into smaller ones")
		if ui.button(c, 129, X, editlayout.ROW_Y[3], half, 18, "Duplicate") {
			before := scene.mesh_edit_begin(s, ref.mesh)
			if copies, ok := scene.mesh_duplicate_faces(m, edit.selected[:]); ok {
				scene.mesh_edit_commit(s, history, ref.mesh, before)
				sound.play(.Add)
				clear(&edit.selected)
				append(&edit.selected, ..copies)   // the copies stay picked, ready to drag away
				edit.changed = true
			} else {
				scene.mesh_destroy(&before)
			}
		}
		ui.tooltip(c, X, editlayout.ROW_Y[3], half, 18, "Copy the faces in place; drag the copy away")
		if ui.button(c, 145, X + half + 2, editlayout.ROW_Y[3], W - half - 2, 18, "Separate") {
			from := history.at
			before := scene.mesh_edit_begin(s, ref.mesh)
			if part, ok := scene.mesh_separate(m, edit.selected[:]); ok {
				scene.mesh_edit_commit(s, history, ref.mesh, before)
				// A new shape where the old one is: same parent, placing and material; one undo step.
				orig := scene.find_node(s, edit.node)^
				pid := scene.add_mesh(s, part)
				name := fmt.tprintf("%s part", orig.name)
				id := scene.add_node_step(s, history, name, scene.Shape(scene.Mesh_Ref{mesh = pid}), orig.xform.position, orig.material)
				nn := scene.find_node(s, id)
				nn.xform, nn.parent = orig.xform, orig.parent
				history.edits[history.at - 1].after = scene.node_values(nn)
				history.edits[history.at - 1].before = scene.node_values(nn)
				history.edits[history.at - 1].before.hidden = true
				scene.one_action(history, from)
				sound.play(.Add)
				clear(&edit.selected)
				edit_message = fmt.bprintf(edit_message_buf[:], "Separated into %s", name)
			} else {
				scene.mesh_destroy(&before)
			}
		}
		ui.tooltip(c, X + half + 2, editlayout.ROW_Y[3], W - half - 2, 18, "Make the faces a shape of their own")
		ui.tooltip(c, X, editlayout.ROW_Y[0], half, 18, "Push the face out, with new sides")
		ui.tooltip(c, X + half + 2, editlayout.ROW_Y[0], W - half - 2, 18, "A smaller face inside this one")
	}
	if edit.kind == .Face && len(edit.selected) == 0 {
		// Whole-model face tools, while no face is picked (the picked-face tools use these rows).
		if ui.button(c, 147, X, editlayout.ROW_Y[0], W, 18, "Triangles to quads") {
			before := scene.mesh_edit_begin(s, ref.mesh)
			made := scene.mesh_tris_to_quads(m, nil)
			if made > 0 {
				scene.mesh_edit_commit(s, history, ref.mesh, before)
			} else {
				scene.mesh_destroy(&before)
			}
			edit_message = fmt.bprintf(edit_message_buf[:], "%d pairs of triangles became four-sided faces", made)
		}
		ui.tooltip(c, X, editlayout.ROW_Y[0], W, 18, "Join flat pairs of triangles (Quake models), so Loop cut and Bevel work")
		if ui.button(c, 148, X, editlayout.ROW_Y[1], W, 18, "All to triangles") {
			before := scene.mesh_edit_begin(s, ref.mesh)
			if scene.mesh_triangulate(m, nil) {
				scene.mesh_edit_commit(s, history, ref.mesh, before)
			} else {
				scene.mesh_destroy(&before)
			}
		}
		ui.tooltip(c, X, editlayout.ROW_Y[1], W, 18, "Cut every face into triangles, as games want them")
	}
	if edit.kind == .Edge && len(edit.selected) > 0 {
		half := (W - 2) / 2
		if ui.button(c, 132, X + half + 2, editlayout.ROW_Y[0], W - half - 2, 18, "Loop cut") {
			// A ring of quads through the first picked edge, cut through the middle.
			before := scene.mesh_edit_begin(s, ref.mesh)
			scene.mesh_loop_cut(m, edit.selected[0])
			scene.mesh_edit_commit(s, history, ref.mesh, before)
			clear(&edit.selected)
		}
		ui.tooltip(c, X + half + 2, editlayout.ROW_Y[0], W - half - 2, 18, "Cut the ring of faces across this edge in two")
	}
	if edit.kind == .Edge && len(edit.selected) > 0 && ui.button(c, 126, X, editlayout.ROW_Y[0], (W - 2) / 2, 18, "Split") {
		before := scene.mesh_edit_begin(s, ref.mesh)
		if scene.mesh_split_edges(m, edit.selected[:]) {
			scene.mesh_edit_commit(s, history, ref.mesh, before)
			clear(&edit.selected)
		} else {
			scene.mesh_destroy(&before)
		}
	}
	if edit.kind == .Edge && len(edit.selected) > 0 && ui.button(c, 134, X, editlayout.ROW_Y[1], W, 18, "Bevel") {
		// A tenth of the first picked edge's length: visible, and well clear of the neighbours.
		pts: [dynamic]u32
		scene.mesh_element_points(m^, .Edge, edit.selected[0], &pts)
		width := 0.1 * linalg.length(m.positions[pts[1]] - m.positions[pts[0]]) if len(pts) == 2 else 0
		delete(pts)
		before := scene.mesh_edit_begin(s, ref.mesh)
		if scene.mesh_bevel_edges(m, edit.selected[:], width) {
			scene.mesh_edit_commit(s, history, ref.mesh, before)
			clear(&edit.selected)
		} else {
			scene.mesh_destroy(&before)
			edit_message = "Bevel works on edges between two four-sided faces"
		}
	}
	if edit.kind == .Edge && len(edit.selected) > 0 do ui.tooltip(c, X, editlayout.ROW_Y[1], W, 18, "Cut the edges off with a narrow face")
	if edit.kind == .Edge && len(edit.selected) > 0 {
		two := len(edit.selected) == 2
		fill_w := (W - 2) / 2 if two else W
		if ui.button(c, 139, X, editlayout.ROW_Y[2], fill_w, 18, "Fill hole") {
			before := scene.mesh_edit_begin(s, ref.mesh)
			if scene.mesh_fill_hole(m, edit.selected[0]) {
				scene.mesh_edit_commit(s, history, ref.mesh, before)
				clear(&edit.selected)
			} else {
				scene.mesh_destroy(&before)
				edit_message = "Fill hole needs an edge on the rim of a hole (an edge with a face on one side only)"
			}
		}
		ui.tooltip(c, X, editlayout.ROW_Y[2], fill_w, 18, "Close the hole this edge is on with one face")
		if two {
			if ui.button(c, 140, X + fill_w + 2, editlayout.ROW_Y[2], W - fill_w - 2, 18, "Bridge") {
				before := scene.mesh_edit_begin(s, ref.mesh)
				if scene.mesh_bridge(m, edit.selected[0], edit.selected[1]) {
					scene.mesh_edit_commit(s, history, ref.mesh, before)
					clear(&edit.selected)
				} else {
					scene.mesh_destroy(&before)
					edit_message = "Bridge needs one edge on each of two holes with the same number of points"
				}
			}
			ui.tooltip(c, X + fill_w + 2, editlayout.ROW_Y[2], W - fill_w - 2, 18, "Join two holes with a tube of faces")
		}
	}
	if edit.kind == .Edge && len(edit.selected) > 0 {
		half := (W - 2) / 2
		if ui.button(c, 143, X, editlayout.ROW_Y[3], half, 18, "Dissolve") do edit_delete_picks(s, history)
		ui.tooltip(c, X, editlayout.ROW_Y[3], half, 18, "Remove the edges, joining the faces beside them")
		if ui.button(c, 144, X + half + 2, editlayout.ROW_Y[3], W - half - 2, 18, "Extend") {
			// Outwards in the faces' own plane, by half the edges' length; drag on from there.
			out, length := maths.Vec3{}, f32(0)
			for e in edit.selected {
				fi, k := scene.mesh_corner_face(m^, e)
				if fi < 0 do continue
				f := m.faces[fi]
				a := m.positions[m.corners[int(f.first) + k].vertex]
				b := m.positions[m.corners[int(f.first) + (k + 1) % int(f.count)].vertex]
				middle := maths.Vec3{}
				for j in 0 ..< f.count do middle += m.positions[m.corners[f.first + j].vertex]
				out += (a + b) / 2 - middle / f32(f.count)
				length += linalg.length(b - a)
			}
			step := 0.5 * length / f32(len(edit.selected))
			before := scene.mesh_edit_begin(s, ref.mesh)
			if linalg.length(out) > 1e-6 && scene.mesh_extrude_edges(m, edit.selected[:], linalg.normalize(out) * step) {
				scene.mesh_edit_commit(s, history, ref.mesh, before)
				clear(&edit.selected)
			} else {
				scene.mesh_destroy(&before)
				edit_message = "Extend works on open edges (a face on one side only)"
			}
		}
		ui.tooltip(c, X + half + 2, editlayout.ROW_Y[3], W - half - 2, 18, "Grow new faces out from open edges")
	}
	if edit.kind == .Point && ui.button(c, 135, X, editlayout.ROW_Y[1], W, 18, "Weld") {
		// Points closer than a thousandth of the model's size become one: imported models are
		// often split at every texture seam, and edits tear them apart there.
		lo, hi := scene.mesh_bounds(m^)
		before := scene.mesh_edit_begin(s, ref.mesh)
		gone := scene.mesh_weld(m, 0.001 * max(linalg.length(hi - lo), 1e-6))
		if gone > 0 {
			scene.mesh_edit_commit(s, history, ref.mesh, before)
			clear(&edit.selected)
		} else {
			scene.mesh_destroy(&before)
		}
		edit_message = fmt.bprintf(edit_message_buf[:], "Weld joined %d points", gone)
	}
	if edit.kind == .Point do ui.tooltip(c, X, editlayout.ROW_Y[1], W, 18, "Join points that sit on top of each other")
	if edit.kind == .Point && len(edit.selected) == 2 {
		half := (W - 2) / 2
		if ui.button(c, 138, X + half + 2, editlayout.ROW_Y[0], W - half - 2, 18, "Connect") {
			before := scene.mesh_edit_begin(s, ref.mesh)
			if scene.mesh_connect_points(m, u32(edit.selected[0]), u32(edit.selected[1])) {
				scene.mesh_edit_commit(s, history, ref.mesh, before)
			} else {
				scene.mesh_destroy(&before)
				edit_message = "Connect needs two points across one face, not already joined by an edge"
			}
		}
		ui.tooltip(c, X + half + 2, editlayout.ROW_Y[0], W - half - 2, 18, "Split their face along a new edge between them")
	}
	if edit.kind == .Point && len(edit.selected) > 1 && ui.button(c, 127, X, editlayout.ROW_Y[0], W if len(edit.selected) != 2 else (W - 2) / 2, 18, "Join") {
		pts := make([]u32, len(edit.selected), context.temp_allocator)
		for p, i in edit.selected do pts[i] = u32(p)
		before := scene.mesh_edit_begin(s, ref.mesh)
		kept := scene.mesh_join_points(m, pts)
		scene.mesh_edit_commit(s, history, ref.mesh, before)
		clear(&edit.selected)
		if kept >= 0 do append(&edit.selected, kept)   // the joined point stays picked
	}
	half_w := (W - 2) / 2
	if ui.button(c, 136, X + half_w + 2, editlayout.ROW_Y[4], W - half_w - 2, 18, "Mirror X") {
		// The other half, across the shape's own middle (x = 0), joined along it.
		before := scene.mesh_edit_begin(s, ref.mesh)
		scene.mesh_mirror(m, 0)
		scene.mesh_edit_commit(s, history, ref.mesh, before)
		clear(&edit.selected)
	}
	ui.tooltip(c, X + half_w + 2, editlayout.ROW_Y[4], W - half_w - 2, 18, "Build the other half across the middle")
	if ui.button(c, 130, X, editlayout.ROW_Y[5], half_w, 18, "Pick all") {
		clear(&edit.selected)
		for i in 0 ..< scene.mesh_element_count(m^, edit.kind) do append(&edit.selected, i)
		if edit.kind == .Edge {   // an edge shared by two faces is listed once, by its first corner
			clear(&edit.selected)
			seen := make(map[[2]u32]bool, context.temp_allocator)
			for f in m.faces do for k in 0 ..< f.count {
				a := m.corners[f.first + k].vertex
				b := m.corners[f.first + (k + 1) % f.count].vertex
				key := [2]u32{min(a, b), max(a, b)}
				if key in seen do continue
				seen[key] = true
				append(&edit.selected, int(f.first + k))
			}
		}
		edit.changed = true
	}
	if ui.button(c, 137, X, editlayout.ROW_Y[4], half_w, 18, "Round") {
		// One round of Catmull-Clark smoothing over the whole shape: corners soften, faces x4.
		before := scene.mesh_edit_begin(s, ref.mesh)
		scene.mesh_smooth(m)
		for &f in m.faces do f.smooth = true   // a rounded shape is meant to look round, not faceted
		scene.mesh_edit_commit(s, history, ref.mesh, before)
		clear(&edit.selected)
	}
	ui.tooltip(c, X, editlayout.ROW_Y[4], half_w, 18, "Round the whole shape off (four times the faces)")
	if ui.button(c, 125, X + half_w + 2, editlayout.ROW_Y[5], W - half_w - 2, 18, "Save OBJ") && !export_held(s, .Model_OBJ, edit.node) do edit_message = export_mesh(m, n.name)
	ui.tooltip(c, X + half_w + 2, editlayout.ROW_Y[5], W - half_w - 2, 18, "Write this shape to a file other programs open")
	export_folder_line(c, .Model, X, panellayout.EXPORT_FOLDER_Y, W)
	xray_x := X + editlayout.LOOK_W + editlayout.BUTTON_GAP
	done_x := xray_x + editlayout.XRAY_W + editlayout.BUTTON_GAP
	if ui.button(c, 141, X, editlayout.ROW_Y[6], editlayout.LOOK_W, 18, "Focus") do request_focus(s, edit.node, c.w, c.h)
	ui.tooltip(c, X, editlayout.ROW_Y[6], editlayout.LOOK_W, 18, "Point the camera at the picked parts (F)")
	new_xray := ui.toggle(c, 142, xray_x, editlayout.ROW_Y[6], editlayout.XRAY_W, 18, "X-ray", edit.xray)
	if new_xray != edit.xray {
		edit.xray = new_xray
		edit.changed = true
	}
	ui.tooltip(c, xray_x, editlayout.ROW_Y[6], editlayout.XRAY_W, 18, "See hidden parts (G)")
	return !ui.button(c, 124, done_x, editlayout.ROW_Y[6], editlayout.DONE_W, 18, "Done")
}

// Run a face action on the picked faces as one undo step, and remember it for Again.
edit_face_action :: proc(s: ^scene.Scene, history: ^scene.History, m: ^scene.Mesh, mesh: scene.Mesh_ID, action: Face_Action, distance: f32 = -1) {
	before := scene.mesh_edit_begin(s, mesh)
	used := face_action_apply(m, edit.selected[:], action, distance)
	scene.mesh_edit_commit(s, history, mesh, before)
	face_last_set(action, used, edit.selected[:])
	if action == .Subdivide do clear(&edit.selected)   // the faces are new ones
	edit.changed = true
}

// Again: the last face action on the faces picked now; an Extrude goes as far in all as the last.
edit_again :: proc(s: ^scene.Scene, history: ^scene.History, m: ^scene.Mesh, n: ^scene.Node) {
	if edit.kind != .Face || len(edit.selected) == 0 || face_last.action == .None do return
	ref := n.kind.(scene.Shape).(scene.Mesh_Ref)
	edit_face_action(s, history, m, ref.mesh, face_last.action, face_last.distance if face_last.action == .Extrude else -1)
}
