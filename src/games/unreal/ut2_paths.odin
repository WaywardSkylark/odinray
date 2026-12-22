// SPDX-License-Identifier: GPL-2.0-or-later
// bot_paths.odin's points and links in UT2004's form: a ReachSpec object for each link, and each point
// with a list of those that start there.
package unreal

import "core:fmt"

UT2_FORCED :: 256   // a reach spec's flag for a pad's throw; the others are UT99's

// Writes the points and links; returns the first point of the chain (0 for none).
@(private)
ut2_paths :: proc(u: ^Unr, nav: Nav) -> int {
	w := &u.w
	actors := nav_actors(u, nav)
	lists := make([][dynamic]int, len(actors), context.temp_allocator)
	for &l in lists do l = make([dynamic]int, 0, NAV_LINKS, context.temp_allocator)
	class := pw_class(w, "Engine", "ReachSpec") if len(nav.links) > 0 else 0
	for l, i in nav.links {
		spec := pw_export(w, class, fmt.tprintf("ReachSpec%d", i), RF_LOAD_ALL | RF_PUBLIC)
		thrown := nav.points[l.from].kind == .Pad
		o := pw_data(w, spec)
		put_int(w, o, "Distance", l.distance)
		put_object(w, o, "Start", actors[l.from])
		put_object(w, o, "End", actors[l.to])
		put_int(w, o, "CollisionRadius", l.radius)
		put_int(w, o, "CollisionHeight", l.height)
		put_int(w, o, "reachFlags", UT2_FORCED if thrown else UNR_SPECIAL if l.special else UNR_WALK | UNR_JUMP if l.jump else UNR_WALK)
		if thrown do put_bool(w, o, "bForced", true)
		put_end(w, o)
		append(&lists[l.from], spec)
	}
	chain := make([dynamic]int, 0, len(actors) + 16, context.temp_allocator)
	in_chain := make(map[int]bool, len(actors), context.temp_allocator)
	for a, i in actors {
		append(&chain, a)
		in_chain[a] = true
		if len(lists[i]) == 0 do continue
		size := index_size(len(lists[i]))
		for s in lists[i] do size += index_size(s)
		o := actor_reopen(w, a)
		prop_head(w, o, "PathList", .Array, size)
		w_index(o, len(lists[i]))
		for s in lists[i] do w_index(o, s)
		put_end(w, o)
	}
	// The game finds starts and teleporters by the chain, so those bots can't reach are in it too.
	for list in ([][]int{u.starts[:], u.pads[:], u.landings[:], u.tele_in[:], u.tele_out[:]}) do for a in list do if !in_chain[a] do append(&chain, a)
	return nav_chain(w, chain[:])
}
