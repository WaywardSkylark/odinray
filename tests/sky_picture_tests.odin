// SPDX-License-Identifier: GPL-2.0-or-later
// Pictures in the sky: a wide one, a box's six sides, a tile. Each has to stand the same way round in
// the view, in the raytracer and in the games. The pictures are made here.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:texture"
import "src:trace"

// A smooth sky with no two directions alike.
@(private = "file")
sky_truth :: proc(d: scene.Vec3) -> scene.Vec3 {
	n := linalg.normalize(d)
	return {0.5 + 0.4 * n.x, 0.5 + 0.4 * n.y, 0.5 + 0.4 * n.z}
}

@(private = "file")
write_picture :: proc(path: string, w, h: int, colour: proc(u, v: f32, user: int) -> scene.Vec3, user := 0) -> bool {
	out := make([]u8, 18 + w * h * 3, context.temp_allocator)
	out[2], out[16], out[17] = 2, 24, 0x20
	out[12], out[13], out[14], out[15] = u8(w), u8(w >> 8), u8(h), u8(h >> 8)
	for y in 0 ..< h do for x in 0 ..< w {
		c := colour((f32(x) + 0.5) / f32(w), (f32(y) + 0.5) / f32(h), user)
		at := 18 + (y * w + x) * 3
		for k in 0 ..< 3 do out[at + k] = u8(maths.to_srgb8(c[2 - k]))
	}
	return os.write_entire_file(path, out) == nil
}

@(private = "file")
wide_colour :: proc(u, v: f32, _: int) -> scene.Vec3 {
	a, b := (u - 0.5) * math.TAU, v * math.PI
	return sky_truth({math.sin(b) * math.sin(a), math.cos(b), -math.sin(b) * math.cos(a)})
}

// What Quake II and III show at a point of a side. This is their own table of sides (st_to_vec in the
// GPL sources), in their axes and side order: rt, lf, bk, ft, up, dn.
@(private = "file")
GAME_SIDES := [6][3]int{{3, -1, 2}, {-3, 1, 2}, {1, 3, 2}, {-1, -3, 2}, {-2, -1, 3}, {2, -1, -3}}
@(private = "file")
GAME_NAMES := [6]string{"rt", "lf", "bk", "ft", "up", "dn"}
@(private = "file")
game_dir :: proc(side: int, u, v: f32) -> scene.Vec3 {
	b := [3]f32{u * 2 - 1, 1 - v * 2, 1}
	q: scene.Vec3
	for k, j in GAME_SIDES[side] do q[j] = -b[-k - 1] if k < 0 else b[k - 1]
	return quake.from_quake_dir(q)
}
@(private = "file")
side_colour :: proc(u, v: f32, side: int) -> scene.Vec3 { return sky_truth(game_dir(side, u, v)) }

@(private = "file")
DIRS := [?]scene.Vec3{{1, 0.1, 0.2}, {-1, 0.3, 0.1}, {0.1, 0.2, 1}, {-0.2, -0.3, -1}, {0.3, 1, 0.2}, {0.2, -1, 0.3}, {1, 0.9, -0.8}, {-0.7, -0.6, 0.65}}

@(private = "file")
fixture_begin :: proc(t: ^testing.T) -> string {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	return test_temp_path(t)
}
@(private = "file")
fixture_end :: proc() {
	texture.texture_cache_clear()
	sync.mutex_unlock(&TEXTURE_TEST_LOCK)
}

@(private = "file")
expect_truth :: proc(t: ^testing.T, k: scene.Sky, what: string, turned := proc(d: scene.Vec3) -> scene.Vec3 { return d }) {
	p := texture.sky_open(k)
	defer texture.sky_close(&p)
	for d in DIRS {
		got, ok := texture.sky_sample(&p, k, linalg.normalize(d))
		want := sky_truth(turned(d))
		testing.expectf(t, ok && linalg.length(got - want) < 0.03, "%s: towards %v it is %v, should be %v", what, d, got, want)
	}
}

