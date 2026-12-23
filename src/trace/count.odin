// SPDX-License-Identifier: GPL-2.0-or-later
// How many rays were traced, by kind, for --trace-bench. Each worker counts for itself and adds its
// count to the total once a tile, so counting costs next to nothing.
package trace

import "core:sync"

Ray_Kind :: enum { Camera, Shadow, Bounce }
Ray_Counts :: [Ray_Kind]u64

@(private, thread_local) thread_rays: Ray_Counts
@(private) all_rays: Ray_Counts   // atomic

@(private)
count_ray :: #force_inline proc "contextless" (kind: Ray_Kind) { thread_rays[kind] += 1 }

@(private)
count_flush :: proc() {
	for &n, kind in thread_rays {
		sync.atomic_add(&all_rays[kind], n)
		n = 0
	}
}

// Since the program started, by every renderer in it.
ray_counts :: proc() -> (counts: Ray_Counts) {
	for &n, kind in counts do n = sync.atomic_load(&all_rays[kind])
	return
}
