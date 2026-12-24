// SPDX-License-Identifier: GPL-2.0-or-later
// Native file and folder dialogs. SDL runs the dialog asynchronously and may call the
// result callback from another thread, so the callback only copies into fixed storage
// under a mutex; the main loop picks the result up in poll_dialog_result. Each window has a
// dialog of its own, and only that window gets its answer.
package platform

import "core:c"
import "core:sync"
import sdl "vendor:sdl3"

Dialog_Kind :: enum { Open, Save, Folder }

@(private = "file")
DIALOG_PATH_CAP :: 4096
@(private = "file")
DIALOG_TITLE_CAP :: 256
@(private = "file")
DIALOG_FILTER_CAP :: 64

@(private = "file")
DIALOG_MAX_PATHS :: 256

@(private = "file")
Dialog_State :: struct {
	mutex:             sync.Mutex,
	active:            bool,
	active_kind:       Dialog_Kind,
	generation:        uintptr,   // which request the callback answers; a late answer to an older one is dropped
	started_ms:        i64,       // when the waited-on request was made
	result_ready:      bool,
	result_kind:       Dialog_Kind,
	result_cancelled:  bool,
	result_error:      [DIALOG_TITLE_CAP]u8,   // SDL's reason when the dialog could not run; "" otherwise
	result_paths:      [DIALOG_MAX_PATHS][DIALOG_PATH_CAP]u8,
	result_strings:    [DIALOG_MAX_PATHS]string,   // into result_paths
	result_count:      int,
	result_left_out:   int,   // chosen paths past DIALOG_MAX_PATHS
	// Two slots, alternating per request: a given-up dialog that is still showing keeps reading
	// its own filters while the next request fills the other slot.
	filter_names:      [2][DIALOG_FILTER_CAP]u8,
	filter_patterns:   [2][DIALOG_FILTER_CAP]u8,
	filters:           [2]sdl.DialogFileFilter,
	default_location:  [DIALOG_PATH_CAP]u8,
	title:             [DIALOG_TITLE_CAP]u8,
}

@(private = "file")
dialog_states: [MAX_WINDOWS]Dialog_State   // by the window's slot

// The dialog of a window; nil means the main window. A closed window has none.
@(private = "file")
dialog_of :: proc(w: ^Window) -> ^Dialog_State {
	if w == nil do return &dialog_states[0]
	return w.window == nil ? nil : &dialog_states[w.slot]
}

// What SDL hands back with the answer: which request of which window it is for.
@(private = "file")
dialog_ticket :: proc(d: ^Dialog_State) -> uintptr {
	return d.generation * MAX_WINDOWS + (uintptr(d) - uintptr(&dialog_states[0])) / size_of(Dialog_State)
}

// Stop waiting for the window's dialog: its answer, if one still comes, is for nobody, and a new
// dialog can open.
dialog_forget :: proc(w: ^Window) {
	d := dialog_of(w)
	if d == nil do return
	sync.mutex_lock(&d.mutex)
	d.active, d.result_ready = false, false
	sync.mutex_unlock(&d.mutex)
}

// Copy a C string into a fixed buffer, always NUL-terminated. Contextless so the SDL callback
// can use it without an Odin context or allocations.
@(private = "file")
dialog_copy_cstr :: proc "contextless" (dst: []u8, src: cstring) -> int {
	if len(dst) == 0 do return 0
	n := 0
	if src != nil {
		p := cast([^]u8)src
		for n < len(dst) - 1 {
			b := p[n]
			if b == 0 do break
			dst[n] = b
			n += 1
		}
	}
	dst[n] = 0
	return n
}

@(private = "file")
dialog_copy_string :: proc "contextless" (dst: []u8, src: string) -> int {
	if len(dst) == 0 do return 0
	n := len(src)
	if n > len(dst) - 1 do n = len(dst) - 1
	for i in 0 ..< n do dst[i] = src[i]
	dst[n] = 0
	return n
}

// Store an answer and mark it ready. Caller holds d.mutex. Keeps `active` set until poll consumes
// the result, so a new request cannot overwrite an unseen result.
@(private = "file")
dialog_store_locked :: proc "contextless" (d: ^Dialog_State, kind: Dialog_Kind, filelist: [^]cstring) {
	d.result_count, d.result_left_out = 0, 0
	if filelist != nil do for i := 0; filelist[i] != nil; i += 1 {
		if i >= DIALOG_MAX_PATHS {
			d.result_left_out += 1
			continue
		}
		n := dialog_copy_cstr(d.result_paths[i][:], filelist[i])
		d.result_strings[i] = string(d.result_paths[i][:n])
		d.result_count += 1
	}
	d.result_kind = kind
	d.result_cancelled = d.result_count == 0
	d.result_error[0] = 0
	d.result_ready = true
	d.active = true
}

