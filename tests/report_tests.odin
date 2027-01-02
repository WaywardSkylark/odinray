// SPDX-License-Identifier: GPL-2.0-or-later
// What --do says by itself, and the warnings for pieces that hang loose or run into each other.
package tests

import "core:strings"
import "core:testing"
import app "src:."
import "src:scene"

@(private = "file")
said :: proc(t: ^testing.T, text: string, as_json := false, allowance := 0) -> string {
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	sc := app.Script{s = &s, h = &h, w = 640, h_px = 360, json = as_json, allowance = allowance}
	defer app.script_destroy(&sc)
	message, ok := app.script_run(&sc, "script", text)
	testing.expect(t, ok, message)
	testing.expect(t, sc.faults == 0, "none of it keeps a model from being written")
	return strings.clone(strings.to_string(sc.out), context.temp_allocator)
}

@(private = "file")
says :: proc(t: ^testing.T, text, want: string, loc := #caller_location) {
	got := said(t, text)
	testing.expectf(t, got == want, "got\n%s\nnot\n%s", got, want, loc = loc)
}

@(test)
a_script_says_one_line_for_each_thing :: proc(t: ^testing.T) {
	says(t, "new\nadd box Crate 2 1 0.5 at 0 0.5 0\nlook Crate 0.6 0.4 0.2\n", "Crate: 2 x 1 x 0.5, 12 triangles, closed, volume 1\n")
	says(t, "new\nadd box A 1 1 1\nadd box B 1 1 1 at 0.5 0 0\nmove A 0 0.1 0\n",
		"A: 1 x 1 x 1, 12 triangles, closed, volume 1\nB: 1 x 1 x 1, 12 triangles, closed, volume 1\nA: 1 x 1 x 1, 12 triangles, closed, volume 1\n")
	got := said(t, "new\nadd box Cup 1 1 1\npick Cup faces facing 0 1 0 10\ndelete\n")
	testing.expect(t, strings.has_prefix(got, "Cup: 1 x 1 x 1, 10 triangles, open\n"), got)
	testing.expect(t, said(t, "new\nadd box A 1 1 1\nlist\n", as_json = true)[:1] == "{", "a program reading the JSON meets nothing else")
}

@(private = "file")
faults_of :: proc(boxes: [][2]scene.Vec3, steps := scene.PIECES_STEPS) -> (faults: [dynamic]scene.Piece_Fault, gave_up: bool) {
	pieces := make([dynamic]scene.Piece, context.temp_allocator)
	for b, i in boxes {
		m, _ := scene.mesh_from_shape(scene.Shape(scene.Box{size = b[1]}))
		defer scene.mesh_destroy(&m)
		x := scene.Mat4(1)
		x[3].xyz = b[0]
		scene.mesh_pieces(&pieces, &m, x, i)
	}
	return scene.pieces_compare(pieces[:], steps)
}

@(test)
pieces_that_touch_hang_or_collide_are_told_apart :: proc(t: ^testing.T) {
	near :: proc(a, b: f32) -> bool { return abs(a - b) < 2e-4 }
	F :: scene.Piece_Fault
	one :: proc(t: ^testing.T, boxes: [][2]scene.Vec3, loc := #caller_location) -> F {
		f, _ := faults_of(boxes)
		if !testing.expectf(t, len(f) == 1, "one fault, got %v", f[:], loc = loc) do return {}
		return f[0]
	}
	none :: proc(t: ^testing.T, boxes: [][2]scene.Vec3, loc := #caller_location) {
		f, _ := faults_of(boxes)
		testing.expectf(t, len(f) == 0, "no fault, got %v", f[:], loc = loc)
	}
	none(t, {{{}, 1}, {{1, 0, 0}, 1}})                       // face on face
	none(t, {{{}, 1}, {{1, 1, 0}, 1}})                       // edge on edge
	none(t, {{{}, 1}, {{0, 0.75, 0}, {0.2, 0.5, 0.2}}})      // a post on a plate
	f := one(t, {{{}, 1}, {{1.01, 0, 0}, 1}})
	testing.expectf(t, !f.into && near(f.size, 0.01), "a gap of 0.01: %v", f)
	f = one(t, {{{}, 1}, {{40, 0, 0}, 1}})
	testing.expectf(t, !f.into && f.b == -1, "far from everything: %v", f)
	f = one(t, {{{}, {4, 1, 4}}, {{0, 0.9, 0}, {0.5, 1, 0.5}}})
	testing.expectf(t, f.into && f.a == 1 && f.b == 0 && near(f.size, 0.1), "a post 0.1 in the plate: %v", f)
	f = one(t, {{{}, {4, 0.2, 4}}, {{}, {0.5, 3, 0.5}}})
	testing.expectf(t, f.into && near(f.size, 0.1), "right through a plate of 0.2: %v", f)
	f = one(t, {{{}, 2}, {{}, 1}})
	testing.expectf(t, f.into && f.a == 1 && near(f.size, 0.5), "one inside the other: %v", f)
	f = one(t, {{{}, 1}, {{}, 1}})                          // one twice
	testing.expectf(t, f.into && near(f.size, 0.5), "twice: %v", f)
	f = one(t, {{{}, {4, 1, 1}}, {{}, {1, 4, 1}}})           // a cross of bars: no corner of one is in the other
	testing.expectf(t, f.into && near(f.size, 0.5), "a cross: %v", f)
	// Four legs in one plate are four pieces of four things here, and each is named.
	g, _ := faults_of({{{}, {4, 1, 4}}, {{1, 0.9, 1}, {0.5, 1, 0.5}}, {{-1, 0.8, 1}, {0.5, 1, 0.5}}})
	testing.expectf(t, len(g) == 2, "two posts: %v", g[:])
}

