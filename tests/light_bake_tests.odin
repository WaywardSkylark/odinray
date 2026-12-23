// SPDX-License-Identifier: GPL-2.0-or-later
// Lightmaps baked by odinray's raytracer for Quake III Arena and OpenArena levels.
package tests

import "core:fmt"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "core:time"
import app "src:."
import "src:games/quake"
import "src:games/quake3"
import "src:levels"
import "src:scene"
import "src:trace"

@(private = "file")
SIZE :: quake3.LIGHTMAP_SIZE

// A triangle with corners at texels (10,10), (42,10), (10,42): 528 texel centres lie inside it,
// and the pad adds only texels within half a texel of its edges.
@(test)
lightmap_texels_cover_a_triangle_exactly :: proc(t: ^testing.T) {
	set := make([]u8, SIZE * SIZE)
	defer delete(set)
	texels := make([]quake3.Lightmap_Texel, SIZE * SIZE)
	defer delete(texels)
	v :: proc(x, y: f32) -> quake3.Lm_Vert {
		return {pos = {x, y, 0}, normal = {0, 0, 1}, st = {x / SIZE, y / SIZE}}
	}
	quake3.rasterize_lightmap_triangle(0, set, texels, v(10, 10), v(42, 10), v(10, 42))
	inside, pad := 0, 0
	for y in 0 ..< SIZE do for x in 0 ..< SIZE {
		cx, cy := f32(x) + 0.5, f32(y) + 0.5
		in_tri := cx >= 10 && cy >= 10 && cx + cy <= 52
		i := y * SIZE + x
		switch set[i] {
		case 2:
			inside += 1
			testing.expectf(t, in_tri, "texel %d,%d marked inside but its centre is outside", x, y)
		case 1:
			pad += 1
			testing.expectf(t, !in_tri, "texel %d,%d is inside but marked as pad", x, y)
			// Within half a texel of the triangle.
			dx := max(10 - cx, 0)
			dy := max(10 - cy, 0)
			dh := max((cx + cy - 52) / math.SQRT_TWO, 0)
			testing.expectf(t, max(dx, dy, dh) <= 0.5 + 1e-4, "pad texel %d,%d is too far from the triangle", x, y)
		case 0:
			testing.expectf(t, !in_tri, "texel %d,%d is inside but not marked", x, y)
		}
		if set[i] != 0 {
			// Its point is on the triangle (pad texels are clamped onto it), mapped to odinray space.
			q := quake.to_quake(texels[i].point)
			testing.expectf(t, q.x >= 10 - 1e-3 && q.y >= 10 - 1e-3 && q.x + q.y <= 52 + 1e-3, "texel %d,%d point %v is off the triangle", x, y, q)
			testing.expectf(t, abs(texels[i].normal.y - 1) < 1e-5, "Quake +Z is odinray +Y, got %v", texels[i].normal)
		}
	}
	testing.expect_value(t, inside, 528)
	testing.expect(t, pad > 0)
}

@(test)
lightmap_coordinates_round_trip :: proc(t: ^testing.T) {
	for p in ([?]scene.Vec3{{0, 0, 0}, {1.5, -2, 3.25}, {-7, 0.125, -0.5}}) {
		back := quake.from_quake(quake.to_quake(p))
		testing.expectf(t, abs(back.x - p.x) + abs(back.y - p.y) + abs(back.z - p.z) < 1e-5, "%v came back as %v", p, back)
		d := quake.from_quake_dir(quake.to_quake_dir(p))
		testing.expectf(t, d == p, "direction %v came back as %v", p, d)
	}
	// 32 Quake units are one odinray unit; Quake's up (+Z) is odinray's up (+Y).
	testing.expect_value(t, quake.from_quake({0, 0, 32}), scene.Vec3{0, 1, 0})
	testing.expect_value(t, quake.from_quake({0, 32, 0}), scene.Vec3{0, 0, -1})
}

@(private = "file")
Bake_Test :: struct { baker: ^trace.Baker, calls: int }

