// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for per-node game surfaces on plain shapes: solids, maps, WADs, notes and skips.
package tests

import "core:fmt"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake2"
import "src:games/quake3"
import "src:levels"
import "src:scene"

// A plain box for each surface in Game_Surface enum order, material index matching surface index;
// the last is left out.
@(private = "file")
gse_box_scene :: proc(s: ^scene.Scene) {
	for surface in scene.Game_Surface {
		mat := scene.add_material(s, scene.Material{color = {0.3 + f32(int(surface)) * 0.1, 0.5, 0.5}, roughness = 1})
		id := scene.add_node(s, fmt.tprintf("Box%d", int(surface)), scene.Shape(scene.Box{size = {2, 2, 2}}),
			{f32(int(surface)) * 3, 1, 0}, mat)
		scene.find_node(s, id).game_surface = surface
	}
}

@(private = "file")
gse_check_box_solids :: proc(t: ^testing.T, lvl: ^levels.Level) {
	testing.expectf(t, len(lvl.solids) == 5, "five boxes become five solids: %d", len(lvl.solids))
	if len(lvl.solids) != 5 do return
	for surface in scene.Game_Surface do if surface != .Left_Out {
		i := int(surface)
		testing.expectf(t, lvl.solids[i].surface == surface, "solid %d has surface %v, got %v", i, surface, lvl.solids[i].surface)
		want := 0 if surface == .Solid else 1
		testing.expectf(t, lvl.surfaces_used[surface] == want, "surfaces_used[%v] is %d, got %d", surface, want, lvl.surfaces_used[surface])
	}
}

@(private = "file")
gse_mat_index :: proc(texture, prefix: string) -> int {
	if !strings.has_prefix(texture, prefix) do return -1
	rest := texture[len(prefix):]
	if len(rest) != 1 || rest[0] < '0' || rest[0] > '9' do return -1
	return int(rest[0] - '0')
}

@(test)
game_surface_q1_water_map_and_note :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	gse_box_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	gse_check_box_solids(t, &lvl)

	res := quake.build_map(&lvl, "surfaces.wad")
	defer delete(res.text)
	counts := [5]int{}
	water_faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if !testing.expectf(t, ok, "Quake 1 face parses: %s", trimmed) do continue
		switch face.texture {
		case "*water":
			counts[int(scene.Game_Surface.Water)] += 1
			water_faces += 1
		case "mat3":
			testing.expect(t, false, "a water face uses *water rather than mat3")
		case:
			idx := gse_mat_index(face.texture, "mat")
			if idx >= 0 && idx < 5 do counts[idx] += 1
		}
	}
	for surface in scene.Game_Surface do if surface != .Left_Out {
		i := int(surface)
		testing.expectf(t, counts[i] == 6, "Quake 1 box %v has six faces, got %d", surface, counts[i])
	}
	testing.expectf(t, water_faces == 6, "Quake 1 water box has six *water faces, got %d", water_faces)

	at := strings.index(res.text, "\"classname\" \"func_illusionary\"")
	first := strings.index(res.text, " mat1 ")
	testing.expect(t, at > 0 && first > at && strings.count(res.text[at:], " mat1 ") == 6, "the box without collision is an entity of its own")

	note := quake.skipped_surface_note(&lvl)
	defer if note != "" do delete(note)
	testing.expectf(t, note == "surfaces skipped: ladder, slick", "Quake 1 note: %q", note)
}

