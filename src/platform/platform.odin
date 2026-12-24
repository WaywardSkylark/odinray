// SPDX-License-Identifier: GPL-2.0-or-later
// The window, the input and putting pixels on screen. Only this package and main know about SDL.
package platform

import "core:c"
import sdl "vendor:sdl3"

DOUBLE_CLICK_MS :: u64(350)
DOUBLE_CLICK_PX :: f32(6)

Window :: struct {
	window:     ^sdl.Window,
	renderer:   ^sdl.Renderer,
	texture:    ^sdl.Texture,
	fb_w, fb_h: int,
	mouse_x, mouse_y: f32,   // the pointer, remembered between frames
	held:       bool,        // the left button is down
	other_held: int,         // the middle (2) or right (3) button is down, 0 when neither is
	last_click_valid: bool,
	last_click_ticks: u64,
	last_click_x, last_click_y: f32,
	cursors:    [Pointer]^sdl.Cursor,   // made when the window opens
	pointer:    Pointer,
}

// What happened since the last frame, already turned into what the program cares about.
Input :: struct {
	quit:          bool,
	drag_x, drag_y: f32,   // mouse movement with the left button held, in window pixels
	right_drag_x, right_drag_y: f32, // mouse movement with the right button held, in window pixels
	wheel:         f32,    // positive is away from you
	mouse_x, mouse_y: f32, // where the pointer is, in framebuffer pixels
	pressed:       bool,   // the left button went down this frame
	released:      bool,   // the left button came up this frame
	held:          bool,   // the left button is down
	double_click:  bool,   // the left button went down twice close in time and place
	// The middle (2) or right (3) button: which went down or came up this frame, and which is
	// down. Kept apart from the left button's fields, which everything else reads.
	other_pressed:  int,
	other_released: int,
	other_held:     int,
	undo, redo:    bool,   // Ctrl+Z; Ctrl+Y or Ctrl+Shift+Z
	new_scene:     bool,   // Ctrl+N
	open_scene:    bool,   // Ctrl+O
	save_scene:    bool,   // Ctrl+S
	save_scene_as: bool,   // Ctrl+Shift+S
	toggle_render: bool,   // R
	save_png:      bool,   // F12
	help:          bool,   // F1
	speed:         bool,   // F3: the box with how long the picture takes
	delete:        bool,   // Delete: remove the selection, or in edit mode the picks
	edit_mode:     bool,   // Tab
	focus:         bool,   // F: look at the selection
	rename:        bool,   // F2: rename the selection on the Things shelf
	cut, copy, paste: bool, // Ctrl+X, Ctrl+C, Ctrl+V: the selected things
	xray:          bool,   // G: edit x-ray
	grow_pick:     bool,   // + or =: grow the edit picks
	shrink_pick:   bool,   // -: shrink the edit picks
	connected_pick: bool,  // L: pick the connected piece
	leave:         bool,   // Esc when no text field has the keyboard: closes a menu, leaves edit mode or deselects
	shift:         bool,   // a Shift key is held
	ctrl:          bool,   // a Ctrl key is held
	axis:          int,    // X, Y or Z was pressed: 1, 2 or 3
	again:         bool,   // . (full stop): editing, do the last face action again
	// While a text field has the keyboard (poll's `typing`): what was typed, and the editing keys.
	text:          [32]u8,
	text_len:      int,
	backspace, enter, escape: bool,
}

// A window of win_w by win_h showing a framebuffer of fb_w by fb_h, scaled up.
open :: proc(title: cstring, win_w, win_h, fb_w, fb_h: int) -> (w: Window, ok: bool) {
	if !sdl.Init({.VIDEO}) do return
	if !sdl.CreateWindowAndRenderer(title, c.int(win_w), c.int(win_h), {.RESIZABLE}, &w.window, &w.renderer) do return
	w.texture = sdl.CreateTexture(w.renderer, .XRGB8888, .STREAMING, c.int(fb_w), c.int(fb_h))
	if w.texture == nil do return
	sdl.SetTextureScaleMode(w.texture, .NEAREST)
	sdl.SetRenderVSync(w.renderer, 1)   // one present per screen refresh: no spinning, no tearing
	sdl.SetRenderLogicalPresentation(w.renderer, c.int(fb_w), c.int(fb_h), .LETTERBOX)
	w.fb_w, w.fb_h = fb_w, fb_h
	_ = sdl.StartTextInput(w.window)   // typed characters arrive as text events; poll keeps them only while typing
	make_pointers(&w)
	w.pointer = .Busy   // so the first set_pointer shows its choice
	set_pointer(&w, .Arrow)
	return w, true
}