@(private = "file")
bake_with_tracer :: proc(user: rawptr, points, normals: []scene.Vec3, out: []scene.Vec3) -> bool {
	b := (^Bake_Test)(user)
	b.calls += 1
	return trace.bake_points(b.baker, points, normals, out)
}

@(private = "file")
lightmap_lump :: proc(path: string) -> []u8 {
	data, err := os.read_entire_file(path, context.temp_allocator)
	if err != nil do return nil
	_, lumps, ok := quake3.read_bsp_header(data)
	if !ok do return nil
	l := lumps[quake3.LIGHTMAP_LUMP]
	return data[l.offset:l.offset + l.length]
}

// The Level room, exported with its lightmaps baked by the raytracer (few rays, so it is quick):
// the lump changes from q3map2's, two bakes agree byte for byte, and q3map2 still reads the BSP.
@(test)
light_bake_level_room_bakes_and_reads_back :: proc(t: ^testing.T) {
	q3map2 := quake.find_q3map2_bin()
	if q3map2 == "" do return
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	h: scene.History
	defer scene.history_destroy(&h)
	// A black room keeps the bake to direct light, like q3map2's direct-only room, so the two
	// lightmaps can be compared by stored brightness despite their different byte encodings.
	wall := scene.add_material(&s, scene.Material{color = {0.02, 0.02, 0.02}, roughness = 0.85})
	_ = scene.add_room_node(&s, &h, {0, 0, 0}, wall)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := test_temp_path(t, "odinray-light-bake")   // per run: suites sharing a machine must not share it
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	plain := strings.concatenate({root, "/plain/room.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, plain, "", .Quake3)
	testing.expectf(t, ok, "q3map2 export: %s", msg)
	delete(msg)
	b := Bake_Test{baker = trace.bake_prepare(&s, 4)}
	defer trace.bake_free(b.baker)
	baked := [2]string{strings.concatenate({root, "/baked-a/room.bsp"}, context.temp_allocator), strings.concatenate({root, "/baked-b/room.bsp"}, context.temp_allocator)}
	for k in 0 ..< 2 {
		ok, msg = quake3.export_level(&lvl, baked[k], "", .Quake3, nil, {bake = bake_with_tracer, user = &b})
		testing.expectf(t, ok, "baked export: %s", msg)
		delete(msg)
	}
	testing.expect_value(t, b.calls, 2)
	a, one, two := lightmap_lump(plain), lightmap_lump(baked[0]), lightmap_lump(baked[1])
	testing.expect(t, len(a) > 0 && len(a) == len(one) && len(one) == len(two), "same lightmap pages in all three")
	testing.expect(t, string(one) != string(a), "the baked lightmaps differ from q3map2's")
	// The room's lamp lights it about as brightly as q3map2 lights it from the same lamp.
	// q3map2 writes linear bytes while the released bake stores half-sRGB, so encode q3map2's
	// bytes the same way before comparing the stored lightmaps.
	mean_half :: proc(lump: []u8, from_linear: bool) -> f64 {
		sum, n := 0.0, 0
		for i in 0 ..< len(lump) {
			v := int(lump[i])
			if from_linear && v > 0 {
				c := f64(v) / 255.0
				s := c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1 / 2.4) - 0.055
				sum += s * 0.5 * 255
				n += 1
			} else if !from_linear && v > 0 {
				sum += f64(v)
				n += 1
			}
		}
		return sum / f64(max(n, 1))
	}
	ratio := mean_half(one, false) / max(mean_half(a, true), 1e-9)
	testing.expectf(t, ratio > 0.8 && ratio < 1.2, "baked room brightness is %.2f of q3map2's", ratio)
	testing.expect(t, string(one) == string(two), "a fixed seed bakes the same bytes twice")
	// q3map2 reads the baked BSP back and writes its lightmaps out.
	state, _, errout, err := os.process_exec({working_dir = root, command = {q3map2, "-game", "quake3", "-export", baked[0]}}, context.temp_allocator)
	testing.expectf(t, err == nil && state.exit_code == 0, "q3map2 -export: %v, exit %d: %s", err, state.exit_code, string(errout))
	testing.expect(t, os.exists(strings.concatenate({root, "/baked-a/room/lightmap_0000.tga"}, context.temp_allocator)), "q3map2 wrote lightmap_0000.tga from the baked BSP")
}

// Boxes whose sides q3map2 rounds into them, by 0.05 of a unit, are lit all over in a baked level; and the
// bots' .aas belongs to the finished .bsp: the game compares its checksum.
@(test)
baked_quake3_level_has_no_black_walls_and_keeps_its_bots :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" do return
	s := scene.default_scene()
	defer scene.destroy(&s)
	for &n in s.nodes do n.hidden = true
	h: scene.History
	defer scene.history_destroy(&h)
	white := scene.add_material(&s, scene.Material{color = {0.8, 0.8, 0.8}, roughness = 0.85})
	_ = scene.add_room_node(&s, &h, {0, 0, 0}, white)
	for at in ([]scene.Vec3{{-1.2, 0.8, 0.5}, {1.2, 0.8, -0.5}}) do scene.add_node(&s, "Box", scene.Shape(scene.Box{size = {1.2, 1.2, 1.2}}), at, white)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	root := test_temp_path(t, "odinray-black-walls")
	b := Bake_Test{baker = trace.bake_prepare(&s, 8)}
	defer trace.bake_free(b.baker)
	out := strings.concatenate({root, "/room.bsp"}, context.temp_allocator)
	ok, msg := quake3.export_level(&lvl, out, "", .Quake3, nil, {bake = bake_with_tracer, user = &b})
	testing.expectf(t, ok, "baked export: %s", msg)
	delete(msg)
	data, err := os.read_entire_file(out, context.temp_allocator)
	if !testing.expect(t, err == nil, "the level") do return
	texels, _, found, why := quake3.lightmap_texels(data)
	defer delete(texels)
	testing.expectf(t, found, "%s", why)
	light := lightmap_lump(out)
	sides, black := 0, 0
	for x in texels {
		p := x.point
		if !x.inside || abs(x.normal.y) > 0.5 || abs(p.y - 0.8) > 0.55 || max(abs(p.x), abs(p.z)) > 1.9 do continue   // the boxes' sides
		sides += 1
		at := (x.page * 128 * 128 + x.y * 128 + x.x) * 3
		if light[at] == 0 && light[at + 1] == 0 && light[at + 2] == 0 do black += 1
	}
	testing.expectf(t, sides > 20 && black == 0, "%d of %d texels on the boxes' sides are black", black, sides)

	aas, aas_err := os.read_entire_file(strings.concatenate({root, "/room.aas"}, context.temp_allocator), context.temp_allocator)
	if aas_err != nil do return   // no bspc here
	stored: u32
	for k in 0 ..< 4 do stored |= u32(aas[8 + k] ~ u8(k * 119)) << uint(8 * k)   // the header is scrambled from here on
	testing.expect_value(t, stored, block_checksum(data))
}

