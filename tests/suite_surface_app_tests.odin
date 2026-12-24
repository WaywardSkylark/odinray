// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import suitewindow "src:texsuite/window"
import "src:texsuite"
import "src:ui"

@(private = "file")
surface_app_frame :: proc(s: ^suitewindow.State, fb: []u32, input: suitewindow.Input) -> bool {
	return suitewindow.frame(s, input, fb, suitewindow.WINDOW_W, suitewindow.WINDOW_H, 0.016)
}

@(private = "file")
surface_app_neutral :: proc(s: ^suitewindow.State, fb: []u32) {
	_ = surface_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10})
}

@(private = "file")
surface_app_click_at :: proc(s: ^suitewindow.State, fb: []u32, x, y: int) -> bool {
	mx := f32(x) + 0.5
	my := f32(y) + 0.5
	first := surface_app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, pressed = true, held = true})
	second := surface_app_frame(s, fb, suitewindow.Input{mouse_x = mx, mouse_y = my, released = true})
	return first || second
}

@(private = "file")
surface_app_click_rect :: proc(s: ^suitewindow.State, fb: []u32, r: ui.Rect) -> bool {
	return surface_app_click_at(s, fb, r.x + r.w / 2, r.y + r.h / 2)
}

@(private = "file")
surface_app_type_text_frames :: proc(s: ^suitewindow.State, fb: []u32, text: string) {
	idx := 0
	for idx < len(text) {
		n := min(len(text) - idx, len(suitewindow.Input{}.text))
		inp := suitewindow.Input{mouse_x = -10, mouse_y = -10}
		for i in 0 ..< n do inp.text[i] = text[idx + i]
		inp.text_len = n
		_ = surface_app_frame(s, fb, inp)
		idx += n
	}
}

@(private = "file")
surface_app_type_field_at :: proc(s: ^suitewindow.State, fb: []u32, x, y: int, text: string) {
	_ = surface_app_click_at(s, fb, x, y)
	surface_app_type_text_frames(s, fb, text)
	_ = surface_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, enter = true})
}

@(private = "file")
surface_app_click_dropdown_row :: proc(s: ^suitewindow.State, fb: []u32, button: ui.Rect, row: int) {
	_ = surface_app_click_rect(s, fb, button)
	row_x := button.x + button.w / 2
	row_y := button.y + button.h + row * ui.ROW_H + ui.ROW_H / 2
	_ = surface_app_click_at(s, fb, row_x, row_y)
	surface_app_neutral(s, fb)
}

@(private = "file")
surface_app_pick_colour_preset :: proc(s: ^suitewindow.State, fb: []u32, swatch_y, preset: int) {
	// Colour field swatches sit at x=194, width 40, height 14. The picker opens to the
	// right and its preset row is 108 px below the swatch, with 11 px pitch and 14 px height.
	_ = surface_app_click_at(s, fb, 214, swatch_y + 7)
	preset_x := 242 + preset * 11 + 5
	preset_y := swatch_y + 108 + 7
	_ = surface_app_click_at(s, fb, preset_x, preset_y)
	_ = surface_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, enter = true})
	surface_app_neutral(s, fb)
}

@(private = "file")
surface_app_check_undo_redo :: proc(
	t: ^testing.T,
	s: ^suitewindow.State,
	fb: []u32,
	before, after: ^texsuite.Document,
	label: string,
) {
	testing.expectf(t, s.dirty, "%s: edit marks the document dirty", label)
	_ = surface_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, undo = true})
	testing.expectf(t, suite_document_equal(&s.doc, before), "%s: one undo restores the document", label)
	testing.expectf(t, !s.dirty, "%s: undo returns to the saved state", label)
	_ = surface_app_frame(s, fb, suitewindow.Input{mouse_x = -10, mouse_y = -10, redo = true})
	testing.expectf(t, suite_document_equal(&s.doc, after), "%s: one redo restores the edit", label)
	testing.expectf(t, s.dirty, "%s: redo marks the document dirty", label)
}

