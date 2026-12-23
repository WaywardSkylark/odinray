// SPDX-License-Identifier: GPL-2.0-or-later
// --trace-bench's arithmetic, its own scenes and the ray counts; not its times.
package tests

import "core:testing"
import "core:time"
import app "src:."
import "src:scene"
import "src:trace"

@(test)
trace_bench_figures :: proc(t: ^testing.T) {
	// One channel of one pixel in two is 30 steps off.
	shown := []scene.Vec3{{1, 0, 0}, {0, 1, 0}}
	testing.expect(t, app.bench_error({0x00FF0000, 0x0000FF00}, shown) == 0, "the same picture")
	got := app.bench_error({0x00FF001E, 0x0000FF00}, shown)
	testing.expectf(t, abs(got - 12.247) < 0.001, "30 off in one of six numbers: %v", got)
	runs := []app.Bench_Run{{pass_ms = 9, passes = 3, errors = {3, 0, 0, 0, -1}}, {pass_ms = 2, passes = 9, errors = {1, 0, 0, 0, -1}}, {pass_ms = 5, passes = 5, errors = {2, 0, 0, 0, -1}}}
	m := app.bench_median(runs)
	testing.expectf(t, m.pass_ms == 5 && m.passes == 5 && m.errors[0] == 2 && m.errors[4] == -1, "the middle of each: %v", m)
}

@(test)
trace_bench_scenes_and_rays :: proc(t: ^testing.T) {
	for name in ([]string{"model-500k", "shapes-cut", "glass"}) {
		s, ok, message := app.bench_scene(name)
		defer scene.destroy(&s)
		defer delete(message)
		testing.expectf(t, ok, "%s: %s", name, message)
		if name == "model-500k" do testing.expectf(t, len(s.meshes) == 1 && len(s.meshes[0].faces) == 500_000, "half a million triangles")
		if name != "glass" do continue
		W, H, PASSES :: 32, 18, 2
		before := trace.ray_counts()
		r := trace.make_renderer(W, H, false, max_passes = PASSES, settle = false)
		defer trace.destroy(&r)
		for !trace.done(&r) do if !trace.step(&r, &s) do time.sleep(time.Millisecond)
		rays := trace.ray_counts() - before
		// Other tests may trace meanwhile, so at least these.
		testing.expectf(t, rays[.Camera] >= W * H * PASSES && rays[.Shadow] > 0 && rays[.Bounce] > 0, "every kind is counted: %v", rays)
	}
	_, ok, message := app.bench_scene("no-such-scene.odinray")
	defer delete(message)
	testing.expect(t, !ok, "a scene that isn't there is refused")
}
