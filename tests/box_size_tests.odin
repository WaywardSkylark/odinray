// SPDX-License-Identifier: GPL-2.0-or-later
// A box's width, height and depth, and a tube's or cone's radius and height, set in the Shape
// drawer and kept everywhere a shape is used: the scene file, the raytracer and picking, the
// viewport's triangles, and the brushes every game's export writes.
package tests

import "core:math"
import "core:math/linalg"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import app "src:."
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:maths"
import "src:panellayout"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:trace"
import "src:ui"

// Type a number into the Shape drawer's field at (x, y): press and release on it, type, Enter.
@(private = "file")
type_into :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID, x, y: int, text: string) {
	frame :: proc(c: ^ui.Context, s: ^scene.Scene, h: ^scene.History, id: scene.Node_ID) {
		c.modal = false
		_ = app.shape_tab(c, s, h, id, scene.find_node(s, id))
		ui.overlays(c)
		c.text_input = {}
	}
	c.pointer = ui.Pointer{x = x, y = y, down = true, pressed = true}
	frame(c, s, h, id)
	c.pointer = ui.Pointer{x = x, y = y, released = true}
	frame(c, s, h, id)
	c.pointer = ui.Pointer{x = -1, y = -1}
	c.text_input.bytes = transmute([]u8)text
	frame(c, s, h, id)
	c.text_input.submit = true
	frame(c, s, h, id)
}

@(test)
box_size_fields_in_the_shape_drawer :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	h: scene.History
	defer scene.history_destroy(&h)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	box := scene.add_node(&s, "Wall", scene.Node_Kind(scene.Shape(scene.Box{size = {1.5, 1.5, 1.5}})), {0, 1, 0}, mat)
	tube := scene.add_node(&s, "Post", scene.Node_Kind(scene.Shape(scene.Cylinder{radius = 0.7, height = 2})), {3, 1, 0}, mat)
	ball := scene.add_node(&s, "Ball", scene.Node_Kind(scene.Shape(scene.Sphere{radius = 1})), {-3, 1, 0}, mat)
	scene.find_node(&s, box).xform.scale = {2, 2, 2}
	fb := make([]u32, 200 * 400)
	defer delete(fb)
	c := ui.Context{framebuffer = fb, w = 200, h = 400, pointer = {x = -1, y = -1}}
	X :: panellayout.CONTENT_X
	W :: panellayout.CONTENT_W
	CY :: panellayout.CONTENT_Y
	third, half := W / 3, W / 2
	size_y := CY + 96 + 9

	// Width, height and depth show the size as seen (size x scale); typing one sets that side only.
	type_into(&c, &s, &h, box, X + third + 20, size_y, "0.5")   // Height: a thin platform
	b := scene.find_node(&s, box).kind.(scene.Shape).(scene.Box)
	testing.expectf(t, abs(b.size.y - 0.25) < 1e-5 && b.size.x == 1.5 && b.size.z == 1.5, "H 0.5 at scale 2 makes size y 0.25 alone, got %v", b.size)
	type_into(&c, &s, &h, box, X + 2 * third + 20, size_y, "8")   // Depth
	b = scene.find_node(&s, box).kind.(scene.Shape).(scene.Box)
	testing.expectf(t, abs(b.size.z - 4) < 1e-5 && b.size.x == 1.5, "D 8 at scale 2 makes size z 4, got %v", b.size)
	// Scale still sizes the whole box, keeping its proportions.
	type_into(&c, &s, &h, box, X + 80, CY + 77 + 9, "1")
	n := scene.find_node(&s, box)
	testing.expectf(t, n.xform.scale == {1, 1, 1}, "Scale 1, got %v", n.xform.scale)
	testing.expectf(t, n.kind.(scene.Shape).(scene.Box).size == b.size, "Scale leaves the box's own size")
	// Turn and Tilt share the row below.
	type_into(&c, &s, &h, box, X + 50, CY + 115 + 9, "90")
	turn, _, _ := linalg.euler_angles_yxz_from_quaternion_f32(scene.find_node(&s, box).xform.rotation)
	testing.expectf(t, abs(math.to_degrees(turn) - 90) < 0.01, "Turn 90, got %v", math.to_degrees(turn))

	// A tube: Radius and Height.
	type_into(&c, &s, &h, tube, X + 55, size_y, "0.25")
	type_into(&c, &s, &h, tube, X + half + 55, size_y, "5")
	cyl := scene.find_node(&s, tube).kind.(scene.Shape).(scene.Cylinder)
	testing.expectf(t, abs(cyl.radius - 0.25) < 1e-5 && abs(cyl.height - 5) < 1e-5, "tube radius 0.25 height 5, got %v", cyl)

	// A sphere keeps Scale alone: the size row does nothing.
	before := scene.find_node(&s, ball)^
	type_into(&c, &s, &h, ball, X + 20, size_y, "3")
	after := scene.find_node(&s, ball)
	testing.expect(t, after.kind.(scene.Shape).(scene.Sphere) == before.kind.(scene.Shape).(scene.Sphere) && after.xform == before.xform, "the sphere has no size fields")
}

