// SPDX-License-Identifier: GPL-2.0-or-later
// Material graphs: what the nodes work out, the same in both renderers, and kept in files.
package tests

import "core:math"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:maths"
import "src:paint"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:texture"
import "src:trace"

// Two halves: black on the left, white on the right.
@(private = "file")
halves :: proc(name: string) -> u32 {
	pixels := make([]u8, 4 * 4 * 4)
	for i in 0 ..< 16 do for k in 0 ..< 4 do pixels[i * 4 + k] = 255 if i % 4 >= 2 || k == 3 else 0
	texture.texture_register_painted(name, 4, 4, pixels)
	return scene.picture_intern(name)
}

@(private = "file")
node :: proc(m: ^scene.Material, kind: scene.Graph_Kind, a := scene.Graph_Input{}, b := scene.Graph_Input{}, by := scene.Graph_Input{}, pattern := scene.Pattern{}) -> u8 {
	m.graph.nodes[m.graph.count] = {kind = kind, inputs = {a, b, by}, pattern = pattern, at = {f32(m.graph.count) * 40, 12.5}}
	m.graph.count += 1
	return u8(m.graph.count)
}

@(private = "file")
RED :: scene.Vec3{0.8, 0.2, 0.1}

// A picture x a colour, with metal where the same picture is white.
@(private = "file")
picture_metal :: proc(name: string) -> scene.Material {
	m := scene.Material{color = {0.1, 0.9, 0.1}, roughness = 0.5}
	pic := node(&m, .Picture, pattern = {kind = .Picture, picture = halves(name), scale = 1})
	red := node(&m, .Colour, {value = RED})
	mixed := node(&m, .Multiply, {node = pic}, {node = red})
	m.graph.out[.Colour] = mixed
	m.graph.out[.Metal] = pic
	return m
}

@(test)
graph_works_out_a_surface :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	up := scene.Vec3{0, 1, 0}
	m := picture_metal("graph-surface")
	left := scene.material_surface(&m, {-0.5, 0, 0.5}, up)
	right := scene.material_surface(&m, {0.5, 0, 0.5}, up)
	testing.expectf(t, left.color == {} && left.metal == 0, "black: %v", left)
	testing.expectf(t, right.color == RED && right.metal == 1, "white: the colour, and metal: %v", right)
	testing.expect(t, right.roughness == 0.5 && right.glow == {} && right.bumps == {}, "what no node feeds is the material's own")

	// Mix by a number, add, and a pattern on a node's colour.
	n := scene.Material{color = {1, 1, 1}}
	half := node(&n, .Number, {value = 0.25})
	mix := node(&n, .Mix, {value = {1, 0, 0}}, {value = {0, 0, 1}}, {node = half})
	sum := node(&n, .Add, {node = mix}, {value = {0, 0.5, 0}})
	checks := node(&n, .Pattern, {node = sum}, pattern = {kind = .Checker, color_b = {0, 0, 0}, scale = 1})
	n.graph.out[.Colour] = checks
	n.graph.out[.Roughness] = half
	got := scene.material_surface(&n, {0.5, 0.5, 0.5}, up)
	testing.expectf(t, got.color == {0.75, 0.5, 0.25} && got.roughness == 0.25, "mixed, added: %v", got)
	testing.expect(t, scene.material_surface(&n, {1.5, 0.5, 0.5}, up).color == {}, "the checker's other colour")
	testing.expect(t, scene.graph_sound(&n.graph), "a sound graph")
	n.graph.nodes[0].inputs[0].node = 3
	testing.expect(t, !scene.graph_sound(&n.graph), "a node can't take from one after it")

	// Without a graph: exactly the pattern as before.
	plain := scene.Material{color = RED, metal = 0.3, roughness = 0.2, emission = {1, 2, 3}, pattern = {kind = .Noise, color_b = {0, 1, 1}, scale = 0.7}}
	s := scene.material_surface(&plain, {0.3, 1.2, -4}, up)
	testing.expect(t, s.color == scene.pattern_color(RED, plain.pattern, {0.3, 1.2, -4}, up) && s.metal == 0.3 && s.roughness == 0.2 && s.glow == {1, 2, 3}, "a material without a graph is its settings")
}

