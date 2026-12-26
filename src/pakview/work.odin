// SPDX-License-Identifier: GPL-2.0-or-later
// Checks and previews on threads of their own, so that whoever shows the views never waits for them.
package pakview

import "base:runtime"
import "core:os"
import "core:thread"

// The state's allocator has to be one for many threads, as the default is.
Work :: struct {
	wake:      proc "contextless" (),   // called on another thread when something is done: then call work again
	// Not for callers.
	check:     ^Check,
	checker:   ^thread.Thread,
	next:      ^Preview,
	previewer: ^thread.Thread,
}

// Takes over what the threads have finished, then gives them the next. To be called before each frame.
work :: proc(w: ^Work, v: ^View) {
	s := v.s
	if w.checker != nil && thread.is_done(w.checker) do end_check(w, v)
	if w.previewer != nil && thread.is_done(w.previewer) do end_preview(w, v)
	if v.save_waits {
		if !working(w) do answer(v, .Save, nil)
		return
	}
	if w.checker == nil {
		if w.check = check_begin(s); w.check != nil {
			w.checker = thread.create_and_start_with_poly_data2(w.check, w.wake, proc(c: ^Check, wake: proc "contextless" ()) {
				check_run(c)
				if wake != nil do wake()
			})
			v.again = true
			if w.checker == nil {
				check_run(w.check)
				end_check(w, v)
			}
		}
	}
	if w.previewer == nil && v.preview_box.x > 0 {
		if w.next = preview_begin(s, s.chosen, v.preview_box.x, v.preview_box.y, v.preview); w.next != nil {
			w.previewer = thread.create_and_start_with_poly_data2(w.next, w.wake, proc(p: ^Preview, wake: proc "contextless" ()) {
				preview_run(p)
				if wake != nil do wake()
			})
			if w.previewer == nil {
				preview_run(w.next)
				end_preview(w, v)
			}
		}
	}
}

working :: proc(w: ^Work) -> bool { return w.checker != nil || w.previewer != nil }

// Whether work_stop would return at once.
work_over :: proc(w: ^Work) -> bool {
	return (w.checker == nil || thread.is_done(w.checker)) && (w.previewer == nil || thread.is_done(w.previewer))
}

// Waits for what is at work, which can take seconds. After it the view and the state can be destroyed.
work_stop :: proc(w: ^Work, v: ^View) {
	if w.checker != nil {
		thread.join(w.checker)
		end_check(w, v)
	}
	if w.previewer != nil {
		thread.join(w.previewer)
		end_preview(w, v)
	}
}

// Someone else is about to write this package: closes the file until take_back. Waits for what is at work. Refused when
// the package has changes that are not saved. "" also when it is not open.
let_go :: proc(w: ^Work, v: ^View, path: string) -> string {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	s := v.s
	context.allocator = s.allocator
	full, _ := os.get_absolute_path(path, context.temp_allocator)
	p := find_pack(s, full)
	if p == nil || p.away do return ""
	for c in changes(s, context.temp_allocator) do if c.pack == p do return say(s, "%s has changes in the Pakdin window that are not saved", p.label)
	work_stop(w, v)
	#reverse for step, i in s.steps do if step.pack == p do ordered_remove(&s.steps, i)
	unload(p)
	p.away, p.was_locked, p.locked = true, p.locked, "it is being written"
	drop_result(s)
	refresh(s)
	v.again = true
	return ""
}

// Reads the packages that were let go again, as they are now.
take_back :: proc(v: ^View) -> (why: string) {
	runtime.DEFAULT_TEMP_ALLOCATOR_TEMP_GUARD()
	s := v.s
	context.allocator = s.allocator
	some := false
	for p in s.packs do if p.away {
		some = true
		p.away, p.locked = false, p.was_locked
		if bad := load(p); bad != "" {
			p.locked = "it can't be read any more"
			why = say(s, "%s can't be opened: %s", p.label, bad)
		}
	}
	if !some do return
	// The same place can hold another file now.
	preview_free(v.preview)
	v.preview = nil
	refresh(s)
	v.again = true
	return
}

@(private)
end_check :: proc(w: ^Work, v: ^View) {
	if w.checker != nil do thread.destroy(w.checker)
	check_end(v.s, w.check)
	w.check, w.checker, v.again = nil, nil, true
}

@(private)
end_preview :: proc(w: ^Work, v: ^View) {
	if w.previewer != nil do thread.destroy(w.previewer)
	preview_end(v.s, w.next)
	preview_free(v.preview)
	v.preview, w.next, w.previewer, v.again = w.next, nil, nil, true
	v.play = false
}