// Our pointer pictures, blown up by the display scale; SDL's own shape for any that cannot be made.
make_pointers :: proc(w: ^Window) {
	scale := max(1, int(sdl.GetWindowDisplayScale(w.window) + 0.5))
	fallback := [Pointer]sdl.SystemCursor{.Arrow = .DEFAULT, .Crosshair = .CROSSHAIR, .Open_Hand = .POINTER,
		.Closed_Hand = .MOVE, .Text = .TEXT, .Busy = .PROGRESS}
	for img, p in POINTER_IMAGES {
		iw, ih := len(img.rows[0]) * scale, len(img.rows) * scale
		if surface := sdl.CreateSurface(c.int(iw), c.int(ih), .ARGB8888); surface != nil {
			if surface.pitch == c.int(iw * size_of(u32)) {
				pointer_pixels(img, scale, ([^]u32)(surface.pixels)[:iw * ih])
				w.cursors[p] = sdl.CreateColorCursor(surface, c.int(img.hot_x * scale), c.int(img.hot_y * scale))
			}
			sdl.DestroySurface(surface)
		}
		if w.cursors[p] == nil do w.cursors[p] = sdl.CreateSystemCursor(fallback[p])
	}
}

// Show this pointer shape; cheap to call every frame (it changes only when asked for another).
set_pointer :: proc(w: ^Window, p: Pointer) {
	if p == w.pointer do return
	w.pointer = p
	if w.cursors[p] != nil do _ = sdl.SetCursor(w.cursors[p])
}

close :: proc(w: ^Window) {
	for cur in w.cursors do if cur != nil do sdl.DestroyCursor(cur)
	sdl.DestroyTexture(w.texture)
	sdl.DestroyRenderer(w.renderer)
	sdl.DestroyWindow(w.window)
	sdl.Quit()
}

