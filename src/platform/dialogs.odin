// SPDX-License-Identifier: GPL-2.0-or-later
// Native file and folder dialogs. SDL runs the dialog asynchronously and may call the
// result callback from another thread, so the callback only copies into fixed storage
// under a mutex; the main loop picks the result up in poll_dialog_result.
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
	result_path:       [DIALOG_PATH_CAP]u8,
	result_path_len:   int,
	poll_path:         [DIALOG_PATH_CAP]u8,
	poll_path_len:     int,
	// Two slots, alternating per request: a given-up dialog that is still showing keeps reading
	// its own filters while the next request fills the other slot.
	filter_names:      [2][DIALOG_FILTER_CAP]u8,
	filter_patterns:   [2][DIALOG_FILTER_CAP]u8,
	filters:           [2]sdl.DialogFileFilter,
	default_location:  [DIALOG_PATH_CAP]u8,
	title:             [DIALOG_TITLE_CAP]u8,
}

@(private = "file")
dialog_state: Dialog_State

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

// Store a result and mark it ready. Caller holds dialog_state.mutex. Keeps `active` set until
// poll consumes the result, so a new request cannot overwrite an unseen result.
@(private = "file")
dialog_store_result_locked :: proc "contextless" (kind: Dialog_Kind, cancelled: bool) {
	dialog_state.result_kind = kind
	dialog_state.result_cancelled = cancelled
	dialog_state.result_ready = true
	dialog_state.active = true
}

// The SDL dialog callback. May run on another thread or synchronously; it must not touch the
// Odin context, so it only locks, copies bytes into fixed buffers and unlocks.
@(private = "file")
dialog_callback :: proc "c" (userdata: rawptr, filelist: [^]cstring, filter: c.int) {
	_ = filter
	sync.mutex_lock(&dialog_state.mutex)
	if uintptr(userdata) != dialog_state.generation {   // a request that was given up on
		sync.mutex_unlock(&dialog_state.mutex)
		return
	}
	kind := dialog_state.active_kind
	cancelled := true
	n := 0
	if filelist != nil && filelist[0] != nil {
		cancelled = false
		p := cast([^]u8)filelist[0]
		for n < len(dialog_state.result_path) - 1 {
			b := p[n]
			if b == 0 do break
			dialog_state.result_path[n] = b
			n += 1
		}
	}
	dialog_state.result_path[n] = 0
	dialog_state.result_path_len = n
	// A nil list means the dialog failed (an empty list is a plain cancel): keep SDL's reason.
	dialog_state.result_error[0] = 0
	if filelist == nil do dialog_copy_cstr(dialog_state.result_error[:], sdl.GetError())
	dialog_store_result_locked(kind, cancelled)
	sync.mutex_unlock(&dialog_state.mutex)
}

// Why the last dialog result could not run, or "" when it ran (picked or cancelled).
// Borrowed storage, valid until the next dialog result.
dialog_failure :: proc() -> string {
	sync.mutex_lock(&dialog_state.mutex)
	defer sync.mutex_unlock(&dialog_state.mutex)
	n := 0
	for n < len(dialog_state.result_error) && dialog_state.result_error[n] != 0 do n += 1
	return string(dialog_state.result_error[:n])
}

// Build the single filter entry from extension patterns; static storage stays alive until the
// dialog callback has run (requests are serialized by `active`).
@(private = "file")
dialog_build_filters :: proc(patterns: []string) -> (filters: [^]sdl.DialogFileFilter, nfilters: c.int) {
	if len(patterns) == 0 do return nil, 0
	slot := int(dialog_state.generation & 1)
	dialog_copy_string(dialog_state.filter_names[slot][:], "Files")
	pattern := dialog_state.filter_patterns[slot][:]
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
	dialog_state.filters[slot] = sdl.DialogFileFilter{
		name    = cstring(&dialog_state.filter_names[slot][0]),
		pattern = cstring(&dialog_state.filter_patterns[slot][0]),
	}
	return &dialog_state.filters[slot], 1
}

@(private = "file")
dialog_begin :: proc(kind: Dialog_Kind) -> bool {
	sync.mutex_lock(&dialog_state.mutex)
	defer sync.mutex_unlock(&dialog_state.mutex)
	now := i64(sdl.GetTicks())
	// A finished, unread result is still refused. A request with no answer after a while is
	// given up on: some desktops' dialog services drop requests without a word, which would
	// otherwise block every dialog until odinray restarts.
	if dialog_state.active && (dialog_state.result_ready || DIALOG_STALE_MS == 0 || now - dialog_state.started_ms < DIALOG_STALE_MS) do return false
	dialog_state.active = true
	dialog_state.active_kind = kind
	dialog_state.generation += 1
	dialog_state.started_ms = now
	return true
}

// How long an unanswered dialog request blocks a new one. Only Linux desktop portals drop a
// request without a word; elsewhere a dialog always answers, so one that is still up is never
// taken over (its answer would be dropped and its filters overwritten while it shows).
DIALOG_STALE_MS :: 2000 when ODIN_OS == .Linux else 0

@(private = "file")
dialog_abort :: proc() {
	sync.mutex_lock(&dialog_state.mutex)
	dialog_state.active = false
	sync.mutex_unlock(&dialog_state.mutex)
}

