// SPDX-License-Identifier: GPL-2.0-or-later
// --trace-bench: how good the raytracer's picture is after so many seconds, on fixed scenes. The
// error is against a finished picture the program makes itself, with other random numbers, and keeps
// in trace-refs/. The number to compare is the error at the same time.
package main

import "core:encoding/json"
import "core:fmt"
import "core:math"
import "core:mem"
import "core:os"
import "core:slice"
import "core:strconv"
import "core:strings"
import "core:time"
import "src:scene"
import "src:scenefile"
import "src:trace"

BENCH_REFS :: "trace-refs"
BENCH_REF_SECONDS :: 120.0   // for each half of a finished picture
BENCH_REF_PASSES :: 4000     // or this many, if they come sooner
BENCH_TIMES := [?]f64{1, 2, 5, 10, 30}
BENCH_SCENES := [?]string{"red-room", "hall", "lamp", "materials", "model-500k", "shapes-cut", "glass", "terrain"}

// One timed render. Errors are RMSE of the shown colours, in steps of 255; -1 where the run ended sooner.
Bench_Run :: struct {
	build_ms, pass_ms: f64,
	passes:            int,
	camera, shadow, bounce: f64,   // million rays a second
	errors:            [len(BENCH_TIMES)]f64,
	others:            f64,   // cores other programs used meanwhile, -1 when not known
}

Bench_Result :: struct {
	scene:           string,
	reference_passes: int,
	reference_noise: f64,
	median:          Bench_Run,
	runs:            []Bench_Run,
}

@(private = "file")
Reference :: struct {
	passes: int,
	noise:  f64,           // about how far it is itself from the true picture, in steps of 255
	shown:  []scene.Vec3,  // the colours as shown, 0 to 1
}

trace_bench :: proc(names: []string, w, h: int, quality: trace.Quality, runs, seconds: int) -> bool {
	names := names if len(names) > 0 else BENCH_SCENES[:]
	results := make([]Bench_Result, len(names))
	scenes := make([]scene.Scene, len(names))
	refs := make([]Reference, len(names))
	defer {
		for &r in results do delete(r.runs)
		for &r in refs do delete(r.shown)
		for &s in scenes do scene.destroy(&s)
		delete(results); delete(refs); delete(scenes)
	}
	for name, i in names {
		message: string
		defer delete(message)
		ok: bool
		if scenes[i], ok, message = bench_scene(name); !ok {
			fmt.eprintf("odinray: %s: %s\n", name, message)
			return false
		}
		scenes[i].sky.outline = false   // drawn over the picture, not traced
		if refs[i], ok = bench_reference(&scenes[i], name, w, h, quality); !ok {
			fmt.eprintf("odinray: could not keep the finished picture of %s in %s\n", name, BENCH_REFS)
			return false
		}
		results[i] = {scene = name, reference_passes = refs[i].passes, reference_noise = refs[i].noise, runs = make([]Bench_Run, runs)}
	}
	// Scene after scene, then again: a slow spell of the computer doesn't fall on one scene alone.
	for run in 0 ..< runs do for &s, i in scenes {
		fmt.eprintf("run %d of %d: %s\n", run + 1, runs, names[i])
		results[i].runs[run] = bench_run(&s, refs[i].shown, w, h, quality, f64(seconds))
	}
	fmt.printf("%d x %d, %v, middle of %d runs of %d s. Rays in millions a second. Errors: RMSE in steps of 255.\n", w, h, quality, runs, seconds)
	fmt.printf("%-14s %8s %8s %7s %7s %7s", "scene", "build ms", "ms/pass", "camera", "shadow", "bounce")
	for at in BENCH_TIMES do fmt.printf(" %6.0f s", at)
	fmt.printf(" %7s %7s\n", "finished", "others")
	for &r in results {
		r.median = bench_median(r.runs)
		m := r.median
		fmt.printf("%-14s %8.1f %8.1f %7.2f %7.2f %7.2f", r.scene, m.build_ms, m.pass_ms, m.camera, m.shadow, m.bounce)
		for e in m.errors do fmt.printf(" %8s", "-" if e < 0 else fmt.tprintf("%.2f", e))
		fmt.printf(" %8s %7s\n", fmt.tprintf("%.2f", r.reference_noise), "?" if m.others < 0 else fmt.tprintf("%.1f", m.others))
	}
	fmt.println("finished: how far the finished picture itself may be off. others: cores other programs used; not 0 means don't trust the times.")
	text, err := json.marshal(results, allocator = context.temp_allocator)
	if err != nil do return false
	fmt.printf("%s\n", string(text))
	return true
}

