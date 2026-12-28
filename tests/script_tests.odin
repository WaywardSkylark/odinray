// SPDX-License-Identifier: GPL-2.0-or-later
// --do: the window's tools from a script.
package tests

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:games/quake3"
import "src:meshio"
import "src:scene"
import "src:scenefile"
import "src:texture"

@(private = "file")
Run :: struct { s: scene.Scene, h: scene.History, sc: app.Script, message: string, ok: bool }

@(private = "file")
run :: proc(r: ^Run, text: string, as_json := false) {
	r.s = scene.default_scene()
	r.sc = {s = &r.s, h = &r.h, w = 640, h_px = 360, json = as_json}
	r.message, r.ok = app.script_run(&r.sc, "script", text)
}

@(private = "file")
run_end :: proc(r: ^Run) {
	app.script_destroy(&r.sc)
	scene.history_destroy(&r.h)
	scene.destroy(&r.s)
}

@(private = "file")
thing :: proc(s: ^scene.Scene, name: string) -> ^scene.Node {
	for &n in s.nodes do if !n.hidden && n.name == name do return &n
	return nil
}

@(private = "file")
CRATE :: `
# a crate with bevelled edges and a lid that stands up, and a cup on it
new
add box "Big crate" 1 1 1 at 0 0.5 0
look "Big crate" 0.6 0.4 0.2 rough 0.8
pick "Big crate" edges sharp 60
bevel 0.05
pick "Big crate" faces facing 0 1 0 10
inset
extrude 0.1
lathe Cup 12 0,0 0.2,0 0.25,0.4 at 0 1.1 0 turn 30
wear Cup "Big crate"
join "Big crate" Cup
rename "Big crate" Crate
check Crate
`

@(test)
a_script_makes_checks_saves_and_exports :: proc(t: ^testing.T) {
	dir := test_temp_path(t)
	r: Run
	defer run_end(&r)
	run(&r, fmt.tprintf("%sexport Crate %s/crate.md3\nexport Crate %s/crate.glb\nexport Crate %s/crate.obj\n", CRATE, dir, dir, dir))
	if !testing.expect(t, r.ok, r.message) do return
	testing.expectf(t, r.sc.faults == 0, "nothing is wrong with it: %s", strings.to_string(r.sc.out))
	testing.expect(t, thing(&r.s, "Ground") == nil && thing(&r.s, "Cup") == nil, "new empties the scene, join takes the other away")
	testing.expect(t, !os.exists(fmt.tprintf("%s/crate.md3", dir)), "nothing is written before the script has ended")
	message, ok := app.script_write(&r.sc)
	testing.expect(t, ok, message)
	n := thing(&r.s, "Crate")
	lo, hi, _ := app.node_bounds(&r.s, n.id)
	testing.expectf(t, abs(lo.y) < 1e-4 && abs(hi.y - 1.5) < 1e-4 && abs(hi.x - 0.5) < 1e-4, "it stands where it was put, from %v to %v", lo, hi)
	triangles := scene.node_triangle_count(&r.s, n.id)

	data, err := os.read_entire_file(fmt.tprintf("%s/crate.md3", dir), context.allocator)
	defer delete(data)
	testing.expect(t, err == nil && os.exists(fmt.tprintf("%s/crate.tga", dir)), "the MD3 and its picture are there")
	m, read, why := quake.read_md3(data)
	defer scene.mesh_destroy(&m)
	testing.expectf(t, read && len(m.faces) == triangles, "the MD3 has the %d triangles, got %d %s", triangles, len(m.faces), why)
	testing.expect(t, os.exists(fmt.tprintf("%s/crate.glb", dir)) && os.exists(fmt.tprintf("%s/crate.obj", dir)), "the others are there")

	// Saved and opened again it is the same.
	path := fmt.tprintf("%s/crate.odinray", dir)
	testing.expect(t, meshio.save_scene_meshes(&r.s, path) && scenefile.save(path, &r.s), "it saves")
	back: scene.Scene
	defer scene.destroy(&back)
	opened, said := scenefile.load(path, &back)
	defer delete(said)
	if !testing.expect(t, opened, said) do return
	b := thing(&back, "Crate")
	if !testing.expect(t, b != nil, "it is there by its name") do return
	blo, bhi, _ := app.node_bounds(&back, b.id)
	near :: proc(a, b: [3]f32) -> bool { return abs(a.x - b.x) < 1e-4 && abs(a.y - b.y) < 1e-4 && abs(a.z - b.z) < 1e-4 }
	testing.expectf(t, near(lo, blo) && near(hi, bhi) && scene.node_triangle_count(&back, b.id) == triangles, "the same size and triangles, got %v to %v", blo, bhi)
	testing.expect(t, near(back.materials[b.material].color, {0.6, 0.4, 0.2}), "and the same look")
	// Every command can be undone, down to the scene it began with.
	for scene.undo(&r.s, &r.h) {}
	testing.expect(t, thing(&r.s, "Ground") != nil && thing(&r.s, "Crate") == nil, "undo brings the first scene back")
}