@(test)
game_surface_q1_wad_adds_water_only_when_used :: proc(t: ^testing.T) {
	pal := quake.fallback_palette()
	s: scene.Scene
	defer scene.destroy(&s)
	gse_box_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	wad := quake.build_wad(&lvl, pal)
	defer delete(wad)
	header, hok := quake.read_wad2_header(wad)
	testing.expect(t, hok, "water WAD header reads back")
	if hok {
		testing.expectf(t, header.lumps == len(lvl.materials) + 2, "five materials, sky and *water: %d lumps", header.lumps)
		water_lumps := 0
		for i in 0 ..< header.lumps {
			lump, lok := quake.read_wad2_lump(wad, i)
			if lok && lump.name == "*water" do water_lumps += 1
		}
		testing.expectf(t, water_lumps == 1, "the water level WAD has one *water miptex, got %d", water_lumps)
	}

	// A default solid level keeps its old lump count and has no *water miptex.
	solid_scene: scene.Scene
	defer scene.destroy(&solid_scene)
	mat := scene.add_material(&solid_scene, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	scene.add_node(&solid_scene, "SolidBox", scene.Shape(scene.Box{size = {2, 2, 2}}), {0, 1, 0}, mat)
	solid_lvl := levels.describe_scene(&solid_scene)
	defer levels.destroy_level(&solid_lvl)
	solid_wad := quake.build_wad(&solid_lvl, pal)
	defer delete(solid_wad)
	solid_header, solid_ok := quake.read_wad2_header(solid_wad)
	testing.expect(t, solid_ok, "solid WAD header reads back")
	if solid_ok {
		testing.expectf(t, solid_header.lumps == 2, "one material and sky keep two lumps, got %d", solid_header.lumps)
		for i in 0 ..< solid_header.lumps {
			lump, lok := quake.read_wad2_lump(solid_wad, i)
			if lok do testing.expectf(t, lump.name != "*water", "a solid level WAD has no *water lump: %s", lump.name)
		}
	}
	solid_note := quake.skipped_surface_note(&solid_lvl)
	defer if solid_note != "" do delete(solid_note)
	testing.expectf(t, solid_note == "", "a solid level has no Quake 1 surface note: %q", solid_note)
}

@(test)
game_surface_q2_surface_tails_and_note :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	gse_box_scene(&s)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	gse_check_box_solids(t, &lvl)

	res := quake2.build_map(&lvl)
	defer delete(res.text)
	counts := [5]int{}
	sky_faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if !testing.expectf(t, ok, "Quake II face parses: %s", trimmed) do continue
		if face.texture == "odinray/sky" {
			sky_faces += 1
			testing.expectf(t, face.has_extras && face.contents == 0 && face.surface == 4 && face.value == 0,
				"Quake II seal sky tail stays 0 4 0: %d %d %d", face.contents, face.surface, face.value)
			continue
		}
		idx := gse_mat_index(face.texture, "odinray/mat")
		if idx < 0 || idx >= 5 {
			testing.expectf(t, false, "unexpected Quake II texture %q", face.texture)
			continue
		}
		counts[idx] += 1
		want_contents, want_surface: int
		switch scene.Game_Surface(idx) {
		case .Solid:        want_contents, want_surface = 0, 0
		case .No_Collision: want_contents, want_surface = 0x8000040, 0   // mist, detail
		case .Left_Out:     testing.expect(t, false, "what is left out is written")
		case .Ladder:       want_contents, want_surface = 0x20000000, 0
		case .Water:        want_contents, want_surface = 32, 8
		case .Slick:        want_contents, want_surface = 0, 2
		}
		testing.expectf(t, face.has_extras && face.contents == want_contents && face.surface == want_surface && face.value == 0,
			"Quake II %v face tail is %d %d 0, got %d %d %d", scene.Game_Surface(idx),
			want_contents, want_surface, face.contents, face.surface, face.value)
	}
	for surface in scene.Game_Surface do if surface != .Left_Out {
		i := int(surface)
		testing.expectf(t, counts[i] == 6, "Quake II box %v has six faces, got %d", surface, counts[i])
	}
	testing.expectf(t, sky_faces == 36, "Quake II seal has 36 sky faces, got %d", sky_faces)

	note := quake2.skipped_surface_note(&lvl)
	defer if note != "" do delete(note)
	testing.expectf(t, note == "", "Quake II takes them all: %q", note)
}

