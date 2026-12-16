// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:maths"
import "src:raster"
import "src:games/quake"
import "src:scene"
import "src:texture"
import "src:trace"

@(private)
TIDY1_PNG22 :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGP4z8DwHwRZGME0AwMAPv8GAPpcE7AAAAAASUVORK5CYII="
@(private)
TIDY1_TGA_ALPHA :: "AAACAAAAAAAAAAAAAgACACAIAAD/AAAA//8AAP8AAAD//wAAAAAAAAAAVFJVRVZJU0lPTi1YRklMRS4A"

@(private)
tidy1_quad_scene :: proc(source, image: string) -> (s: scene.Scene, out: []u32) {
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 4, fov_y = 0.785398}
	s.sky = scene.Sky{top = {0, 0, 0}, horizon = {0, 0, 0}}
	append(&s.lights, scene.Light{dir = maths.normalize({0, 0, 1}), color = {1, 1, 1}})
	mat := scene.add_material(&s, scene.Material{color = {1, 1, 1}, roughness = 1})
	m: scene.Mesh
	m.source = strings.clone(source)
	append(&m.positions, {-1,-1,0}, {1,-1,0}, {1,1,0}, {-1,1,0})
	_ = scene.mesh_add_face(&m, {0,1,2,3}, [][2]f32{{0,1},{1,1},{1,0},{0,0}}, 0)
	append(&m.groups, strings.clone("surface"))
	append(&m.group_images, strings.clone(image))
	quake.mesh_shader_cutouts(&m)   // as loading the model does
	quake.resolve_model_images(&m)
	mid := scene.add_mesh(&s, m)
	scene.add_node(&s, "Quad", scene.Shape(scene.Mesh_Ref{mesh = mid}), {0, 0, 0}, mat)
	out = make([]u32, 64 * 64)
	r := trace.make_renderer(64, 64, false, true, 1)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	trace.resolve(&r, out)
	trace.destroy(&r)
	return
}

@(private)
tidy1_pixel :: proc(out: []u32, s: ^scene.Scene, p: maths.Vec3) -> [3]u32 {
	vp := linalg.matrix_mul(scene.camera_proj(s.camera, 1), scene.camera_view(s.camera))
	xy, _, _ := raster.project(vp, p, 64, 64)
	c := out[int(xy.y) * 64 + int(xy.x)]
	return {(c >> 16) & 0xff, (c >> 8) & 0xff, c & 0xff}
}

@(test)
trace_drops_mesh_geometries_when_texture_cache_generation_changes :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-tidy1-gen"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	png := strings.concatenate({root, "/tex.png"}, context.temp_allocator)
	defer os.remove(png)
	data, _ := base64.decode(TIDY1_PNG22, base64.DEC_TABLE, context.temp_allocator)
	testing.expect(t, os.write_entire_file(png, data) == nil, "texture written")

	s, out := tidy1_quad_scene("", png)
	defer scene.destroy(&s)
	defer delete(out)
	r := trace.make_renderer(32, 32, false, true, 1)
	defer trace.destroy(&r)
	for !trace.done(&r) do _ = trace.step(&r, &s)
	testing.expectf(t, len(r.mesh_cache) == 1, "one cached geometry: %d", len(r.mesh_cache))
	if len(r.mesh_cache) == 0 do return
	old_geom := r.mesh_cache[0].geom
	old_gen := old_geom.tex_generation
	testing.expect(t, old_geom.textures[0] != nil, "geometry holds the loaded texture")
	gen_before := texture.texture_cache_generation()

	// Clearing the cache frees the texture pointer; the raytracer must not reuse the geometry.
	texture.texture_cache_clear()
	testing.expect(t, texture.texture_cache_generation() != gen_before, "cache generation advanced")
	changed := trace.step(&r, &s)
	testing.expect(t, changed, "texture generation change restarts the renderer")
	for !trace.done(&r) do _ = trace.step(&r, &s)
	cur_gen := texture.texture_cache_generation()
	found_new := false
	stale := 0
	for c in r.mesh_cache {
		if c.geom.tex_generation == cur_gen {
			found_new = true
			testing.expectf(t, c.geom != old_geom && c.geom.textures[0] != nil, "new geometry loaded a fresh texture")
		} else if c.geom.tex_generation == old_gen {
			stale += 1
		}
	}
	testing.expectf(t, found_new && stale == 0, "old geometry dropped, new geometry current (stale=%d)", stale)
	// Render still works after the rebuild.
	trace.resolve(&r, out)
	red := tidy1_pixel(out, &s, {-0.5, 0.5, 0})
	// 32x32 resolved into 64x64 out? resolve writes out_w/out_h; check a non-black centre.
	testing.expectf(t, red[0] > 80, "render after rebuild has colour: %v", red)
}