// The SDL dialog callback. May run on another thread or synchronously; it must not touch the
// Odin context, so it only locks, copies bytes into fixed buffers and unlocks.
@(private = "file")
dialog_callback :: proc "c" (userdata: rawptr, filelist: [^]cstring, filter: c.int) {
	_ = filter
	d := &dialog_states[uintptr(userdata) % MAX_WINDOWS]
	sync.mutex_lock(&d.mutex)
	defer sync.mutex_unlock(&d.mutex)
	// A request that was given up on, or whose window has closed.
	if !d.active || uintptr(userdata) / MAX_WINDOWS != d.generation do return
	dialog_store_locked(d, d.active_kind, filelist)
	// A nil list means the dialog failed (an empty list is a plain cancel): keep SDL's reason.
	if filelist == nil do dialog_copy_cstr(d.result_error[:], sdl.GetError())
}

// Why the last dialog result could not run, or "" when it ran (picked or cancelled).
// Borrowed storage, valid until the next dialog result.
dialog_failure :: proc(window: ^Window = nil) -> string {
	d := dialog_of(window)
	if d == nil do return ""
	sync.mutex_lock(&d.mutex)
	defer sync.mutex_unlock(&d.mutex)
	n := 0
	for n < len(d.result_error) && d.result_error[n] != 0 do n += 1
	return string(d.result_error[:n])
}

// Build the single filter entry from extension patterns; static storage stays alive until the
// dialog callback has run (requests are serialized by `active`).
@(private = "file")
dialog_build_filters :: proc(d: ^Dialog_State, patterns: []string) -> (filters: [^]sdl.DialogFileFilter, nfilters: c.int) {
	if len(patterns) == 0 do return nil, 0
	slot := int(d.generation & 1)
	dialog_copy_string(d.filter_names[slot][:], "Files")
	pattern := d.filter_patterns[slot][:]
	n := 0
	for raw in patterns {
		pat := raw
		for len(pat) > 0 && pat[0] == '.' do pat = pat[1:]
		if len(pat) == 0 do continue
		needed := len(pat)
		if n > 0 do needed += 1
		if n + needed >= len(pattern) do break
		if n > 0 {
			pattern[n] = ';'
			n += 1
		}
		for i in 0 ..< len(pat) {
			pattern[n] = pat[i]
			n += 1
		}
	}
	if n == 0 {
		pattern[0] = '*'
		n = 1
	}
	pattern[n] = 0
	d.filters[slot] = sdl.DialogFileFilter{
		name    = cstring(&d.filter_names[slot][0]),
		pattern = cstring(&d.filter_patterns[slot][0]),
	}
	return &d.filters[slot], 1
}

@(private = "file")
dialog_begin :: proc(d: ^Dialog_State, kind: Dialog_Kind) -> bool {
	sync.mutex_lock(&d.mutex)
	defer sync.mutex_unlock(&d.mutex)
	now := i64(sdl.GetTicks())
	// A finished, unread result is still refused. A request with no answer after a while is
	// given up on: some desktops' dialog services drop requests without a word, which would
	// otherwise block every dialog until odinray restarts.
	if d.active && (d.result_ready || DIALOG_STALE_MS == 0 || now - d.started_ms < DIALOG_STALE_MS) do return false
	d.active = true
	d.active_kind = kind
	d.generation += 1
	d.started_ms = now
	return true
}

// How long an unanswered dialog request blocks a new one. Only Linux desktop portals drop a
// request without a word; elsewhere a dialog always answers, so one that is still up is never
// taken over (its answer would be dropped and its filters overwritten while it shows).
DIALOG_STALE_MS :: 2000 when ODIN_OS == .Linux else 0

@(private = "file")
dialog_abort :: proc(d: ^Dialog_State) {
	sync.mutex_lock(&d.mutex)
	d.active = false
	sync.mutex_unlock(&d.mutex)
}

