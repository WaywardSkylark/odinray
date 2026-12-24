// SPDX-License-Identifier: GPL-2.0-or-later
// Surface > Picture > Edit flat: the model's picture laid flat in a box over the view, to draw on
// pixel by pixel. The wheel zooms, a middle-drag moves it; Pencil, Line, Fill and Pick colour use
// the drawer's colour, brush size, Soft and Opacity. Each stroke is one undo step and shows on
// the model at once. Repeat shows the picture 3 by 3, to check that its edges meet.
package main

import "core:fmt"
import "core:math"
import "src:paint"
import "src:panellayout"
import "src:scene"
import "src:texture"
import "src:ui"

Flat_Tool :: enum { Pencil, Line, Fill, Pick }

Flat :: struct {
	open:      bool,
	mesh:      scene.Mesh_ID,   // the model's picture: its mesh and group
	group:     int,
	material:  int,             // or, when 0 or more, this material's picture (mesh 0, group -1)
	tool:      Flat_Tool,
	repeat:    bool,
	outlines:  bool,
	zoom:      f32,      // screen pixels a pixel of the picture
	pan:       [2]f32,   // the picture's pixel at the view's top left
	fitted:    bool,     // zoom and pan are set for this picture and view
	drawing:   bool,     // a pencil stroke is going
	lining:    bool,     // a line is being pulled out
	panning:   bool,
	last:      [2]f32,   // the pencil's last place, in picture pixels
	line_from: [2]f32,
	pan_at:    [2]int,
}
flat: Flat

FLAT_TOOLS_W :: 88   // the tool column at the box's left: its longest label, 256 colours, fits in the display font
FLAT_ROW :: 19
FLAT_ROWS :: 10
FLAT_ID :: 300       // 300 to 309

// Whether the editor shows: it is open, and Surface > Picture > One picture is on (not edit mode).
flat_shown :: proc() -> bool {
	return flat.open && !edit.on && panel_tab == panellayout.TAB_SURFACE && surface_part == .Picture && texture_kind == .Picture
}

// Where the box sits: over the view, at its top left, as big as the view allows.
flat_box :: proc(w, h: int) -> ui.Rect {
	v := view_area(w, h)
	side := max(min(v.w - 16 - FLAT_TOOLS_W, v.h - 12), 0)
	return {v.x + 8, v.y + 6, FLAT_TOOLS_W + side, max(side, FLAT_ROWS * FLAT_ROW + 4)}
}

@(private = "file")
flat_canvas :: proc(box: ui.Rect) -> ui.Rect {
	side := box.w - FLAT_TOOLS_W
	return {box.x + FLAT_TOOLS_W, box.y, side, side}
}

// Open the editor on the selected model's picture: the picked faces' picture, or its first
// face's, or `group`'s when one is given. A model with no picture gets one, as painting would give it.
flat_open :: proc(s: ^scene.Scene, history: ^scene.History, n: ^scene.Node, group := -1) -> bool {
	ref, is_mesh := mesh_ref_of(n)
	if !is_mesh do return false
	m := scene.find_mesh(s, ref.mesh)
	if m == nil || len(m.faces) == 0 do return false
	faces := places_faces(s, ref.mesh)
	g := int(m.faces[faces[0] if len(faces) > 0 else 0].group)
	if group >= 0 do g = group
	if _, ok, _ := paint.paint_prepare(s, history, ref.mesh, g); !ok do return false
	flat = {open = true, mesh = ref.mesh, group = g, material = -1, outlines = true}
	places_open = false
	return true
}

// Open the editor on a material's painted picture.
flat_open_material :: proc(s: ^scene.Scene, material: int) -> bool {
	if material < 0 || material >= len(s.materials) do return false
	p := s.materials[material].pattern
	if p.kind != .Picture || !texture.texture_is_painted(scene.picture_name(p.picture)) do return false
	flat = {open = true, group = -1, material = material}
	places_open = false
	return true
}

// Begin and end one undo step on the editor's picture.
@(private = "file")
flat_begin :: proc(s: ^scene.Scene, history: ^scene.History, tex: ^texture.Texture) -> bool {
	if flat.material >= 0 do return paint.picture_stroke_begin(s, history, tex, scene.picture_name(s.materials[flat.material].pattern.picture))
	return paint.paint_stroke_begin(s, history, flat.mesh, flat.group)
}
@(private = "file")
flat_end :: proc(s: ^scene.Scene, history: ^scene.History) {
	paint.paint_stroke_end(s, history, flat.mesh, flat.group)
}

