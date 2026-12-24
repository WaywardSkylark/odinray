// SPDX-License-Identifier: GPL-2.0-or-later
// The hand: how a thing dragged in the picture moves. The left button slides it at the height it
// was grabbed; Shift+left moves it straight up and down; the middle button moves it along a
// single floor line. Right-drag always turns the camera (see right_drag_step). Ctrl snaps the
// move to a tidy step, and a number typed while the button is held sets the exact distance. Pure
// procs, so the rules are tested without a window.
package main

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:strconv"
import "src:maths"
import "src:platform"
import "src:scene"
import "src:snapping"

// Which way a drag moves a thing.
Hand_Way :: enum {
	Slide,   // left button: across the floor, at the grabbed height
	Up_Down, // Shift+left button: straight up and down
	Line,    // middle button: along X or Z, whichever the pointer first moves along
}

// One drag of a thing in the picture.
Hand_Drag :: struct {
	way:   Hand_Way,
	start: maths.Vec3,   // the thing's position at the press
	grab:  maths.Vec3,   // the point of it that was grabbed
	line:  int,          // for Line: 1 is X, 3 is Z, 0 until the pointer has moved enough
	typed: [16]u8,       // a distance typed while the button is held
	typed_len: int,
}

// Pixels of movement, in world units at the grab, before a Line drag picks its axis.
LINE_PICK_DISTANCE :: f32(0.05)

// A right-drag in the view that turns the camera. It starts only from a press in the view, not on
// a panel or while a modal is open, and never selects, moves or edits anything.
Right_Drag :: struct { in_view: bool }

// Advance a right-drag: turn the camera while the right button is held after a press in the view.
// Returns true when the camera turned this frame.
right_drag_step :: proc(rd: ^Right_Drag, s: ^scene.Scene, input: platform.Input, over_panel: bool, modal: bool) -> bool {
	if input.other_pressed == 3 do rd.in_view = !over_panel && !modal
	if input.other_released == 3 || input.other_held != 3 {
		rd.in_view = false
		return false
	}
	if !rd.in_view || (input.right_drag_x == 0 && input.right_drag_y == 0) do return false
	scene.orbit(s, -input.right_drag_x * 0.016, input.right_drag_y * 0.016, 1)
	return true
}

// The mouse button that can start a thing drag.
Hand_Button :: enum { Left, Middle, Right }

// Which drag way a button and Shift choose. Right never grabs a thing: right-drag turns the camera.
hand_way_for :: proc(button: Hand_Button, shift: bool) -> (way: Hand_Way, ok: bool) {
	switch button {
	case .Left:
		return .Up_Down if shift else .Slide, true
	case .Middle:
		return .Line, true
	case .Right:
	}
	return .Slide, false
}

// Place a thing for the pointer's ray now. Returns true when the node changed (or was already moved
// on a later frame); a still pointer with no move and no edit returns false.
hand_move_node :: proc(s: ^scene.Scene, history: ^scene.History, id: scene.Node_ID, d: ^Hand_Drag, ray: maths.Ray, step: f32, moved: ^bool) -> bool {
	n := scene.find_node(s, id)
	if n == nil do return false
	p, ok := hand_position(d, ray, step)
	if !ok do return false
	if !moved^ && p == d.start do return false
	v := scene.node_values(n)
	v.xform.position = p
	scene.set_node(s, history, id, v, dragging = moved^)
	moved^ = true
	return true
}

// The distance typed so far, if it reads as a number.
hand_typed_amount :: proc(d: ^Hand_Drag) -> (amount: f32, ok: bool) {
	if d.typed_len == 0 do return 0, false
	return strconv.parse_f32(string(d.typed[:d.typed_len]))
}

// Add typed characters: digits, a point and a leading minus; anything else is ignored.
// backspace takes one away first.
hand_type :: proc(d: ^Hand_Drag, text: []u8, backspace: bool) {
	if backspace && d.typed_len > 0 do d.typed_len -= 1
	for b in text {
		ok := (b >= '0' && b <= '9') || b == '.' || (b == '-' && d.typed_len == 0)
		if ok && d.typed_len < len(d.typed) {
			d.typed[d.typed_len] = b
			d.typed_len += 1
		}
	}
}