@(private = "file")
surface_app_build_fixture_doc :: proc() -> texsuite.Document {
	doc := texsuite.doc_init(64, 64, 9090)
	doc.palette = make([dynamic][3]u8, 0, len(suitewindow.DEFAULT_PALETTE))
	for colour in suitewindow.DEFAULT_PALETTE do append(&doc.palette, colour)
	flat := texsuite.doc_add_layer(&doc, .Flat)
	doc.layers[flat].color_a = {0.25, 0.50, 0.75}
	bricks := texsuite.doc_add_layer(&doc, .Bricks)
	doc.layers[bricks].cells_x = 5
	doc.layers[bricks].cells_y = 6
	doc.layers[bricks].mortar = 0.12

	corrosion := texsuite.doc_add_layer(&doc, .Corrosion)
	doc.layers[corrosion].color_a = {0.70, 0.30, 0.10}
	doc.layers[corrosion].color_b = {0.20, 0.05, 0.02}
	doc.layers[corrosion].strength = 0.77
	doc.layers[corrosion].corrosion_amount = 0.33
	doc.layers[corrosion].corrosion_size = 7
	doc.layers[corrosion].corrosion_roughness = 0.21
	doc.layers[corrosion].corrosion_streaks = 0.88

	rivets := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[rivets].detail_kind = .Rivets
	doc.layers[rivets].color_a = texsuite.details_kind_default_color(.Rivets)
	doc.layers[rivets].detail_size = 4
	doc.layers[rivets].detail_spacing = 16
	doc.layers[rivets].detail_count = 6
	doc.layers[rivets].detail_depth = 2

	scratches := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[scratches].detail_kind = .Scratches
	doc.layers[scratches].color_a = texsuite.details_kind_default_color(.Scratches)
	doc.layers[scratches].detail_size = 16
	doc.layers[scratches].detail_count = 8
	doc.layers[scratches].detail_depth = 3

	cracks := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[cracks].detail_kind = .Cracks
	doc.layers[cracks].color_a = texsuite.details_kind_default_color(.Cracks)
	doc.layers[cracks].detail_size = 28
	doc.layers[cracks].detail_count = 3
	doc.layers[cracks].detail_depth = 1.5

	panel := texsuite.doc_add_layer(&doc, .Details)
	doc.layers[panel].detail_kind = .Panel_Lines
	doc.layers[panel].color_a = texsuite.details_kind_default_color(.Panel_Lines)
	doc.layers[panel].detail_size = 2
	doc.layers[panel].detail_spacing = 16
	doc.layers[panel].detail_depth = 1
	return doc
}