// While `typing`, plain keys go to the text field: R and Esc are not shortcuts, Ctrl keys still are.
poll :: proc(w: ^Window, typing := false) -> (input: Input) {
	e: sdl.Event
	for sdl.PollEvent(&e) {
		sdl.ConvertEventToRenderCoordinates(w.renderer, &e)   // mouse events in framebuffer pixels
		#partial switch e.type {
		case .QUIT:
			input.quit = true
		case .MOUSE_MOTION:
			w.mouse_x, w.mouse_y = e.motion.x, e.motion.y
			if .LEFT in e.motion.state {
				input.drag_x += e.motion.xrel
				input.drag_y += e.motion.yrel
			}
			if .RIGHT in e.motion.state {
				input.right_drag_x += e.motion.xrel
				input.right_drag_y += e.motion.yrel
			}
		case .MOUSE_BUTTON_DOWN:
			if e.button.button == sdl.BUTTON_LEFT {
				w.mouse_x, w.mouse_y = e.button.x, e.button.y
				now := sdl.GetTicks()
				x, y := e.button.x, e.button.y
				if w.last_click_valid && now - w.last_click_ticks <= DOUBLE_CLICK_MS &&
				   abs(x - w.last_click_x) <= DOUBLE_CLICK_PX && abs(y - w.last_click_y) <= DOUBLE_CLICK_PX {
					input.double_click = true
					w.last_click_valid = false
				} else {
					w.last_click_valid = true
				}
				w.last_click_ticks, w.last_click_x, w.last_click_y = now, x, y
				w.held = true
				input.pressed = true
			} else if b := other_button(e.button.button); b != 0 && w.other_held == 0 && !w.held {
				w.mouse_x, w.mouse_y = e.button.x, e.button.y
				w.other_held = b
				input.other_pressed = b
			}
		case .MOUSE_BUTTON_UP:
			if e.button.button == sdl.BUTTON_LEFT {
				w.held = false
				input.released = true
			} else if b := other_button(e.button.button); b != 0 && b == w.other_held {
				w.other_held = 0
				input.other_released = b
			}
		case .MOUSE_WHEEL:
			input.wheel += e.wheel.y
		case .TEXT_INPUT:
			if !typing do continue
			for b in transmute([]u8)string(e.text.text) do if input.text_len < len(input.text) {
				input.text[input.text_len] = b
				input.text_len += 1
			}
		case .KEY_DOWN:
			if typing && e.key.mod & sdl.KMOD_CTRL == {} {
				switch e.key.key {
				case sdl.K_BACKSPACE:           input.backspace = true
				case sdl.K_RETURN, sdl.K_KP_ENTER: input.enter = true
				case sdl.K_ESCAPE:              input.escape = true
				}
				continue
			}
			if e.key.repeat do continue
			if e.key.mod & sdl.KMOD_CTRL != {} && w.held {
				// Mid-drag, Ctrl is snapping: X, Y, Z still pick the axis rather than undo or redo.
				switch e.key.key {
				case sdl.K_X: input.axis = 1
				case sdl.K_Y: input.axis = 2
				case sdl.K_Z: input.axis = 3
				}
				continue
			}
			if e.key.mod & sdl.KMOD_CTRL != {} {
				shift := e.key.mod & sdl.KMOD_SHIFT != {}
				switch e.key.key {
				case sdl.K_Z: if shift { input.redo = true } else { input.undo = true }
				case sdl.K_Y: input.redo = true
				case sdl.K_S: if shift { input.save_scene_as = true } else { input.save_scene = true }
				case sdl.K_N: input.new_scene = true
				case sdl.K_Q: input.quit = true
				case sdl.K_O: input.open_scene = true
				case sdl.K_X: input.cut = true
				case sdl.K_C: input.copy = true
				case sdl.K_V: input.paste = true
				}
				continue
			}
			switch e.key.key {
			case sdl.K_ESCAPE: input.leave = true
			case sdl.K_TAB:    input.edit_mode = true
			case sdl.K_X:      input.axis = 1
			case sdl.K_Y:      input.axis = 2
			case sdl.K_Z:      input.axis = 3
			case sdl.K_R:      input.toggle_render = true
			case sdl.K_F12:    input.save_png = true
			case sdl.K_F:      input.focus = true
			case sdl.K_G:      input.xray = true
			case sdl.K_EQUALS, sdl.K_PLUS, sdl.K_KP_PLUS: input.grow_pick = true
			case sdl.K_MINUS, sdl.K_KP_MINUS:            input.shrink_pick = true
			case sdl.K_L:      input.connected_pick = true
			case sdl.K_F1:     input.help = true
			case sdl.K_F2:     input.rename = true
			case sdl.K_F3:     input.speed = true
			case sdl.K_DELETE: input.delete = true
			case sdl.K_PERIOD, sdl.K_KP_PERIOD: input.again = true
			}
		}
	}
	input.mouse_x, input.mouse_y, input.held = w.mouse_x, w.mouse_y, w.held
	input.other_held = w.other_held
	input.shift = sdl.GetModState() & sdl.KMOD_SHIFT != {}
	input.ctrl = sdl.GetModState() & sdl.KMOD_CTRL != {}
	return
}

// Show a framebuffer of 0x00RRGGBB pixels, fb_w by fb_h.
present :: proc(w: ^Window, pixels: []u32) {
	sdl.UpdateTexture(w.texture, nil, raw_data(pixels), c.int(w.fb_w * size_of(u32)))
	sdl.RenderClear(w.renderer)
	sdl.RenderTexture(w.renderer, w.texture, nil, nil)
	sdl.RenderPresent(w.renderer)
}

set_title :: proc(w: ^Window, title: cstring) { sdl.SetWindowTitle(w.window, title) }

// Rest for a moment when there is nothing new to show, so an idle window uses no CPU.
rest :: proc(ms: int) { sdl.DelayNS(u64(ms) * 1_000_000) }

// 2 for the middle button, 3 for the right one, 0 for any other.
@(private = "file")
other_button :: proc(button: u8) -> int {
	switch button {
	case sdl.BUTTON_MIDDLE: return 2
	case sdl.BUTTON_RIGHT:  return 3
	}
	return 0
}
