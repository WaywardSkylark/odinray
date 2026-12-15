// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for the plain-text scene file: ./build.sh test
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:scene"
import "src:scenefile"
import "src:terrain"
import "src:raster"
import "src:trace"
import "core:time"

equal_transform :: proc(a, b: scene.Transform) -> bool {
	return a.position == b.position && a.rotation == b.rotation && a.scale == b.scale
}

equal_scene :: proc(a, b: ^scene.Scene) -> bool {
	if a.camera != b.camera || a.sky != b.sky || len(a.nodes) != len(b.nodes) ||
	   len(a.materials) != len(b.materials) || len(a.lights) != len(b.lights) { return false }
	for m, i in a.materials do if m != b.materials[i] do return false
	for l, i in a.lights do if l != b.lights[i] do return false
	for n, i in a.nodes {
		o := b.nodes[i]
		if n.id != o.id || n.name != o.name || n.parent != o.parent || n.material != o.material ||
		   n.hidden != o.hidden || !equal_transform(n.xform, o.xform) { return false }
		if !equal_kind(n.kind, o.kind) do return false
	}
	return true
}

equal_kind :: proc(a, b: scene.Node_Kind) -> bool {
	sa, aok := a.(scene.Shape)
	sb, bok := b.(scene.Shape)
	if aok || bok {
		if !aok || !bok do return false
		switch x in sa {
		case scene.Sphere: y, ok := sb.(scene.Sphere); return ok && x == y
		case scene.Plane: _, ok := sb.(scene.Plane); return ok
		case scene.Box: y, ok := sb.(scene.Box); return ok && x == y
		case scene.Cylinder: y, ok := sb.(scene.Cylinder); return ok && x == y
		case scene.Cone: y, ok := sb.(scene.Cone); return ok && x == y
		case scene.Torus: y, ok := sb.(scene.Torus); return ok && x == y
		case scene.Heightfield: y, ok := sb.(scene.Heightfield); return ok && x.res == y.res && x.size == y.size && len(x.samples) == len(y.samples)
		case scene.Mesh_Ref: y, ok := sb.(scene.Mesh_Ref); return ok && x.mesh == y.mesh
		}
	}
	ca, cok := a.(scene.CSG_Op)
	cb, dok := b.(scene.CSG_Op)
	if cok || dok do return cok && dok && ca == cb
	_, pa := a.(scene.Player_Start)
	_, pb := b.(scene.Player_Start)
	if pa || pb do return pa && pb
	_, gok := a.(scene.Group)
	_, hok := b.(scene.Group)
	return gok && hok
}

@(test)
default_scene_round_trips :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	text := scenefile.write(&a)
	defer delete(text)
	b: scene.Scene
	ok, msg := scenefile.read(text, &b)
	if msg != "" do delete(msg)
	testing.expect(t, ok, "the default scene reads back")
	if ok {
		testing.expect(t, equal_scene(&a, &b), "every field of the default scene is equal")
		scene.destroy(&b)
	}
}

@(test)
all_node_kinds_read :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45
sky top 0.1 0.2 0.3 horizon 0.4 0.5 0.6
light sun dir 0 1 0 color 1 1 1
material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Sphere" sphere radius 2
  position 1 2 3
  rotation 0 0 0 1
  scale 1 2 3
  material 0
node "Box" box size 1 2 3
node "Cyl" cylinder radius 1 height 2
node "Torus" torus major 2 minor 0.5
node "Plane" plane
node "Group" group
node "Union" union
  parent 1
node "Diff" difference
node "Inter" intersection
  hidden
`
	b: scene.Scene
	ok, msg := scenefile.read(text, &b)
	testing.expect(t, ok, "every kind reads")
	if msg != "" do delete(msg)
	if ok {
		testing.expectf(t, len(b.nodes) == 9, "nine nodes (got %d)", len(b.nodes))
		testing.expect(t, b.nodes[6].parent == 1 && b.nodes[8].hidden, "parent and hidden read")
		scene.destroy(&b)
	}
}

@(test)
quotes_and_backslash_round_trip :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	delete(s.nodes[0].name)
	s.nodes[0].name = strings.clone("say \"hi\" \\ there")
	text := scenefile.write(&s)
	defer delete(text)
	b: scene.Scene
	ok, msg := scenefile.read(text, &b)
	if msg != "" do delete(msg)
	testing.expect(t, ok && b.nodes[0].name == s.nodes[0].name, "quoted name survives")
	if ok {
		scene.destroy(&b)
	}
}

@(test)
errors_name_their_line :: proc(t: ^testing.T) {
	base := "odinray scene 1\ncamera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45\nsky top 1 1 1 horizon 1 1 1\n"
	cases := []string{
		strings.concatenate({base, "material color 1 0 0 roughness nan metal 0 ior 0 transmission 0 emission 0 0 0\n"}, context.temp_allocator),
		strings.concatenate({base, "material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\nnode \"A\" sphere radius nope\n"}, context.temp_allocator),
		strings.concatenate({base, "material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\nnode \"A\" sphere radius 1\n  parent 2\n"}, context.temp_allocator),
		strings.concatenate({base, "material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\nnode \"A\" sphere radius 1\n  material 9\n"}, context.temp_allocator),
	}
	for text in cases {
		b: scene.Scene
		ok, msg := scenefile.read(text, &b)
		testing.expect(t, !ok && strings.contains(msg, "line "), "a bad line fails with a line number")
		scene.destroy(&b)
		delete(msg)
	}
}

@(test)
unknown_lines_are_skipped_and_counted :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45
sky top 1 1 1 horizon 1 1 1
future 1 2 3
material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "A" sphere radius 1
  mystery 4
`
	b: scene.Scene
	ok, msg := scenefile.read(text, &b)
	testing.expect(t, ok && strings.contains(msg, "skipped 2"), "two unknown lines are counted")
	scene.destroy(&b)
	delete(msg)
}