@(test)
surface_app_state_add_menu_ids_and_labels_match_contract :: proc(t: ^testing.T) {
	testing.expect(t, suitewindow.ID_CORROSION_AMOUNT == 240, "ID_CORROSION_AMOUNT is 240")
	testing.expect(t, suitewindow.ID_CORROSION_SIZE == 241, "ID_CORROSION_SIZE is 241")
	testing.expect(t, suitewindow.ID_CORROSION_ROUGHNESS == 242, "ID_CORROSION_ROUGHNESS is 242")
	testing.expect(t, suitewindow.ID_CORROSION_STREAKS == 243, "ID_CORROSION_STREAKS is 243")
	testing.expect(t, suitewindow.ID_DETAILS_KIND == 244, "ID_DETAILS_KIND is 244")
	testing.expect(t, suitewindow.ID_DETAILS_SIZE == 245, "ID_DETAILS_SIZE is 245")
	testing.expect(t, suitewindow.ID_DETAILS_SPACING == 246, "ID_DETAILS_SPACING is 246")
	testing.expect(t, suitewindow.ID_DETAILS_COUNT == 247, "ID_DETAILS_COUNT is 247")
	testing.expect(t, suitewindow.ID_DETAILS_DEPTH == 248, "ID_DETAILS_DEPTH is 248")

	testing.expect(t, suitewindow.KIND_NAMES[6] == "Corrosion" && suitewindow.KIND_NAMES[7] == "Details",
		"Add-layer kind menu names for Corrosion and Details")
	testing.expect(t, suitewindow.layer_display_name(.Corrosion) == "Corrosion" &&
		suitewindow.layer_display_name(.Details) == "Details", "layer display names")
	testing.expect(t, suitewindow.DETAIL_KIND_NAMES[0] == "Rivets/bolts" &&
		suitewindow.DETAIL_KIND_NAMES[1] == "Scratches" &&
		suitewindow.DETAIL_KIND_NAMES[2] == "Cracks" &&
		suitewindow.DETAIL_KIND_NAMES[3] == "Panel lines", "Details kind menu names")

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	testing.expectf(t, len(s.doc.layers) == 4, "starter document has %d layers, expected 4", len(s.doc.layers))
	if len(s.doc.layers) == 4 {
		testing.expect(t, s.doc.layers[0].kind == .Flat && s.doc.layers[1].kind == .Bricks &&
			s.doc.layers[2].kind == .Grime && s.doc.layers[3].kind == .Edge_Wear,
			"starter layers remain Flat, Bricks, Grime, Edge wear")
		testing.expect(t, s.doc.layers[0].color_a == [3]f32{0.5, 0.5, 0.5} &&
			s.doc.layers[1].cells_x == 4 && s.doc.layers[1].cells_y == 8 &&
			s.doc.layers[2].blend == .Multiply && s.doc.layers[2].strength == 0.7 &&
			s.doc.layers[3].strength == 0.8 && s.doc.layers[3].scale == 2,
			"starter layer defaults are unchanged")
	}
	testing.expect(t, !s.dirty, "starter document is clean")
	surface_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "starter frame clips a label: %q", s.ctx.label_cut)

	// Add Corrosion through the Add-layer kind menu.
	surface_app_click_dropdown_row(&s, fb, ui.Rect{12, 172, 140, 20}, int(texsuite.Layer_Kind.Corrosion))
	testing.expectf(t, s.add_kind == .Corrosion, "kind menu selected Corrosion, got %v", s.add_kind)
	_ = surface_app_click_rect(&s, fb, ui.Rect{156, 172, 78, 20})
	surface_app_neutral(&s, fb)
	if testing.expectf(t, len(s.doc.layers) == 5, "Add layer added Corrosion, got %d layers", len(s.doc.layers)) {
		layer := s.doc.layers[4]
		testing.expectf(t, layer.kind == .Corrosion, "added layer is Corrosion")
		testing.expectf(t, layer.strength == 0.85 && layer.blend == .Normal &&
			layer.color_a == [3]f32{0.72, 0.40, 0.18} &&
			layer.color_b == [3]f32{0.24, 0.10, 0.05} &&
			layer.corrosion_amount == 0.6 && layer.corrosion_size == 4 &&
			layer.corrosion_roughness == 0.5 && layer.corrosion_streaks == 0.4,
			"added Corrosion layer has contract defaults")
	}
	testing.expectf(t, s.selected_layer == 4, "new Corrosion layer is selected")
	testing.expect(t, s.dirty, "adding Corrosion marks the document dirty")
	surface_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "Corrosion settings clip a label: %q", s.ctx.label_cut)

	// Add Details through the Add-layer kind menu.
	surface_app_click_dropdown_row(&s, fb, ui.Rect{12, 172, 140, 20}, int(texsuite.Layer_Kind.Details))
	testing.expectf(t, s.add_kind == .Details, "kind menu selected Details, got %v", s.add_kind)
	_ = surface_app_click_rect(&s, fb, ui.Rect{156, 172, 78, 20})
	surface_app_neutral(&s, fb)
	if testing.expectf(t, len(s.doc.layers) == 6, "Add layer added Details, got %d layers", len(s.doc.layers)) {
		layer := s.doc.layers[5]
		testing.expectf(t, layer.kind == .Details, "added layer is Details")
		testing.expectf(t, layer.strength == 0.85 && layer.blend == .Normal &&
			layer.color_a == [3]f32{0.66, 0.66, 0.64} &&
			layer.detail_kind == .Rivets && layer.detail_size == 4 &&
			layer.detail_spacing == 16 && layer.detail_count == 6 &&
			layer.detail_depth == 2, "added Details layer has contract defaults")
	}
	testing.expectf(t, s.selected_layer == 5, "new Details layer is selected")
	testing.expect(t, s.dirty, "adding Details marks the document dirty")
	surface_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "Details settings clip a label: %q", s.ctx.label_cut)
}

