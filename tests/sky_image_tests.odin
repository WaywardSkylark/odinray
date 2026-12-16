// SPDX-License-Identifier: GPL-2.0-or-later
// A picture tiled over the sky dome: scene file round trip, the dome projection, and the raytracer.
package tests

import "core:image"
import "core:image/tga"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:scene"
import "src:scenefile"
import "src:texture"
import "src:trace"

@(private)
sky_image_write_red :: proc(path: string) -> bool {
	w, h := 4, 4
	rgb := make([dynamic]u8, 0, w * h * 3)
	defer delete(rgb)
	for _ in 0 ..< w * h do append(&rgb, 255, 0, 0)
	img := image.Image{width = w, height = h, channels = 3, depth = 8, pixels = rgb}
	out: [dynamic]u8
	defer delete(out)
	if tga.save_to_buffer(&out, &img) != nil do return false
	return os.write_entire_file(path, out[:]) == nil
}

@(test)
sky_image_round_trips_in_the_scene_file :: proc(t: ^testing.T) {
	text := "odinray scene 1\ncamera target 0 0 0 yaw 0 pitch 0 distance 4 fov 45\nsky top 0 0 1 horizon 1 1 1\nsky image \"odinray-sky-rt.tga\" scale 2\n"
	s: scene.Scene
	defer scene.destroy(&s)
	base := os.temp_directory(context.temp_allocator) or_else "/tmp"
	picture := strings.concatenate({base, "/odinray-sky-rt.tga"}, context.temp_allocator)
	testing.expect(t, sky_image_write_red(picture), "test picture written")
	defer os.remove(picture)
	ok, msg := scenefile.read(text, &s, base)
	defer if msg != "" do delete(msg)
	testing.expect(t, ok, "scene with a sky image loads")
	testing.expect(t, strings.has_suffix(s.sky.image, "odinray-sky-rt.tga") && s.sky.image_scale == 2, "image and scale are kept")
	testing.expect(t, s.sky.top == {0, 0, 1}, "the gradient line still applies")
	out := scenefile.write(&s, context.allocator, base)
	defer delete(out)
	testing.expectf(t, strings.contains(out, "sky image \"odinray-sky-rt.tga\" scale 2"), "written back relative to the scene: %s", out)

	bad: scene.Scene
	defer scene.destroy(&bad)
	bok, bmsg := scenefile.read("odinray scene 1\ncamera target 0 0 0 yaw 0 pitch 0 distance 4 fov 45\nsky image \"a.tga\" scale -1\n", &bad)
	defer if bmsg != "" do delete(bmsg)
	testing.expect(t, !bok, "a negative scale is refused")
}

@(test)
sky_image_tiles_crowd_toward_the_horizon :: proc(t: ^testing.T) {
	k := scene.Sky{image = "x", image_scale = 1}
	up := scene.sky_image_uv(k, {0.1, 0.995, 0})
	low := scene.sky_image_uv(k, {0.995, 0.1, 0})
	testing.expect(t, abs(up.x) < abs(low.x), "the same turn covers more tiles near the horizon")
	big := scene.sky_image_uv(scene.Sky{image = "x", image_scale = 2}, {0.995, 0.1, 0})
	testing.expect(t, abs(big.x - low.x * 0.5) < 1e-5, "scale 2 makes tiles twice as large")
}

@(test)
sky_image_shows_in_the_raytracer :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	path := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-sky-red.tga"}, context.temp_allocator)
	testing.expect(t, sky_image_write_red(path), "test picture written")
	defer os.remove(path)
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0.3, distance = 4, fov_y = 0.785398}
	s.sky = scene.Sky{top = {0, 0, 1}, horizon = {0, 0, 1}, image = strings.clone(path)}
	out := make([]u32, 16 * 16)
	defer delete(out)
	r := trace.make_renderer(16, 16, false, true, 1)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	trace.resolve(&r, out)
	trace.destroy(&r)
	c := out[0]
	testing.expectf(t, (c >> 16) & 0xff > 200 && c & 0xff < 50, "the sky shows the red picture, not the blue gradient: %x", c)
}