// The middle of each figure by itself.
bench_median :: proc(runs: []Bench_Run) -> (out: Bench_Run) {
	middle :: proc(runs: []Bench_Run, offset: uintptr) -> f64 {
		all := make([]f64, len(runs), context.temp_allocator)
		for &r, i in runs do all[i] = (^f64)(uintptr(&r) + offset)^
		slice.sort(all)
		return all[len(all) / 2]
	}
	out.build_ms = middle(runs, offset_of(Bench_Run, build_ms))
	out.pass_ms = middle(runs, offset_of(Bench_Run, pass_ms))
	out.camera = middle(runs, offset_of(Bench_Run, camera))
	out.shadow = middle(runs, offset_of(Bench_Run, shadow))
	out.bounce = middle(runs, offset_of(Bench_Run, bounce))
	out.others = middle(runs, offset_of(Bench_Run, others))
	for &e, i in out.errors do e = middle(runs, offset_of(Bench_Run, errors) + uintptr(i * size_of(f64)))
	passes := make([]int, len(runs), context.temp_allocator)
	for r, i in runs do passes[i] = r.passes
	slice.sort(passes)
	out.passes = passes[len(passes) / 2]
	return
}

// Render for `seconds` as the window does, but without stopping when it looks finished.
@(private = "file")
bench_run :: proc(s: ^scene.Scene, shown: []scene.Vec3, w, h: int, quality: trace.Quality, seconds: f64) -> (out: Bench_Run) {
	r := trace.make_renderer_quality(w, h, quality)
	defer trace.destroy(&r)
	r.max_passes, r.settle = max(int), false
	pixels := make([]u32, w * h)
	defer delete(pixels)
	out.errors = -1
	busy, own := cpu_times()
	rays := trace.ray_counts()
	start := time.tick_now()
	since :: proc(t: time.Tick) -> f64 { return time.duration_seconds(time.tick_since(t)) }
	trace.step(&r, s)
	out.build_ms = since(start) * 1000
	next, first_pass, first_count := 0, 0.0, 0
	last_pass, last_count := 0.0, 0
	for {
		if !trace.step(&r, s) do time.sleep(200 * time.Microsecond)
		now := since(start)
		if n := trace.samples(&r); n != last_count {
			last_pass, last_count = now, n
			if first_count == 0 do first_pass, first_count = now, n
		}
		for next < len(BENCH_TIMES) && now >= BENCH_TIMES[next] && BENCH_TIMES[next] <= seconds {
			trace.resolve(&r, pixels)
			out.errors[next] = bench_error(pixels, shown)
			next += 1
		}
		if now >= seconds do break
	}
	took := since(start)
	out.passes = last_count
	if last_count > first_count do out.pass_ms = (last_pass - first_pass) / f64(last_count - first_count) * 1000
	else do out.pass_ms = took * 1000   // not two passes in the whole run
	traced := trace.ray_counts() - rays
	out.camera, out.shadow, out.bounce = f64(traced[.Camera]) / took / 1e6, f64(traced[.Shadow]) / took / 1e6, f64(traced[.Bounce]) / took / 1e6
	busy_end, own_end := cpu_times()
	out.others = -1 if busy < 0 || busy_end < 0 else max(0, (busy_end - busy) - (own_end - own)) / took
	return
}

// RMSE of the shown colours, in steps of 255.
bench_error :: proc(pixels: []u32, shown: []scene.Vec3) -> f64 {
	sum := 0.0
	for p, i in pixels {
		d := scene.Vec3{f32(p >> 16 & 255), f32(p >> 8 & 255), f32(p & 255)} - shown[i] * 255
		sum += f64(d.x * d.x + d.y * d.y + d.z * d.z)
	}
	return math.sqrt(sum / f64(max(len(pixels) * 3, 1)))
}

