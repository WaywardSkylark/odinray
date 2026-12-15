// SPDX-License-Identifier: GPL-2.0-or-later
// Reference pictures: an example scene must keep drawing the way it did. When a picture changes
// on purpose, look at the new one and replace the file in tests/ref:
//   ./odinray examples/shapes.odinray --shot tests/ref/shapes-viewport.png --size 320x180
package tests

import "core:image/png"
import "core:testing"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:trace"
import "core:time"

// How many pixels differ from the reference by more than `slack` in any channel.
@(private = "file")
pixels_off :: proc(t: ^testing.T, got: []u32, w, h: int, path: string, slack: int) -> int {
	img, err := png.load_from_file(path)
	if !testing.expectf(t, err == nil, "cannot read %s: %v", path, err) do return w * h
	defer png.destroy(img)
	want := img.pixels[:]
	if !testing.expect(t, img.width == w && img.height == h && img.channels == 3, "the reference has another size") do return w * h
	off := 0
	for p, i in got {
		r, g, b := int(p >> 16 & 255), int(p >> 8 & 255), int(p & 255)
		if abs(r - int(want[i * 3])) > slack || abs(g - int(want[i * 3 + 1])) > slack || abs(b - int(want[i * 3 + 2])) > slack do off += 1
	}
	return off
}

@(test)
the_viewport_still_draws_the_shapes_example_the_same :: proc(t: ^testing.T) {
	s: scene.Scene
	ok, message := scenefile.load("examples/shapes.odinray", &s)
	defer delete(message)
	if !testing.expect(t, ok, message) do return
	defer scene.destroy(&s)
	W :: 320
	H :: 180
	view := raster.target_make(W, H)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	off := pixels_off(t, view.color, W, H, "tests/ref/shapes-viewport.png", 2)
	testing.expectf(t, off <= W * H / 500, "%d pixels differ from tests/ref/shapes-viewport.png", off)
}

@(test)
the_raytracer_still_renders_the_shapes_example_the_same :: proc(t: ^testing.T) {
	// Regenerate with: ./odinray examples/shapes.odinray --shot tests/ref/shapes-traced.png --trace --size 160x90
	s: scene.Scene
	ok, message := scenefile.load("examples/shapes.odinray", &s)
	defer delete(message)
	if !testing.expect(t, ok, message) do return
	defer scene.destroy(&s)
	W :: 160
	H :: 90
	r := trace.make_renderer(W, H)
	defer trace.destroy(&r)
	for !trace.done(&r) {
		if !trace.step(&r, &s) do time.sleep(time.Millisecond)
	}
	pixels := make([]u32, W * H)
	defer delete(pixels)
	trace.resolve(&r, pixels)
	off := pixels_off(t, pixels, W, H, "tests/ref/shapes-traced.png", 2)
	testing.expectf(t, off <= W * H / 500, "%d pixels differ from tests/ref/shapes-traced.png", off)
}
