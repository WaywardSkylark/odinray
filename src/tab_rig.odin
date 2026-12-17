// SPDX-License-Identifier: GPL-2.0-or-later
// The Rig tab: bones, weights and posing.
package main

import "core:fmt"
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
			rig_add_armed = ui.toggle(c, 182, X, panellayout.RIG_ADD_Y, W,
				panellayout.RIG_BTN_H, "Add bone", rig_add_armed)
			ui.tooltip(c, X, panellayout.RIG_ADD_Y, W, panellayout.RIG_BTN_H,
				"Click the model to place a bone at that point")

			half := (W - panellayout.RIG_BTN_GAP) / 2
			if ui.button(c, 183, X, panellayout.RIG_DELETE_Y, half,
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
			ui.tooltip(c, X, panellayout.RIG_DELETE_Y, half, panellayout.RIG_BTN_H,
				"Remove the selected bone")
			if ui.button(c, 184, X + half + panellayout.RIG_BTN_GAP, panellayout.RIG_DELETE_Y,
				W - half - panellayout.RIG_BTN_GAP, panellayout.RIG_BTN_H, "Reset bone", nil, bone_ok) {
				if rig_selected_bone >= 0 && rig_selected_bone < len(m.bones) {
					scene.mesh_reset_bone(s, history, ref.mesh, rig_selected_bone)
				}
			}
			ui.tooltip(c, X + half + panellayout.RIG_BTN_GAP, panellayout.RIG_DELETE_Y,
				W - half - panellayout.RIG_BTN_GAP, panellayout.RIG_BTN_H,
				"Clear the selected bone's turn and move")

			if ui.button(c, 185, X, panellayout.RIG_AUTO_Y, W, panellayout.RIG_BTN_H,
				"Auto weights", nil, len(m.bones) > 0) {
				scene.mesh_auto_weights(s, history, ref.mesh)
			}
			ui.tooltip(c, X, panellayout.RIG_AUTO_Y, W, panellayout.RIG_BTN_H,
				"Weight points to the nearest bones")

			if ui.button(c, 186, X, panellayout.RIG_RESET_POSE_Y, W, panellayout.RIG_BTN_H,
				"Reset pose", nil, len(m.bones) > 0) {
				scene.mesh_reset_pose(s, history, ref.mesh)
			}
			ui.tooltip(c, X, panellayout.RIG_RESET_POSE_Y, W, panellayout.RIG_BTN_H,
				"Clear every bone's turn and move")

			if ui.button(c, 187, X, panellayout.RIG_KEEP_Y, W, panellayout.RIG_BTN_H,
				"Keep pose as frame", nil, len(m.bones) > 0) {
				scene.mesh_keep_pose_as_frame(s, history, ref.mesh)
			}
			ui.tooltip(c, X, panellayout.RIG_KEEP_Y, W, panellayout.RIG_BTN_H,
				"Store the current pose as a new animation frame")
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
			ui.label(c, X, panellayout.RIG_HINT_Y, "Drag turn; Shift moves", true)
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
