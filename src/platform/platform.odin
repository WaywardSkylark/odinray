// SPDX-License-Identifier: GPL-2.0-or-later
// The window, the input and putting pixels on screen. Only this package and main know about SDL.
package platform

import "core:c"
import sdl "vendor:sdl3"

DOUBLE_CLICK_MS :: u64(350)
DOUBLE_CLICK_PX :: f32(6)

// OdinRay's own window and one beside it.
MAX_WINDOWS :: 2

// The open windows, by slot. The first one opened is the main window.
@(private)
open_windows: [MAX_WINDOWS]^sdl.Window

@(private = "file")
shown_cursor: ^sdl.Cursor

Window :: struct {
	window:     ^sdl.Window,   // nil when it is closed
	slot:       int,           // its place in open_windows
	renderer:   ^sdl.Renderer,
	texture:    ^sdl.Texture,
	fb_w, fb_h: int,
	mouse_x, mouse_y: f32,   // the pointer, remembered between frames
	typing:     bool,        // a text field in this window has the keyboard (see poll)
	buttons:    sdl.MouseButtonFlags,   // the buttons that went down in this window and are still down
	other_held: int,         // the middle (2) or right (3) button is down, 0 when neither is
	last_click_valid: bool,
	last_click_ticks: u64,
	last_click_x, last_click_y: f32,
	cursors:    [Pointer]^sdl.Cursor,   // made when the window opens
}

