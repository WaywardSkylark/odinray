// SPDX-License-Identifier: MIT
// The window, the input and putting pixels on screen. Only this package and main know about SDL.
package platform

import "core:c"
import sdl "vendor:sdl3"

Window :: struct {
	window:     ^sdl.Window,
	renderer:   ^sdl.Renderer,
	texture:    ^sdl.Texture,
	fb_w, fb_h: int,
}

// What happened since the last frame, already turned into what the program cares about.
Input :: struct {
	quit:          bool,
	drag_x, drag_y: f32,   // mouse movement with the left button held, in window pixels
	wheel:         f32,    // positive is away from you
	toggle_render: bool,   // R
	save_png:      bool,   // F12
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
	return w, true
}

close :: proc(w: ^Window) {
	sdl.DestroyTexture(w.texture)
	sdl.DestroyRenderer(w.renderer)
	sdl.DestroyWindow(w.window)
	sdl.Quit()
}

poll :: proc(w: ^Window) -> (input: Input) {
	e: sdl.Event
	for sdl.PollEvent(&e) {
		#partial switch e.type {
		case .QUIT:
			input.quit = true
		case .MOUSE_MOTION:
			if .LEFT in e.motion.state {
				input.drag_x += e.motion.xrel
				input.drag_y += e.motion.yrel
			}
		case .MOUSE_WHEEL:
			input.wheel += e.wheel.y
		case .KEY_DOWN:
			if e.key.repeat do continue
			switch e.key.key {
			case sdl.K_ESCAPE: input.quit = true
			case sdl.K_R:      input.toggle_render = true
			case sdl.K_F12:    input.save_png = true
			}
		}
	}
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