// A floor with material m under an even white sky, seen from above.
@(private = "file")
floor_scene :: proc(m: scene.Material) -> scene.Scene {
	s: scene.Scene
	other := scene.add_material(&s, scene.Material{color = {0, 1, 0}, roughness = 1})
	s.sky.top, s.sky.horizon = {1, 1, 1}, {1, 1, 1}
	s.camera = {target = {0, 0, 0}, distance = 4, pitch = math.PI / 2 - 0.01, fov_y = 0.8}
	id := scene.add_material(&s, m)
	scene.add_node(&s, "First", scene.Node_Kind(scene.Shape(scene.Box{size = {0.1, 0.1, 0.1}})), {50, 0, 0}, other)   // out of sight
	scene.add_node(&s, "Floor", scene.Node_Kind(scene.Shape(scene.Box{size = {2, 0.2, 2}})), {0, 0, 0}, id)
	return s
}

@(test)
both_renderers_read_the_graph :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	down := scene.Vec3{0, -1, 0}
	near :: proc(a, b: scene.Vec3) -> bool { d := a - b; return max(abs(d.x), abs(d.y), abs(d.z)) < 0.01 }

	// As glow, both show just what the graph works out.
	m := picture_metal("graph-glow")
	m.graph.out = {}
	m.graph.out[.Glow] = 3
	s := floor_scene(m)
	defer scene.destroy(&s)
	lit := trace.sample(&s, {{0.5, 3, 0.5}, down})
	testing.expectf(t, near(lit, RED), "the raytracer's glow: %v", lit)
	W :: 64
	view := raster.target_make(W, W)
	defer raster.target_destroy(&view)
	raster.draw(&view, &s)
	count := 0
	for c in view.color do if c & 0xffffff == maths.pack_rgb(RED) & 0xffffff do count += 1
	testing.expectf(t, count > 200 && count < W * W / 2, "the viewport's glow, on half the floor: %d pixels", count)

	// Metal by the picture: the white half mirrors the white sky in its colour, the black half is black.
	metal := floor_scene(picture_metal("graph-metal"))
	defer scene.destroy(&metal)
	metal.materials[1].graph.out[.Roughness] = 0
	metal.materials[1].roughness = 0
	mirror := trace.sample(&metal, {{0.5, 3, 0.5}, down})
	black := trace.sample(&metal, {{-0.5, 3, 0.5}, down})
	testing.expectf(t, near(mirror, RED) && near(black, {}), "metal by a picture: %v and %v", mirror, black)
	metal.materials[1].graph.out[.Metal] = 0   // whose highlight is white from above
	raster.draw(&view, &metal)
	reds := 0
	for c in view.color do if (c >> 16) & 0xff > ((c >> 8) & 0xff) + 60 do reds += 1
	testing.expectf(t, reds > 200, "the viewport shows its colour: %d pixels", reds)

	// A changed graph is a changed picture: the viewport keeps no old one.
	before := raster.scene_signature(&s)
	s.materials[1].graph.nodes[1].inputs[0].value = {0, 0, 1}
	testing.expect(t, raster.scene_signature(&s) != before, "the viewport sees the change")
}

@(test)
bumps_lean_a_mirror :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	// Sky: white overhead, black at the horizon. A flat mirror seen from above is white; a leaning one less so.
	see :: proc(bump: scene.Vec3) -> f32 {
		m := scene.Material{color = {1, 1, 1}, metal = 1}
		c := node(&m, .Colour, {value = bump})
		m.graph.out[.Bumps] = c
		s := floor_scene(m)
		defer scene.destroy(&s)
		s.sky.horizon = {}
		return trace.sample(&s, {{0.3, 3, 0.3}, {0, -1, 0}}).x
	}
	FLAT :: f32(0.21404)   // 0.5 as a picture stores it, read as a colour
	flat, leaning := see({FLAT, FLAT, 1}), see({0.6, FLAT, 0.7})
	testing.expectf(t, flat > 0.95 && leaning < flat - 0.1, "flat %v, leaning %v", flat, leaning)
}

@(private = "file")
every_node :: proc(name: string) -> scene.Material {
	m := picture_metal(name)
	k := node(&m, .Number, {value = 0.3})
	p := node(&m, .Pattern, {node = 3}, pattern = {kind = .Terrain, color_b = {0.1, 0.2, 0.3}, color_c = {1, 1, 0.9}, low = 1, high = 2.5, slope = 0.3})
	q := node(&m, .Pattern, {value = {0.5, 0.25, 0.125}}, pattern = {kind = .Stripes, color_b = {0, 0, 1}, scale = 0.4})
	x := node(&m, .Mix, {node = p}, {node = q}, {node = k})
	y := node(&m, .Mix, {node = x}, {value = {1, 0, 0}}, {value = 0.75})
	z := node(&m, .Add, {node = y}, {value = {0.1, 0.1, 0.1}})
	m.graph.out = {.Colour = z, .Metal = 1, .Roughness = k, .Bumps = 1, .Glow = 3}
	return m
}