@(private)
tidy1_write_shader_assets :: proc(root: string) -> (model: string, err: bool) {
	scripts := strings.concatenate({root, "/scripts"}, context.temp_allocator)
	models := strings.concatenate({root, "/models"}, context.temp_allocator)
	players := strings.concatenate({models, "/players"}, context.temp_allocator)
	tdir := strings.concatenate({players, "/test"}, context.temp_allocator)
	_ = os.make_directory(scripts); _ = os.make_directory(models); _ = os.make_directory(players); _ = os.make_directory(tdir)
	script := `// alpha test shaders
models/players/test/cut
{
    {
        map models/players/test/cut.tga
        alphaFunc GE128
    }
}
models/players/test/plain
{
    {
        map models/players/test/plain.tga
    }
}
models/players/test/gt
{
    {
        alphaFunc GT0
    }
}
models/players/test/lt
{
    {
        alphaFunc LT128
    }
}
`
	_ = os.write_entire_file(strings.concatenate({scripts, "/test.shader"}, context.temp_allocator), transmute([]u8)script)
	model = strings.concatenate({tdir, "/model.md3"}, context.temp_allocator)
	_ = os.write_entire_file(model, transmute([]u8)string(""))
	tga, derr := base64.decode(TIDY1_TGA_ALPHA, base64.DEC_TABLE, context.temp_allocator)
	if derr != nil do return model, true
	_ = os.write_entire_file(strings.concatenate({tdir, "/cut.tga"}, context.temp_allocator), tga)
	_ = os.write_entire_file(strings.concatenate({tdir, "/plain.tga"}, context.temp_allocator), tga)
	_ = os.write_entire_file(strings.concatenate({tdir, "/gt.tga"}, context.temp_allocator), tga)
	_ = os.write_entire_file(strings.concatenate({tdir, "/lt.tga"}, context.temp_allocator), tga)
	return model, false
}

@(private)
tidy1_remove_shader_assets :: proc(root: string) {
	scripts := strings.concatenate({root, "/scripts"}, context.temp_allocator)
	models := strings.concatenate({root, "/models"}, context.temp_allocator)
	players := strings.concatenate({models, "/players"}, context.temp_allocator)
	tdir := strings.concatenate({players, "/test"}, context.temp_allocator)
	os.remove(strings.concatenate({scripts, "/test.shader"}, context.temp_allocator))
	os.remove(strings.concatenate({tdir, "/model.md3"}, context.temp_allocator))
	os.remove(strings.concatenate({tdir, "/cut.tga"}, context.temp_allocator))
	os.remove(strings.concatenate({tdir, "/plain.tga"}, context.temp_allocator))
	os.remove(strings.concatenate({tdir, "/gt.tga"}, context.temp_allocator))
	os.remove(strings.concatenate({tdir, "/lt.tga"}, context.temp_allocator))
	os.remove(tdir); os.remove(players); os.remove(models); os.remove(scripts)
}

@(test)
quake_cutouts_come_from_shader_scripts :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	root := strings.concatenate({os.temp_directory(context.temp_allocator) or_else "", "/odinray-tidy1-game"}, context.temp_allocator)
	_ = os.make_directory(root)
	defer os.remove(root)
	model, werr := tidy1_write_shader_assets(root)
	defer tidy1_remove_shader_assets(root)
	testing.expect(t, !werr, "shader test assets written")

	// Worked out once at load time into plain per-part settings.
	m: scene.Mesh
	defer scene.mesh_destroy(&m)
	m.source = strings.clone(model)
	for name in ([5]string{"cut", "gt", "lt", "plain", "missing"}) {
		append(&m.groups, strings.clone("surface"))
		append(&m.group_images, strings.concatenate({"models/players/test/", name}))
	}
	quake.mesh_shader_cutouts(&m)
	testing.expectf(t, m.group_alpha_cutoff[0] == 128.0 / 255.0 && !m.group_alpha_invert[0], "GE128 shader recognised")
	testing.expectf(t, m.group_alpha_cutoff[1] == 1.0 / 512.0 && !m.group_alpha_invert[1], "GT0 shader recognised")
	testing.expectf(t, m.group_alpha_cutoff[2] == 128.0 / 255.0 && m.group_alpha_invert[2], "LT128 shader recognised")
	testing.expectf(t, m.group_alpha_cutoff[3] == 0, "script without alphaFunc is opaque")
	testing.expectf(t, m.group_alpha_cutoff[4] == 0, "no script is opaque")

	// GE128: transparent left pixels are cut out, opaque right pixels draw.
	gs, gout := tidy1_quad_scene(model, "models/players/test/cut")
	defer scene.destroy(&gs)
	defer delete(gout)
	left := tidy1_pixel(gout, &gs, {-0.5, 0.5, 0})
	right := tidy1_pixel(gout, &gs, {0.5, 0.5, 0})
	testing.expectf(t, left[0] < 40 && left[1] < 40 && left[2] < 40, "GE128 cuts transparent pixels: %v", left)
	testing.expectf(t, right[0] > 150 && right[1] < 100 && right[2] < 100, "GE128 draws opaque pixels: %v", right)

	// A shader without alphaFunc (and no pixel guess) stays opaque, showing the transparent pixel's RGB.
	ps, pout := tidy1_quad_scene(model, "models/players/test/plain")
	defer scene.destroy(&ps)
	defer delete(pout)
	pleft := tidy1_pixel(pout, &ps, {-0.5, 0.5, 0})
	testing.expectf(t, pleft[0] > 150 && pleft[1] < 100 && pleft[2] < 100, "no alphaFunc leaves the skin opaque: %v", pleft)

	// LT128 is the inverse test: transparent pixels pass, opaque pixels are cut.
	ls, lout := tidy1_quad_scene(model, "models/players/test/lt")
	defer scene.destroy(&ls)
	defer delete(lout)
	lleft := tidy1_pixel(lout, &ls, {-0.5, 0.5, 0})
	lright := tidy1_pixel(lout, &ls, {0.5, 0.5, 0})
	testing.expectf(t, lleft[0] > 150 && lleft[1] < 100 && lleft[2] < 100, "LT128 keeps low alpha: %v", lleft)
	testing.expectf(t, lright[0] < 40 && lright[1] < 40 && lright[2] < 40, "LT128 cuts high alpha: %v", lright)
}