@(test)
game_surface_q2_solid_glass_is_unchanged :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	glass := scene.add_material(&s, scene.Material{color = {0.6, 0.8, 1}, roughness = 0.2, ior = 1.5, transmission = 1})
	scene.add_node(&s, "Pane", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 1, 0}, glass)
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, lvl.surfaces_used[.Solid] == 0, "solid faces are not counted as a non-solid surface: %d", lvl.surfaces_used[.Solid])
	res := quake2.build_map(&lvl)
	defer delete(res.text)
	faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if !ok || face.texture != "odinray/mat0" do continue
		faces += 1
		testing.expectf(t, face.has_extras && face.contents == 2 && face.surface == 16 && face.value == 0,
			"Quake II glass tail stays 2 16 0, got %d %d %d", face.contents, face.surface, face.value)
	}
	testing.expectf(t, faces == 6, "glass box keeps six faces, got %d", faces)
}

@(test)
game_surface_q3_surface_tails_and_note :: proc(t: ^testing.T) {
	// One material on all five surfaces, so the surface suffix alone names each variant shader.
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.6}, roughness = 1})
	for surface in scene.Game_Surface do if surface != .Left_Out {
		id := scene.add_node(&s, fmt.tprintf("Box%d", int(surface)), scene.Shape(scene.Box{size = {2, 2, 2}}),
			{f32(int(surface)) * 3, 1, 0}, mat)
		scene.find_node(&s, id).game_surface = surface
	}
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	gse_check_box_solids(t, &lvl)

	testing.expectf(t, quake3.q3_surface_suffix(.Solid) == "", "solid has no surface suffix")
	testing.expectf(t, quake3.q3_surface_suffix(.Ladder) == "", "ladder keeps the base material suffix")
	testing.expectf(t, quake3.q3_surface_suffix(.No_Collision) == "_nonsolid", "no collision gets the nonsolid suffix")
	testing.expectf(t, quake3.q3_surface_suffix(.Water) == "_water", "water gets the water suffix")
	testing.expectf(t, quake3.q3_surface_suffix(.Slick) == "_slick", "slick gets the slick suffix")
	testing.expectf(t, quake3.q3_material_surface_map_name("odinray", 0, .Water) == "odinray/mat0_water", "surface map name")
	testing.expectf(t, quake3.q3_material_surface_shader_name("odinray", 0, .Slick) == "textures/odinray/mat0_slick", "surface shader name")

	res := quake3.build_map(&lvl)
	defer delete(res.text)
	base_faces, nonsolid_faces, water_faces, slick_faces := 0, 0, 0, 0
	sky_faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if !testing.expectf(t, ok, "Quake III face parses: %s", trimmed) do continue
		testing.expectf(t, face.has_extras && face.contents == 0 && face.surface == 0 && face.value == 0,
			"Quake III face tail is 0 0 0, got %d %d %d", face.contents, face.surface, face.value)
		testing.expectf(t, !strings.has_prefix(face.texture, "textures/") && !strings.contains(face.texture, ".tga"),
			"Quake III map face uses a relative texture token: %q", face.texture)
		switch face.texture {
		case "odinray/sky":
			sky_faces += 1
		case "odinray/mat0":
			base_faces += 1
		case "odinray/mat0_nonsolid":
			nonsolid_faces += 1
		case "odinray/mat0_water":
			water_faces += 1
		case "odinray/mat0_slick":
			slick_faces += 1
		case:
			testing.expectf(t, false, "unexpected Quake III texture %q", face.texture)
		}
	}
	testing.expectf(t, base_faces == 12, "solid and ladder boxes use base mat0, got %d faces", base_faces)
	testing.expectf(t, nonsolid_faces == 6, "no collision box uses mat0_nonsolid, got %d faces", nonsolid_faces)
	testing.expectf(t, water_faces == 6, "water box uses mat0_water, got %d faces", water_faces)
	testing.expectf(t, slick_faces == 6, "slick box uses mat0_slick, got %d faces", slick_faces)
	testing.expectf(t, sky_faces == 36, "Quake III seal has 36 sky faces, got %d", sky_faces)

	note := quake3.skipped_surface_note(&lvl)
	defer if note != "" do delete(note)
	testing.expectf(t, note == "surfaces skipped: ladder", "Quake III skips ladders: %q", note)

	shader := quake3.build_shader(&lvl)
	defer delete(shader)
	for name in ([3]string{"textures/odinray/mat0_nonsolid\n", "textures/odinray/mat0_water\n", "textures/odinray/mat0_slick\n"}) {
		testing.expectf(t, strings.count(shader, name) == 1, "exactly one %s variant shader", strings.trim_space(name))
	}
	block_at := strings.index(shader, "textures/odinray/mat0_nonsolid\n")
	if block_at >= 0 {
		block := shader[block_at:]
		block = block[:strings.index(block, "\n}\n") + 3]
		testing.expect(t, strings.contains(block, "surfaceparm nonsolid"), "nonsolid variant has surfaceparm nonsolid")
		for want in ([]string{"map $lightmap", "blendFunc GL_DST_COLOR GL_ZERO", "qer_editorimage textures/odinray/mat0.tga"}) {
			testing.expectf(t, strings.contains(block, want), "nonsolid variant has %q:\n%s", want, block)
		}
	}
	block_at = strings.index(shader, "textures/odinray/mat0_slick\n")
	if block_at >= 0 {
		block := shader[block_at:]
		block = block[:strings.index(block, "\n}\n") + 3]
		testing.expect(t, strings.contains(block, "surfaceparm slick"), "slick variant has surfaceparm slick")
		for want in ([]string{"map $lightmap", "blendFunc GL_DST_COLOR GL_ZERO"}) {
			testing.expectf(t, strings.contains(block, want), "slick variant has %q:\n%s", want, block)
		}
	}
	block_at = strings.index(shader, "textures/odinray/mat0_water\n")
	if block_at >= 0 {
		block := shader[block_at:]
		block = block[:strings.index(block, "\n}\n") + 3]
		for want in ([]string{"surfaceparm water", "surfaceparm trans", "surfaceparm nomarks", "surfaceparm nosteps", "qer_trans 0.5", "cull none", "blendFunc blend", "alphaGen const 0.5", "map textures/odinray/mat0.tga"}) {
			testing.expectf(t, strings.contains(block, want), "water variant has %q:\n%s", want, block)
		}
		testing.expect(t, !strings.contains(block, "$lightmap"), "water variant draws its blended stage without a lightmap stage")
	}
}

