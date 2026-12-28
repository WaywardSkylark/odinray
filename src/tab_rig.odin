// SPDX-License-Identifier: GPL-2.0-or-later
// The Rig tab: bones, weights and posing.
package main

import "core:fmt"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"
import "src:games/quake3"
import "src:scene"
import "src:ui"
import "src:panellayout"

rig_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	m: ^scene.Mesh
	ref: scene.Mesh_Ref
	is_mesh := false
	if n != nil {
		if r, ok := mesh_ref_of(n); ok {
			if mm := scene.find_mesh(s, r.mesh); mm != nil {
				ref = r
				m = mm
				is_mesh = true
			}
		}
	}
	if !is_mesh {
		ui.label(c, X, CY + 2, "Click a model to rig it", true)
	} else {
		weight_modes := [3]string{"Add", "Subtract", "Smooth"}
		rows := make([dynamic]string, context.temp_allocator)
		for b, i in m.bones {
			depth := 0
			p := b.parent
			for _ in 0 ..< len(m.bones) {
				if p < 0 || p >= i || p >= len(m.bones) do break
				depth += 1
				p = m.bones[p].parent
			}
			sb := strings.builder_make(context.temp_allocator)
			for _ in 0 ..< depth do strings.write_string(&sb, "  ")
			strings.write_string(&sb, b.name)
			append(&rows, strings.to_string(sb))
		}
		if len(rows) > 0 {
			clicked := ui.list(c, 181, X, panellayout.RIG_LIST_Y, W, panellayout.RIG_LIST_H,
				rows[:], rig_selected_bone, &rig_list_scroll)
			if clicked >= 0 && clicked != rig_selected_bone do rig_selected_bone = clicked
		} else {
			ui.label(c, X, panellayout.RIG_LIST_Y + 4, "No bones", true)
		}
		bone_ok := rig_selected_bone >= 0 && rig_selected_bone < len(m.bones)
		if !rig_name_editing {
			if bone_ok {
				if rig_name_for != selected || rig_name_bone != rig_selected_bone {
					rig_name_len = copy(rig_name_buf[:], m.bones[rig_selected_bone].name)
					rig_name_for = selected
					rig_name_bone = rig_selected_bone
				}
			} else {
				rig_name_len = 0
				rig_name_for = selected
				rig_name_bone = -1
			}
		}
		ui.text_field(c, RIG_NAME_FIELD, X, panellayout.RIG_RENAME_Y, W,
			panellayout.RIG_RENAME_H, rig_name_buf[:], &rig_name_len)
		if rig_name_editing && c.focus_id != RIG_NAME_FIELD {
			if rig_name_for == selected && rig_name_bone >= 0 && rig_name_bone < len(m.bones) {
				name := string(rig_name_buf[:rig_name_len])
				if name != m.bones[rig_name_bone].name {
					scene.mesh_rename_bone(s, history, ref.mesh, rig_name_bone, name)
				}
			}
			rig_name_for = 0
			rig_name_bone = -1
		}
		rig_name_editing = c.focus_id == RIG_NAME_FIELD

		toggle_w := (W - 2 * panellayout.RIG_BTN_GAP) / 3
		// Three switches, orange when on: a tick box would leave their names no room.
		weights_on := rig_switch(c, 188, {X, panellayout.RIG_TOGGLE_Y, toggle_w, panellayout.RIG_TOGGLE_H}, "Weights", rig_weights_on)
		if weights_on != rig_weights_on {
			rig_weights_on = weights_on
			if rig_weights_on do rig_add_armed = false
			if rig_weights_on do rig_player_on = false
		}
		ui.tooltip(c, X, panellayout.RIG_TOGGLE_Y, toggle_w, panellayout.RIG_TOGGLE_H,
			"Show the selected bone's weights and paint them")
		xray_x := X + toggle_w + panellayout.RIG_BTN_GAP
		rig_xray = rig_switch(c, 189, {xray_x, panellayout.RIG_TOGGLE_Y, toggle_w, panellayout.RIG_TOGGLE_H}, "X-ray", rig_xray)
		ui.tooltip(c, xray_x, panellayout.RIG_TOGGLE_Y, toggle_w, panellayout.RIG_TOGGLE_H,
			"Weight brush passes through the model")
		player_x := xray_x + toggle_w + panellayout.RIG_BTN_GAP
		player_w := X + W - player_x
		player_on := rig_switch(c, 257, {player_x, panellayout.RIG_TOGGLE_Y, player_w, panellayout.RIG_TOGGLE_H}, "Player", rig_player_on)
		if player_on != rig_player_on {
			rig_player_on = player_on
			if rig_player_on {
				rig_weights_on = false
				rig_add_armed = false
			}
		}
		ui.tooltip(c, player_x, panellayout.RIG_TOGGLE_Y, player_w, panellayout.RIG_TOGGLE_H,
			"Name the moves and export the model as a Quake III player")

		if rig_weights_on {
			picked := ui.tabs_fit(c, 190, X, panellayout.RIG_MODE_Y, W,
				weight_modes[:], int(rig_weight_mode))
			rig_weight_mode = scene.Weight_Mode(picked)
			ui.tooltip(c, X, panellayout.RIG_MODE_Y, W, panellayout.RIG_MODE_H,
				"Add, subtract or smooth weights with the brush")
			rig_weight_size = ui.slider(c, 193, X, panellayout.RIG_SIZE_Y, W,
				panellayout.RIG_SLIDER_H, "Size", rig_weight_size, 4, 128)
			ui.tooltip(c, X, panellayout.RIG_SIZE_Y, W, panellayout.RIG_SLIDER_H,
				"Brush width in screen pixels")
			rig_weight_strength = ui.slider(c, 194, X, panellayout.RIG_STRENGTH_Y, W,
				panellayout.RIG_SLIDER_H, "Strength", rig_weight_strength, 0.05, 1)
			ui.tooltip(c, X, panellayout.RIG_STRENGTH_Y, W, panellayout.RIG_SLIDER_H,
				"How much each stroke changes the weights")
			rig_weight_softness = ui.slider(c, 195, X, panellayout.RIG_SOFT_Y, W,
				panellayout.RIG_SLIDER_H, "Soft", rig_weight_softness, 0, 1)
			ui.tooltip(c, X, panellayout.RIG_SOFT_Y, W, panellayout.RIG_SLIDER_H,
				"Softness of the brush edge")
		} else if rig_player_on {
			rig_player_panel(c, s, history, selected, n, ref.mesh, m)
		} else {
			half := (W - panellayout.RIG_BTN_GAP) / 2
			right_x := X + half + panellayout.RIG_BTN_GAP
			right_w := W - half - panellayout.RIG_BTN_GAP
			rig_add_armed = ui.toggle(c, 182, X, panellayout.RIG_ADD_Y, half,
				panellayout.RIG_BTN_H, "Add bone", rig_add_armed)
			ui.tooltip(c, X, panellayout.RIG_ADD_Y, half, panellayout.RIG_BTN_H,
				"Click the model to place a bone at that point")

			if ui.button(c, 183, right_x, panellayout.RIG_ADD_Y, right_w,
				panellayout.RIG_BTN_H, "Delete", nil, bone_ok) {
				if rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) &&
				   scene.mesh_delete_bone(s, history, ref.mesh, rig_selected_bone) {
					rig_selected_bone = -1
					rig_name_editing = false
					rig_name_for = 0
					rig_name_bone = -1
					if c.focus_id == RIG_NAME_FIELD do c.focus_id = 0
				}
			}
			ui.tooltip(c, right_x, panellayout.RIG_ADD_Y, right_w, panellayout.RIG_BTN_H,
				"Remove the selected bone")
			if ui.button(c, 184, X, panellayout.RIG_RESET_Y, half, panellayout.RIG_BTN_H, "Reset bone", nil, bone_ok) {
				if rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) {
					scene.mesh_reset_bone(s, history, ref.mesh, rig_selected_bone)
				}
			}
			ui.tooltip(c, X, panellayout.RIG_RESET_Y, half, panellayout.RIG_BTN_H,
				"Clear the selected bone's turn and move")

			third := (W - 2 * panellayout.RIG_BTN_GAP) / 3
			auto_w := W - third - panellayout.RIG_BTN_GAP
			if ui.button(c, 185, X, panellayout.RIG_AUTO_Y, auto_w, panellayout.RIG_BTN_H,
				"Auto weights", nil, len(m.bones) > 0) {
				scene.mesh_auto_weights(s, history, ref.mesh)
			}
			ui.tooltip(c, X, panellayout.RIG_AUTO_Y, auto_w, panellayout.RIG_BTN_H,
				"Weight points to the nearest bones")
			loop_x := X + auto_w + panellayout.RIG_BTN_GAP
			if loop := ui.toggle(c, 262, loop_x, panellayout.RIG_AUTO_Y, third, panellayout.RIG_BTN_H, "Loop", m.loop); loop != m.loop {
				scene.mesh_set_loop(s, history, ref.mesh, loop)
			}
			ui.tooltip(c, loop_x, panellayout.RIG_AUTO_Y, third, panellayout.RIG_BTN_H,
				"Play round and round: after the last key the pose blends back to the first")

			if ui.button(c, 186, right_x, panellayout.RIG_RESET_Y, right_w, panellayout.RIG_BTN_H,
				"Reset pose", nil, len(m.bones) > 0) {
				scene.mesh_reset_pose(s, history, ref.mesh)
			}
			ui.tooltip(c, right_x, panellayout.RIG_RESET_Y, right_w, panellayout.RIG_BTN_H,
				"Clear every bone's turn and move")

			// Keys: pose the bones, then Key keeps the pose at the frame shown.
			if ui.button(c, 250, X, panellayout.RIG_KEY_Y, third, panellayout.RIG_BTN_H, "Key", nil, len(m.bones) > 0) {
				scene.mesh_set_key(s, history, ref.mesh, rig_frame)
			}
			ui.tooltip(c, X, panellayout.RIG_KEY_Y, third, panellayout.RIG_BTN_H,
				"Keep this pose at this frame; frames between keys are worked out")
			kind_x := X + third + panellayout.RIG_BTN_GAP
			kind, keyed := scene.mesh_key_kind_at(m^, rig_frame)
			if ui.button(c, 261, kind_x, panellayout.RIG_KEY_Y, third, panellayout.RIG_BTN_H, scene.KEY_KIND_NAMES[kind], nil, keyed) {
				scene.mesh_cycle_key_kind(s, history, ref.mesh, rig_frame)
			}
			ui.tooltip(c, kind_x, panellayout.RIG_KEY_Y, third, panellayout.RIG_BTN_H,
				"How this key runs to the next: Smooth curve, Linear, Step (hold) or Flat (ease in and out)")
			del_x := kind_x + third + panellayout.RIG_BTN_GAP
			del_w := X + W - del_x
			if ui.button(c, 251, del_x, panellayout.RIG_KEY_Y, del_w, panellayout.RIG_BTN_H,
				"Del key", nil, keyed) {
				scene.mesh_delete_key(s, history, ref.mesh, rig_frame)
			}
			ui.tooltip(c, del_x, panellayout.RIG_KEY_Y, del_w, panellayout.RIG_BTN_H,
				"Forget the pose kept at this frame")
			rig_frame_row(c, s, m, panellayout.RIG_FRAME_Y)
		}

		status: string
		if rig_weights_on {
			hint := "Select a bone"
			if bone_ok do hint = fmt.tprintf("Bone: %s", m.bones[rig_selected_bone].name)
			hint_clip := ui.Rect{X, panellayout.RIG_HINT_Y, W, ui.GLYPH_H}
			ui.label(c, X, panellayout.RIG_HINT_Y, hint, true, &hint_clip)
			if rig_weight_painting {
				status = "Painting weights"
			} else if bone_ok {
				status = fmt.tprintf("Weights: %s", weight_modes[int(rig_weight_mode)])
			} else {
				status = "Select a bone"
			}
		} else if rig_player_on {
			status = rig_player_status if rig_player_for == selected else ""
			if status == "" do status = fmt.tprintf("Writes %s.pk3", quake3.player_clean_name(n.name, "player"))
		} else {
			hint := "Drag turn; Shift moves"
			if bone_ok && scene.bone_is_ik_end(m^, rig_selected_bone) do hint = "Drag pulls; Shift turns"
			ui.label(c, X, panellayout.RIG_HINT_Y, hint, true)
			if rig_add_armed {
				status = "Click model to add bone"
			} else if bone_ok {
				status = fmt.tprintf("Bone: %s", m.bones[rig_selected_bone].name)
			} else {
				status = "Select a bone"
			}
		}
		status_clip := ui.Rect{X, panellayout.RIG_STATUS_Y, W, ui.GLYPH_H}
		ui.label(c, X, panellayout.RIG_STATUS_Y, status, true, &status_clip)
	}
	return selected
}