@(test)
surface_app_details_kind_menu_sets_defaults_in_one_undo_step :: proc(t: ^testing.T) {
	testing.expect(t, texsuite.details_kind_default_color(.Rivets) == [3]f32{0.66, 0.66, 0.64},
		"Rivets helper colour")
	testing.expect(t, texsuite.details_kind_default_color(.Scratches) == [3]f32{0.78, 0.76, 0.72},
		"Scratches helper colour")
	testing.expect(t, texsuite.details_kind_default_color(.Cracks) == [3]f32{0.10, 0.09, 0.08},
		"Cracks helper colour")
	testing.expect(t, texsuite.details_kind_default_color(.Panel_Lines) == [3]f32{0.12, 0.12, 0.13},
		"Panel lines helper colour")

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	s.add_kind = .Details
	suitewindow.add_layer_action(&s)
	if !testing.expectf(t, len(s.doc.layers) == 5 && s.selected_layer == 4, "Details layer was added and selected") do return
	testing.expectf(t, s.doc.layers[4].detail_kind == .Rivets &&
		s.doc.layers[4].color_a == texsuite.details_kind_default_color(.Rivets),
		"starting Details layer is Rivets with the Rivets default colour")
	layer := &s.doc.layers[4]
	layer.detail_kind = .Rivets
	layer.detail_size = 9
	layer.detail_spacing = 20
	layer.detail_count = 2
	layer.detail_depth = 3.5
	layer.color_a = {0.2, 0.3, 0.4}
	suitewindow.doc_changed(&s)
	suitewindow.mark_saved(&s)
	surface_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "Rivets settings clip a label: %q", s.ctx.label_cut)

	before := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&before)
	surface_app_click_dropdown_row(&s, fb, ui.Rect{60, 294, 174, 20}, int(texsuite.Details_Kind.Scratches))
	testing.expectf(t, s.doc.layers[4].detail_kind == .Scratches,
		"kind menu changed to Scratches, got %v", s.doc.layers[4].detail_kind)
	testing.expectf(t, s.doc.layers[4].detail_size == 16 && s.doc.layers[4].detail_count == 8,
		"Scratches sets size 16 and count 8")
	testing.expectf(t, s.doc.layers[4].detail_depth == 3.5 &&
		s.doc.layers[4].color_a == texsuite.details_kind_default_color(.Scratches),
		"Scratches kind change sets its default colour and preserves depth")
	testing.expectf(t, s.ctx.labels_cut == 0, "Scratches settings clip a label: %q", s.ctx.label_cut)
	after := texsuite.doc_clone(&s.doc)
	defer texsuite.doc_destroy(&after)
	surface_app_check_undo_redo(t, &s, fb, &before, &after, "Details kind change")

	surface_app_click_dropdown_row(&s, fb, ui.Rect{60, 294, 174, 20}, int(texsuite.Details_Kind.Cracks))
	testing.expectf(t, s.doc.layers[4].detail_kind == .Cracks &&
		s.doc.layers[4].detail_size == 28 && s.doc.layers[4].detail_count == 3,
		"Cracks sets kind, size 28 and count 3")
	testing.expectf(t, s.doc.layers[4].detail_depth == 3.5 &&
		s.doc.layers[4].color_a == texsuite.details_kind_default_color(.Cracks),
		"Cracks kind change sets its default colour and preserves depth")
	testing.expectf(t, s.ctx.labels_cut == 0, "Cracks settings clip a label: %q", s.ctx.label_cut)

	surface_app_click_dropdown_row(&s, fb, ui.Rect{60, 294, 174, 20}, int(texsuite.Details_Kind.Panel_Lines))
	testing.expectf(t, s.doc.layers[4].detail_kind == .Panel_Lines &&
		s.doc.layers[4].detail_size == 2 && s.doc.layers[4].detail_spacing == 16,
		"Panel lines sets kind, size 2 and spacing 16")
	testing.expectf(t, s.doc.layers[4].detail_depth == 3.5 &&
		s.doc.layers[4].color_a == texsuite.details_kind_default_color(.Panel_Lines),
		"Panel lines kind change sets its default colour and preserves depth")
	testing.expectf(t, s.ctx.labels_cut == 0, "Panel lines settings clip a label: %q", s.ctx.label_cut)

	surface_app_click_dropdown_row(&s, fb, ui.Rect{60, 294, 174, 20}, int(texsuite.Details_Kind.Rivets))
	testing.expectf(t, s.doc.layers[4].detail_kind == .Rivets &&
		s.doc.layers[4].detail_size == 4 && s.doc.layers[4].detail_spacing == 16,
		"Rivets sets kind, size 4 and spacing 16")
	testing.expectf(t, s.doc.layers[4].detail_depth == 3.5 &&
		s.doc.layers[4].color_a == texsuite.details_kind_default_color(.Rivets),
		"Rivets kind change sets its default colour and preserves depth")
	testing.expectf(t, s.ctx.labels_cut == 0, "Rivets settings clip a label: %q", s.ctx.label_cut)
}

