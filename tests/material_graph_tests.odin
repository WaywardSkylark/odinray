// SPDX-License-Identifier: GPL-2.0-or-later
// Material graphs: what the nodes work out, the same in both renderers, and kept in files.
package tests

import "core:encoding/base64"
import "core:encoding/json"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:levels"
import "src:maths"
import "src:meshio"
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

// Picture `key` of a .glb's first material (under pbrMetallicRoughness or beside it), decoded.
@(private = "file")
glb_picture :: proc(bytes: []u8, key: string) -> ^texture.Texture {
	le :: proc(b: []u8, at: int) -> int { return int(b[at]) | int(b[at + 1]) << 8 | int(b[at + 2]) << 16 | int(b[at + 3]) << 24 }
	text := bytes[20:20 + le(bytes, 12)]
	bin := bytes[20 + len(text) + 8:]
	v, err := json.parse(text, parse_integers = true, allocator = context.temp_allocator)
	if err != nil do return nil
	root := v.(json.Object)
	mat := root["materials"].(json.Array)[0].(json.Object)
	use, has := mat[key].(json.Object)
	if !has do use, has = mat["pbrMetallicRoughness"].(json.Object)[key].(json.Object)
	if !has do return nil
	tex := root["textures"].(json.Array)[use["index"].(json.Integer)].(json.Object)
	img := root["images"].(json.Array)[tex["source"].(json.Integer)].(json.Object)
	view := root["bufferViews"].(json.Array)[img["bufferView"].(json.Integer)].(json.Object)
	from, size := int(view["byteOffset"].(json.Integer)), int(view["byteLength"].(json.Integer))
	uri := strings.concatenate({"data:image/png;base64,", base64.encode(bin[from:from + size], allocator = context.temp_allocator) or_else ""}, context.temp_allocator)
	out, _, _ := texture.texture_load(uri)
	return out
}

@(test)
gltf_gets_the_nodes_as_pictures :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root :: "odinray_test_gltf_nodes"
	os.make_directory(root)
	defer os.remove_all(root)
	path :: root + "/box.glb"
	m := picture_metal("graph-gltf")
	bump := node(&m, .Colour, {value = {0.6, 0.21404, 0.7}})   // leans along the picture, not up it
	bright := node(&m, .Multiply, {node = 1}, {value = {4, 2, 0}})
	m.graph.out[.Bumps], m.graph.out[.Glow] = bump, bright
	box := scene.mesh_box({2, 2, 2})   // every side has the same place on its picture
	defer scene.mesh_destroy(&box)
	xf := scene.Transform{position = {5, 0, 0}, rotation = linalg.quaternion_from_euler_angle_y_f32(0.4), scale = {1, 1, 1}}
	ok, note := meshio.save_glb_nodes(path, box, m, xf)
	testing.expectf(t, ok && strings.contains(note, "4 pictures"), "written: %s", note)
	bytes, err := os.read_entire_file(path, context.allocator)
	defer delete(bytes)
	if !testing.expect(t, err == nil, "there") do return
	testing.expect(t, strings.contains(string(bytes), `"emissiveStrength":4`), "a glow above 1 keeps its strength")
	back, rok, why := meshio.read_gltf_bytes(bytes, "")
	defer scene.mesh_destroy(&back)
	if !testing.expectf(t, rok && len(back.faces) == 12, "and read: %s", why) do return

	colour, shine, lean, glow := glb_picture(bytes, "baseColorTexture"), glb_picture(bytes, "metallicRoughnessTexture"), glb_picture(bytes, "normalTexture"), glb_picture(bytes, "emissiveTexture")
	if !testing.expect(t, colour != nil && shine != nil && lean != nil && glow != nil, "its four pictures") do return
	stored :: proc(tex: ^texture.Texture, uv: [2]f32) -> scene.Vec3 {   // the numbers in the file
		i := (int(uv.y * f32(tex.height)) * tex.width + int(uv.x * f32(tex.width))) * 4
		return {f32(tex.pixels[i]), f32(tex.pixels[i + 1]), f32(tex.pixels[i + 2])} / 255
	}
	near :: proc(a, b: scene.Vec3, by: f32) -> bool { d := a - b; return max(abs(d.x), abs(d.y), abs(d.z)) < by }
	for f, fi in back.faces {
		c := [3]scene.Mesh_Corner{back.corners[f.first], back.corners[f.first + 1], back.corners[f.first + 2]}
		p := [3]scene.Vec3{back.positions[c[0].vertex], back.positions[c[1].vertex], back.positions[c[2].vertex]}
		n := linalg.quaternion_mul_vector3(xf.rotation, scene.mesh_face_normal(back, fi))
		for w in ([][3]f32{{0.6, 0.25, 0.15}, {0.2, 0.7, 0.1}, {0.15, 0.1, 0.75}, {0.3, 0.4, 0.3}}) {
			at := p[0] * w.x + p[1] * w.y + p[2] * w.z
			uv := c[0].uv * w.x + c[1].uv * w.y + c[2].uv * w.z
			if abs(at.x) < 0.05 || abs(at.z) < 0.05 do continue   // on the line between black and white
			want := scene.material_surface(&m, at, n)
			got := texture.sample(colour, uv).xyz
			testing.expectf(t, near(got, want.color, 0.02), "side %d at %v: colour %v, not %v", fi, at, got, want.color)
			mr := stored(shine, uv)
			testing.expectf(t, abs(mr.y - 0.5) < 0.01 && abs(mr.z - want.metal) < 0.01, "roughness and metal: %v, not %v", mr, want.metal)
			testing.expectf(t, near(texture.sample(glow, uv).xyz * 4, want.glow, 0.05), "glow")
			// The lean, laid out as a glTF reader does: the picture's right, its up, and out.
			e1, e2, d1, d2 := p[1] - p[0], p[2] - p[0], c[1].uv - c[0].uv, c[2].uv - c[0].uv
			area := d1.x * d2.y - d1.y * d2.x
			right, up := linalg.normalize((e1 * d2.y - e2 * d1.y) / area), -linalg.normalize((e2 * d1.x - e1 * d2.x) / area)
			b := stored(lean, uv) * 2 - 1
			leaned := linalg.quaternion_mul_vector3(xf.rotation, right * b.x + up * b.y) + n * b.z
			across, _ := scene.picture_axes(n)
			ax := linalg.quaternion_mul_vector3(xf.rotation, across)
			ax = linalg.normalize(ax - n * linalg.dot(n, ax))
			testing.expectf(t, near(leaned, linalg.normalize(ax * want.bumps.x + n * want.bumps.z), 0.03), "side %d leans %v", fi, leaned)
		}
	}

	// Nodes that are the same all over need no picture, and keep the model's own layout.
	even: scene.Material
	half := node(&even, .Number, {value = 0.25})
	even.graph.out[.Metal] = half
	even.color, even.roughness = RED, 0.5
	eok, enote := meshio.save_glb_nodes(path, box, even, xf)
	plain, _ := os.read_entire_file(path, context.temp_allocator)
	testing.expectf(t, eok && enote == "" && strings.contains(string(plain), `"metallicFactor":0.25,"roughnessFactor":0.5`) && !strings.contains(string(plain), "image/png"), "numbers stay numbers: %s", enote)
}

