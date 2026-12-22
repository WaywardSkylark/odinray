// SPDX-License-Identifier: GPL-2.0-or-later
// Whether the scene has changed since it was last saved. Every change to what the file holds is an
// undo step, so the history tells: its position, and a count of new steps (an undo then a new
// edit lands on the same position with different contents). Turning the camera or playing an
// animation is not a step, so it does not ask to be saved.
package unsaved

import "src:scene"

Mark :: struct {
	serial:     u64,
	history_at: int,
}

mark_clean :: proc(s: ^scene.Scene, h: ^scene.History, m: ^Mark) {
	m.serial, m.history_at = h.serial, h.at
}

is_dirty :: proc(s: ^scene.Scene, h: ^scene.History, m: ^Mark) -> bool {
	return h.serial != m.serial || h.at != m.history_at
}

// Nothing is saved yet: a scene brought back from an autosave.
mark_unsaved :: proc(m: ^Mark) { m.history_at = -1 }

mark_destroy :: proc(m: ^Mark) { m^ = {} }
