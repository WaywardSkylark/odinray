// SPDX-License-Identifier: GPL-2.0-or-later
// Game! preview image lookup for Quake III variant shaders: a shader name without its own image
// finds its definition in scripts/*.shader and resolves qer_editorimage or a stage map image.
package tests

import "core:os"
import "core:strings"
import "core:testing"
import "src:games/quake"
import "src:games/quake3"
import "src:levels"

@(test)
game_surface_q3_preview_resolves_variant_shader_images :: proc(t: ^testing.T) {
	data := q3_test_bsp("")
	defer delete(data)
	version, lumps, hok := quake3.read_bsp_header(data)
	if !testing.expect(t, hok && version == quake3.BSP_VERSION, "synthetic Q3 BSP has a header") do return
	if lumps[1].length < 3 * 72 do return
	shaders := data[lumps[1].offset : lumps[1].offset + lumps[1].length]
	names := [3]string{"textures/odinray/mat0_water", "textures/odinray/mat0_slick", "textures/odinray/mat0_nonsolid"}
	for name, i in names {
		for k in 0 ..< 64 do shaders[i * 72 + k] = 0
		copy(shaders[i * 72 : i * 72 + len(name)], name)
		quake.write_le32(shaders, i * 72 + 64, 0)   // clear the original sky flag on shader 1
	}

	root := strings.concatenate({test_temp_path(t), "/odinray-q3-preview"}, context.temp_allocator)
	_ = os.remove_all(root)
	_ = os.make_directory_all(root)
	defer os.remove_all(root)
	scripts := strings.concatenate({root, "/scripts"}, context.temp_allocator)
	tex_dir := strings.concatenate({root, "/textures/odinray"}, context.temp_allocator)
	testing.expectf(t, os.make_directory_all(scripts) == nil, "scripts folder made")
	testing.expectf(t, os.make_directory_all(tex_dir) == nil, "textures folder made")
	script := `// variant shader definitions
TEXTURES/Odinray/Mat0_Water.TGA
{
	qer_editorimage textures/odinray/mat0.tga
}
odinray/mat0_slick
{
	{
		map $lightmap
	}
	{
		map textures/odinray/mat0.tga
	}
}
textures/odinray/mat0_nonsolid
{
	qer_editorimage textures/odinray/mat0.tga
}
`
	script_path := strings.concatenate({scripts, "/test.shader"}, context.temp_allocator)
	testing.expectf(t, os.write_entire_file(script_path, transmute([]u8)script) == nil, "shader script written")
	image_path := strings.concatenate({tex_dir, "/Mat0.TGA"}, context.temp_allocator)
	testing.expectf(t, os.write_entire_file(image_path, []u8{1, 2, 3, 4}) == nil, "material image written")

	imp, ok, msg := quake3.read_bsp_level(data, root)
	testing.expectf(t, ok, "synthetic Q3 BSP imports with loose shader scripts: %s", msg)
	if msg != "" do delete(msg)
	if !ok do return
	defer levels.destroy_imported_level(&imp)
	found := 0
	for tex in imp.textures {
		if !strings.has_suffix(tex.name, "_water") && !strings.has_suffix(tex.name, "_slick") && !strings.has_suffix(tex.name, "_nonsolid") do continue
		found += 1
		testing.expectf(t, tex.image_path != "" && !strings.has_prefix(tex.image_path, "data:"), "%s resolves to a loose image, got %q", tex.name, tex.image_path)
		testing.expectf(t, tex.image_path != "" && os.exists(tex.image_path) && !os.is_dir(tex.image_path), "%s image exists on disk: %q", tex.name, tex.image_path)
		if tex.image_path != "" {
			low_path := strings.to_lower(tex.image_path, context.temp_allocator)
			testing.expectf(t, strings.has_suffix(low_path, "/mat0.tga"), "%s resolves to mat0.tga, got %q", tex.name, tex.image_path)
		}
	}
	testing.expectf(t, found == 3, "all three variant shaders resolve through their shader definitions: %d", found)
}