@(test)
loose_and_colliding_pieces_are_said_once :: proc(t: ^testing.T) {
	TABLE :: "new\nadd box Top 2 0.1 1 at 0 1 0\nadd box Leg 0.1 0.97 0.1 at -0.8 0.485 0\nadd box Leg2 0.1 0.9 0.1 at 0.8 0.45 0\njoin Leg Leg2\n"
	// Things that stand by themselves may stand in each other.
	testing.expect(t, !strings.contains(said(t, TABLE), "harmless") || strings.contains(said(t, TABLE), "of Leg"), "the top and the legs are two things")
	got := said(t, TABLE + "join Top Leg\nlook Top 0.5 0.3 0.2\n")
	testing.expectf(t, strings.count(got, "run into each other") == 1 && strings.contains(got, "1 pair of pieces of Top that run into each other (box 2 and box), 0.02 deep (harmless)"), "%s", got)
	testing.expectf(t, strings.count(got, "1 loose piece of Top, 0.05 from the rest (harmless)") == 1, "%s", got)
	checked := said(t, TABLE + "join Top Leg\ncheck Top\n")
	testing.expectf(t, strings.index(checked, "Top: 2 x") < strings.index(checked, "Top: 36 triangles:") && strings.count(checked, "loose piece") == 1, "%s", checked)
	testing.expectf(t, strings.contains(checked, "run into each other") && strings.contains(checked, "loose piece"), "%s", checked)
}

@(test)
very_many_pieces_are_given_up_on :: proc(t: ^testing.T) {
	boxes := make([][2]scene.Vec3, 300, context.temp_allocator)
	for &b, i in boxes do b = {{f32(i % 20) * 0.1, f32(i / 20) * 0.1, 0}, 1}
	_, gave_up := faults_of(boxes, 100_000)
	testing.expect(t, gave_up, "three hundred boxes in one heap are too many for so few steps")
	_, gave_up = faults_of(boxes[:20], 100_000)
	testing.expect(t, !gave_up, "twenty are not")
}

@(test)
a_script_has_one_allowance_for_its_lines :: proc(t: ^testing.T) {
	// Each box takes 1200 of it, and comparing nothing takes nothing.
	BOXES :: "new\nadd box A 1 1 1\nadd box B 1 1 1\nadd box C 1 1 1\nadd box D 1 1 1\n"
	FULL, SHORT :: ": 1 x 1 x 1, 12 triangles, closed, volume 1\n", ": 1 x 1 x 1, 12 triangles\n"
	got := said(t, BOXES, allowance = 3000)
	testing.expectf(t, strings.contains(got, "A" + FULL) && strings.contains(got, "B" + FULL) && strings.contains(got, "C" + SHORT) && strings.contains(got, "D" + SHORT), "%s", got)
	testing.expectf(t, strings.count(got, "That is as much") == 1, "it says so once: %s", got)
	testing.expect(t, got == said(t, BOXES, allowance = 3000), "and the same each time")
	testing.expect(t, !strings.contains(said(t, BOXES), "That is as much"), "the usual is enough for four boxes")
	// The two legs of a table hang loose: a check that is asked for sees it when the lines can't.
	LOOSE :: "new\nadd box T 1 0.1 1 at 0 1 0\nadd box L 0.1 0.5 0.1\njoin T L\n"
	testing.expect(t, !strings.contains(said(t, LOOSE, allowance = 1000), "loose piece"), "nothing left to look with")
	testing.expect(t, strings.contains(said(t, LOOSE + "check T\n", allowance = 1000), "1 loose piece of T"), "check has its own")
}