// The picture the editor shows and draws on.
flat_picture :: proc(s: ^scene.Scene) -> ^texture.Texture {
	if !flat.open do return nil
	if flat.material >= 0 {
		if flat.material >= len(s.materials) do return nil
		p := s.materials[flat.material].pattern
		if p.kind != .Picture do return nil
		name := scene.picture_name(p.picture)
		return texture.texture_lookup(name) if texture.texture_is_painted(name) else nil
	}
	tex, ok, _ := paint.paint_prepare(s, nil, flat.mesh, flat.group)
	return tex if ok else nil
}

// Zoom and place the picture so all of it (3 by 3 with Repeat) fills the view.
flat_fit :: proc(canvas: ui.Rect, tex: ^texture.Texture) {
	copies := f32(3 if flat.repeat else 1)
	flat.zoom = f32(canvas.w) / (f32(max(tex.width, tex.height)) * copies)
	flat.pan = {}
	flat.fitted = true
}

// The picture pixel (fractional) under screen point x, y.
flat_at :: proc(canvas: ui.Rect, x, y: int) -> [2]f32 {
	return flat.pan + [2]f32{f32(x - canvas.x), f32(y - canvas.y)} / flat.zoom
}

// The editor, over the view, while it is open.
flat_editor :: proc(c: ^ui.Context, s: ^scene.Scene, history: ^scene.History, n: ^scene.Node) {
	if !flat.open do return
	ref: scene.Mesh_Ref
	is_mesh := false
	if n != nil do ref, is_mesh = mesh_ref_of(n)
	same := n != nil && int(n.material) == flat.material if flat.material >= 0 else is_mesh && ref.mesh == flat.mesh
	if !same {   // another thing chosen: the editor goes
		flat_close(s, history)
		return
	}
	tex := flat_picture(s)
	m := scene.find_mesh(s, flat.mesh)   // nil for a material's picture
	if tex == nil || (m == nil && flat.material < 0) {
		flat_close(s, history)
		return
	}
	box := flat_box(c.w, c.h)
	canvas := flat_canvas(box)
	if !flat.fitted do flat_fit(canvas, tex)
	clip := ui.viewport(c)
	ui.draw_bevel(c, clip, {box.x, box.y, FLAT_TOOLS_W - 2, box.h}, ui.COLORS.background, true)
	inside_box := !ui.pointer_held(c) && ui.inside(box, c.pointer.x, c.pointer.y)
	if inside_box do c.over = true

	// The tools.
	X := box.x + 3
	W := FLAT_TOOLS_W - 8 - ui.SHADOW
	y := box.y + 3
	row :: proc(y: ^int) -> int { at := y^; y^ += FLAT_ROW; return at }
	tool_names := [Flat_Tool]string{.Pencil = "Pencil", .Line = "Line", .Fill = "Fill", .Pick = "Pick colour"}
	tool_tips := [Flat_Tool]string{
		.Pencil = "Draw with the brush: its size, Soft and Opacity are in the drawer",
		.Line   = "Drag from one end of a line to the other",
		.Fill   = "Click an area of one colour to fill it with the paint colour",
		.Pick   = "Click a pixel to make its colour the paint colour",
	}
	for tool in Flat_Tool {
		r := ui.Rect{X, row(&y), W, FLAT_ROW - 3}
		if ui.block_button(c, FLAT_ID + int(tool), r, tool_names[tool], ui.COLORS.accent if flat.tool == tool else ui.COLORS.button) do flat.tool = tool
		ui.tooltip(c, r.x, r.y, r.w, r.h, tool_tips[tool])
	}
	y += 4
	r := ui.Rect{X, row(&y), W, FLAT_ROW - 3}
	if ui.block_button(c, FLAT_ID + 4, r, "Repeat", ui.COLORS.accent if flat.repeat else ui.COLORS.button) {
		flat.repeat = !flat.repeat
		flat_fit(canvas, tex)
	}
	ui.tooltip(c, r.x, r.y, r.w, r.h, "Show the picture 3 by 3, to see that its edges meet without a seam")
	r = {X, row(&y), W, FLAT_ROW - 3}
	if ui.block_button(c, FLAT_ID + 5, r, "Outlines", ui.COLORS.accent if flat.outlines else ui.COLORS.button) do flat.outlines = !flat.outlines
	ui.tooltip(c, r.x, r.y, r.w, r.h, "Show where the model's faces sit on the picture")
	r = {X, row(&y), W, FLAT_ROW - 3}
	if ui.block_button(c, FLAT_ID + 6, r, "Fit") do flat_fit(canvas, tex)
	ui.tooltip(c, r.x, r.y, r.w, r.h, "Show the whole picture again. The wheel zooms; drag with the middle button to move it")
	for count, i in ([2]int{16, 256}) {
		r = {X, row(&y), W, FLAT_ROW - 3}
		if ui.block_button(c, FLAT_ID + 7 + i, r, fmt.tprintf("%d colours", count)) {
			if flat_begin(s, history, tex) {
				got := paint.picture_reduce(tex, count)
				flat_end(s, history)
				if got > 0 do edit_message = fmt.bprintf(edit_message_buf[:], "The picture has %d colours now", got)
			}
		}
		ui.tooltip(c, r.x, r.y, r.w, r.h, fmt.tprintf("Bring the picture down to %d colours, as old games had (one undo step)", count))
	}
	r = {X, row(&y), W, FLAT_ROW - 3}
	if ui.block_button(c, FLAT_ID + 9, r, "Done") {
		flat_close(s, history)
		return
	}
	ui.tooltip(c, r.x, r.y, r.w, r.h, "Close the flat picture")

	// The picture, zoomed and moved.
	flat_draw(c, canvas, tex)
	if flat.outlines && m != nil do flat_outlines(c, canvas, m, tex)
	outline(c, {canvas.x - 1, canvas.y - 1, canvas.w + 2, canvas.h + 2}, ui.COLORS.border)

	// The pointer on the picture.
	over := !ui.pointer_held(c) && ui.inside(canvas, c.pointer.x, c.pointer.y)
	at := flat_at(canvas, c.pointer.x, c.pointer.y)
	if over && c.pointer.wheel != 0 {
		before := at
		lo := f32(canvas.w) / f32(max(tex.width, tex.height)) / 6
		flat.zoom = clamp(flat.zoom * math.pow(f32(1.25), f32(c.pointer.wheel)), lo, lo * 6 * 16)   // from a sixth of the view to 16 pixels in it
		flat.pan = before - [2]f32{f32(c.pointer.x - canvas.x), f32(c.pointer.y - canvas.y)} / flat.zoom
		c.changed = true
	}
	if c.pointer.middle && (over || flat.panning) {
		if flat.panning {
			flat.pan -= [2]f32{f32(c.pointer.x - flat.pan_at.x), f32(c.pointer.y - flat.pan_at.y)} / flat.zoom
			c.changed = true
		}
		flat.panning, flat.pan_at = true, {c.pointer.x, c.pointer.y}
	} else {
		flat.panning = false
	}
	if over && c.pointer.pressed && !flat.drawing && !flat.lining {
		switch flat.tool {
		case .Pencil:
			if flat_begin(s, history, tex) {
				flat.drawing, flat.last = true, at
				flat_dab(tex, at, at)
			}
		case .Line:
			flat.lining, flat.line_from = true, at
		case .Fill:
			x, y := flat_pixel(tex, at)
			if flat_begin(s, history, tex) {
				paint.picture_fill(tex, x, y, paint_color, paint_opacity)
				flat_end(s, history)
			}
		case .Pick:
			x, y := flat_pixel(tex, at)
			if colour, ok := paint.picture_colour_at(tex, x, y); ok {
				paint_color = colour
				flat.tool = .Pencil
			}
		}
		c.changed = true
	}
	if flat.drawing && c.pointer.down {
		if at != flat.last do flat_dab(tex, flat.last, at)
		flat.last = at
	}
	if flat.lining && c.pointer.down {
		a := canvas_point(canvas, flat.line_from)
		b := canvas_point(canvas, at)
		flat_screen_line(c, canvas, a, b, 0x00FFFFFF)
	}
	if !c.pointer.down do flat_stop(s, history, at)
	if over do ui.tooltip(c, canvas.x, canvas.y, canvas.w, canvas.h, fmt.tprintf("%s: %d by %d pixels", "The model's picture" if flat.material < 0 else "The picture", tex.width, tex.height))
}