// Quake III's checksum of a file: its MD4 (RFC 1320), the four words folded into one.
@(private = "file")
block_checksum :: proc(data: []u8) -> u32 {
	padded := make([dynamic]u8, 0, len(data) + 72, context.temp_allocator)
	append(&padded, ..data)
	append(&padded, 0x80)
	for len(padded) % 64 != 56 do append(&padded, 0)
	for k in 0 ..< 8 do append(&padded, u8(u64(len(data)) * 8 >> uint(8 * k)))
	h := [4]u32{0x67452301, 0xefcdab89, 0x98badcfe, 0x10325476}
	order := [3][16]int{
		{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15},
		{0, 4, 8, 12, 1, 5, 9, 13, 2, 6, 10, 14, 3, 7, 11, 15},
		{0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15},
	}
	turns := [3][4]uint{{3, 7, 11, 19}, {3, 5, 9, 13}, {3, 9, 11, 15}}
	adds := [3]u32{0, 0x5a827999, 0x6ed9eba1}
	for at := 0; at < len(padded); at += 64 {
		a, b, c, d := h[0], h[1], h[2], h[3]
		for r in 0 ..< 3 do for i in 0 ..< 16 {
			f := (b & c) | (~b & d)
			if r == 1 do f = (b & c) | (b & d) | (c & d)
			if r == 2 do f = b ~ c ~ d
			w: u32
			for k in 0 ..< 4 do w |= u32(padded[at + order[r][i] * 4 + k]) << uint(8 * k)
			sum := a + f + w + adds[r]
			turn := turns[r][i % 4]
			a, b, c, d = d, sum << turn | sum >> (32 - turn), b, c
		}
		h += {a, b, c, d}
	}
	return h[0] ~ h[1] ~ h[2] ~ h[3]
}