@(private = "file")
dialog_show :: proc(window: ^Window, kind: Dialog_Kind, title, default_name: cstring, patterns: []string, multiple := false) -> bool {
	d := dialog_of(window)
	if d == nil || !dialog_begin(d, kind) do return false

	dialog_copy_cstr(d.title[:], title)
	if kind == .Save {
		dialog_copy_cstr(d.default_location[:], default_name)
	} else {
		d.default_location[0] = 0
	}
	filters, nfilters := dialog_build_filters(d, patterns)

	props := sdl.CreateProperties()
	if props == 0 {
		dialog_abort(d)
		return false
	}
	defer sdl.DestroyProperties(props)

	parent := window == nil ? open_windows[0] : window.window   // the dialog stays in front of it
	if !sdl.SetPointerProperty(props, sdl.PROP_FILE_DIALOG_WINDOW_POINTER, parent) ||
	   !sdl.SetBooleanProperty(props, sdl.PROP_FILE_DIALOG_MANY_BOOLEAN, multiple) {
		dialog_abort(d)
		return false
	}
	if d.title[0] != 0 {
		if !sdl.SetStringProperty(props, sdl.PROP_FILE_DIALOG_TITLE_STRING, cstring(&d.title[0])) {
			dialog_abort(d)
			return false
		}
	}
	if kind == .Save && d.default_location[0] != 0 {
		if !sdl.SetStringProperty(props, sdl.PROP_FILE_DIALOG_LOCATION_STRING, cstring(&d.default_location[0])) {
			dialog_abort(d)
			return false
		}
	}
	if nfilters > 0 {
		if !sdl.SetPointerProperty(props, sdl.PROP_FILE_DIALOG_FILTERS_POINTER, rawptr(filters)) ||
		   !sdl.SetNumberProperty(props, sdl.PROP_FILE_DIALOG_NFILTERS_NUMBER, sdl.Sint64(nfilters)) {
			dialog_abort(d)
			return false
		}
	}

	// SDL reports a dialog that could not open through the callback (a nil file list), not
	// through SDL_GetError: a leftover error message here (portals leave some) is no failure.
	switch kind {
	case .Open:   sdl.ShowFileDialogWithProperties(.OPENFILE,   dialog_callback, rawptr(dialog_ticket(d)), props)
	case .Save:   sdl.ShowFileDialogWithProperties(.SAVEFILE,   dialog_callback, rawptr(dialog_ticket(d)), props)
	case .Folder: sdl.ShowFileDialogWithProperties(.OPENFOLDER, dialog_callback, rawptr(dialog_ticket(d)), props)
	}
	return true
}

// Start native dialogs; return false if SDL refused to open one. Each window may have one at a
// time; without a window it is the main window's.
request_open_file :: proc(title: cstring, patterns: []string = nil, window: ^Window = nil) -> bool {
	return dialog_show(window, .Open, title, nil, patterns)
}

// Several files at once: read them with poll_dialog_results.
request_open_files :: proc(title: cstring, patterns: []string = nil, window: ^Window = nil) -> bool {
	return dialog_show(window, .Open, title, nil, patterns, multiple = true)
}

request_save_file :: proc(title, default_name: cstring, patterns: []string = nil, window: ^Window = nil) -> bool {
	return dialog_show(window, .Save, title, default_name, patterns)
}

request_folder :: proc(title: cstring, window: ^Window = nil) -> bool {
	return dialog_show(window, .Folder, title, nil, nil)
}

// Non-blocking result poll, call each frame. ready=false when nothing new. path is borrowed
// internal storage, valid until the window's next request; copy it before then.
poll_dialog_result :: proc(window: ^Window = nil) -> (kind: Dialog_Kind, path: string, cancelled: bool, ready: bool) {
	paths: []string
	kind, paths, cancelled, ready, _ = poll_dialog_results(window)
	if len(paths) > 0 do path = paths[0]
	return
}

// The same for several files. left_out is how many chosen paths did not fit in paths.
poll_dialog_results :: proc(window: ^Window = nil) -> (kind: Dialog_Kind, paths: []string, cancelled: bool, ready: bool, left_out: int) {
	d := dialog_of(window)
	if d == nil do return
	sync.mutex_lock(&d.mutex)
	defer sync.mutex_unlock(&d.mutex)
	if !d.result_ready do return
	d.result_ready, d.active = false, false
	return d.result_kind, d.result_strings[:d.result_count], d.result_cancelled, true, d.result_left_out
}

// Fake callback hook for tests: safely queues a result exactly as the SDL callback would (can be
// called from another thread). Also marks a dialog active until the result is polled.
queue_dialog_result_for_test :: proc(kind: Dialog_Kind, path: string, cancelled: bool, window: ^Window = nil) {
	d := dialog_of(window)
	buf: [DIALOG_PATH_CAP]u8
	dialog_copy_string(buf[:], path)
	list := [2]cstring{cancelled ? nil : cstring(&buf[0]), nil}
	sync.mutex_lock(&d.mutex)
	defer sync.mutex_unlock(&d.mutex)
	dialog_store_locked(d, kind, &list[0])
}

// Pretend a dialog was requested age_ms ago and has not answered yet; returns its ticket.
dialog_waiting_for_test :: proc(age_ms: u64) -> uintptr {
	d := &dialog_states[0]
	sync.mutex_lock(&d.mutex)
	defer sync.mutex_unlock(&d.mutex)
	d.active = true
	d.result_ready = false
	d.generation += 1
	d.started_ms = i64(sdl.GetTicks()) - i64(age_ms)
	return dialog_ticket(d)
}

// Start a request without showing anything; returns its ticket, or 0 when refused.
dialog_begin_for_test :: proc(kind: Dialog_Kind, window: ^Window = nil) -> uintptr {
	d := dialog_of(window)
	if d == nil || !dialog_begin(d, kind) do return 0
	return dialog_ticket(d)
}

// Answer a request as SDL's callback would.
dialog_answer_for_test :: proc(ticket: uintptr, paths: ..cstring) {
	list := make([]cstring, len(paths) + 1, context.temp_allocator)
	copy(list, paths)
	dialog_callback(rawptr(ticket), raw_data(list), 0)
}