// The Frame slider and Play, on the pose rows or the Player rows.
rig_frame_row :: proc(c: ^ui.Context, s: ^scene.Scene, m: ^scene.Mesh, y: int) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	last := scene.mesh_last_key(m^)
	slider_w := W - panellayout.RIG_PLAY_W - panellayout.RIG_BTN_GAP
	f := int(math.round(ui.slider(c, 252, X, y, slider_w, panellayout.RIG_SLIDER_H,
		"Frame", f32(rig_frame), 0, f32(max(last + 10, 20)))))
	if f != rig_frame {
		rig_frame = f
		scene.mesh_pose_at(m, f32(f))
		scene.touch(s)
	}
	ui.tooltip(c, X, y, slider_w, panellayout.RIG_SLIDER_H,
		"The frame to pose and key (10 a second); between keys it shows the worked-out pose")
	play_x := X + slider_w + panellayout.RIG_BTN_GAP
	can_play := scene.mesh_anim_frames(m^) > 1
	playing = ui.toggle(c, 253, play_x, y, panellayout.RIG_PLAY_W, panellayout.RIG_SLIDER_H, "Play", playing && can_play) && can_play
	ui.tooltip(c, play_x, y, panellayout.RIG_PLAY_W, panellayout.RIG_SLIDER_H,
		"Play the keys from frame 0 to the last key (and back to the first with Loop), round and round")
}