@(test)
surface_app_corrosion_controls_edit_and_undo :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	s.add_kind = .Corrosion
	suitewindow.add_layer_action(&s)
	if !testing.expectf(t, len(s.doc.layers) == 5 && s.selected_layer == 4, "Corrosion layer was added and selected") do return
	surface_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "Corrosion settings clip a label: %q", s.ctx.label_cut)

	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_pick_colour_preset(&s, fb, 294, 0)
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].color_a != before.layers[4].color_a,
			"Corrosion Light rust colour changed")
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Corrosion Light rust")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_pick_colour_preset(&s, fb, 372, 1)
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].color_b != before.layers[4].color_b,
			"Corrosion Dark rust colour changed")
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Corrosion Dark rust")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 214, 459, "0.25")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].corrosion_amount == 0.25,
			"Corrosion Amount edited to 0.25, got %v", s.doc.layers[4].corrosion_amount)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Corrosion Amount")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 482, "7")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].corrosion_size == 7,
			"Corrosion Patch size edited to 7, got %v", s.doc.layers[4].corrosion_size)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Corrosion Patch size")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 214, 505, "0.25")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].corrosion_roughness == 0.25,
			"Corrosion Roughness edited to 0.25, got %v", s.doc.layers[4].corrosion_roughness)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Corrosion Roughness")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 214, 527, "0.75")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].corrosion_streaks == 0.75,
			"Corrosion Streaks edited to 0.75, got %v", s.doc.layers[4].corrosion_streaks)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Corrosion Streaks")
	}
}