// The finished picture: read from trace-refs/, or made now from two halves with random numbers of
// their own. How far the halves are apart says how far the whole may be off.
@(private = "file")
bench_reference :: proc(s: ^scene.Scene, name: string, w, h: int, quality: trace.Quality) -> (ref: Reference, ok: bool) {
	quality := trace.Quality.Normal if quality == .Draft else quality   // Draft is judged against the full size
	safe, _ := strings.replace_all(name, "/", "_", context.temp_allocator)
	safe, _ = strings.replace_all(safe, "\\", "_", context.temp_allocator)
	path := fmt.tprintf("%s/%s-%dx%d-%v.bin", BENCH_REFS, safe, w, h, quality)
	Header :: struct { passes, w, h: int, noise: f64 }
	if data, err := os.read_entire_file(path, context.allocator); err == nil {
		defer delete(data)
		if len(data) == size_of(Header) + w * h * size_of(scene.Vec3) {
			head := (^Header)(raw_data(data))^
			ref = {head.passes, head.noise, make([]scene.Vec3, w * h)}
			mem.copy(raw_data(ref.shown), raw_data(data[size_of(Header):]), w * h * size_of(scene.Vec3))
			return ref, true
		}
	}
	fmt.eprintf("making the finished picture of %s, up to %.0f minutes\n", name, 2 * BENCH_REF_SECONDS / 60)
	halves: [2][]scene.Vec3
	defer for half in halves do delete(half)
	total := 0
	for &half, i in halves {
		r := trace.make_renderer_quality(w, h, quality)
		defer trace.destroy(&r)
		r.max_passes, r.settle, r.seed = BENCH_REF_PASSES, false, u64(1001 + i)
		start := time.tick_now()
		for !trace.done(&r) && (time.duration_seconds(time.tick_since(start)) < BENCH_REF_SECONDS || trace.samples(&r) == 0) {
			if !trace.step(&r, s) do time.sleep(time.Millisecond)
		}
		total += trace.samples(&r)
		half = make([]scene.Vec3, w * h)
		for &c, k in half do c = trace.mean_light(&r, k % w, k / w)
	}
	ref = {passes = total, shown = make([]scene.Vec3, w * h)}
	apart := 0.0
	for &c, k in ref.shown {
		d := (bench_shown(s, halves[0][k]) - bench_shown(s, halves[1][k])) * 255
		apart += f64(d.x * d.x + d.y * d.y + d.z * d.z)
		c = bench_shown(s, (halves[0][k] + halves[1][k]) / 2)
	}
	ref.noise = math.sqrt(apart / f64(w * h * 3)) / 2
	head := Header{ref.passes, w, h, ref.noise}
	data := make([]u8, size_of(Header) + len(ref.shown) * size_of(scene.Vec3))
	defer delete(data)
	mem.copy(raw_data(data), &head, size_of(Header))
	mem.copy(raw_data(data[size_of(Header):]), raw_data(ref.shown), len(ref.shown) * size_of(scene.Vec3))
	_ = os.make_directory_all(BENCH_REFS)
	if os.write_entire_file(path, data) != nil {
		delete(ref.shown)
		return {}, false
	}
	return ref, true
}

// A light sum as the eye is shown it, 0 to 1 and not rounded.
@(private = "file")
bench_shown :: proc(s: ^scene.Scene, c: scene.Vec3) -> (out: scene.Vec3) {
	c := scene.exposure_color(c, s.sky.exposure)
	for v, i in c {
		v := clamp(v, 0, 1)
		out[i] = v * 12.92 if v <= 0.0031308 else 1.055 * math.pow(v, 1.0 / 2.4) - 0.055
	}
	return
}

// Seconds of processor time since the start: the whole computer's, and this program's. -1 when the
// system doesn't say (only Linux does).
@(private = "file")
cpu_times :: proc() -> (all, own: f64) {
	TICKS :: 100.0   // a second, in /proc
	read :: proc(path: string) -> string {   // a /proc file says it is 0 bytes long
		f, err := os.open(path)
		if err != nil do return ""
		defer os.close(f)
		buf := make([]u8, 1024, context.temp_allocator)
		n, _ := os.read(f, buf)
		return string(buf[:max(n, 0)])
	}
	number :: proc(s: string) -> f64 { return strconv.parse_f64(s) or_else 0 }
	stat, mine := strings.fields(read("/proc/stat"), context.temp_allocator), read("/proc/self/stat")
	if len(stat) < 9 || mine == "" do return -1, -1
	all = number(stat[1]) + number(stat[2]) + number(stat[3]) + number(stat[6]) + number(stat[7]) + number(stat[8])   // not the idle and waiting ones
	fields := strings.fields(mine[strings.last_index_byte(mine, ')') + 1:], context.temp_allocator)   // the name may hold spaces
	if len(fields) < 13 do return -1, -1
	return all / TICKS, (number(fields[11]) + number(fields[12])) / TICKS
}

