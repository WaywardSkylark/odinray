// SPDX-License-Identifier: GPL-2.0-or-later
// The Check box over the picture: what is wrong with a model and what can be done about it. It
// opens from Check in the Shape drawer, and by itself before an export of a model with problems.
package main

import "core:fmt"
import "src:panellayout"
import "src:scene"
import "src:sound"
import "src:ui"

CHECK_BUTTON_ID :: 740
CHECK_BOX_ID :: 741   // 741 Close, 742 Fix all, 743 Export; from 744 three for each problem
CHECK_BOX_W :: 330
CHECK_ROW_H :: 27

// Each problem in few words (one, many), why it matters, and what Fix does.
CHECK_ONE :: [scene.Mesh_Problem]string{
	.Bad_Index = "broken face", .Not_A_Number = "point that is nowhere", .Doubled = "doubled point", .Flat = "face with no area",
	.Wrong_Way = "face turned backwards", .Crowded_Edge = "edge with 3+ faces", .Hole = "open edge (a hole)",
}
CHECK_MANY :: [scene.Mesh_Problem]string{
	.Bad_Index = "broken faces", .Not_A_Number = "points that are nowhere", .Doubled = "doubled points", .Flat = "faces with no area",
	.Wrong_Way = "faces turned backwards", .Crowded_Edge = "edges with 3+ faces", .Hole = "open edges (holes)",
}
CHECK_WHY :: [scene.Mesh_Problem]string{
	.Bad_Index    = "They name missing points; a game may crash.",
	.Not_A_Number = "Their place is no number; a game may crash.",
	.Doubled      = "The surface can tear there. Games don't mind.",
	.Flat         = "They can't catch light and may flicker.",
	.Wrong_Way    = "Most games don't draw a face from behind.",
	.Crowded_Edge = "Light and shadow go wrong. Delete the extra.",
	.Hole         = "You can see inside the model through them.",
}
CHECK_FIX :: [scene.Mesh_Problem]string{
	.Bad_Index    = "Take these faces out",
	.Not_A_Number = "Put each point in the middle of its neighbours",
	.Doubled      = "Join points that sit on top of each other",
	.Flat         = "Take these faces out",
	.Wrong_Way    = "Turn them to agree with the faces around them",
	.Crowded_Edge = "",
	.Hole         = "Close each simple hole with one face",
}
// What is worth stopping an export for: doubled points do no harm in a game.
CHECK_EXPORT :: ~scene.Mesh_Problems{.Doubled}

Check_Box :: struct {
	open:      bool,
	node:      scene.Node_ID,
	exporting: bool,         // an export waits for an answer
	row:       Export_Row,   // which one
	at:        Game_Key,     // the scene as it was when counted
	counted:   bool,
	counts:    [scene.Mesh_Problem]int,
	rows:      int,          // problems listed: the box is only as tall as they need, to leave the model in sight
}
check_box: Check_Box

// Problems the user chose to leave, for the last few models: the box and the exports pass over them.
Check_Left :: struct { scene_number: u64, mesh: scene.Mesh_ID, problems: scene.Mesh_Problems }
check_left: [32]Check_Left
check_left_next: int
check_passed: struct { scene_number: u64, mesh: scene.Mesh_ID, version: u64 }   // exported anyway as it was: a second pick (to replace a file) does not ask again

check_left_for :: proc(mesh: scene.Mesh_ID, add := false) -> ^Check_Left {
	for &l in check_left do if l.mesh == mesh && l.scene_number == game_scene_number do return &l
	if !add do return nil
	l := &check_left[check_left_next]
	check_left_next = (check_left_next + 1) % len(check_left)
	l^ = {game_scene_number, mesh, {}}
	return l
}

check_open :: proc(node: scene.Node_ID) {
	check_box = {open = true, node = node}
}

// Whether an export of this thing has to wait: its model has problems nobody has answered for.
// Opens the box, whose Export button goes on with it.
export_held :: proc(s: ^scene.Scene, row: Export_Row, node: scene.Node_ID) -> bool {
	n := scene.find_node(s, node)
	if n == nil do return false
	ref, is_mesh := mesh_ref_of(n)
	if !is_mesh do return false
	m := scene.find_mesh(s, ref.mesh)
	if m == nil do return false
	if check_passed == {game_scene_number, ref.mesh, m.version} do return false
	problems := CHECK_EXPORT
	if l := check_left_for(ref.mesh); l != nil do problems -= l.problems
	for list, p in scene.mesh_check(m) do if len(list) > 0 && p in problems {
		check_open(node)
		check_box.exporting, check_box.row = true, row
		return true
	}
	return false
}

check_box_rect :: proc(w, h: int) -> ui.Rect {
	v := view_area(w, h)
	return {v.x + 8, v.y + 6, min(CHECK_BOX_W, v.w - 16), 42 + CHECK_ROW_H * max(check_box.rows, 1)}
}

// Repair these problems as one undo step.
check_fix :: proc(s: ^scene.Scene, history: ^scene.History, mesh: scene.Mesh_ID, problems: scene.Mesh_Problems) {
	m := scene.find_mesh(s, mesh)
	before := scene.mesh_edit_begin(s, mesh)
	changed := false
	for p in scene.Mesh_Problem do if p in problems do changed |= scene.mesh_fix(m, p)
	if !changed {
		scene.mesh_destroy(&before)
		sound.play(.Error)
		edit_message = "That can't be mended by itself: Select shows where it is"
		return
	}
	scene.mesh_edit_commit(s, history, mesh, before)
	if edit.on do clear(&edit.selected)   // the picks' numbers are the old ones
	edit.changed = true
	left := 0
	for list, p in scene.mesh_check(m) do if p in problems do left += len(list)
	edit_message = "Fixed (Ctrl+Z puts it back)" if left == 0 else fmt.bprintf(edit_message_buf[:], "Fixed what it could; %d left (Select shows where)", left)
}