@(test)
surface_app_details_controls_edit_and_undo :: proc(t: ^testing.T) {
	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)
	s.add_kind = .Details
	suitewindow.add_layer_action(&s)
	if !testing.expectf(t, len(s.doc.layers) == 5 && s.selected_layer == 4, "Details layer was added and selected") do return
	surface_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0, "Rivets settings clip a label: %q", s.ctx.label_cut)

	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_pick_colour_preset(&s, fb, 318, 2)
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].color_a != before.layers[4].color_a,
			"Details Colour changed")
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Details Colour")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 406, "5")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].detail_size == 5,
			"Details Size edited to 5, got %v", s.doc.layers[4].detail_size)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Details Size")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 430, "24")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].detail_spacing == 24,
			"Rivets Spacing edited to 24, got %v", s.doc.layers[4].detail_spacing)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Rivets Spacing")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 454, "3.5")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].detail_depth == 3.5,
			"Details Depth edited to 3.5, got %v", s.doc.layers[4].detail_depth)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Details Depth")
	}

	// Scratches uses Count instead of Spacing.
	surface_app_click_dropdown_row(&s, fb, ui.Rect{60, 294, 174, 20}, int(texsuite.Details_Kind.Scratches))
	testing.expectf(t, s.doc.layers[4].detail_kind == .Scratches &&
		s.doc.layers[4].detail_size == 16 && s.doc.layers[4].detail_count == 8,
		"kind menu switched to Scratches defaults")
	testing.expectf(t, s.ctx.labels_cut == 0, "Scratches settings clip a label: %q", s.ctx.label_cut)
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 430, "11")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].detail_count == 11,
			"Scratches Count edited to 11, got %v", s.doc.layers[4].detail_count)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Scratches Count")
	}

	// Cracks also uses Count.
	surface_app_click_dropdown_row(&s, fb, ui.Rect{60, 294, 174, 20}, int(texsuite.Details_Kind.Cracks))
	testing.expectf(t, s.doc.layers[4].detail_kind == .Cracks &&
		s.doc.layers[4].detail_size == 28 && s.doc.layers[4].detail_count == 3,
		"kind menu switched to Cracks defaults")
	testing.expectf(t, s.ctx.labels_cut == 0, "Cracks settings clip a label: %q", s.ctx.label_cut)
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 430, "5")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].detail_count == 5,
			"Cracks Count edited to 5, got %v", s.doc.layers[4].detail_count)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Cracks Count")
	}

	// Panel lines uses Spacing and Size.
	surface_app_click_dropdown_row(&s, fb, ui.Rect{60, 294, 174, 20}, int(texsuite.Details_Kind.Panel_Lines))
	testing.expectf(t, s.doc.layers[4].detail_kind == .Panel_Lines &&
		s.doc.layers[4].detail_size == 2 && s.doc.layers[4].detail_spacing == 16,
		"kind menu switched to Panel lines defaults")
	testing.expectf(t, s.ctx.labels_cut == 0, "Panel lines settings clip a label: %q", s.ctx.label_cut)
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 430, "30")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].detail_spacing == 30,
			"Panel lines Spacing edited to 30, got %v", s.doc.layers[4].detail_spacing)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Panel lines Spacing")
	}
	{
		suitewindow.mark_saved(&s)
		before := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&before)
		surface_app_type_field_at(&s, fb, 152, 406, "4")
		after := texsuite.doc_clone(&s.doc)
		defer texsuite.doc_destroy(&after)
		testing.expectf(t, s.doc.layers[4].detail_size == 4,
			"Panel lines Size edited to 4, got %v", s.doc.layers[4].detail_size)
		surface_app_check_undo_redo(t, &s, fb, &before, &after, "Panel lines Size")
	}
}