@(private = "file")
dialog_show :: proc(kind: Dialog_Kind, title, default_name: cstring, patterns: []string) -> bool {
	if !dialog_begin(kind) do return false

	dialog_copy_cstr(dialog_state.title[:], title)
	if kind == .Save {
		dialog_copy_cstr(dialog_state.default_location[:], default_name)
	} else {
		dialog_state.default_location[0] = 0
	}
	filters, nfilters := dialog_build_filters(patterns)

	props := sdl.CreateProperties()
	if props == 0 {
		dialog_abort()
		return false
	}
	defer sdl.DestroyProperties(props)

	if dialog_state.title[0] != 0 {
		if !sdl.SetStringProperty(props, sdl.PROP_FILE_DIALOG_TITLE_STRING, cstring(&dialog_state.title[0])) {
			dialog_abort()
			return false
		}
	}
	if kind == .Save && dialog_state.default_location[0] != 0 {
		if !sdl.SetStringProperty(props, sdl.PROP_FILE_DIALOG_LOCATION_STRING, cstring(&dialog_state.default_location[0])) {
			dialog_abort()
			return false
		}
	}
	if nfilters > 0 {
		if !sdl.SetPointerProperty(props, sdl.PROP_FILE_DIALOG_FILTERS_POINTER, rawptr(filters)) ||
		   !sdl.SetNumberProperty(props, sdl.PROP_FILE_DIALOG_NFILTERS_NUMBER, sdl.Sint64(nfilters)) {
			dialog_abort()
			return false
		}
	}

	// SDL reports a dialog that could not open through the callback (a nil file list), not
	// through SDL_GetError: a leftover error message here (portals leave some) is no failure.
	switch kind {
	case .Open:   sdl.ShowFileDialogWithProperties(.OPENFILE,   dialog_callback, rawptr(dialog_state.generation), props)
	case .Save:   sdl.ShowFileDialogWithProperties(.SAVEFILE,   dialog_callback, rawptr(dialog_state.generation), props)
	case .Folder: sdl.ShowFileDialogWithProperties(.OPENFOLDER, dialog_callback, rawptr(dialog_state.generation), props)
	}
	return true
}

// Start native dialogs; return false if SDL refused to open one. Only one may be active at a time.
request_open_file :: proc(title: cstring, patterns: []string = nil) -> bool {
	return dialog_show(.Open, title, nil, patterns)
}

request_save_file :: proc(title, default_name: cstring, patterns: []string = nil) -> bool {
	return dialog_show(.Save, title, default_name, patterns)
}

request_folder :: proc(title: cstring) -> bool {
	return dialog_show(.Folder, title, nil, nil)
}

// Non-blocking result poll, call each frame. ready=false when nothing new. path is borrowed
// internal storage, valid until the next poll or request; copy it before then.
poll_dialog_result :: proc() -> (kind: Dialog_Kind, path: string, cancelled: bool, ready: bool) {
	sync.mutex_lock(&dialog_state.mutex)
	if !dialog_state.result_ready {
		dialog_state.poll_path_len = 0
		sync.mutex_unlock(&dialog_state.mutex)
		return
	}
	kind = dialog_state.result_kind
	cancelled = dialog_state.result_cancelled
	n := dialog_state.result_path_len
	if n < 0 do n = 0
	if n > len(dialog_state.poll_path) do n = len(dialog_state.poll_path)
	for i in 0 ..< n do dialog_state.poll_path[i] = dialog_state.result_path[i]
	dialog_state.poll_path_len = n
	dialog_state.result_ready = false
	dialog_state.active = false
	sync.mutex_unlock(&dialog_state.mutex)
	ready = true
	path = string(dialog_state.poll_path[:n])
	return
}

// Fake callback hook for tests: safely queues a result exactly as the SDL callback would (can be
// called from another thread). Also marks a dialog active until the result is polled.
queue_dialog_result_for_test :: proc(kind: Dialog_Kind, path: string, cancelled: bool) {
	sync.mutex_lock(&dialog_state.mutex)
	n := 0
	if !cancelled {
		n = len(path)
		if n > len(dialog_state.result_path) - 1 do n = len(dialog_state.result_path) - 1
		for i in 0 ..< n do dialog_state.result_path[i] = path[i]
	}
	dialog_state.result_path[n] = 0
	dialog_state.result_path_len = n
	dialog_state.result_error[0] = 0
	dialog_store_result_locked(kind, cancelled)
	sync.mutex_unlock(&dialog_state.mutex)
}

// Pretend a dialog was requested age_ms ago and has not answered yet; returns its generation.
dialog_waiting_for_test :: proc(age_ms: u64) -> uintptr {
	sync.mutex_lock(&dialog_state.mutex)
	defer sync.mutex_unlock(&dialog_state.mutex)
	dialog_state.active = true
	dialog_state.result_ready = false
	dialog_state.generation += 1
	dialog_state.started_ms = i64(sdl.GetTicks()) - i64(age_ms)
	return dialog_state.generation
}

// Start a request without showing anything; returns its generation, or 0 when refused.
dialog_begin_for_test :: proc(kind: Dialog_Kind) -> uintptr {
	if !dialog_begin(kind) do return 0
	return dialog_state.generation
}

// Answer request `generation` with path, as SDL's callback would.
dialog_answer_for_test :: proc(generation: uintptr, path: cstring) {
	list := [2]cstring{path, nil}
	dialog_callback(rawptr(generation), &list[0], 0)
}
