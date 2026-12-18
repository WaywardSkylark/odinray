// SPDX-License-Identifier: GPL-2.0-or-later
// Lamp things: they light the raytracer and the viewport, cast shadows, save, undo, pick and export.
package tests

import "core:math"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:raster"
import "src:scene"
import "src:scenefile"
import "src:trace"

// A dark grey floor seen from straight above with no sun and a black sky: only lamps light it.
@(private = "file")
dark_floor :: proc(s: ^scene.Scene) -> scene.Material_ID {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 1.55, distance = 12, fov_y = 1.2}
	s.sky = scene.Sky{}
	mat := scene.add_material(s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	scene.add_node(s, "Floor", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	return mat
}

@(private = "file")
LAMP_W :: 64

// The raytraced brightness (0..255, red channel) of the floor at world x, z.
@(private = "file")
traced_at :: proc(s: ^scene.Scene, out: []u32, x, z: f32) -> int {
	clip := scene.camera_proj(s.camera, 1) * scene.camera_view(s.camera) * [4]f32{x, 0, z, 1}
	px := int((clip.x / clip.w * 0.5 + 0.5) * LAMP_W)
	py := int((0.5 - clip.y / clip.w * 0.5) * LAMP_W)
	return int((out[clamp(py, 0, LAMP_W - 1) * LAMP_W + clamp(px, 0, LAMP_W - 1)] >> 16) & 0xff)
}

@(private = "file")
trace_floor :: proc(s: ^scene.Scene, out: []u32) {
	r := trace.make_renderer(LAMP_W, LAMP_W, false, true, 16)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, s)
	trace.resolve(&r, out)
}

@(test)
lamp_lights_a_floor_and_casts_a_shadow :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := dark_floor(&s)
	out := make([]u32, LAMP_W * LAMP_W)
	defer delete(out)
	trace_floor(&s, out)
	testing.expectf(t, traced_at(&s, out, -3, 0) < 3, "without a lamp the floor is dark, got %d", traced_at(&s, out, -3, 0))

	scene.add_node(&s, "Lamp", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 20, radius = 0.1}), {0, 3, 0}, mat)
	// A box between the lamp and the floor at x = 1.5, 1.5 high: its shadow falls at x = 3.
	scene.add_node(&s, "Blocker", scene.Shape(scene.Box{size = {0.4, 0.4, 0.4}}), {1.5, 1.5, 0}, mat)
	trace_floor(&s, out)
	lit, shaded := traced_at(&s, out, -3, 0), traced_at(&s, out, 3, 0)
	testing.expectf(t, lit > 40, "the lamp lights the floor, got %d", lit)
	testing.expectf(t, shaded * 3 < lit, "the box shades the floor behind it: lit %d, shadow %d", lit, shaded)
	near := traced_at(&s, out, -1, 0)
	testing.expectf(t, near > lit, "light falls off with distance: 1 away %d, 3 away %d", near, lit)
}

@(test)
spot_lamp_lights_only_its_cone :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := dark_floor(&s)
	// An unturned spot points down: a 20 degree cone from 3 high reaches about 1.1 across.
	scene.add_node(&s, "Spot", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 20, radius = 0.05, spot = math.to_radians(f32(20))}), {0, 3, 0}, mat)
	out := make([]u32, LAMP_W * LAMP_W)
	defer delete(out)
	trace_floor(&s, out)
	inside, outside := traced_at(&s, out, 0, 0), traced_at(&s, out, -3, 0)
	testing.expectf(t, inside > 40 && outside < 3, "lit inside the cone (%d), dark outside it (%d)", inside, outside)

	// The viewport's shading: the same spot lights the floor under it and not beyond its cone.
	lights := raster.collect_point_lights(&s)
	extra := proc(lights: raster.Point_Lights, at: scene.Vec3) -> f32 { return raster.point_light_at(lights.items[0], at, {0, 1, 0}) }
	testing.expectf(t, lights.count == 1 && lights.glows == 0, "the lamp is a viewport light, and no glowing shape: %v", lights)
	testing.expectf(t, abs(extra(lights, {0, 0, 0}) - 1.0 / 9) < 1e-3 && extra(lights, {-3, 0, 0}) == 0,   // 1/d² at 3 below
		"the viewport lights inside the cone (%v) and not outside (%v)", extra(lights, {0, 0, 0}), extra(lights, {-3, 0, 0}))
}