// What happened since the last frame, already turned into what the program cares about.
Input :: struct {
	quit:          bool,   // this window was asked to close; for the main window also Ctrl+C and signing out
	exposed:       bool,   // the window was uncovered or resized and must be shown again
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

// A window of win_w by win_h showing a framebuffer of fb_w by fb_h, scaled up. A second one opens
// beside the first and does not wait for the screen refresh in present: two waits in one loop
// would halve the frame rate, so whoever shows only the second window must rest between frames.
open :: proc(title: cstring, win_w, win_h, fb_w, fb_h: int) -> (w: Window, ok: bool) {
	main := open_windows[0]
	for w.slot < MAX_WINDOWS && open_windows[w.slot] != nil do w.slot += 1
	if w.slot == MAX_WINDOWS do return {}, false
	if main == nil && !sdl.Init({.VIDEO}) do return
	defer if !ok do close(&w)
	flags: sdl.WindowFlags = {.RESIZABLE}
	if main != nil do flags += {.HIDDEN}   // until it is in its place
	if !sdl.CreateWindowAndRenderer(title, c.int(win_w), c.int(win_h), flags, &w.window, &w.renderer) do return
	open_windows[w.slot] = w.window
	w.texture = sdl.CreateTexture(w.renderer, .XRGB8888, .STREAMING, c.int(fb_w), c.int(fb_h))
	if w.texture == nil do return
	sdl.SetTextureScaleMode(w.texture, .NEAREST)
	sdl.SetRenderVSync(w.renderer, main == nil ? 1 : 0)   // one present per screen refresh: no spinning, no tearing
	sdl.SetRenderLogicalPresentation(w.renderer, c.int(fb_w), c.int(fb_h), .LETTERBOX)
	w.fb_w, w.fb_h = fb_w, fb_h
	if main != nil {
		put_beside(w.window, main)
		sdl.ShowWindow(w.window)
	}
	_ = sdl.StartTextInput(w.window)   // typed characters arrive as text events; poll keeps them only while typing
	make_pointers(&w)
	set_pointer(&w, .Arrow)
	return w, true
}

@(private = "file")
put_beside :: proc(window, main: ^sdl.Window) {
	screen, at: sdl.Rect
	top, left, bottom, right, w, h: c.int
	if !sdl.GetDisplayUsableBounds(sdl.GetDisplayForWindow(main), &screen) do return
	if !sdl.GetWindowPosition(main, &at.x, &at.y) || !sdl.GetWindowSize(main, &at.w, &at.h) do return
	_ = sdl.GetWindowBordersSize(main, &top, &left, &bottom, &right)   // none where the desktop does not say
	_ = sdl.GetWindowSize(window, &w, &h)
	at = {at.x - left, at.y - top, at.w + left + right, at.h + top + bottom}
	x, y := beside(at, screen, w + left + right, h + top + bottom)
	_ = sdl.SetWindowPosition(window, x + left, y + top)
}

// Where a window of w by h goes: right of `main`, else left of it, else against the edge of the
// screen that leaves most of `main` in sight. Its title bar is always on the screen.
beside :: proc(main, screen: sdl.Rect, w, h: c.int) -> (x, y: c.int) {
	room_left := main.x - screen.x
	room_right := screen.x + screen.w - (main.x + main.w)
	switch {
	case room_right >= w:        x = main.x + main.w
	case room_left >= w:         x = main.x - w
	case room_right >= room_left: x = screen.x + screen.w - w
	case:                        x = screen.x
	}
	return max(x, screen.x), max(min(main.y, screen.y + screen.h - h), screen.y)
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
// The pointer has one shape for the whole program, so with two windows the one under it decides.
set_pointer :: proc(w: ^Window, p: Pointer) {
	cursor := w.cursors[p]
	if cursor == nil || cursor == shown_cursor do return
	if open_windows[1 - w.slot] != nil && sdl.GetMouseFocus() != w.window do return
	shown_cursor = cursor
	_ = sdl.SetCursor(cursor)
}

// Close a window; closing the last one ends SDL. Nothing happens for a closed one.
close :: proc(w: ^Window) {
	if w.window != nil {
		dialog_forget(w)
		for cur in w.cursors do if cur != nil do sdl.DestroyCursor(cur)
		sdl.DestroyTexture(w.texture)
		sdl.DestroyRenderer(w.renderer)
		sdl.DestroyWindow(w.window)
		open_windows[w.slot] = nil
		shown_cursor = nil
	}
	w^ = {}
	if open_windows == {} do sdl.Quit()
}

// What happened in the only open window. With two open use poll_all: this drops the other's events.
// While `typing`, plain keys go to the text field: R and Esc are not shortcuts, Ctrl keys still are.
poll :: proc(w: ^Window, typing := false) -> Input {
	inputs: [1]Input
	w.typing = typing
	poll_all({w}, inputs[:])
	return inputs[0]
}

// Read the events once and give each window its own: inputs[i] is what happened in windows[i].
// Set each window's `typing` first. A closed window (Window{}) gets an empty Input.
poll_all :: proc(windows: []^Window, inputs: []Input) {
	for &input in inputs do input = {}
	e: sdl.Event
	for sdl.PollEvent(&e) {
		#partial switch e.type {
		case .QUIT:   // SDL sends it when the last window's cross is clicked, and when the program is told to stop
			for w, i in windows do if w.window != nil && w.slot == 0 do inputs[i].quit = true
			continue
		case .MOUSE_BUTTON_UP:   // belongs to the window where the button went down, wherever it comes up
			for w, i in windows do button_up(w, e.button.button, &inputs[i])
			continue
		case .KEY_DOWN, .KEY_UP, .TEXT_INPUT:
			if key_from_elsewhere(e) do continue
		}
		window := sdl.GetWindowFromEvent(e)
		if window == nil do continue   // it has closed meanwhile
		for w, i in windows do if w.window == window do window_event(w, &e, &inputs[i])
	}
	mods := sdl.GetModState()
	for w, i in windows do if w.window != nil {
		input := &inputs[i]
		input.mouse_x, input.mouse_y, input.held = w.mouse_x, w.mouse_y, .LEFT in w.buttons
		input.other_held = w.other_held
		if sdl.GetKeyboardFocus() == w.window {
			input.shift = mods & sdl.KMOD_SHIFT != {}
			input.ctrl = mods & sdl.KMOD_CTRL != {}
		}
	}
}

@(private = "file")
button_up :: proc(w: ^Window, button: u8, input: ^Input) {
	flag := button_flag(button)
	if flag & w.buttons == {} do return
	w.buttons -= flag
	if button == sdl.BUTTON_LEFT {
		input.released = true
	} else if b := other_button(button); b != 0 && b == w.other_held {
		w.other_held = 0
		input.other_released = b
	}
}

// Which window each key last went down in, and when. A key still held when the keyboard moves to
// another window goes on repeating there, and looks like a new press: Ctrl+Q held in the second
// window would close it and then the main one.
@(private = "file")
Key_Place :: struct {
	window: sdl.WindowID,
	at:     u64,   // nanoseconds
}
@(private = "file")
key_places: #sparse [sdl.Scancode]Key_Place
@(private = "file")
drop_text: bool   // the last key down was such a repeat, so the letter it types goes with it

// Longer than any desktop waits before a held key starts repeating.
KEY_REPEAT_NS :: u64(1_100_000_000)

@(private = "file")
key_from_elsewhere :: proc(e: sdl.Event) -> bool {
	#partial switch e.type {
	case .TEXT_INPUT:
		return drop_text
	case .KEY_UP:
		// SDL lets go of every key when a window loses the keyboard: those have no raw code and say
		// nothing about the real key.
		if e.key.raw != 0 do key_places[e.key.scancode] = {}
		drop_text = false
		return false
	}
	last := &key_places[e.key.scancode]
	drop_text = last.window != 0 && last.window != e.key.windowID && e.key.timestamp < last.at + KEY_REPEAT_NS
	last.at = e.key.timestamp
	if !drop_text do last.window = e.key.windowID
	return drop_text
}