// The Player rows: the frame, the move it starts, which bones make the parts, and Export.
rig_player_panel :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node, id: scene.Mesh_ID, m: ^scene.Mesh) {
	X := panellayout.content_x(c.w)
	W :: panellayout.CONTENT_W
	rig_frame_row(c, s, m, panellayout.RIG_PLAYER_FRAME_Y)

	move_label := "Move: none"
	if mv, ok := scene.mesh_move_of(m^, rig_frame); ok do move_label = fmt.tprintf("Move: %s", scene.PLAYER_MOVE_NAMES[mv])
	if ui.button(c, 258, X, panellayout.RIG_MOVE_Y, W, panellayout.RIG_BTN_H, move_label) {
		scene.mesh_cycle_move(s, history, id, rig_frame)
	}
	ui.tooltip(c, X, panellayout.RIG_MOVE_Y, W, panellayout.RIG_BTN_H,
		"Click to name the move that starts at this frame: Stand, Walk, Run, Jump, Attack, Death and more")

	pb, why := quake3.player_bones(m^)
	parts := "Name bones waist, head"
	tip := "The bone named waist starts the body, head the head; the rest is the legs. The weapon goes in the hand"
	if why == "" {
		parts = fmt.tprintf("%s, %s, %s", m.bones[pb.waist].name, m.bones[pb.head].name, m.bones[pb.hand].name)
		tip = fmt.tprintf("Waist: %s. Head: %s. Hand: %s. %s", m.bones[pb.waist].name, m.bones[pb.head].name, m.bones[pb.hand].name, tip)
	}
	clip := ui.Rect{X, panellayout.RIG_PARTS_Y, W, ui.GLYPH_H}
	ui.label(c, X, panellayout.RIG_PARTS_Y, parts, true, &clip)
	ui.tooltip(c, X, panellayout.RIG_PARTS_Y, W, ui.GLYPH_H, tip)

	rig_player_height = math.round(ui.slider(c, 263, X, panellayout.RIG_HEIGHT_Y, W, panellayout.RIG_SLIDER_H,
		"Height", rig_player_height, 16, 112))
	ui.tooltip(c, X, panellayout.RIG_HEIGHT_Y, W, panellayout.RIG_SLIDER_H,
		"How tall the player is in the game, in its units, whatever size the model is here. 56 fills the box shots hit; the box stays the same")
	if ui.button(c, 264, X, panellayout.RIG_FRONT_Y, W, panellayout.RIG_BTN_H, fmt.tprintf("Front: %s", quake3.PLAYER_FRONT_NAMES[rig_player_front])) {
		rig_player_front = quake3.Player_Front((int(rig_player_front) + 1) % len(quake3.Player_Front))
	}
	ui.tooltip(c, X, panellayout.RIG_FRONT_Y, W, panellayout.RIG_BTN_H,
		"The way the model looks here (+Z unless you turned it). Click to change it if the player walks sideways or backwards in the game")

	if ui.button(c, 259, X, panellayout.RIG_EXPORT_Y, W, panellayout.RIG_BTN_H, "Export player", nil, why == "") && !export_held(s, .Player, selected) {
		rig_player_for = selected
		rig_player_status = rig_export_player(s, n, m^)
	}
	ui.tooltip(c, X, panellayout.RIG_EXPORT_Y, W, panellayout.RIG_BTN_H,
		"Write NAME.pk3 for Boxer, Quake III or OpenArena (beside the scene file unless an odinray folder is set)")
	export_folder_line(c, .Player, X, panellayout.EXPORT_FOLDER_Y, W, player_game(s.level.game))
}

