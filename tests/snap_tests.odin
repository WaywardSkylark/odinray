// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:snapping"

@(test)
snap_steps_round_a_tenth_of_the_shape_to_tidy_numbers :: proc(t: ^testing.T) {
	vals := [4]f32{1, 2, 10, 0.5}
	want := [4]f32{0.1, 0.25, 1, 0.05}
	for v, i in vals {
		got := snapping.snap_step(v)
		testing.expectf(t, abs(got - want[i]) < 1e-6, "size %v step %v, want %v", v, got, want[i])
	}
}

@(test)
snap_move_respects_axis_locks_and_rounds_each_axis :: proc(t: ^testing.T) {
	free := snapping.snap_move({0.31, -0.12, 0.4}, 0.25, 0)
	testing.expectf(t, abs(free.x - 0.25) < 1e-6 && abs(free.y - 0) < 1e-6 && abs(free.z - 0.5) < 1e-6,
		"free move snaps every axis, got %v", free)
	x := snapping.snap_move({0.31, 0.4, 0.4}, 0.25, 1)
	testing.expectf(t, x.x == 0.25 && x.y == 0 && x.z == 0, "X lock keeps only snapped X, got %v", x)
	z := snapping.snap_move({0.31, 0.4, 0.4}, 0.25, 3)
	testing.expectf(t, z.x == 0 && z.y == 0 && z.z == 0.5, "Z lock keeps only snapped Z, got %v", z)
}

@(test)
snap_move_status_wording_matches_the_status_line :: proc(t: ^testing.T) {
	buf: [64]u8
	got := snapping.format_move(buf[:], {0.25, 0, -0.5})
	testing.expectf(t, got == "moved 0.25, 0, -0.5", "move status text %q", got)
}