@(test)
graphs_are_kept_in_scene_and_material_files :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root :: "odinray_test_graphs"
	os.make_directory(root)
	defer os.remove_all(root)
	s := floor_scene(every_node("graph a picture"))   // painted, and not yet in a file
	defer scene.destroy(&s)
	testing.expect(t, paint.save_scene(&s, root + "/a.odinray") && scenefile.save(root + "/a.odinray", &s), "saved")
	name := scene.picture_name(s.materials[1].graph.nodes[0].pattern.picture)
	testing.expectf(t, strings.has_suffix(name, "a-picture2-n1.png") && os.exists(name), "the painted picture has a file: %s", name)
	text, _ := os.read_entire_file(root + "/a.odinray", context.temp_allocator)
	testing.expect(t, strings.has_prefix(string(text), "odinray scene 2"), "a scene with a graph says so")
	back: scene.Scene
	ok, message := scenefile.load(root + "/a.odinray", &back)
	defer delete(message)
	defer scene.destroy(&back)
	testing.expectf(t, ok && message == "" && len(back.materials) == 2 && back.materials[1] == s.materials[1], "the same graph comes back: %s", message)

	testing.expect(t, scenefile.save_material(root + "/a.odinmat", s.materials[1]), "a material by itself")
	m, mok, why := scenefile.load_material(root + "/a.odinmat")
	testing.expectf(t, mok, "it reads: %s", why)
	was := s.materials[1]
	testing.expectf(t, m.color == was.color && m.roughness == was.roughness && m.pattern == was.pattern && m.graph.out == was.graph.out && m.graph.count == was.graph.count, "its settings come back: %v", m.graph.out)
	for n, i in m.graph.nodes do testing.expectf(t, n == was.graph.nodes[i], "node %d comes back: %v, picture %s; was %v, picture %s", i + 1, n, scene.picture_name(n.pattern.picture), was.graph.nodes[i], scene.picture_name(was.graph.nodes[i].pattern.picture))

	s.materials[1].graph = {}
	plain := scenefile.write(&s, context.temp_allocator)
	testing.expect(t, strings.has_prefix(plain, "odinray scene 1") && !strings.contains(plain, "graph"), "without a graph nothing changes, so older odinrays read it")
}

@(test)
broken_graph_lines_are_refused :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	MATERIAL :: "material color 1 1 1 roughness 0 metal 0 ior 0 transmission 0 emission 0 0 0\n"
	for line in ([]string{
		"graph 1 at 0 0 colour 1 1 1",
		"graph 0 at 0 0 colour 1 1",
		"graph 0 at 0 0 colour 1 1 1 1",
		"graph 0 at 0 0 mix a @1 b 1 1 1 by 0.5",
		"graph 0 at 0 0 mix a 1 1 1 b 1 1 1",
		"graph 0 at 0 0 swirl 1 1 1",
		"graph 0 at 0 0 picture nothing",
		"graph 0 at 0 0 pattern on 1 1 1",
		"graph 0 at 0 0 pattern on 1 1 1 checker color 1 1 1 scale 0",
		"graph 0 out colour 1",
		"graph 0 out smell 1",
		"graph 0 out",
		"graph",
	}) {
		s: scene.Scene
		defer scene.destroy(&s)
		ok, message := scenefile.read(strings.concatenate({"odinray scene 2\n", MATERIAL, line, "\n"}, context.temp_allocator), &s)
		defer delete(message)
		testing.expectf(t, !ok && strings.contains(message, "line 3"), "%s: %s", line, message)
	}
	full := strings.builder_make(context.temp_allocator)
	strings.write_string(&full, "odinray scene 2\n" + MATERIAL)
	for _ in 0 ..= scene.GRAPH_MAX do strings.write_string(&full, "graph 0 at 0 0 number 1\n")
	s: scene.Scene
	defer scene.destroy(&s)
	ok, message := scenefile.read(strings.to_string(full), &s)
	defer delete(message)
	testing.expectf(t, !ok, "one node too many: %s", message)
}