rig_player_on: bool
rig_player_height := f32(quake3.PLAYER_HEIGHT)
rig_player_front: quake3.Player_Front   // the zero is +Z
rig_player_for: scene.Node_ID   // whose export the status line is about
rig_player_status: string
rig_player_status_buf: [200]u8

// Write the model as <name>.pk3 beside the scene file. Replacing an existing file takes a second
// press, like Save OBJ. Returns the status line.
rig_export_player :: proc(s: ^scene.Scene, n: ^scene.Node, m: scene.Mesh) -> string {
	name := quake3.player_clean_name(n.name, "player")
	path, path_ok, path_why := export_path(.Player, fmt.tprintf("%s.pk3", name), player_game(s.level.game))
	if !path_ok do return fmt.bprintf(rig_player_status_buf[:], "%s", path_why)
	if os.exists(path) && path != export_armed {
		export_armed = string(export_armed_buf[:copy(export_armed_buf[:], path)])
		return fmt.bprintf(rig_player_status_buf[:], "%s.pk3 is there: press again to replace it", name)
	}
	export_armed = ""
	color := scene.Vec3{0.7, 0.7, 0.7}
	if int(n.material) >= 0 && int(n.material) < len(s.materials) do color = s.materials[int(n.material)].color
	ref, _ := mesh_ref_of(n)
	optimize := check_optimized(ref.mesh)
	if why := pakdin_let_go(path); why != "" do return fmt.bprintf(rig_player_status_buf[:], "Not written: %s", why)
	defer pakdin_take_back()
	_, ok, why := quake3.export_player(m, color, name, filepath.dir(path), rig_player_height, rig_player_front, optimize, quake3.target(model_game(s.level.game)).limits, check_far(ref.mesh))
	if !ok do return fmt.bprintf(rig_player_status_buf[:], "%s", why)
	if why != "" do return fmt.bprintf(rig_player_status_buf[:], "Wrote %s.pk3: %s", name, why)
	return fmt.bprintf(rig_player_status_buf[:], "Wrote %s.pk3", name)
}

// A switch drawn as a button, orange while on; a click turns it over.
@(private = "file")
rig_switch :: proc(c: ^ui.Context, id: int, r: ui.Rect, label: string, on: bool) -> bool {
	if ui.block_button(c, id, r, label, ui.COLORS.accent if on else ui.COLORS.button) do return !on
	return on
}