@(test)
truncated_files_never_crash :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	text := scenefile.write(&a)
	defer delete(text)
	for i in 0 ..< len(text) {
		b: scene.Scene
		ok, msg := scenefile.read(text[:i], &b)
		testing.expect(t, len(b.nodes) == 0 || ok, "partial file leaves no partial scene")
		scene.destroy(&b)
		if msg != "" do delete(msg)
	}
}

@(test)
save_and_load_round_trip :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	dir, derr := os.temp_directory(context.temp_allocator)
	if derr != nil do return
	path := strings.concatenate({dir, "/odinray-scenefile-test.tdaw"}, context.temp_allocator)
	testing.expect(t, scenefile.save(path, &a), "save writes the file")
	b: scene.Scene
	ok, msg := scenefile.load(path, &b)
	os.remove(path)
	testing.expect(t, ok, "load reads the file")
	if msg != "" do delete(msg)
	if ok {
		testing.expect(t, equal_scene(&a, &b), "save/load is equal")
		scene.destroy(&b)
	}
}

@(test)
a_terrain_is_saved_as_its_seed_and_comes_back_the_same :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	hf := scene.Heightfield{res = {17, 17}, size = {8, 2, 8}, seed = 7, roughness = 0.5}
	hf.samples = terrain.generate(17, 7, 0.5)
	scene.add_node(&s, "Hills", scene.Shape(hf), {0, 0, 0}, 0)
	text := scenefile.write(&s)
	defer delete(text)
	testing.expect(t, strings.contains(text, "terrain res 17 seed 7 roughness 0.5 size 8 2 8"), text)
	r: scene.Scene
	ok, msg := scenefile.read(text, &r)
	defer delete(msg)
	if !testing.expect(t, ok, msg) do return
	defer scene.destroy(&r)
	back, is_terrain := scene.as_heightfield(r.nodes[len(r.nodes) - 1])
	testing.expect(t, is_terrain && back.seed == 7 && back.res == {17, 17}, "the terrain came back")
	same := len(back.samples) == len(hf.samples)
	if same do for v, k in hf.samples do same &&= back.samples[k] == v
	testing.expect(t, same, "with the same heights")
	bad: scene.Scene
	ok2, msg2 := scenefile.read("odinray scene 1\nnode \"x\" terrain res 999999 seed 1 roughness 0.5 size 1 1 1\n", &bad)
	defer delete(msg2)
	testing.expect(t, !ok2, "a huge terrain is refused")
}

@(test)
missing_or_newer_header_is_an_error :: proc(t: ^testing.T) {
	texts := []string{"", "node \"A\" sphere radius 1\n", "odinray scene 2\n"}
	for text in texts {
		s: scene.Scene
		ok, msg := scenefile.read(text, &s)
		testing.expect(t, !ok && msg != "", "a missing or newer header fails")
		delete(msg)
		scene.destroy(&s)
	}
}

@(test)
unknown_node_kind_skips_its_properties :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45
sky top 1 1 1 horizon 1 1 1
material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "Bad" mystery 3
  position 9 9 9
  material 0
