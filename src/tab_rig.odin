// SPDX-License-Identifier: GPL-2.0-or-later
// The Rig tab: bones, weights and posing.
package main

import "core:fmt"
import "core:math"
import "core:strings"
import "src:scene"
import "src:ui"
import "src:panellayout"

rig_tab :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, selected: scene.Node_ID, n: ^scene.Node) -> scene.Node_ID {
	selected := selected
	X :: panellayout.CONTENT_X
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

		toggle_half := (W - panellayout.RIG_BTN_GAP) / 2
		weights_on := ui.toggle(c, 188, X, panellayout.RIG_TOGGLE_Y, toggle_half,
			panellayout.RIG_TOGGLE_H, "Weights", rig_weights_on)
		if weights_on != rig_weights_on {
			rig_weights_on = weights_on
			if rig_weights_on do rig_add_armed = false
		}
		ui.tooltip(c, X, panellayout.RIG_TOGGLE_Y, toggle_half, panellayout.RIG_TOGGLE_H,
			"Show the selected bone's weights and paint them")
		xray_x := X + toggle_half + panellayout.RIG_BTN_GAP
		xray_w := W - toggle_half - panellayout.RIG_BTN_GAP
		rig_xray = ui.toggle(c, 189, xray_x, panellayout.RIG_TOGGLE_Y, xray_w,
			panellayout.RIG_TOGGLE_H, "X-ray", rig_xray)
		ui.tooltip(c, xray_x, panellayout.RIG_TOGGLE_Y, xray_w, panellayout.RIG_TOGGLE_H,
			"Weight brush passes through the model")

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

			if ui.button(c, 185, X, panellayout.RIG_AUTO_Y, W, panellayout.RIG_BTN_H,
				"Auto weights", nil, len(m.bones) > 0) {
				scene.mesh_auto_weights(s, history, ref.mesh)
			}
			ui.tooltip(c, X, panellayout.RIG_AUTO_Y, W, panellayout.RIG_BTN_H,
				"Weight points to the nearest bones")

			if ui.button(c, 186, right_x, panellayout.RIG_RESET_Y, right_w, panellayout.RIG_BTN_H,
				"Reset pose", nil, len(m.bones) > 0) {
				scene.mesh_reset_pose(s, history, ref.mesh)
			}
			ui.tooltip(c, right_x, panellayout.RIG_RESET_Y, right_w, panellayout.RIG_BTN_H,
				"Clear every bone's turn and move")

			// Keys: pose the bones, then Key keeps the pose at the frame shown.
			if ui.button(c, 250, X, panellayout.RIG_KEY_Y, half, panellayout.RIG_BTN_H, "Key", nil, len(m.bones) > 0) {
				scene.mesh_set_key(s, history, ref.mesh, rig_frame)
			}
			ui.tooltip(c, X, panellayout.RIG_KEY_Y, half, panellayout.RIG_BTN_H,
				"Keep this pose at this frame; frames between keys are worked out")
			if ui.button(c, 251, right_x, panellayout.RIG_KEY_Y, right_w, panellayout.RIG_BTN_H,
				"Delete key", nil, scene.mesh_has_key_at(m^, rig_frame)) {
				scene.mesh_delete_key(s, history, ref.mesh, rig_frame)
			}
			ui.tooltip(c, right_x, panellayout.RIG_KEY_Y, right_w, panellayout.RIG_BTN_H,
				"Forget the pose kept at this frame")
			last := scene.mesh_last_key(m^)
			slider_w := W - panellayout.RIG_PLAY_W - panellayout.RIG_BTN_GAP
			f := int(math.round(ui.slider(c, 252, X, panellayout.RIG_FRAME_Y, slider_w, panellayout.RIG_SLIDER_H,
				"Frame", f32(rig_frame), 0, f32(max(last + 10, 20)))))
			if f != rig_frame {
				rig_frame = f
				scene.mesh_pose_at(m, f32(f))
				scene.touch(s)
			}
			ui.tooltip(c, X, panellayout.RIG_FRAME_Y, slider_w, panellayout.RIG_SLIDER_H,
				"The frame to pose and key (10 a second); between keys it shows the worked-out pose")
			play_x := X + slider_w + panellayout.RIG_BTN_GAP
			playing = ui.toggle(c, 253, play_x, panellayout.RIG_FRAME_Y, panellayout.RIG_PLAY_W, panellayout.RIG_SLIDER_H, "Play", playing && last > 0) && last > 0
			ui.tooltip(c, play_x, panellayout.RIG_FRAME_Y, panellayout.RIG_PLAY_W, panellayout.RIG_SLIDER_H,
				"Play the keys from frame 0 to the last key, round and round")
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