// Close the editor, ending any stroke that is going.
flat_close :: proc(s: ^scene.Scene, history: ^scene.History) {
	flat_stop(s, history, flat.line_from)
	flat.open = false
}

// End a stroke or a line that is going (a line is drawn now, from where it began to `at`).
@(private = "file")
flat_stop :: proc(s: ^scene.Scene, history: ^scene.History, at: [2]f32 = {}) {
	if flat.drawing {
		flat_end(s, history)
		flat.drawing = false
	}
	if flat.lining {
		flat.lining = false
		if tex := flat_picture(s); tex != nil && flat_begin(s, history, tex) {
			flat_dab(tex, flat.line_from, at)
			flat_end(s, history)
		}
	}
}

// The brush pressed along from a to b (picture pixels), closely enough to leave no gaps.
@(private = "file")
flat_dab :: proc(tex: ^texture.Texture, a, b: [2]f32) {
	radius := max(paint_size / 2 / flat.zoom, 0.5)
	size := f32(min(tex.width, tex.height))
	d := b - a
	steps := int(math.ceil(math.sqrt(d.x * d.x + d.y * d.y) / max(radius * 0.5, 0.25)))
	for i in 0 ..= steps {
		p := a + d * (f32(i) / f32(max(steps, 1)))
		paint.paint_stamp(tex, {p.x / f32(tex.width), p.y / f32(tex.height)}, radius / size, paint_color, 1 - paint_softness, paint_opacity)
	}
}