node "Good" sphere radius 1
`
	s: scene.Scene
	ok, msg := scenefile.read(text, &s)
	testing.expect(t, ok && len(s.nodes) == 1, "unknown node kind is skipped")
	if len(s.nodes) == 1 do testing.expect(t, s.nodes[0].xform.position == scene.Vec3{0, 0, 0}, "its properties do not leak to the next node")
	delete(msg)
	scene.destroy(&s)
}

@(test)
indentation_decides_node_properties :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera target 0 1 0 yaw 0.6 pitch 0.35 distance 6 fov 45
sky top 1 1 1 horizon 1 1 1
material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
node "A" sphere radius 1
material color 0 1 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0
`
	s: scene.Scene
	ok, msg := scenefile.read(text, &s)
	testing.expect(t, ok && len(s.materials) == 2 && int(s.nodes[0].material) == 0, "an unindented material is a new material")
	delete(msg)
	scene.destroy(&s)
	s = {}

	bad := `odinray scene 1
  position 1 2 3
`
	ok, msg = scenefile.read(bad, &s)
	testing.expect(t, !ok, "an indented line without a node fails")
	delete(msg)
	scene.destroy(&s)
}

@(test)
subkeywords_and_extra_fields_are_checked :: proc(t: ^testing.T) {
	text := `odinray scene 1
camera x 0 1 0 y 0.6 pitch 0.35 distance 6 fov 45
`
	s: scene.Scene
	ok, msg := scenefile.read(text, &s)
	testing.expect(t, !ok, "a wrong camera sub-keyword fails")
	delete(msg)
	scene.destroy(&s)
}

@(test)
skipped_nodes_do_not_shift_parent_numbers :: proc(t: ^testing.T) {
	s := scene.default_scene()
	for n in s.nodes do delete(n.name)
	clear(&s.nodes)
	m := scene.add_material(&s, scene.Material{})
	_ = m
	a := scene.add_node(&s, "A", scene.Shape(scene.Sphere{radius = 1}), {0, 1, 0}, 0)
	_ = scene.add_node(&s, "Skipped", scene.Shape(scene.Mesh_Ref{}), {0, 0, 0}, 0)
	c := scene.add_node(&s, "C", scene.Shape(scene.Sphere{radius = 1}), {0, 2, 0}, 0)
	s.nodes[int(c) - 1].parent = a
	text := scenefile.write(&s)
	defer delete(text)
	r: scene.Scene
	ok, msg := scenefile.read(text, &r)
	testing.expect(t, ok, "a scene with a skipped node reads")
	if ok {
		testing.expect(t, len(r.nodes) == 2 && r.nodes[1].parent == 1, "C still points at A after the skip")
	}
	delete(msg)
	scene.destroy(&r)
	scene.destroy(&s)
}

@(test)
invalid_numbers_are_rejected_with_lines :: proc(t: ^testing.T) {
	head := "odinray scene 1\n"
	cases := []string{
		strings.concatenate({head, "camera target 0 1 0 yaw 0 pitch 0 distance 0 fov 45\n"}, context.temp_allocator),
		strings.concatenate({head, "camera target 0 1 0 yaw 0 pitch 0 distance 6 fov 180\n"}, context.temp_allocator),
		strings.concatenate({head, "light sun dir 0 0 0 color 1 1 1\n"}, context.temp_allocator),
		strings.concatenate({head, "material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\nnode \"A\" sphere radius 0\n"}, context.temp_allocator),
		strings.concatenate({head, "material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\nnode \"A\" sphere radius 1\n  scale 0 1 1\n"}, context.temp_allocator),
		strings.concatenate({head, "material color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\nnode \"A\" sphere radius 1\n  rotation 0 0 0 0\n"}, context.temp_allocator),
	}
	for text in cases {
		s: scene.Scene
		ok, msg := scenefile.read(text, &s)
		testing.expect(t, !ok && strings.contains(msg, "line "), "invalid value fails with a line number")
		delete(msg)
		scene.destroy(&s)
	}
}

@(test)
read_touches_the_edit_counter :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	text := scenefile.write(&s)
	defer delete(text)
	r: scene.Scene
	ok, msg := scenefile.read(text, &r)
	testing.expect(t, ok && r.edit_count == 1, "a loaded scene asks the renderer to start again")
	delete(msg)
	scene.destroy(&r)
}

@(test)
shape_keywords_are_required :: proc(t: ^testing.T) {
	head := "odinray scene 1\nmaterial color 1 0 0 roughness 1 metal 0 ior 0 transmission 0 emission 0 0 0\n"
	cases := []string{
		strings.concatenate({head, "node \"A\" sphere 1\n"}, context.temp_allocator),
		strings.concatenate({head, "node \"A\" box size 1 2\n"}, context.temp_allocator),
		strings.concatenate({head, "node \"A\" cylinder radius 1 2\n"}, context.temp_allocator),
		strings.concatenate({head, "node \"A\" torus major 2 0.5\n"}, context.temp_allocator),
		strings.concatenate({head, "node \"A\" sphere radius 1 2\n"}, context.temp_allocator),
	}
	for text in cases {
		s: scene.Scene
		ok, msg := scenefile.read(text, &s)
		testing.expect(t, !ok && strings.contains(msg, "line 3"), "a missing or extra shape keyword fails at line 3")
		delete(msg)
		scene.destroy(&s)
	}
}

