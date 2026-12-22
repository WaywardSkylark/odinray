// SPDX-License-Identifier: GPL-2.0-or-later
// bot_paths.odin's points as Unreal Tournament's navigation points: path nodes, a marker by each
// pickup, and at a jump pad two LiftExits round its JumpSpot, as the stock maps have them. The links
// themselves are in the level (unr_export.odin); each point names its own by their place there.
package unreal

import "core:fmt"
import "src:scene"

UNR_WALK    :: 1    // a reach spec's flags
UNR_JUMP    :: 8
UNR_SPECIAL :: 32

// The points' actors, new ones written and the level's own filled in, for either game (temp allocator).
@(private)
nav_actors :: proc(u: ^Unr, nav: Nav) -> []int {
	w := &u.w
	actors := make([]int, len(nav.points), context.temp_allocator)
	for p, i in nav.points {
		at := scene.Vec3(to_f32(p.at))
		lift := fmt.tprintf("odinray_lift%d", p.index)
		o: ^[dynamic]u8
		switch p.kind {
		case .Start:    actors[i] = u.starts[p.index]
		case .Landing:  actors[i] = u.landings[p.index]
		case .Pad:      actors[i] = u.pads[p.index] if u.game == .UT2004 else 0
		case .Tele_In:  actors[i] = u.tele_in[p.index]
		case .Tele_Out: actors[i] = u.tele_out[p.index]
		case .Path:
			o, actors[i] = unr_actor(u, "PathNode", fmt.tprintf("PathNode%d", p.index), at)
		case .Item:
			o, actors[i] = unr_actor(u, "InventorySpot", fmt.tprintf("InventorySpot%d", p.index), at)
			put_object(w, o, "markedItem", u.items[p.index])
		case .Landed:
		}
		if actors[i] == 0 {   // UT99's two places beside a pad
			o, actors[i] = unr_actor(u, "LiftExit", fmt.tprintf("LiftExit%d", 2 * p.index + (1 if p.kind == .Landed else 0)), at)
			put_name(w, o, "LiftTag", lift)
		}
		if o != nil {
			put_end(w, o)
			append(&u.actors, actors[i])
		}
		if p.kind == .Landing && u.game == .UT99 {
			o = actor_reopen(w, actors[i])
			put_name(w, o, "LiftTag", lift)
			put_bool(w, o, "bAlwaysAccel", true)   // the bot steers for the landing while it's thrown
			put_end(w, o)
		}
		if p.kind == .Item {
			o = actor_reopen(w, u.items[p.index])
			put_object(w, o, "myMarker", actors[i])
			put_end(w, o)
		}
	}
	return actors
}

// Chains navigation points for the game to go through; returns the first (0 for none).
@(private)
nav_chain :: proc(w: ^Package_Writer, actors: []int) -> int {
	for a, i in actors do if i + 1 < len(actors) {
		o := actor_reopen(w, a)
		put_object(w, o, "nextNavigationPoint", actors[i + 1])
		put_end(w, o)
	}
	return actors[0] if len(actors) > 0 else 0
}

// Writes UT99's points; returns each one's actor and the first of their chain (temp allocator).
@(private)
unr_paths :: proc(u: ^Unr, nav: Nav) -> (actors: []int, first: int) {
	w := &u.w
	actors = nav_actors(u, nav)
	out := make([]int, len(actors), context.temp_allocator)
	come := make([]int, len(actors), context.temp_allocator)
	for l, i in nav.links {
		o := actor_reopen(w, actors[l.from])
		prop_head(w, o, "Paths", .Int, 4, index = out[l.from])
		w_i32(o, i)
		put_end(w, o)
		o = actor_reopen(w, actors[l.to])
		prop_head(w, o, "upstreamPaths", .Int, 4, index = come[l.to])
		w_i32(o, i)
		put_end(w, o)
		out[l.from] += 1
		come[l.to] += 1
	}
	return actors, nav_chain(w, actors)
}