@(test)
game_surface_plane_slab_and_terrain_prisms_keep_surface :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	plane_id := scene.add_node(&s, "WaterFloor", scene.Shape(scene.Plane{}), {0, 0, 0}, mat)
	scene.find_node(&s, plane_id).game_surface = .Water
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 1, "plane makes one slab: %d", len(lvl.solids))
	if len(lvl.solids) == 1 {
		testing.expect_value(t, lvl.solids[0].surface, scene.Game_Surface.Water)
	}
	testing.expectf(t, lvl.surfaces_used[.Water] == 1, "plane slab counts one water solid: %d", lvl.surfaces_used[.Water])
	res := quake.build_map(&lvl, "")
	defer delete(res.text)
	water_faces := 0
	for line in strings.split_lines(res.text, context.temp_allocator) {
		trimmed := strings.trim_space(line)
		if !strings.has_prefix(trimmed, "(") do continue
		face, ok := quake.read_map_face(trimmed)
		if ok && face.texture == "*water" do water_faces += 1
	}
	testing.expectf(t, water_faces == 6, "plane slab has six *water faces, got %d", water_faces)

	terrain_scene: scene.Scene
	defer scene.destroy(&terrain_scene)
	mat2 := scene.add_material(&terrain_scene, scene.Material{color = {0.4, 0.5, 0.3}, roughness = 1})
	hf := scene.Heightfield{res = {3, 3}, size = {2, 1, 2}, roughness = 0.5}
	hf.samples = make([]f32, 9)
	for i in 0 ..< 9 do hf.samples[i] = f32(i % 3) * 0.25
	terrain_id := scene.add_node(&terrain_scene, "LadderTerrain", scene.Shape(hf), {0, 0, 0}, mat2)
	scene.find_node(&terrain_scene, terrain_id).game_surface = .Ladder
	terrain_lvl := levels.describe_scene(&terrain_scene)
	defer levels.destroy_level(&terrain_lvl)
	testing.expectf(t, len(terrain_lvl.solids) == 8, "3x3 terrain has eight prisms, got %d", len(terrain_lvl.solids))
	testing.expectf(t, terrain_lvl.surfaces_used[.Ladder] == 8, "terrain prisms count as ladder: %d", terrain_lvl.surfaces_used[.Ladder])
	for solid in terrain_lvl.solids {
		testing.expect_value(t, solid.surface, scene.Game_Surface.Ladder)
	}
}