// A flat box, 4 wide, 0.5 high and 2 deep, at the origin.
@(private = "file")
flat_box_scene :: proc(s: ^scene.Scene) -> scene.Node_ID {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0.5, pitch = 0.4, distance = 8, fov_y = 0.8}
	mat := scene.add_material(s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 0.8})
	return scene.add_node(s, "Platform", scene.Node_Kind(scene.Shape(scene.Box{size = {4, 0.5, 2}})), {0, 0, 0}, mat)
}

@(test)
box_size_saves_renders_and_picks :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	id := flat_box_scene(&s)

	// The scene file keeps all three sides.
	text := scenefile.write(&s, context.temp_allocator)
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(text, &back)
	testing.expectf(t, ok, "reads back: %s", msg)
	if msg != "" do delete(msg)
	nb := scene.find_node(&back, id)
	testing.expect(t, nb != nil && nb.kind.(scene.Shape).(scene.Box).size == {4, 0.5, 2}, "the size survives a save")

	// The raytracer and picking: straight down, the top is hit at 0.25 inside the width, missed outside.
	hit_id, point := trace.pick(&s, maths.Ray{origin = {1.9, 10, 0.9}, dir = {0, -1, 0}})
	testing.expectf(t, hit_id == id && abs(point.y - 0.25) < 1e-3, "hit the top at 0.25, got %d at %v", hit_id, point)
	miss_id, _ := trace.pick(&s, maths.Ray{origin = {2.1, 10, 0}, dir = {0, -1, 0}})
	testing.expect(t, miss_id == 0, "just past the width is a miss")
	side_id, _ := trace.pick(&s, maths.Ray{origin = {0, 10, 1.1}, dir = {0, -1, 0}})
	testing.expect(t, side_id == 0, "just past the depth is a miss")

	// The viewport's triangles span exactly the box.
	tris: [64]raster.World_Tri
	count := 0
	target: raster.Target
	raster.tessellate_node(&s, scene.find_node(&s, id), &target, tris[:], &count, {})
	lo, hi := maths.Vec3{1e9, 1e9, 1e9}, maths.Vec3{-1e9, -1e9, -1e9}
	for tri in tris[:count] do for p in ([3]maths.Vec3{tri.a, tri.b, tri.c}) {
		lo = linalg.min(lo, p)
		hi = linalg.max(hi, p)
	}
	testing.expectf(t, count == 12 && linalg.length(hi - lo - {4, 0.5, 2}) < 1e-4, "12 triangles spanning 4 x 0.5 x 2, got %d spanning %v", count, hi - lo)
}