@(test)
games_get_the_nodes_as_a_tile :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	s := floor_scene(picture_metal("graph-level"))
	defer scene.destroy(&s)
	g := &s.materials[1]
	g.graph.out[.Glow] = node(g, .Multiply, {node = 1}, {value = {4, 2, 0}})
	g.graph.out[.Bumps] = 1
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	m := lvl.materials[1]
	testing.expect(t, levels.patterned(m) && levels.material_texture_scale(m) == 1, "a picture, at its node's size")
	testing.expectf(t, abs(m.metal - 0.5) < 0.01 && linalg.distance(m.color, RED / 2) < 0.01, "metal and colour are averages: %v %v", m.metal, m.color)
	SIDE :: levels.MATERIAL_TILE_SIZE
	tile := levels.render_material_tile(m, SIDE)
	defer delete(tile)
	at := proc(tile: []u8, x, y: int) -> [3]u8 { i := (y * SIDE + x) * 4; return {tile[i], tile[i + 1], tile[i + 2]} }
	red := [3]u8{u8(maths.to_srgb8(RED.x)), u8(maths.to_srgb8(RED.y)), u8(maths.to_srgb8(RED.z))}
	testing.expectf(t, at(tile, 16, 30) == {} && at(tile, 48, 30) == red, "black and red: %v %v", at(tile, 16, 30), at(tile, 48, 30))
	testing.expect(t, len(lvl.lights) > 0, "its glow lights the level")
	note := levels.graph_note(&lvl, context.temp_allocator)
	testing.expectf(t, strings.contains(note, "1 material of nodes") && strings.contains(note, "bumps and roughness are left out"), "and says so: %s", note)

	s.materials[1].graph = {}
	plain := levels.describe_scene(&s)
	defer levels.destroy_level(&plain)
	testing.expect(t, levels.graph_note(&plain, context.temp_allocator) == "" && !levels.patterned(plain.materials[1]) && plain.materials[1].color == s.materials[1].color, "without nodes as before")
}