// Where the thing goes for the pointer's ray now. step > 0 snaps the move to that step (Ctrl).
// A typed distance replaces the move's length, keeping its direction (for a drag that has not
// moved yet: along the axis, or nowhere for a slide). ok is false when the ray cannot place it
// (the pointer looks away from the floor at that height); the thing then stays where it is.
hand_position :: proc(d: ^Hand_Drag, ray: maths.Ray, step: f32) -> (pos: maths.Vec3, ok: bool) {
	move: maths.Vec3
	switch d.way {
	case .Slide:
		p := scene.ray_at_height(ray, d.grab.y) or_return
		move = p - d.grab
		move.y = 0
	case .Up_Down:
		// The point on the upright line through the grab that is nearest the pointer's ray.
		up := maths.Vec3{0, 1, 0}
		w := d.grab - ray.origin
		b := linalg.dot(up, ray.dir)
		denom := 1 - b * b
		if denom < 1e-6 do return d.start, false   // looking straight down or up: no height to read
		t := (b * linalg.dot(ray.dir, w) - linalg.dot(up, w)) / denom
		move = up * t
	case .Line:
		p := scene.ray_at_height(ray, d.grab.y) or_return
		delta := p - d.grab
		if d.line == 0 && max(abs(delta.x), abs(delta.z)) >= LINE_PICK_DISTANCE {
			d.line = 1 if abs(delta.x) >= abs(delta.z) else 3
		}
		switch d.line {
		case 1: move = {delta.x, 0, 0}
		case 3: move = {0, 0, delta.z}
		}
	}
	if step > 0 {
		s := snapping.snap_move({move.x, move.y, move.z}, step, 0)
		move = {s.x, s.y, s.z}
	}
	if amount, typed := hand_typed_amount(d); typed {
		dir := move
		if linalg.length(dir) < 1e-6 {
			switch {
			case d.way == .Up_Down: dir = {0, 1, 0}
			case d.way == .Line && d.line == 1: dir = {1, 0, 0}
			case d.way == .Line && d.line == 3: dir = {0, 0, 1}
			}
		}
		if l := linalg.length(dir); l > 1e-6 do move = dir / l * amount
	}
	return d.start + move, true
}

// The status line while a thing is held: what the other buttons and keys do, or the typed distance.
hand_status :: proc(d: ^Hand_Drag, buf: []u8) -> string {
	if d.typed_len > 0 {
		return fmt.bprintf(buf, "Distance %s: let go to place it there. Esc forgets the number.", string(d.typed[:d.typed_len]))
	}
	switch d.way {
	case .Up_Down: return "Lifting: up and down only. Ctrl snaps; type a number for an exact distance."
	case .Line:    return "Along one line. Ctrl snaps; type a number for an exact distance."
	case .Slide:
	}
	return "Sliding. Shift+drag: lift up and down; middle: one line. Ctrl snaps; type a number for an exact distance."
}

// The snap step for a thing of this size: a tidy tenth of it, as edit mode snaps.
hand_snap_step :: proc(s: ^scene.Scene, n: ^scene.Node) -> f32 {
	size: f32 = 1
	if lo, hi, ok := node_bounds(s, n.id); ok do size = max(hi.x - lo.x, hi.y - lo.y, hi.z - lo.z)
	if math.is_nan(size) || size <= 0 do size = 1
	return snapping.snap_step(size)
}

// The face actions Again can repeat in edit mode.
Face_Action :: enum { None, Extrude, Inset, Flip, Subdivide }

// The last face action, for Again: what it was, how far an Extrude went in all (its push plus the
// pull dragged after it, in the model's own units), and the faces it left picked.
Face_Last :: struct {
	action:   Face_Action,
	distance: f32,
	faces:    [dynamic]int,
}

face_last: Face_Last

FACE_ACTION_NAMES :: [Face_Action]string{.None = "", .Extrude = "Extrude", .Inset = "Inset", .Flip = "Flip", .Subdivide = "Subdivide"}

// How far Extrude pushes a face when it is first pressed: half the face's own size, so it shows
// at any scale.
extrude_default_distance :: proc(m: ^scene.Mesh, face: int) -> f32 {
	f := m.faces[face]
	size: f32
	for k in 0 ..< f.count {
		a := m.positions[m.corners[f.first + k].vertex]
		b := m.positions[m.corners[f.first + (k + 1) % f.count].vertex]
		size += linalg.length(b - a)
	}
	return 0.5 * size / f32(max(f.count, 1))
}

// Do a face action on the picked faces of a mesh (no history: the caller wraps it in one edit).
// distance < 0 lets Extrude choose each face's own distance. Returns the distance Extrude used
// (the mean, when faces differ).
face_action_apply :: proc(m: ^scene.Mesh, faces: []int, action: Face_Action, distance: f32 = -1) -> (used: f32) {
	switch action {
	case .None:
	case .Extrude:
		for f in faces {
			d := distance if distance >= 0 else extrude_default_distance(m, f)
			scene.mesh_extrude_face(m, f, d)
			used += d / f32(len(faces))
		}
	case .Inset:
		for f in faces do scene.mesh_inset_face(m, f, 0.25)
	case .Flip:
		for f in faces do scene.mesh_flip_face(m, f)
	case .Subdivide:
		scene.mesh_subdivide_faces(m, faces)
	}
	return
}

// Remember a face action for Again.
face_last_set :: proc(action: Face_Action, distance: f32, faces: []int) {
	face_last.action, face_last.distance = action, distance
	clear(&face_last.faces)
	append(&face_last.faces, ..faces)
}

// A drag of the picked faces just ended, moving them by local_move (model units). Straight after an
// Extrude of those same faces, the pull along their facing is added to the distance Again uses.
face_last_pulled :: proc(m: ^scene.Mesh, faces: []int, local_move: maths.Vec3) {
	if face_last.action != .Extrude || len(faces) != len(face_last.faces) do return
	normal: maths.Vec3
	for f, i in faces {
		if f != face_last.faces[i] || f >= len(m.faces) do return
		normal += scene.mesh_face_normal(m^, f)
	}
	if l := linalg.length(normal); l > 1e-6 do face_last.distance += linalg.dot(local_move, normal / l)
}