// The picture pixel at `at`, wrapped round (Repeat shows the same pixels again).
@(private = "file")
flat_pixel :: proc(tex: ^texture.Texture, at: [2]f32) -> (x, y: int) {
	x = int(math.floor(at.x)) %% tex.width
	y = int(math.floor(at.y)) %% tex.height
	return
}

@(private = "file")
canvas_point :: proc(canvas: ui.Rect, at: [2]f32) -> [2]f32 {
	return [2]f32{f32(canvas.x), f32(canvas.y)} + (at - flat.pan) * flat.zoom
}

// Every screen pixel of the view takes the picture pixel under it; outside the picture (or its
// 3 by 3 with Repeat) is dark.
@(private = "file")
flat_draw :: proc(c: ^ui.Context, canvas: ui.Rect, tex: ^texture.Texture) {
	copies := 3 if flat.repeat else 1
	tw, th := tex.width, tex.height
	for sy in max(canvas.y, 0) ..< min(canvas.y + canvas.h, c.h) {
		py := int(math.floor(flat.pan.y + f32(sy - canvas.y) / flat.zoom))
		row := sy * c.w
		for sx in max(canvas.x, 0) ..< min(canvas.x + canvas.w, c.w) {
			px := int(math.floor(flat.pan.x + f32(sx - canvas.x) / flat.zoom))
			colour := u32(0x00303438)
			if px >= 0 && py >= 0 && px < tw * copies && py < th * copies {
				i := ((py % th) * tw + px % tw) * 4
				colour = u32(tex.pixels[i]) << 16 | u32(tex.pixels[i + 1]) << 8 | u32(tex.pixels[i + 2])
			}
			c.framebuffer[row + sx] = colour
		}
	}
}

// The outlines of the faces on this picture (each copy of it with Repeat).
@(private = "file")
flat_outlines :: proc(c: ^ui.Context, canvas: ui.Rect, m: ^scene.Mesh, tex: ^texture.Texture) {
	copies := 3 if flat.repeat else 1
	size := [2]f32{f32(tex.width), f32(tex.height)}
	for f in m.faces {
		if int(f.group) != flat.group do continue
		for k in 0 ..< int(f.count) {
			a := m.corners[int(f.first) + k].uv * size
			b := m.corners[int(f.first) + (k + 1) % int(f.count)].uv * size
			for cy in 0 ..< copies do for cx in 0 ..< copies {
				shift := [2]f32{f32(cx), f32(cy)} * size
				flat_screen_line(c, canvas, canvas_point(canvas, a + shift), canvas_point(canvas, b + shift), 0x00FFFFFF)
			}
		}
	}
}

// A line in screen points, kept inside the view (white over a dark edge).
@(private = "file")
flat_screen_line :: proc(c: ^ui.Context, canvas: ui.Rect, a, b: [2]f32, colour: u32) {
	d := b - a
	steps := int(max(abs(d.x), abs(d.y))) + 1
	if steps > 4096 do return
	for i in 0 ..= steps {
		p := a + d * f32(i) / f32(steps)
		x, y := int(p.x), int(p.y)
		if !ui.inside(canvas, x, y) || x >= c.w || y + 1 >= c.h do continue
		c.framebuffer[y * c.w + x] = colour
		if ui.inside(canvas, x, y + 1) do c.framebuffer[(y + 1) * c.w + x] = 0x00202020
	}
}
