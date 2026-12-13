// SPDX-License-Identifier: MIT
// The program: a window on a scene you can orbit, and a key that raytraces it.
package main

import "core:fmt"
import "core:image"
import "core:image/png"
import "core:os"
import "core:strconv"
import "core:strings"
import "core:time"
import "src:platform"
import "src:raster"
import "src:maths"
import "src:scene"
import "src:scenefile"
import "src:trace"
import "src:ui"

FB_W :: 640
FB_H :: 360

USAGE :: `usage: odinray [SCENE] [--save SCENE] [--shot FILE.png [--trace] [--size WxH]]
  (no options)     open the window: drag to orbit, wheel to zoom, R raytraces, F12 saves a PNG, Esc quits
  SCENE            open this scene file instead of the first scene
  --save SCENE     write the scene to this file and exit
  --shot FILE.png  draw the first scene to a PNG without opening a window, and exit
  --trace          with --shot: raytrace it instead of using the viewport
  --size WxH       with --shot: the picture size (default 640x360)
`

// A small hollow square over a point in the scene: it marks the selected node.
draw_marker :: proc(screen: []u32, w, h: int, c: scene.Camera, at: maths.Vec3) {
	clip := scene.camera_proj(c, f32(w) / f32(h)) * scene.camera_view(c) * [4]f32{at.x, at.y, at.z, 1}
	if clip.w <= 0 do return   // behind the camera
	x := int((clip.x / clip.w * 0.5 + 0.5) * f32(w))
	y := int((0.5 - clip.y / clip.w * 0.5) * f32(h))
	R :: 5
	COLOR :: 0xFFE040
	ui.fill_rect(screen, w, h, x - R, y - R, 2 * R + 1, 1, COLOR)
	ui.fill_rect(screen, w, h, x - R, y + R, 2 * R + 1, 1, COLOR)
	ui.fill_rect(screen, w, h, x - R, y - R, 1, 2 * R + 1, COLOR)
	ui.fill_rect(screen, w, h, x + R, y - R, 1, 2 * R + 1, COLOR)
}

save_png :: proc(path: string, pixels: []u32, w, h: int) -> bool {
	img := image.Image{width = w, height = h, channels = 3, depth = 8}
	img.pixels = make([dynamic]byte, w * h * 3)
	defer delete(img.pixels)
	for p, i in pixels {
		img.pixels[i * 3 + 0] = u8(p >> 16)
		img.pixels[i * 3 + 1] = u8(p >> 8)
		img.pixels[i * 3 + 2] = u8(p)
	}
	return png.save_to_file(path, &img) == nil
}