@(test)
each_mistake_names_its_line_and_what_there_is :: proc(t: ^testing.T) {
	A :: "new\nadd box A 1 1 1\n"
	cases := [][2]string{
		{"jump A", "script:3: there is no command jump"},
		{"add box B 1 1", "script:3: add: size Z is missing"},
		{"add box B 1 1 0", "size Z goes from"},
		{"add box B 1 1 nan", "is no number: nan"},
		{"add box B 1 1 x", "is no number: x"},
		{"add box A 1 1 1", "there is a A already"},
		{"add blob B 1", "not blob"},
		{"add box B 1 1 1 beside A", "not beside"},
		{"add cylinder B 1 1 sides 2", "sides is a whole number from 3"},
		{"sides A 8", "only a sphere"},
		{"lathe B 8 1,0 1", "RADIUS,HEIGHT, not 1"},
		{"lathe B 8 0,0 0,1", "not all on the axis"},
		{"move C 0 0 0", "script:3: there is no C; there is A"},
		{"move A 0 0 0 0", "too much: 0"},
		{"move \"A 0 0 0", "a quote is not closed"},
		{"look A 2 0 0", "red goes from 0 to 1"},
		{"look A 1 0 0 shiny", "not shiny"},
		{"look A 1 0 0 picture no-such.png 1", "no-such.png: "},
		{"extrude 1", "extrude: pick faces first"},
		{"shift 0 1 0", "pick something first"},
		{"pick A edges all\nextrude 1", "script:4: extrude: pick faces first"},
		{"pick A faces within 5 5 5 6 6 6", "none of the 6 faces of A; it reaches from -0.500"},
		{"pick A edges open", "none of the 12 edges of A"},
		{"pick A faces open", "only edges are open"},
		{"pick A faces facing 0 0 0", "no way to face"},
		{"pick A edges all\nfill", "Fill hole needs"},
		{"join A", "is missing"},
		{"join A A", "can't join"},
		{"export A a.stl", ".md3, .glb or .obj"},
		{"export A no-such-folder/a.md3", "no folder no-such-folder"},
		{"pick A faces facing 0 1 0\ndelete\nexport A a.md3", "script:5: export: A has 4 open edges"},
	}
	for c in cases {
		r: Run
		defer run_end(&r)
		run(&r, fmt.tprintf("%s%s\n", A, c[0]))
		testing.expectf(t, !r.ok && strings.contains(r.message, c[1]), "%q says %q, got %q", c[0], c[1], r.message)
	}
	// Two things of one name can't be told apart.
	r: Run
	defer run_end(&r)
	run(&r, A)
	scene.add_node(&r.s, "A", scene.Shape(scene.Sphere{radius = 1}), {}, 0)
	message, ok := app.script_run(&r.sc, "script", "remove A")
	testing.expectf(t, !ok && strings.contains(message, "2 things are called A"), "got %q", message)
}

@(test)
every_tool_works_from_a_script :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	run(&r, `new
add box A 2 2 2
pick A faces facing 1 0 0
subdivide
pick A faces facing 1 0 0
smooth
flat
flip
flip
grow
shrink
shift 0.5 0 0
duplicate
shift 1 0 0
separate Side
add box B 1 1 1
pick B edges within -0.5 0.5 0.5 0.5 0.5 0.5
split
remove B
add box B 1 1 1
pick B edges within -0.5 0.5 0.5 0.5 0.5 0.5
loopcut
pick B faces facing 0 0 1
delete
pick B edges open
fill
pick B faces facing 0 0 1
delete
pick B edges open
extend 0.5
fix B
quads B
weld B
round B
unwrap B
triangles B
optimize B
far B
simplify B 0.5
copy B C
mirror C
turn C 90 10 5
scale C 2
scale C 1 2 1
move C by 0 1 0
add cone D 1 2 sides 8
sides D 12
add torus E 1 0.2
add sphere F 1
look F 1 1 1 metal 1 glow 1 0 0
view 30 20 F
list
`)
	testing.expect(t, r.ok, r.message)
	testing.expect(t, thing(&r.s, "Side") != nil && thing(&r.s, "C") != nil, "the parts that were made are there")
}

@(test)
a_check_from_a_script_finds_what_the_box_finds :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	run(&r, "new\nadd box A 1 1 1\npick A faces facing 0 1 0\ndelete\nadd sphere \"Too \\big\" 1 sides 48\nunwrap \"Too \\big\"\ncheck\n", as_json = true)
	if !testing.expect(t, r.ok, r.message) do return
	testing.expectf(t, r.sc.faults == 2, "a hole and a part too big, got %d", r.sc.faults)
	Check :: struct { checks: []struct { name: string, triangles: int, faults: []struct { count: int, what, why: string } } }
	c: Check
	err := json.unmarshal(r.sc.out.buf[:], &c, allocator = context.temp_allocator)
	if !testing.expectf(t, err == nil && len(c.checks) == 2, "JSON of two things: %s", strings.to_string(r.sc.out)) do return
	testing.expect(t, c.checks[0].name == "A" && len(c.checks[0].faults) == 1 && c.checks[0].faults[0].count == 4 && c.checks[0].faults[0].what == "open edges (holes)", "the hole")
	testing.expect(t, c.checks[1].name == "Too \\big" && len(c.checks[1].faults) == 1 && strings.contains(c.checks[1].faults[0].what, "too big for Quake III"), "the part")
	// Optimize answers for it.
	message, ok := app.script_run(&r.sc, "script", "optimize \"Too \\big\"\nclear")
	testing.expectf(t, !ok && strings.contains(message, "script:2"), "got %q", message)
	r.sc.faults = 0
	_, ok = app.script_run(&r.sc, "script", "check \"Too \\big\"")
	testing.expect(t, ok && r.sc.faults == 0, "it is split when it is written")
}

