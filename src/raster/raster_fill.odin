// SPDX-License-Identifier: GPL-2.0-or-later
// Filling the world triangles, shared over the processor's cores: first each triangle's rows on
// screen are found, and those that touch no pixel dropped; then strips of the picture are filled,
// each strip in the triangles' own order, so the picture is the same however many cores there are.
package raster

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:sync"
import "core:thread"
import "src:maths"
import "src:scene"

@(private)
Pass :: enum u8 { Solid, Glass, Ghost }

// A triangle on screen: its rows y0 to y1.
@(private)
Span :: struct { tri: i32, y0, y1: i16, pass: Pass }

@(private)
WORKERS_MAX :: 16
@(private = "file")
SPAN_CHUNK :: 4096
@(private = "file")
STRIP :: 12   // rows

@(private = "file")
Shared_Work :: struct { next, count: int, data: rawptr, work: proc(data: rawptr, i: int) }

@(private = "file")
shared_worker :: proc(data: rawptr) {
	w := cast(^Shared_Work)data
	for {
		i := sync.atomic_add(&w.next, 1)
		if i >= w.count do return
		w.work(w.data, i)
	}
}

// work(data, i) for every i below count, on all cores (this thread too) unless alone.
@(private)
parallel :: proc(count: int, data: rawptr, work: proc(data: rawptr, i: int), alone := false) {
	w := Shared_Work{count = count, data = data, work = work}
	threads: [WORKERS_MAX]^thread.Thread
	n := 0 if alone else clamp(min(os.get_processor_core_count(), count) - 1, 0, WORKERS_MAX)
	for i in 0 ..< n do threads[i] = thread.create_and_start_with_data(&w, shared_worker)
	shared_worker(&w)
	for i in 0 ..< n do if threads[i] != nil do thread.destroy(threads[i])   // waits for it
}

@(private = "file")
Fill_Job :: struct {
	t:        ^Target,
	s:        ^scene.Scene,
	vp, view: maths.Mat4,
	frame:    Camera_Frame,
	count:    int,
	pass:     Pass,
}

// Fill the first count triangles: the solid ones, then glass over them, then ghosts.
@(private)
fill_triangles :: proc(t: ^Target, s: ^scene.Scene, vp, view: maths.Mat4, count: int) {
	if len(t.spans) < count {
		delete(t.spans)
		t.spans = make([]Span, len(t.tris))
	}
	job := Fill_Job{t = t, s = s, vp = vp, view = view, frame = camera_frame(s.camera, f32(t.w) / f32(t.h)), count = count}
	parallel((count + SPAN_CHUNK - 1) / SPAN_CHUNK, &job, find_spans, count < SPAN_CHUNK)
	n := 0
	has: [Pass]bool
	for sp in t.spans[:count] {
		if sp.y1 < sp.y0 do continue
		t.spans[n] = sp
		has[sp.pass] = true
		n += 1
	}
	job.count = n
	t.triangles_drawn, t.points_drawn = n, n * 3
	strips := (t.h + STRIP - 1) / STRIP
	small := t.h < 128
	for pass in Pass {
		if !has[pass] do continue
		if pass == .Glass {
			copy(t.behind, t.color)
			copy(t.behind_depth, t.depth)
		}
		job.pass = pass
		parallel(strips, &job, fill_strip, small)
	}
}

@(private = "file")
find_spans :: proc(data: rawptr, i: int) {
	j := cast(^Fill_Job)data
	eye := scene.camera_eye(j.s.camera)
	for k in i * SPAN_CHUNK ..< min((i + 1) * SPAN_CHUNK, j.count) do j.t.spans[k] = triangle_span(j, k, eye)
}

// The rows a triangle may fill; y1 < y0 when it fills none. Never too few: what is only nearly
// off the screen or between two pixels is left for draw_triangle to find out.
@(private = "file")
triangle_span :: proc(j: ^Fill_Job, k: int, eye: maths.Vec3) -> Span #no_bounds_check {
	t, tri := j.t, &j.t.tris[k]
	none := Span{i32(k), 0, -1, .Solid}
	pass := Pass.Ghost if tri.ghost else .Glass if tri.transmissive else .Solid
	if pass != .Ghost && !tri.two_sided && maths.dot(tri.normal, eye - tri.a) <= 0 do return none
	if csg_skips_fill(t, tri.node) do return none
	w, h := f32(t.w), f32(t.h)
	lo, hi := [2]f32{max(f32), max(f32)}, [2]f32{min(f32), min(f32)}
	near, behind := false, 0
	for p in ([3]maths.Vec3{tri.a, tri.b, tri.c}) {
		clip := linalg.matrix_mul_vector(j.vp, [4]f32{p.x, p.y, p.z, 1})
		if clip.w < scene.NEAR * 0.5 do behind += 1
		if clip.w < scene.NEAR * 2 {
			near = true
			continue
		}
		at := [2]f32{(clip.x / clip.w * 0.5 + 0.5) * w, (0.5 - clip.y / clip.w * 0.5) * h}
		lo = {min(lo.x, at.x), min(lo.y, at.y)}
		hi = {max(hi.x, at.x), max(hi.y, at.y)}
	}
	if behind == 3 do return none
	if near do return {i32(k), 0, i16(t.h - 1), pass}   // cut by the near plane: it could be anywhere
	SLACK :: 0.02
	if hi.x < -1 || lo.x > w + 1 || hi.y < -1 || lo.y > h + 1 do return none
	// a pixel is filled when its middle is inside: none is between lo and hi
	if math.ceil(lo.x - 0.5 - SLACK) > math.floor(hi.x - 0.5 + SLACK) do return none
	if math.ceil(lo.y - 0.5 - SLACK) > math.floor(hi.y - 0.5 + SLACK) do return none
	return {i32(k), i16(clamp(math.floor(lo.y), 0, h - 1)), i16(clamp(math.ceil(hi.y), 0, h - 1)), pass}
}

@(private = "file")
fill_strip :: proc(data: rawptr, i: int) {
	j := cast(^Fill_Job)data
	y0 := i * STRIP
	y1 := min(y0 + STRIP, j.t.h) - 1
	for sp in j.t.spans[:j.count] {
		if sp.pass != j.pass || int(sp.y1) < y0 || int(sp.y0) > y1 do continue
		draw_triangle(j.t, j.vp, j.t.tris[sp.tri], j.s, j.view, j.t.point_lights, j.frame, {y0, y1})
	}
}