@(test)
surface_app_opens_and_saves_new_layer_documents :: proc(t: ^testing.T) {
	dir := suite_temp_dir("surface_app_io")
	defer suite_temp_cleanup(dir)
	path := fmt.aprintf("%s/opened.texlab", dir)
	defer delete(path)
	save_path := fmt.aprintf("%s/saved.texlab", dir)
	defer delete(save_path)

	prepared := surface_app_build_fixture_doc()
	defer texsuite.doc_destroy(&prepared)
	save_ok, save_message := texsuite.save_doc(&prepared, path, false)
	testing.expectf(t, save_ok && len(save_message) == 0,
		"could not prepare new-layer file: %s", save_message)

	s := suitewindow.state_init()
	defer suitewindow.state_destroy(&s)
	fb := make([]u32, suitewindow.WINDOW_W * suitewindow.WINDOW_H)
	defer delete(fb)

	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Open_Document, path, cancelled = false, failure = "")
	testing.expectf(t, !s.dirty, "opening a clean new-layer file leaves the app clean")
	testing.expectf(t, suitewindow.current_path_string(&s) == path, "opening sets the current path")
	testing.expectf(t, suite_document_equal(&s.doc, &prepared),
		"opened new-layer document fields and pixels match")
	if len(s.doc.layers) == len(prepared.layers) {
		testing.expectf(t, s.doc.layers[2].corrosion_amount == 0.33 &&
			s.doc.layers[2].corrosion_streaks == 0.88,
			"opened Corrosion fields are present")
		testing.expectf(t, s.doc.layers[4].detail_kind == .Scratches &&
			s.doc.layers[4].detail_count == 8 &&
			s.doc.layers[6].detail_kind == .Panel_Lines &&
			s.doc.layers[6].detail_spacing == 16,
			"opened Details fields are present")
	}

	// Each layer's settings draw without clipping labels.
	for i in 0 ..< len(s.doc.layers) {
		s.selected_layer = i
		surface_app_neutral(&s, fb)
		testing.expectf(t, s.ctx.labels_cut == 0,
			"opened layer %d (%v) clips a label: %q", i, s.doc.layers[i].kind, s.ctx.label_cut)
	}

	// Save through the app path, then reload with texsuite.load_doc and compare.
	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Save_Document, save_path, cancelled = false, failure = "")
	testing.expectf(t, os.exists(save_path), "app save wrote the new-layer document")
	testing.expectf(t, !s.dirty, "app save clears dirty")
	testing.expectf(t, suitewindow.current_path_string(&s) == save_path, "app save sets the current path")
	saved_bytes, saved_err := os.read_entire_file(save_path, context.allocator)
	if testing.expectf(t, saved_err == nil, "could not read app-saved file") {
		saved_text := string(saved_bytes)
		testing.expect(t, strings.contains(saved_text, "corrosion_amount") &&
			strings.contains(saved_text, "detail_depth"),
			"app-saved new-layer file contains the new keys")
	}
	if saved_bytes != nil do delete(saved_bytes)
	loaded, load_ok, load_message := texsuite.load_doc(save_path)
	defer texsuite.doc_destroy(&loaded)
	if testing.expectf(t, load_ok && len(load_message) == 0,
		"app-saved new-layer file reloads: %s", load_message) {
		testing.expect(t, suite_document_equal(&s.doc, &loaded),
			"app-saved new-layer document matches")
		app_px := texsuite.render(&s.doc)
		defer delete(app_px)
		loaded_px := texsuite.render(&loaded)
		defer delete(loaded_px)
		testing.expect(t, slice.equal(app_px, loaded_px),
			"app-saved new-layer render bytes match")
	}

	// Reopen the app-saved file through the app open path.
	suitewindow.dialog_result(&s, suitewindow.Dialog_Kind.Open_Document, save_path, cancelled = false, failure = "")
	testing.expect(t, !s.dirty, "reopening app-saved file leaves the app clean")
	testing.expect(t, suitewindow.current_path_string(&s) == save_path, "reopening sets the current path")
	testing.expectf(t, suite_document_equal(&s.doc, &prepared),
		"reopened app-saved new-layer document matches the prepared document")
	surface_app_neutral(&s, fb)
	testing.expectf(t, s.ctx.labels_cut == 0,
		"reopened new-layer frame clips a label: %q", s.ctx.label_cut)
}