@(test)
sky_pictures_stand_the_same_way_round_of_every_kind :: proc(t: ^testing.T) {
	base := fixture_begin(t)
	defer fixture_end()
	wide := fmt.tprintf("%s/wide.tga", base)
	testing.expect(t, write_picture(wide, 512, 256, wide_colour), "written")
	for name, side in GAME_NAMES do testing.expect(t, write_picture(fmt.tprintf("%s/hills_%s.tga", base, name), 64, 64, side_colour, side), "written")
	// The same box under the other names: px is to the right of pz, and so on round.
	for pair in ([6][2]string{{"bk", "pz"}, {"rt", "px"}, {"ft", "nz"}, {"lf", "nx"}, {"up", "py"}, {"dn", "ny"}}) {
		side := 0
		for n, i in GAME_NAMES do if n == pair[0] do side = i
		// top and bottom stand on pz there, on rt in the games: a quarter turn
		colour :: proc(u, v: f32, side: int) -> scene.Vec3 {
			if side < 4 do return side_colour(u, v, side)
			d := game_dir(side, u, v)
			return sky_truth({d.z, d.y, -d.x})
		}
		testing.expect(t, write_picture(fmt.tprintf("%s/lake-%s.tga", base, pair[1]), 64, 64, colour, side), "written")
	}
	testing.expect(t, texture.sky_kind_of(wide) == .Wide, "twice as wide as high is a wide picture")
	expect_truth(t, {image = wide, image_kind = .Wide}, "wide")
	for file in ([3]string{"hills_rt.tga", "hills_dn.tga", "lake-ny.tga"}) {
		path := fmt.tprintf("%s/%s", base, file)
		testing.expectf(t, texture.sky_kind_of(path) == .Box, "%s is one of six sides", file)
		k := scene.Sky{image = path, image_kind = .Box}
		testing.expect_value(t, texture.sky_missing(k), "")
		expect_truth(t, k, file)
	}
	expect_truth(t, {image = wide, image_kind = .Wide, image_turn = 90}, "turned", proc(d: scene.Vec3) -> scene.Vec3 { return {d.z, d.y, -d.x} })
	k := scene.Sky{image = wide, image_kind = .Wide, image_light = 0.5}
	p := texture.sky_open(k)
	defer texture.sky_close(&p)
	c, _ := texture.sky_sample(&p, k, {0, 1, 0})
	testing.expectf(t, abs(c.y - 0.45) < 0.02, "half as bright: %v", c)
}

@(test)
sky_box_names_the_side_that_is_missing :: proc(t: ^testing.T) {
	base := fixture_begin(t)
	defer fixture_end()
	for name, side in GAME_NAMES do if name != "dn" do testing.expect(t, write_picture(fmt.tprintf("%s/SKY_%s.TGA", base, strings.to_upper(name, context.temp_allocator)), 16, 16, side_colour, side), "written")
	testing.expect(t, write_picture(fmt.tprintf("%s/start.tga", base), 16, 16, side_colour), "written")
	testing.expect(t, texture.sky_kind_of(fmt.tprintf("%s/start.tga", base)) == .Tiles, "a name that happens to end in rt is no box")
	s := scene.default_scene()
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	before := s.sky
	ok, message := app.sky_set_picture(&s, &h, fmt.tprintf("%s/SKY_FT.TGA", base))
	testing.expectf(t, ok && strings.contains(message, "SKY_DN.TGA"), "the missing side is named: %q", message)
	testing.expect(t, s.sky.image_kind == .Box && h.at == 1, "a box, in one undo step")
	testing.expect_value(t, len(texture.sky_files(s.sky)), 6)
	p := texture.sky_open(s.sky)
	testing.expect(t, texture.sky_colour(&p, s.sky, {0, -1, 0}) == scene.sky_color(s.sky, {0, -1, 0}), "the sky's colours stand in for it")
	texture.sky_close(&p)
	scene.undo(&s, &h)
	testing.expect(t, s.sky == before, "undone")
	scene.redo(&s, &h)
	testing.expect(t, strings.has_suffix(s.sky.image, "SKY_FT.TGA"), "and done again")
	bad, why := app.sky_set_picture(&s, &h, "no-such-picture.png")
	testing.expect(t, !bad && why != "" && h.at == 1, "a file that isn't there changes nothing")
}

@(test)
sky_picture_is_saved_with_the_scene :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	plain := scenefile.write(&s)
	defer delete(plain)
	testing.expect(t, !strings.contains(plain, "skypicture"), "a scene without one writes nothing new")
	s.sky.image = strings.clone("data:image/x-game;q3;env/hills_rt.tga")
	s.sky.image_kind, s.sky.image_turn, s.sky.image_light = .Box, -30, 1.5
	text := scenefile.write(&s)
	defer delete(text)
	back: scene.Scene
	defer scene.destroy(&back)
	ok, message := scenefile.read(text, &back)
	defer delete(message)
	testing.expectf(t, ok && message == "", "read back: %s", message)
	testing.expect(t, back.sky.image == s.sky.image && back.sky.image_kind == .Box && back.sky.image_turn == -30 && back.sky.image_light == 1.5, "as it was")
	wrong, _ := strings.replace(text, "skypicture box", "skypicture ball", 1, context.temp_allocator)
	other: scene.Scene
	defer scene.destroy(&other)
	bad, why := scenefile.read(wrong, &other)
	defer delete(why)
	testing.expect(t, !bad && strings.contains(why, "skypicture"), "an unknown kind is refused")
}