@(test)
lamp_saves_loads_undoes_and_picks :: proc(t: ^testing.T) {
	s: scene.Scene
	h: scene.History
	defer scene.destroy(&s)
	defer scene.history_destroy(&h)
	mat := dark_floor(&s)
	want := scene.Lamp{color = {1, 0.5, 0.25}, brightness = 12.5, radius = 0.3, spot = math.to_radians(f32(30))}
	id := scene.add_node_step(&s, &h, "Lamp", want, {1, 2, -1}, mat)
	back: scene.Scene
	defer scene.destroy(&back)
	ok, msg := scenefile.read(scenefile.write(&s, context.temp_allocator), &back)
	testing.expectf(t, ok, "loaded: %s", msg)
	got: scene.Lamp
	for n in back.nodes do if l, is_lamp := n.kind.(scene.Lamp); is_lamp do got = l
	testing.expectf(t, got.color == want.color && abs(got.brightness - 12.5) < 1e-4 && abs(got.radius - 0.3) < 1e-4 &&
		abs(got.spot - want.spot) < 1e-4, "the lamp round trips: %v", got)

	bad: scene.Scene
	defer scene.destroy(&bad)
	text := "odinray scene 1\nnode \"L\" lamp color 1 1 1 brightness 5 radius 0.1 spot 200\n"
	bad_ok, bad_msg := scenefile.read(text, &bad)
	defer delete(bad_msg)
	testing.expectf(t, !bad_ok, "a spot wider than 180 degrees is refused: %s", bad_msg)

	picked, _ := trace.pick(&s, scene.Ray{{1, 10, -1}, {0, -1, 0}})   // straight down onto the bulb
	testing.expectf(t, picked == id, "a click on the bulb picks the lamp, got %v", picked)

	testing.expect(t, scene.undo(&s, &h) && scene.find_node(&s, id).hidden, "adding a lamp is one undo step")
}

@(test)
lamps_export_as_light_entities :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.6, 0.6, 0.6}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {8, 0.5, 8}}), {0, -0.25, 0}, mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 2}, mat)
	scene.add_node(&s, "Bulb", scene.Node_Kind(scene.Lamp{color = {1, 0.5, 0}, brightness = 20, radius = 0.1}), {1, 3, 0}, mat)
	scene.add_node(&s, "Spot", scene.Node_Kind(scene.Lamp{color = {1, 1, 1}, brightness = 20, radius = 0.1, spot = math.to_radians(f32(30))}), {-1, 3, 0}, mat)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.lights) == 2, "two lights, got %d", len(lvl.lights))

	q1 := quake.build_map(&lvl, "")
	defer delete(q1.text)
	// 20 brightness at LAMP_LIGHT * 300 light per brightness
	testing.expectf(t, strings.contains(q1.text, "\"light\" \"382\"") && strings.contains(q1.text, "\"_color\" \"255 128 0\""),
		"Quake gets a light with the lamp's brightness and colour:\n%s", q1.text)
	q3 := quake3.build_map(&lvl)
	defer delete(q3.text)
	testing.expectf(t, strings.contains(q3.text, "\"target\" \"odinray_spot_1\"") && strings.contains(q3.text, "\"targetname\" \"odinray_spot_1\"") &&
		strings.contains(q3.text, "\"classname\" \"info_null\""), "Quake III aims the spot at an info_null:\n%s", q3.text)
	testing.expect(t, !strings.contains(q3.text, "odinray_spot_0"), "the all-round lamp has no target")
}