main :: proc() {
	shot, scene_path, save_path: string
	use_trace := false
	w, h := FB_W, FB_H
	args := os.args[1:]
	for i := 0; i < len(args); i += 1 {
		switch args[i] {
		case "--trace":
			use_trace = true
		case "--shot", "--size", "--save":
			if i + 1 >= len(args) {
				fmt.eprintf("odinray: %s needs a value\n%s", args[i], USAGE)
				os.exit(2)
			}
			if args[i] == "--shot" {
				shot = args[i + 1]
			} else if args[i] == "--save" {
				save_path = args[i + 1]
			} else {
				parts := strings.split(args[i + 1], "x", context.temp_allocator)
				pw, okw := strconv.parse_int(parts[0])
				ph, okh := strconv.parse_int(parts[1] if len(parts) == 2 else "")
				if !okw || !okh || pw < 8 || ph < 8 || pw > 8192 || ph > 8192 {
					fmt.eprintf("odinray: --size wants WxH between 8 and 8192, e.g. 640x360\n")
					os.exit(2)
				}
				w, h = pw, ph
			}
			i += 1
		case:
			if strings.has_prefix(args[i], "-") || scene_path != "" {
				fmt.eprintf("odinray: unknown option %s\n%s", args[i], USAGE)
				os.exit(2)
			}
			scene_path = args[i]
		}
	}

	s: scene.Scene
	if scene_path != "" {
		ok, message := scenefile.load(scene_path, &s)
		if !ok {
			fmt.eprintf("odinray: %s: %s\n", scene_path, message)
			os.exit(1)
		}
		if message != "" do fmt.eprintf("odinray: %s: %s\n", scene_path, message)
		delete(message)
	} else {
		s = scene.default_scene()
	}
	defer scene.destroy(&s)
	if save_path != "" {
		if !scenefile.save(save_path, &s) {
			fmt.eprintf("odinray: could not write %s\n", save_path)
			os.exit(1)
		}
		if shot == "" do return
	}
	view := raster.target_make(w, h)
	defer raster.target_destroy(&view)
	render := trace.make_renderer(w, h)
	defer trace.destroy(&render)
	traced := make([]u32, w * h)
	defer delete(traced)

	if shot != "" {   // no window: the self-test and the examples use this
		pixels := view.color
		if use_trace {
			for !trace.done(&render) {   // the workers do the tracing; this thread only waits
				if !trace.step(&render, &s) do time.sleep(time.Millisecond)
			}
			trace.resolve(&render, traced)
			pixels = traced
		} else {
			raster.draw(&view, &s)
		}
		if !save_png(shot, pixels, w, h) {
			fmt.eprintf("odinray: could not write %s\n", shot)
			os.exit(1)
		}
		return
	}

	win, ok := platform.open("odinray", w * 2, h * 2, w, h)
	if !ok {
		fmt.eprintln("odinray: could not open a window")
		os.exit(1)
	}
	defer platform.close(&win)

	rendering := false
	shots := 0
	drawn_edit: u64 = 0          // the edit_count the viewport picture was drawn from; 0 is "never"
	draw_ms: f64                 // how long the last viewport draw took
	status_at: time.Time         // zero, so the first frame writes the status
	status: string
	status_buf: [128]u8
	history: scene.History       // undo steps
	defer scene.history_destroy(&history)
	selected: scene.Node_ID      // 0 is nothing
	drawn_selected: scene.Node_ID   // the selection the viewport picture was drawn with
	grabbing := false            // the left button went down on the selected node and is still down
	grab_moved := false          // this grab has already made its undo step
	grab_y: f32                  // the height the node was grabbed at
	grab_offset: maths.Vec3            // from the grabbed point to the node's position
	screen := make([]u32, w * h)
	defer delete(screen)
	for {
		input := platform.poll(&win)
		if input.quit do break
		changed := input.toggle_render
		if input.toggle_render do rendering = !rendering
		if input.undo do scene.undo(&s, &history)
		if input.redo do scene.redo(&s, &history)

		// A press on a shape selects it and starts moving it; a press anywhere else orbits.
		mouse_ray := scene.camera_ray(s.camera, input.mouse_x / f32(w), input.mouse_y / f32(h), f32(w) / f32(h))
		if input.pressed {
			id, point := trace.pick(&s, mouse_ray)
			if id != selected {
				selected = id
				status_at = {}
			}
			grabbing = id != 0
			if grabbing {
				grab_y = point.y
				grab_offset = scene.find_node(&s, id).xform.position - point
				grab_moved = false
			}
		}
		if !input.held do grabbing = false
		dragged := input.drag_x != 0 || input.drag_y != 0
		if grabbing && dragged {
			// The point that was grabbed stays under the pointer, sliding at the height it was grabbed.
			if p, ok := scene.ray_at_height(mouse_ray, grab_y); ok {
				v := scene.node_values(scene.find_node(&s, selected))
				v.xform.position = p + grab_offset
				scene.set_node(&s, &history, selected, v, dragging = grab_moved)
				grab_moved = true
			}
		} else if dragged && !grabbing {
			scene.orbit(&s, -input.drag_x * 0.016, input.drag_y * 0.016, 1)
		}
		if input.wheel != 0 do scene.orbit(&s, 0, 0, 1 - input.wheel * 0.1)

		pixels := view.color
		if rendering {
			if trace.step(&render, &s) do changed = true
			trace.resolve(&render, traced)
			pixels = traced
		} else if drawn_edit != s.edit_count || drawn_selected != selected || input.toggle_render {
			start := time.now()
			raster.draw(&view, &s, selected)
			drawn_selected = selected
			draw_ms = time.duration_milliseconds(time.since(start))
			drawn_edit = s.edit_count
			changed = true
		}
		if input.save_png {
			shots += 1
			name := fmt.tprintf("odinray-%03d.png", shots)
			if !save_png(name, pixels, w, h) do fmt.eprintf("odinray: could not write %s\n", name)
		}
		if time.since(status_at) > 500 * time.Millisecond {
			status_at = time.now()
			mode: string
			switch {
			case !rendering:           mode = fmt.tprintf("viewport  %.1f ms", draw_ms)
			case trace.done(&render):  mode = "render finished"
			case:                      mode = "rendering..."
			}
			if n := scene.find_node(&s, selected); n != nil {
				status = fmt.bprintf(status_buf[:], "%s   %s selected: drag to move", mode, n.name)
			} else {
				status = fmt.bprintf(status_buf[:], "%s", mode)
			}
			changed = true
		}
		if changed {   // the status line goes on a copy, so F12 saves the picture without it
			copy(screen, pixels)
			// The viewport outlines the selected shape itself; the raytraced picture gets a marker.
			if n := scene.find_node(&s, selected); n != nil && rendering do draw_marker(screen, w, h, s.camera, n.xform.position)
			ui.fill_rect(screen, w, h, 0, h - ui.GLYPH_H - 4, ui.text_width(status) + 8, ui.GLYPH_H + 4, 0x101418)
			ui.draw_text(screen, w, h, 4, h - ui.GLYPH_H - 1, status, 0xE0E0E0)
			platform.present(&win, screen)
		} else {
			platform.rest(8)
		}
		free_all(context.temp_allocator)
	}
}