@(private = "file")
window_event :: proc(w: ^Window, e: ^sdl.Event, input: ^Input) {
	sdl.ConvertEventToRenderCoordinates(w.renderer, e)   // mouse events in framebuffer pixels
	#partial switch e.type {
	case .WINDOW_CLOSE_REQUESTED:
		input.quit = true
	case .WINDOW_EXPOSED, .WINDOW_PIXEL_SIZE_CHANGED:
		input.exposed = true
	case .MOUSE_MOTION:
		w.mouse_x, w.mouse_y = e.motion.x, e.motion.y
		if .LEFT in e.motion.state & w.buttons {
			input.drag_x += e.motion.xrel
			input.drag_y += e.motion.yrel
		}
		if .RIGHT in e.motion.state & w.buttons {
			input.right_drag_x += e.motion.xrel
			input.right_drag_y += e.motion.yrel
		}
	case .MOUSE_BUTTON_DOWN:
		w.buttons += button_flag(e.button.button)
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
			input.pressed = true
		} else if b := other_button(e.button.button); b != 0 && w.other_held == 0 && .LEFT not_in w.buttons {
			w.mouse_x, w.mouse_y = e.button.x, e.button.y
			w.other_held = b
			input.other_pressed = b
		}
	case .MOUSE_WHEEL:
		input.wheel += e.wheel.y
	case .TEXT_INPUT:
		if !w.typing do return
		for b in transmute([]u8)string(e.text.text) do if input.text_len < len(input.text) {
			input.text[input.text_len] = b
			input.text_len += 1
		}
	case .KEY_DOWN:
		if w.typing && e.key.mod & sdl.KMOD_CTRL == {} {
			switch e.key.key {
			case sdl.K_BACKSPACE:           input.backspace = true
			case sdl.K_RETURN, sdl.K_KP_ENTER: input.enter = true
			case sdl.K_ESCAPE:              input.escape = true
			}
			return
		}
		if e.key.repeat do return
		if e.key.mod & sdl.KMOD_CTRL != {} && .LEFT in w.buttons {
			// Mid-drag, Ctrl is snapping: X, Y, Z still pick the axis rather than undo or redo.
			switch e.key.key {
			case sdl.K_X: input.axis = 1
			case sdl.K_Y: input.axis = 2
			case sdl.K_Z: input.axis = 3
			}
			return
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
			return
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

// Show a framebuffer of 0x00RRGGBB pixels, fb_w by fb_h.
present :: proc(w: ^Window, pixels: []u32) {
	sdl.UpdateTexture(w.texture, nil, raw_data(pixels), c.int(w.fb_w * size_of(u32)))
	sdl.RenderClear(w.renderer)
	sdl.RenderTexture(w.renderer, w.texture, nil, nil)
	sdl.RenderPresent(w.renderer)
}

set_title :: proc(w: ^Window, title: cstring) { sdl.SetWindowTitle(w.window, title) }

// Bring a window to the front.
raise :: proc(w: ^Window) { if w.window != nil do _ = sdl.RaiseWindow(w.window) }

// Rest for a moment when there is nothing new to show, so an idle window uses no CPU.
rest :: proc(ms: int) { sdl.DelayNS(u64(ms) * 1_000_000) }

@(private = "file")
button_flag :: proc(button: u8) -> sdl.MouseButtonFlags {
	return button == 0 ? {} : transmute(sdl.MouseButtonFlags)(u32(1) << (u32(button) - 1))
}

// 2 for the middle button, 3 for the right one, 0 for any other.
@(private = "file")
other_button :: proc(button: u8) -> int {
	switch button {
	case sdl.BUTTON_MIDDLE: return 2
	case sdl.BUTTON_RIGHT:  return 3
	}
	return 0
}