// The sides of a brush in .map text: for each axis, how far its axis-aligned faces lie apart.
@(private = "file")
brush_spans :: proc(text, material: string) -> (spans: [3]f32, faces: int) {
	lo, hi := [3]f32{1e9, 1e9, 1e9}, [3]f32{-1e9, -1e9, -1e9}
	for line in strings.split_lines(text, context.temp_allocator) {
		tr := strings.trim_space(line)
		if !strings.has_prefix(tr, "(") do continue
		face, ok := quake.read_map_face(tr)
		if !ok || !strings.has_suffix(face.texture, material) do continue
		normal := linalg.normalize(linalg.cross(face.p2 - face.p1, face.p3 - face.p1))
		for axis in 0 ..< 3 do if abs(normal[axis]) > 0.999 {
			lo[axis] = min(lo[axis], face.p1[axis])
			hi[axis] = max(hi[axis], face.p1[axis])
			faces += 1
		}
	}
	for axis in 0 ..< 3 do spans[axis] = hi[axis] - lo[axis]
	return
}

// Every game's export writes the box as a brush 4 x 0.5 x 2 odinray units: 128 x 16 x 64 in
// Quake units, whichever way round each game's axes go.
@(test)
box_size_reaches_every_game_export :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	_ = flat_box_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	want := [3]f32{16, 64, 128}
	check :: proc(t: ^testing.T, game, text, material: string, want: [3]f32) {
		spans, faces := brush_spans(text, material)
		sorted := spans
		slice.sort(sorted[:])
		testing.expectf(t, faces == 6 && linalg.length(sorted - want) < 0.01, "%s: the box brush spans %v with %d faces", game, spans, faces)
	}
	q1 := quake.build_map(&lvl, "box.wad")
	defer delete(q1.text)
	check(t, "q1", q1.text, "mat0", want)
	q2 := quake2.build_map(&lvl)
	defer delete(q2.text)
	check(t, "q2", q2.text, "mat0", want)
	q3 := quake3.build_map(&lvl)   // Quake III and OpenArena write the same .map
	defer delete(q3.text)
	check(t, "q3/oa", q3.text, "mat0", want)
}

// With q3map2 present: the compiled level's solid brush for the box has the same sides.
@(test)
box_size_compiles_solid :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s: scene.Scene
	defer scene.destroy(&s)
	_ = flat_box_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := test_temp_path(t, "odinray-box-size")
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	out := strings.concatenate({root, "/box.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out, "")
	testing.expectf(t, ok, "compiles: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	data, rerr := os.read_entire_file(out, context.temp_allocator)
	if rerr != nil do return
	_, lumps, _ := quake3.read_bsp_header(data)
	lump :: proc(data: []u8, l: quake3.BSP_Lump) -> []u8 { return data[l.offset:][:l.length] }
	planes, brushes, sides := lump(data, lumps[2]), lump(data, lumps[8]), lump(data, lumps[9])
	found := false
	for b in 0 ..< len(brushes) / 12 {
		first, count := int(quake.read_le32(brushes, b * 12)), int(quake.read_le32(brushes, b * 12 + 4))
		lo, hi := [3]f32{1e9, 1e9, 1e9}, [3]f32{-1e9, -1e9, -1e9}
		axial := 0
		for k in first ..< first + count {
			p := int(quake.read_le32(sides, k * 8)) * 16
			normal := [3]f32{quake.read_f32(planes, p), quake.read_f32(planes, p + 4), quake.read_f32(planes, p + 8)}
			dist := quake.read_f32(planes, p + 12)
			for axis in 0 ..< 3 do if abs(normal[axis]) > 0.999 {
				v := dist * normal[axis]
				lo[axis] = min(lo[axis], v)
				hi[axis] = max(hi[axis], v)
				axial += 1
			}
		}
		spans := [3]f32{hi[0] - lo[0], hi[1] - lo[1], hi[2] - lo[2]}
		slice.sort(spans[:])
		if axial == 6 && linalg.length(spans - [3]f32{16, 64, 128}) < 0.01 do found = true
	}
	testing.expect(t, found, "the compiled level has a solid brush 128 x 16 x 64")
}