// A model whose parts name shaders, loose and in a package: the pictures are the ones the shaders draw.
@(test)
a_name_a_shader_defines_is_no_missing_picture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	SHADER :: "models/hat/Felt\n{\n\t{\n\t\tmap textures/hat/red.tga\n\t}\n}\nmodels/hat/plain\n{\n\t{\n\t\tmap $whiteimage\n\t}\n}\n"
	m := scene.mesh_box({32, 32, 32})
	defer scene.mesh_destroy(&m)
	for g in m.groups do delete(g)
	for g in m.group_images do delete(g)
	clear(&m.groups)
	clear(&m.group_images)
	for name in ([3]string{"felt", "plain", "lost"}) {
		append(&m.groups, strings.clone(name))
		append(&m.group_images, fmt.aprintf("models/hat/%s", name))
	}
	for &f, i in m.faces do f.group = u16(i % 3)
	model, made, why := quake.write_md3(m, "hat")
	defer delete(model)
	red := quake3.build_solid_tga({1, 0, 0}, 8, 4)
	defer delete(red)
	if !testing.expect(t, made, why) do return
	pk3 := quake3.build_pk3({{name = "models/hat/hat.md3", data = model}, {name = "scripts/hat.shader", data = transmute([]u8)string(SHADER)}, {name = "textures/hat/red.tga", data = red}})
	defer delete(pk3)

	dir := test_temp_path(t)
	for sub in ([5]string{"/models", "/models/hat", "/scripts", "/textures", "/textures/hat"}) do os.make_directory(fmt.tprintf("%s%s", dir, sub))
	loose, pack := fmt.tprintf("%s/models/hat/hat.md3", dir), fmt.tprintf("%s/hat.pk3", dir)
	testing.expect(t, os.write_entire_file(loose, model) == nil && os.write_entire_file(pack, pk3) == nil, "the files are written")
	testing.expect(t, os.write_entire_file(fmt.tprintf("%s/scripts/hat.shader", dir), transmute([]u8)string(SHADER)) == nil, "the script too")
	testing.expect(t, os.write_entire_file(fmt.tprintf("%s/textures/hat/red.tga", dir), red) == nil, "and the picture")

	for path in ([2]string{loose, fmt.tprintf("%s:models/hat/hat.md3", pack)}) {
		s: scene.Scene
		defer scene.destroy(&s)
		id, message := app.import_model(&s, nil, path)
		if !testing.expect(t, id != 0, message) do continue
		ref, _ := app.mesh_ref_of(scene.find_node(&s, id))
		hat := scene.find_mesh(&s, ref.mesh)
		for want, g in ([2][3]u8{{255, 0, 0}, {255, 255, 255}}) {
			tex, ok, said := texture.load_mesh_group(hat, g)
			if path != loose && g == 1 {   // a package's part without a picture wears the look alone
				testing.expect(t, hat.group_images[g] == "", "it names none")
				continue
			}
			testing.expectf(t, ok && tex.pixels[0] == want.r && tex.pixels[1] == want.g, "%s: the picture of %s: %s", path, hat.groups[g], said)
		}
		missing := 0
		for p in texture.scene_pictures(&s) do if p.tex == nil do missing += 1
		testing.expectf(t, missing == (1 if path == loose else 0), "%s: only the name nothing defines is missing, got %d", path, missing)
	}
	s: scene.Scene
	defer scene.destroy(&s)
	id, message := app.import_model(&s, nil, fmt.tprintf("%s:scripts/hat.shader", pack))
	testing.expectf(t, id == 0 && strings.contains(message, "it has models/hat/hat.md3"), "it says what can be read, got %q", message)
}

@(test)
fix_says_how_many_it_took_out :: proc(t: ^testing.T) {
	r: Run
	defer run_end(&r)
	run(&r, "new\nadd box A 1 1 1\npick A faces facing 0 1 0\ndelete\nfix A\nfix A\nlist A\n")
	if !testing.expect(t, r.ok, r.message) do return
	out := strings.to_string(r.sc.out)
	testing.expectf(t, strings.contains(out, "A: 4 fixed, 0 left\nA: 0 fixed, 0 left\n"), "the hole's four edges, then nothing: %s", out)
	testing.expectf(t, strings.contains(out, "1.000 x 1.000 x 1.000 scene units"), "the size names its unit: %s", out)
}