@(test)
game_surface_cylinder_cone_sphere_keep_surface :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.6}, roughness = 1})
	cyl := scene.add_node(&s, "Cyl", scene.Shape(scene.Cylinder{radius = 0.5, height = 2}), {0, 1, 0}, mat)
	scene.find_node(&s, cyl).game_surface = .Water
	cone := scene.add_node(&s, "Cone", scene.Shape(scene.Cone{radius = 0.5, height = 2}), {3, 1, 0}, mat)
	scene.find_node(&s, cone).game_surface = .Ladder
	sphere := scene.add_node(&s, "Sphere", scene.Shape(scene.Sphere{radius = 0.5}), {6, 1, 0}, mat)
	scene.find_node(&s, sphere).game_surface = .Slick
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 3, "cylinder, cone and sphere become three solids: %d", len(lvl.solids))
	if len(lvl.solids) == 3 {
		testing.expect_value(t, lvl.solids[0].surface, scene.Game_Surface.Water)
		testing.expect_value(t, lvl.solids[1].surface, scene.Game_Surface.Ladder)
		testing.expect_value(t, lvl.solids[2].surface, scene.Game_Surface.Slick)
	}
	testing.expect_value(t, lvl.surfaces_used[.Water], 1)
	testing.expect_value(t, lvl.surfaces_used[.Ladder], 1)
	testing.expect_value(t, lvl.surfaces_used[.Slick], 1)
}

@(test)
game_surface_hidden_and_skipped_shapes_are_unchanged :: proc(t: ^testing.T) {
	s: scene.Scene
	defer scene.destroy(&s)
	mat := scene.add_material(&s, scene.Material{color = {0.5, 0.5, 0.5}, roughness = 1})
	hidden_id := scene.add_node(&s, "HiddenWater", scene.Shape(scene.Box{size = {1, 1, 1}}), {0, 1, 0}, mat)
	hidden_node := scene.find_node(&s, hidden_id)
	hidden_node.game_surface = .Water
	hidden_node.hidden = true
	torus_id := scene.add_node(&s, "LadderTorus", scene.Shape(scene.Torus{major = 1, minor = 0.2}), {3, 1, 0}, mat)
	scene.find_node(&s, torus_id).game_surface = .Ladder
	mesh_id := scene.add_mesh(&s, scene.mesh_box({1, 1, 1}))
	mesh_node := scene.add_node(&s, "SlickMesh", scene.Shape(scene.Mesh_Ref{mesh = mesh_id}), {-3, 1, 0}, mat)
	scene.find_node(&s, mesh_node).game_surface = .Slick
	lvl := levels.describe_scene(&s)
	defer levels.destroy_level(&lvl)
	testing.expectf(t, len(lvl.solids) == 1, "the box model is a solid, the hidden box and the torus are not: %d", len(lvl.solids))
	testing.expectf(t, lvl.skipped.tori == 1 && lvl.skipped.meshes == 0, "only the torus is skipped: %v", lvl.skipped)
	testing.expect(t, strings.contains(lvl.skipped_message, "torus"), "and named")
	for surface in scene.Game_Surface {
		testing.expectf(t, lvl.surfaces_used[surface] == (1 if surface == .Slick else 0), "skipped shapes record no %v surface", surface)
	}
	n1 := quake.skipped_surface_note(&lvl)
	defer if n1 != "" do delete(n1)
	n2 := quake2.skipped_surface_note(&lvl)
	defer if n2 != "" do delete(n2)
	n3 := quake3.skipped_surface_note(&lvl)
	defer if n3 != "" do delete(n3)
	testing.expectf(t, n1 == "surfaces skipped: slick" && n2 == "" && n3 == "", "the torus and the hidden box produce no surface notes, the model does: %q %q %q", n1, n2, n3)
}