@(test)
atmosphere_and_patterns_round_trip :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	s.sky.sun_disc, s.sky.sun_glow, s.sky.horizon_glow, s.sky.haze = true, 0.25, 0.5, 0.125
	s.materials[0].pattern = {kind = .Checker, color_b = {1, 0, 0}, scale = 2}
	s.materials[1].pattern = {kind = .Terrain, color_b = {0.5, 0.5, 0.5}, color_c = {1, 1, 1}, low = 1, high = 3, slope = 0.25}
	text := scenefile.write(&s)
	defer delete(text)
	r: scene.Scene
	ok, msg := scenefile.read(text, &r)
	defer delete(msg)
	if !testing.expect(t, ok, msg) do return
	defer scene.destroy(&r)
	testing.expect(t, r.sky == s.sky, "the sky settings came back")
	testing.expect(t, r.materials[0] == s.materials[0] && r.materials[1] == s.materials[1], "both patterns came back")
	bad: scene.Scene
	ok2, msg2 := scenefile.read("odinray scene 1\npattern 5 checker color 1 1 1 scale 1\n", &bad)
	defer delete(msg2)
	testing.expect(t, !ok2 && strings.contains(msg2, "line 2"), "a pattern for a missing material is an error with its line")
	plain := scene.default_scene()
	defer scene.destroy(&plain)
	text2 := scenefile.write(&plain)
	defer delete(text2)
	testing.expect(t, !strings.contains(text2, "atmosphere") && !strings.contains(text2, "pattern"), "a plain scene writes neither line")
}

@(test)
every_example_loads_draws_traces_and_round_trips :: proc(t: ^testing.T) {
	files, err := os.read_all_directory_by_path("examples", context.allocator)
	testing.expectf(t, err == nil, "examples/ is readable: %v", err)
	if err != nil do return
	defer os.file_info_slice_delete(files, context.allocator)
	count := 0
	for fi in files {
		if !strings.has_suffix(fi.name, ".odinray") do continue
		count += 1
		path := strings.concatenate({"examples/", fi.name}, context.temp_allocator)
		loaded: scene.Scene
		ok, msg := scenefile.load(path, &loaded)
		testing.expectf(t, ok, "%s loads: %s", path, msg)
		if msg != "" do delete(msg)
		if !ok do continue
		// Normalise through a read so the on-disk raw quaternions compare equal after save/load.
		source := scenefile.write(&loaded)
		s: scene.Scene
		ok_norm, msg_norm := scenefile.read(source, &s)
		delete(source)
		scene.destroy(&loaded)
		testing.expectf(t, ok_norm, "%s normalises: %s", path, msg_norm)
		if msg_norm != "" do delete(msg_norm)
		if !ok_norm do continue
		// Viewport.
		v := raster.target_make(160, 90)
		raster.draw(&v, &s)
		raster.target_destroy(&v)
		// Two small trace passes.
		r := trace.make_renderer(64, 36)
		for r.passes < 2 {
			if !trace.step(&r, &s) do time.sleep(time.Millisecond)
		}
		pixels := make([]u32, 64 * 36)
		trace.resolve(&r, pixels)
		delete(pixels)
		trace.destroy(&r)
		// Save and reload equal.
		first := scenefile.write(&s)
		out := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-example-", fi.name}, context.temp_allocator)
		testing.expectf(t, scenefile.save(out, &s), "%s saves", path)
		b: scene.Scene
		ok2, msg2 := scenefile.load(out, &b)
		testing.expectf(t, ok2, "%s reloads: %s", path, msg2)
		if msg2 != "" do delete(msg2)
		if ok2 {
			second := scenefile.write(&b)
			testing.expectf(t, first == second, "%s saves and reloads equal", path)
			delete(second)
			scene.destroy(&b)
		}
		os.remove(out)
		delete(first)
		scene.destroy(&s)
	}
	testing.expectf(t, count >= 10, "found %d example scenes", count)
}

@(test)
cone_round_trips :: proc(t: ^testing.T) {
	a := scene.default_scene()
	defer scene.destroy(&a)
	scene.add_node(&a, "Cone", scene.Shape(scene.Cone{radius = 0.5, height = 2}), {1, 1, 0}, 0)
	text := scenefile.write(&a)
	defer delete(text)
	b: scene.Scene
	ok, msg := scenefile.read(text, &b)
	if msg != "" do delete(msg)
	testing.expect(t, ok && strings.contains(text, "cone radius 0.5 height 2"), "a cone is written and read")
	if ok {
		testing.expect(t, equal_scene(&a, &b), "the cone reads back equal")
		scene.destroy(&b)
	}
}