// The box itself. Returns the selection: Select picks the model it is about.
draw_check_box :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID) -> scene.Node_ID {
	n := scene.find_node(s, check_box.node)
	ref: scene.Mesh_Ref
	is_mesh := false
	if n != nil && !n.hidden do ref, is_mesh = mesh_ref_of(n)
	m := scene.find_mesh(s, ref.mesh) if is_mesh else nil
	if m == nil {   // deleted, or another scene
		check_box = {}
		return selected
	}
	if key := game_key(history); !check_box.counted || key != check_box.at {
		for list, p in scene.mesh_check(m) do check_box.counts[p] = len(list)
		check_box.counted, check_box.at = true, key
	}
	left: scene.Mesh_Problems
	if l := check_left_for(ref.mesh); l != nil do left = l.problems
	check_box.rows = 0
	for count, p in check_box.counts do if count > 0 && p not_in left do check_box.rows += 1
	r := check_box_rect(c.w, c.h)
	clip := ui.viewport(c)
	if ui.inside(r, c.pointer.x, c.pointer.y) do c.over = true
	ui.draw_bevel(c, clip, r, ui.COLORS.background, true)
	title_clip := ui.Rect{r.x + 6, r.y + 5, r.w - 56, ui.GLYPH_H}
	ui.label(c, r.x + 6, r.y + 5, fmt.tprintf("BEFORE EXPORT: %s" if check_box.exporting else "CHECK: %s", n.name), false, &title_clip)
	if ui.button(c, CHECK_BOX_ID, r.x + r.w - 44, r.y + 3, 40, 14, "Close") {
		check_box = {}
		return selected
	}
	ui.tooltip(c, r.x + r.w - 44, r.y + 3, 40, 14, "Close without exporting" if check_box.exporting else "Close this box")

	one, many, why, fix := CHECK_ONE, CHECK_MANY, CHECK_WHY, CHECK_FIX
	elements := scene.MESH_PROBLEM_ELEMENT
	y := r.y + 22
	fixable: scene.Mesh_Problems
	shown, stopping := 0, 0
	for p in scene.Mesh_Problem {
		count := check_box.counts[p]
		if count == 0 || p in left do continue
		shown += 1
		if p in CHECK_EXPORT do stopping += 1
		if fix[p] != "" do fixable += {p}
		id := CHECK_BOX_ID + 3 + 3 * int(p)
		x := r.x + r.w - 126
		text_clip := ui.Rect{r.x + 6, y, x - r.x - 8, 12}
		ui.label(c, r.x + 6, y + 2, fmt.tprintf("%d %s", count, one[p] if count == 1 else many[p]), false, &text_clip)
		ui.label(c, r.x + 6, y + 15, why[p], true)
		if ui.button(c, id, x, y, 28, 13, "Fix", nil, fix[p] != "") do check_fix(s, history, ref.mesh, {p})
		ui.tooltip(c, x, y, 28, 13, fix[p] if fix[p] != "" else "No safe repair: Select them, then delete the face too many")
		// Broken faces have no place to show.
		if ui.button(c, id + 1, x + 30, y, 42, 13, "Select", nil, p != .Bad_Index) {
			picks := scene.mesh_check(m)[p]
			if edit.on do edit_leave()
			show_tool(panellayout.TAB_SHAPE)
			edit_enter(s, check_box.node)
			edit.kind = elements[p]
			append(&edit.selected, ..picks[:])
			node := check_box.node
			check_box = {}
			return node
		}
		ui.tooltip(c, x + 30, y, 42, 13, "Show them: opens Edit shape with them picked")
		if ui.button(c, id + 2, x + 74, y, 48, 13, "Leave") do check_left_for(ref.mesh, add = true).problems += {p}
		ui.tooltip(c, x + 74, y, 48, 13, "It is meant to be so: don't mention it again for this model")
		y += CHECK_ROW_H
	}
	if shown == 0 do ui.label(c, r.x + 6, y + 2, "Nothing wrong with it." if left == {} else "Nothing else wrong with it.")
	foot := r.y + r.h - 20
	if ui.button(c, CHECK_BOX_ID + 1, r.x + 6, foot, 60, 16, "Fix all", nil, fixable != {}) do check_fix(s, history, ref.mesh, fixable)
	ui.tooltip(c, r.x + 6, foot, 60, 16, "Make every repair above, as one undo step")
	if check_box.exporting {
		w := 100
		x := r.x + r.w - w - 6
		if ui.button(c, CHECK_BOX_ID + 2, x, foot, w, 16, "Export anyway" if stopping > 0 else "Export") {
			row, node := check_box.row, check_box.node
			check_passed = {game_scene_number, ref.mesh, m.version}
			check_box = {}
			export_do(s, row, node)
			return selected
		}
		ui.tooltip(c, x, foot, w, 16, "Write the file with the model as it is now")
	} else if left != {} {
		if ui.button(c, CHECK_BOX_ID + 2, r.x + r.w - 106, foot, 100, 16, "Show left ones") do check_left_for(ref.mesh).problems = {}
		ui.tooltip(c, r.x + r.w - 106, foot, 100, 16, "List again what you chose to leave")
	}
	return selected
}