@(test)
sky_picture_is_the_same_in_the_view_and_the_raytracer_and_lights_the_scene :: proc(t: ^testing.T) {
	base := fixture_begin(t)
	defer fixture_end()
	for name, side in GAME_NAMES do testing.expect(t, write_picture(fmt.tprintf("%s/a_%s.tga", base, name), 64, 64, side_colour, side), "written")
	red := fmt.tprintf("%s/red.tga", base)
	testing.expect(t, write_picture(red, 512, 256, proc(u, v: f32, _: int) -> scene.Vec3 { return {1, 0, 0} }), "written")
	W :: 64
	H :: 48
	look :: proc(s: ^scene.Scene, W, H: int) -> []u32 {
		r := trace.make_renderer(W, H, false, true, 4)
		defer trace.destroy(&r)
		for !trace.done(&r) do _ = trace.step(&r, s)
		out := make([]u32, W * H, context.temp_allocator)
		trace.resolve(&r, out)
		return out
	}
	for yaw in ([3]f32{0, 1.2, -2.5}) {
		s: scene.Scene
		defer scene.destroy(&s)
		s.camera = {target = {0, 0, 0}, yaw = yaw, pitch = 0.2, distance = 4, fov_y = 1.2}
		s.sky = {image = fmt.aprintf("%s/a_up.tga", base), image_kind = .Box, image_turn = 40}
		view := raster.target_make(W, H)
		defer raster.target_destroy(&view)
		raster.draw(&view, &s)
		traced := look(&s, W, H)
		worst := 0
		for c, i in view.color do for shift in ([3]uint{0, 8, 16}) do worst = max(worst, abs(int(c >> shift & 255) - int(traced[i] >> shift & 255)))
		testing.expectf(t, worst <= 6, "view and raytracer differ by %d of 255 at most", worst)
	}
	// A white floor under a red sky, with no sun.
	s: scene.Scene
	defer scene.destroy(&s)
	white := scene.add_material(&s, {color = {0.8, 0.8, 0.8}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {50, 0.1, 50}}), {0, 0, 0}, white)
	s.camera = {target = {0, 0, 0}, yaw = 0, pitch = 1.4, distance = 4, fov_y = 0.8}
	s.sky = {top = {0, 0, 1}, horizon = {0, 0, 1}, image = strings.clone(red), image_kind = .Wide}
	c := look(&s, W, H)[H / 2 * W + W / 2]
	testing.expectf(t, c >> 16 & 255 > 60 && c & 255 < 20, "the red sky lights the floor red: %x", c)
}

@(private = "file")
expect_sides :: proc(t: ^testing.T, base, stem: string) {
	for name, side in GAME_NAMES {
		tex, ok, why := texture.texture_load(fmt.tprintf("%s/env/%s_%s.tga", base, stem, name))
		testing.expectf(t, ok, "%s is written: %s", name, why)
		if !ok do continue
		for uv in ([4][2]f32{{0.25, 0.25}, {0.75, 0.25}, {0.25, 0.75}, {0.75, 0.75}}) {
			c := texture.sample(tex, uv)
			want := side_colour(uv.x, uv.y, side)
			testing.expectf(t, linalg.length(scene.Vec3{c[0], c[1], c[2]} - want) < 0.03, "%s at %v is %v, should be %v", name, uv, c, want)
		}
	}
}