// A fixed scene by name, or a scene file. The caller deletes the message.
bench_scene :: proc(name: string) -> (s: scene.Scene, ok: bool, message: string) {
	switch name {
	case "red-room", "hall", "lamp", "materials", "terrain":
		path := fmt.tprintf("examples/%s.odinray", "hills" if name == "terrain" else name)
		if !os.exists(path) do return {}, false, strings.clone("its scene is in odinray's examples folder: run this from odinray's own folder")
		ok, message = scenefile.load(path, &s)
		return
	case "model-500k", "shapes-cut", "glass":
	case:
		ok, message = scenefile.load(name, &s)
		return
	}
	s = scene.default_scene()   // the ground, one ball and the sun
	red := scene.Material_ID(1)
	blue := scene.add_material(&s, {color = {0.24, 0.45, 0.82}, roughness = 0.7})
	switch name {
	case "model-500k":
		bumpy: scene.Mesh
		AROUND :: 500
		UP :: 500
		append(&bumpy.groups, strings.clone("bumpy"))
		for y in 0 ..= UP do for x in 0 ..< AROUND {
			a, b := f32(x) / AROUND * math.TAU, (f32(y) + 0.5) / (UP + 1) * math.PI
			radius := 1 + 0.04 * math.sin(a * 12) * math.sin(b * 14) + 0.01 * math.sin(a * 60) * math.sin(b * 50)
			append(&bumpy.positions, scene.Vec3{math.cos(a) * math.sin(b), math.cos(b), math.sin(a) * math.sin(b)} * radius)
		}
		for y in 0 ..< UP do for x in 0 ..< AROUND {
			p, q := u32(y * AROUND + x), u32(y * AROUND + (x + 1) % AROUND)
			scene.mesh_add_face(&bumpy, {p, q, q + AROUND}, smooth = true)
			scene.mesh_add_face(&bumpy, {p, q + AROUND, p + AROUND}, smooth = true)
		}
		s.nodes[1].kind = scene.Shape(scene.Mesh_Ref{mesh = scene.add_mesh(&s, bumpy)})
	case "shapes-cut":
		s.nodes[1].hidden = true
		for i in 0 ..< 99 {
			at := scene.Vec3{f32(i % 10) * 1.2 - 5.4, 0.45, f32(i / 10) * 1.2 - 5.4}
			kind: scene.Shape
			switch i % 3 {
			case 0: kind = scene.Sphere{radius = 0.45}
			case 1: kind = scene.Box{size = {0.8, 0.9, 0.8}}
			case 2: kind = scene.Cylinder{radius = 0.4, height = 0.9}
			}
			scene.add_node(&s, "Shape", kind, at, red if i % 2 == 0 else blue)
		}
		cut := scene.add_node(&s, "Cut", scene.CSG_Op.Difference, {5.4, 0.45, 5.4}, red)
		block := scene.add_node(&s, "Block", scene.Shape(scene.Box{size = {0.9, 0.9, 0.9}}), {}, red)
		hole := scene.add_node(&s, "Hole", scene.Shape(scene.Sphere{radius = 0.55}), {}, blue)
		for &n in s.nodes do if n.id == block || n.id == hole do n.parent = cut
		s.camera.distance, s.camera.pitch = 13, 0.5
	case "glass":
		s.materials[0].pattern = {kind = .Checker, scale = 1, color_b = {0.1, 0.12, 0.15}}
		clear := scene.add_material(&s, {color = {0.97, 0.99, 1}, ior = 1.5, transmission = 1})
		green := scene.add_material(&s, {color = {0.7, 0.95, 0.75}, ior = 1.5, transmission = 1})
		s.nodes[1].material = clear
		scene.add_node(&s, "Block", scene.Shape(scene.Box{size = {1.2, 1.6, 1.2}}), {2.2, 0.8, 0.4}, green)
		scene.add_node(&s, "Rod", scene.Shape(scene.Cylinder{radius = 0.4, height = 2}), {-1.9, 1, 0.6}, clear)
		scene.add_node(&s, "Behind", scene.Shape(scene.Sphere{radius = 0.8}), {-0.4, 0.8, -2.6}, red)
		scene.add_node(&s, "Far", scene.Shape(scene.Box{size = {1, 1.4, 1}}), {1.6, 0.7, -2.4}, blue)
	}
	scene.touch(&s)
	return s, true, ""
}