// A lamp's Quake light follows its glowing area as well as its emission, as the raytracer's light does.
@(test)
lamp_light_follows_glowing_area :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	glow := scene.add_material(&s, scene.Material{color = {1, 1, 1}, emission = {40, 20, 10}})
	scene.add_node(&s, "Small", scene.Shape(scene.Sphere{radius = 0.5}), {0, 1, 0}, glow)
	scene.add_node(&s, "Big", scene.Shape(scene.Sphere{radius = 1}), {5, 1, 0}, glow)
	scene.add_node(&s, "Panel", scene.Shape(scene.Box{size = {2, 0.1, 1}}), {-5, 3, 0}, glow)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expect_value(t, len(lvl.lights), 3)
	if len(lvl.lights) != 3 do return
	small := 40 * math.PI * levels.LIGHT_PER_AREA
	testing.expectf(t, abs(lvl.lights[0].brightness - small) < 1e-4, "radius 0.5, emission 40: brightness %v", lvl.lights[0].brightness)
	testing.expectf(t, abs(lvl.lights[1].brightness - small * 4) < 1e-3, "twice the radius, four times the light: %v", lvl.lights[1].brightness)
	area := f32(2 * (2 * 0.1 + 0.1 * 1 + 1 * 2))
	testing.expectf(t, abs(lvl.lights[2].brightness - 40 * area * levels.LIGHT_PER_AREA) < 1e-3, "box lamp by its area: %v", lvl.lights[2].brightness)
}

@(private = "file")
stop_bake :: proc(step, total: int, label: string) -> bool { return false }

// Cancel during the bake: the export's progress hook says stop, and the bake ends within a
// moment with nothing claimed done, instead of lighting every point first.
@(test)
light_bake_stops_when_the_export_is_canceled :: proc(t: ^testing.T) {
	s := scene.default_scene()
	defer scene.destroy(&s)
	b := trace.bake_prepare(&s)
	defer trace.bake_free(b)
	N :: 200_000   // far more than a moment's work
	points := make([]scene.Vec3, N)
	defer delete(points)
	normals := make([]scene.Vec3, N)
	defer delete(normals)
	out := make([]scene.Vec3, N)
	defer delete(out)
	for i in 0 ..< N {
		points[i] = {f32(i % 100) * 0.05, 0.01, f32(i / 100) * 0.005}
		normals[i] = {0, 1, 0}
	}
	glue := app.Bake_Glue{baker = b, progress = stop_bake}
	start := time.tick_now()
	ok := app.bake_glue(&glue, points, normals, out)
	testing.expect(t, !ok, "the bake reports it was stopped")
	testing.expectf(t, time.tick_since(start) < 3 * time.Second, "and stops within a moment: %v", time.tick_since(start))
}