@(test)
sky_picture_goes_into_levels :: proc(t: ^testing.T) {
	base := fixture_begin(t)
	defer fixture_end()
	wide := fmt.tprintf("%s/wide.tga", base)
	testing.expect(t, write_picture(wide, 512, 256, wide_colour), "written")
	s := scene.default_scene()
	defer scene.destroy(&s)
	delete(s.sky.image)
	s.sky.image, s.sky.image_kind = strings.clone(wide), .Wide
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	lvl.asset_dir = "skies"
	ok, message := quake3.write_level_assets(&lvl, base)
	testing.expectf(t, ok, "Quake III: %s", message)
	delete(message)
	expect_sides(t, base, "skies")
	texture.texture_cache_clear()
	pal: quake.Palette
	for &c, i in pal do c = {u8(i), u8(i), u8(i)}
	ok, message = quake2.write_level_wals(&lvl, base, pal)
	testing.expectf(t, ok, "Quake II: %s", message)
	delete(message)
	expect_sides(t, base, "skies")
	res := quake2.build_map(&lvl)
	defer delete(res.text)
	testing.expect(t, strings.contains(res.text, "\"sky\" \"skies_\""), "the level names its sky")
	note := quake.skipped_surface_note(&lvl)
	defer delete(note)
	testing.expectf(t, strings.contains(note, "sky"), "Quake says it leaves it out: %q", note)
	testing.expect(t, quake3.skipped_surface_note(&lvl) == "" && quake2.skipped_surface_note(&lvl) == "", "the others take it")

	// A tiled one is Quake's own kind: 256 by 128, holes on the left, the picture on the right.
	lvl.sky.image_kind = .Tiles
	testing.expect_value(t, quake.skipped_surface_note(&lvl), "")
	wad := quake.build_wad(&lvl, pal)
	defer delete(wad)
	at := strings.index(string(wad), "sky\x00")
	testing.expect(t, at > 0 && wad[at + 16] == 0 && wad[at + 17] == 1 && wad[at + 20] == 128, "the sky is 256 by 128")
	if at < 0 do return
	row := wad[at + 40 + 20 * 256:][:256]
	testing.expect(t, row[10] == 0 && row[100] == 0 && row[128 + 10] > 20, "holes, then the picture")
	// The game takes rows upwards where the view takes them down.
	p := texture.sky_open(lvl.sky)
	defer texture.sky_close(&p)
	c := texture.sample(&p.sides[.Rt], {(10 + 0.5) / 128.0, (127 - 20 + 0.5) / 128.0})
	want := int(maths.to_srgb8((c[0] + c[1] + c[2]) / 3))
	testing.expectf(t, abs(int(row[128 + 10]) - want) < 25, "the same place is as bright: %d, %d", row[128 + 10], want)
}

@(test)
sky_of_a_game_is_listed_once :: proc(t: ^testing.T) {
	for c in ([?]struct { path, name: string, ok: bool }{
		{"maps/start.bsp#sky4", "sky4", true}, {"maps/start.bsp#wall", "", false},
		{"env/unit1_rt.tga", "unit1", true}, {"env/unit1_bk.tga", "unit1", false}, {"env/unit1_rt.pcx", "", false},
		{"env/space/deep_rt.jpg", "deep", true}, {"textures/base/start.tga", "", false},
	}) {
		name, ok := games.sky_name(c.path)
		testing.expectf(t, ok == c.ok && (!ok || name == c.name), "%s: %q %v", c.path, name, ok)
	}
}

@(test)
metal_mirrors_the_picture_in_the_sky :: proc(t: ^testing.T) {
	base := fixture_begin(t)
	defer fixture_end()
	wide := fmt.tprintf("%s/halves.tga", base)
	testing.expect(t, write_picture(wide, 512, 256, proc(u, v: f32, _: int) -> scene.Vec3 { return {1, 0, 0} if u > 0.25 && u < 0.75 else {0, 0, 1} }), "written")
	s: scene.Scene
	defer scene.destroy(&s)
	mirror := scene.add_material(&s, {color = {1, 1, 1}, metal = 1})
	scene.add_node(&s, "Ball", scene.Shape(scene.Sphere{radius = 1}), {0, 0, 0}, mirror)
	s.camera = {target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.8}
	s.sky = {image = strings.clone(wide), image_kind = .Wide}
	view := raster.target_make(64, 48)
	defer raster.target_destroy(&view)
	middle :: proc(v: ^raster.Target, s: ^scene.Scene) -> (red, blue: u32) {
		raster.draw(v, s)
		c := v.color[24 * 64 + 32]
		return c >> 16 & 255, c & 255
	}
	red, blue := middle(&view, &s)   // it mirrors what is behind the camera
	testing.expectf(t, blue > 100 && red < 40, "behind the camera is blue: red %d, blue %d", red, blue)
	s.sky.image_turn = 180
	scene.touch(&s)
	red, blue = middle(&view, &s)
	testing.expectf(t, red > 100 && blue < 40, "turned round it is red: red %d, blue %d", red, blue)
}