@(private = "file")
gse_curve_shape :: proc(kind: levels.Curve_Kind) -> scene.Shape {
	#partial switch kind {
	case .Cylinder: return scene.Shape(scene.Cylinder{radius = 1, height = 4})
	case .Cone:     return scene.Shape(scene.Cone{radius = 1, height = 4})
	}
	return scene.Shape(scene.Sphere{radius = 1})
}

@(private = "file")
gse_map_has_token :: proc(text, token: string) -> bool {
	for line in strings.split_lines(text, context.temp_allocator) {
		if strings.trim_space(line) == token do return true
	}
	return false
}

@(private = "file")
gse_shader_block :: proc(shader, header: string) -> string {
	at := strings.index(shader, header)
	if at < 0 do return ""
	block := shader[at:]
	end := strings.index(block, "\n}\n")
	if end < 0 do return block
	return block[:end + 3]
}

@(test)
game_surface_q3_curve_no_collision_patch_and_no_clip :: proc(t: ^testing.T) {
	kinds := [3]levels.Curve_Kind{.Cylinder, .Cone, .Sphere}
	want_patches := [3]int{3, 2, 1}
	for kind, ki in kinds {
		s: scene.Scene
		mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.6}, roughness = 1})
		id := scene.add_node(&s, "Curve", gse_curve_shape(kind), {0, 3, 0}, mat)
		scene.find_node(&s, id).game_surface = .No_Collision
		lvl := levels.describe_scene(&s)
		res := quake3.build_map(&lvl)
		testing.expectf(t, res.patches == want_patches[ki], "%v no-collision curve has %d patches, got %d", kind, want_patches[ki], res.patches)
		testing.expectf(t, res.clip_brushes == 0 && res.brushes == 6, "%v no-collision curve has no clip brush and only the seal brushes: %d clips, %d brushes", kind, res.clip_brushes, res.brushes)
		testing.expectf(t, strings.contains(res.text, "patchDef2"), "%v no-collision curve emits a patchDef2", kind)
		testing.expectf(t, gse_map_has_token(res.text, "odinray/mat0_nonsolid"), "%v no-collision patch uses the relative nonsolid shader token", kind)
		testing.expectf(t, !strings.contains(res.text, "textures/"), "%v no-collision map has no textures/ prefix", kind)
		testing.expectf(t, !strings.contains(res.text, "odinray/clip"), "%v no-collision curve writes no clip brush", kind)

		shader := quake3.build_shader(&lvl)
		testing.expectf(t, strings.count(shader, "textures/odinray/mat0_nonsolid\n") == 1, "%v no-collision curve emits exactly one nonsolid variant shader", kind)
		block := gse_shader_block(shader, "textures/odinray/mat0_nonsolid\n")
		testing.expectf(t, strings.contains(block, "surfaceparm nonsolid"), "%v nonsolid variant has surfaceparm nonsolid", kind)
		delete(shader)
		delete(res.text)
		levels.destroy_level(&lvl)
		scene.destroy(&s)
	}
}