// Baked light is a surface's own: q3map2 lets evenly lit surfaces share one texel, also when they face
// different ways, which would then all show the light of one of them.
@(test)
baked_surfaces_do_not_share_their_light :: proc(t: ^testing.T) {
	if quake.find_q3map2_bin() == "" {
		fmt.println("note: q3map2 not found in tools/bin; skipping the shared light test")
		return
	}
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	scene.add_node(&s, "Floor", scene.Shape(scene.Box{size = {12, 0.5, 12}}), {0, -0.25, 0}, mat)
	scene.add_node(&s, "Box 1", scene.Shape(scene.Box{size = {1, 2, 1}}), {-2.5, 1, 0}, mat)
	scene.add_node(&s, "Box 2", scene.Shape(scene.Box{size = {1, 2, 1}}), {2.5, 1, 1}, mat)
	scene.add_node(&s, "Start", scene.Node_Kind(scene.Player_Start{}), {0, 0.75, 4}, mat)
	SUN :: scene.Vec3{0.6, 0.8, 0}
	append(&s.lights, scene.Light{dir = SUN, color = {1, 1, 1}})
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	light :: proc(n: scene.Vec3) -> scene.Vec3 { return scene.Vec3(0.05 + 0.5 * max(linalg.dot(n, SUN), 0)) }
	bake :: proc(user: rawptr, points, normals, out: []scene.Vec3) -> bool {
		for n, i in normals do out[i] = light(n)
		return true
	}
	root := test_temp_path(t)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	path := strings.concatenate({root, "/shared.bsp"}, context.temp_allocator)
	ok, message := quake3.export_level(&lvl, path, "", .Quake3, nil, levels.Lightmap_Baker{bake = bake})
	defer delete(message)
	if !testing.expectf(t, ok, "%s", message) do return
	data, err := os.read_entire_file(path, context.temp_allocator)
	_, lumps, header := quake3.read_bsp_header(data)
	if !testing.expect(t, err == nil && header, "a level") do return

	number :: proc(data: []u8, at: int) -> f32 { return transmute(f32)quake.read_le32(data, at) }
	Plane_Of :: struct { normal: scene.Vec3, distance: f32 }
	owners := make(map[[3]int]Plane_Of, context.temp_allocator)
	toward, away := 0, 0
	for at := lumps[13].offset; at < lumps[13].offset + lumps[13].length; at += 104 {
		first, count, page := int(quake.read_le32(data, at + 12)), int(quake.read_le32(data, at + 16)), int(i32(quake.read_le32(data, at + 28)))
		if page < 0 || quake.read_le32(data, at + 8) != 1 do continue
		lo, hi: [2]f32 = SIZE, 0
		plane: Plane_Of
		for v in first ..< first + count {
			p := lumps[10].offset + v * 44
			st := [2]f32{number(data, p + 20), number(data, p + 24)} * SIZE
			lo, hi = linalg.min(lo, st), linalg.max(hi, st)
			plane.normal = {number(data, p + 28), number(data, p + 32), number(data, p + 36)}
			plane.distance = linalg.dot(plane.normal, scene.Vec3{number(data, p), number(data, p + 4), number(data, p + 8)})
		}
		testing.expectf(t, hi.x - lo.x > 0.5 && hi.y - lo.y > 0.5, "a surface has texels of its own: %v to %v", lo, hi)
		for y in int(lo.y) ..= int(hi.y) do for x in int(lo.x) ..= int(hi.x) {
			other, had := owners[{page, x, y}]
			if had do testing.expectf(t, linalg.dot(other.normal, plane.normal) > 0.999 && abs(other.distance - plane.distance) < 0.1, "a texel of two planes: %v and %v", other, plane)
			owners[{page, x, y}] = plane
		}
		facing := quake.from_quake_dir(plane.normal)
		want := levels.lightmap_rgb(light(facing))
		mid := (lo + hi) / 2
		got := data[lumps[14].offset + page * SIZE * SIZE * 3 + (int(mid.y) * SIZE + int(mid.x)) * 3]
		testing.expectf(t, abs(int(got) - int(want.x)) <= 2, "facing %v it has the light of that way: %d, want %d", facing, got, want.x)
		if facing.x > 0.9 do toward += 1
		if facing.x < -0.9 do away += 1
	}
	testing.expectf(t, toward >= 2 && away >= 2, "both boxes' sides are there: %d to the sun, %d from it", toward, away)
}