@(test)
game_surface_q3_curve_water_slick_keep_faceted_brush :: proc(t: ^testing.T) {
	kinds := [3]levels.Curve_Kind{.Cylinder, .Cone, .Sphere}
	curves := [2]scene.Game_Surface{.Water, .Slick}
	for kind in kinds {
		for surface in curves {
			s: scene.Scene
			mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.6}, roughness = 1})
			id := scene.add_node(&s, "Curve", gse_curve_shape(kind), {0, 3, 0}, mat)
			scene.find_node(&s, id).game_surface = surface
			lvl := levels.describe_scene(&s)
			res := quake3.build_map(&lvl)
			token := "odinray/mat0_water" if surface == .Water else "odinray/mat0_slick"
			testing.expectf(t, !strings.contains(res.text, "patchDef2") && res.patches == 0, "%v %v curve emits no patch", kind, surface)
			testing.expectf(t, !strings.contains(res.text, "odinray/clip") && res.clip_brushes == 0, "%v %v curve writes no clip brush", kind, surface)
			testing.expectf(t, res.brushes == 7, "%v %v curve keeps its faceted brush plus the six seal brushes, got %d", kind, surface, res.brushes)
			faces := 0
			for line in strings.split_lines(res.text, context.temp_allocator) {
				trimmed := strings.trim_space(line)
				if !strings.has_prefix(trimmed, "(") do continue
				face, ok := quake.read_map_face(trimmed)
				if !testing.expectf(t, ok, "%v %v face parses: %s", kind, surface, trimmed) do continue
				if face.texture == "odinray/sky" do continue
				testing.expectf(t, face.texture == token, "%v %v faceted face uses %s, got %s", kind, surface, token, face.texture)
				if face.texture == token do faces += 1
			}
			testing.expectf(t, faces > 0, "%v %v faceted brush has faces using %s", kind, surface, token)

			shader := quake3.build_shader(&lvl)
			header := "textures/odinray/mat0_water\n" if surface == .Water else "textures/odinray/mat0_slick\n"
			testing.expectf(t, strings.count(shader, header) == 1, "%v %v curve emits exactly one variant shader", kind, surface)
			block := gse_shader_block(shader, header)
			if surface == .Water {
				for want in ([3]string{"surfaceparm water", "surfaceparm trans", "blendFunc blend"}) {
					testing.expectf(t, strings.contains(block, want), "%v water variant has %q", kind, want)
				}
			} else {
				testing.expectf(t, strings.contains(block, "surfaceparm slick"), "%v slick variant has surfaceparm slick", kind)
			}
			delete(shader)
			delete(res.text)
			levels.destroy_level(&lvl)
			scene.destroy(&s)
		}
	}
}

@(test)
game_surface_q3_curve_solid_keeps_patch_and_clip :: proc(t: ^testing.T) {
	kinds := [3]levels.Curve_Kind{.Cylinder, .Cone, .Sphere}
	want_patches := [3]int{3, 2, 1}
	for kind, ki in kinds {
		s: scene.Scene
		mat := scene.add_material(&s, scene.Material{color = {0.4, 0.5, 0.6}, roughness = 1})
		scene.add_node(&s, "Curve", gse_curve_shape(kind), {0, 3, 0}, mat)
		lvl := levels.describe_scene(&s)
		res := quake3.build_map(&lvl)
		testing.expectf(t, res.patches == want_patches[ki], "%v solid curve has %d patches, got %d", kind, want_patches[ki], res.patches)
		testing.expectf(t, res.clip_brushes == 1 && res.brushes == 7, "%v solid curve keeps one clip brush plus the seal, got %d clips and %d brushes", kind, res.clip_brushes, res.brushes)
		testing.expectf(t, strings.contains(res.text, "patchDef2") && strings.contains(res.text, "odinray/clip"), "%v solid curve writes patch and clip", kind)
		testing.expectf(t, gse_map_has_token(res.text, "odinray/mat0"), "%v solid patch uses the base shader token", kind)
		for bad in ([3]string{"odinray/mat0_nonsolid", "odinray/mat0_water", "odinray/mat0_slick"}) {
			testing.expectf(t, !strings.contains(res.text, bad), "%v solid curve has no %s variant token", kind, bad)
		}
		delete(res.text)
		levels.destroy_level(&lvl)
		scene.destroy(&s)
	}
}
