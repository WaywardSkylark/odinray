// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:fmt"
import "core:strings"

@(private)
shader_write_f32 :: proc(b: ^strings.Builder, v: f32) {
	fmt.sbprintf(b, "%.6g", v)
}

@(private)
shader_wave_func_name :: proc(fn: Shader_Wave_Func) -> string {
	switch fn {
	case .Sin:
		return "sin"
	case .Triangle:
		return "triangle"
	case .Square:
		return "square"
	case .Sawtooth:
		return "sawtooth"
	case .InverseSawtooth:
		return "inversesawtooth"
	case .Noise:
		return "noise"
	}
	return "sin"
}

@(private)
shader_write_map :: proc(b: ^strings.Builder, m: Shader_Map) {
	switch m.kind {
	case .None:
		return
	case .Map:
		strings.write_string(b, "map ")
		strings.write_string(b, m.path)
	case .ClampMap:
		strings.write_string(b, "clampmap ")
		strings.write_string(b, m.path)
	case .Lightmap:
		strings.write_string(b, "map $lightmap")
	case .Whiteimage:
		strings.write_string(b, "map $whiteimage")
	case .AnimMap:
		strings.write_string(b, "animMap ")
		shader_write_f32(b, m.freq)
		for frame in m.frames {
			strings.write_byte(b, ' ')
			strings.write_string(b, frame)
		}
	}
}

@(private)
shader_write_blend :: proc(b: ^strings.Builder, bl: Shader_Blend) {
	switch bl.kind {
	case .None:
		return
	case .Add:
		strings.write_string(b, "blendFunc add")
	case .Filter:
		strings.write_string(b, "blendFunc filter")
	case .Blend:
		strings.write_string(b, "blendFunc blend")
	case .GlPair:
		strings.write_string(b, "blendFunc ")
		strings.write_string(b, bl.src)
		strings.write_byte(b, ' ')
		strings.write_string(b, bl.dst)
	}
}

@(private)
shader_write_rgb_gen :: proc(b: ^strings.Builder, rgb: Shader_RgbGen) {
	switch rgb.kind {
	case .None:
		return
	case .Identity:
		strings.write_string(b, "rgbGen identity")
	case .Vertex:
		strings.write_string(b, "rgbGen vertex")
	case .ExactVertex:
		strings.write_string(b, "rgbGen exactVertex")
	case .Const:
		strings.write_string(b, "rgbGen const ( ")
		shader_write_f32(b, rgb.color[0])
		strings.write_byte(b, ' ')
		shader_write_f32(b, rgb.color[1])
		strings.write_byte(b, ' ')
		shader_write_f32(b, rgb.color[2])
		strings.write_string(b, " )")
	case .Wave:
		strings.write_string(b, "rgbGen wave ")
		strings.write_string(b, shader_wave_func_name(rgb.func))
		strings.write_byte(b, ' ')
		shader_write_f32(b, rgb.base)
		strings.write_byte(b, ' ')
		shader_write_f32(b, rgb.amp)
		strings.write_byte(b, ' ')
		shader_write_f32(b, rgb.phase)
		strings.write_byte(b, ' ')
		shader_write_f32(b, rgb.freq)
	case .LightingDiffuse:
		strings.write_string(b, "rgbGen lightingDiffuse")
	case .Entity:
		strings.write_string(b, "rgbGen entity")
	case .IdentityLighting:
		strings.write_string(b, "rgbGen identityLighting")
	case .OneMinusVertex:
		strings.write_string(b, "rgbGen oneMinusVertex")
	case .OneMinusEntity:
		strings.write_string(b, "rgbGen oneMinusEntity")
	case .Unknown:
		strings.write_string(b, "rgbGen")
		if len(rgb.unknown) > 0 {
			strings.write_byte(b, ' ')
			strings.write_string(b, rgb.unknown)
		}
	}
}

@(private)
shader_write_alpha_gen :: proc(b: ^strings.Builder, alpha: Shader_AlphaGen) {
	switch alpha.kind {
	case .None:
		return
	case .Identity:
		strings.write_string(b, "alphaGen identity")
	case .Vertex:
		strings.write_string(b, "alphaGen vertex")
	case .Const:
		strings.write_string(b, "alphaGen const ")
		shader_write_f32(b, alpha.alpha)
	case .Wave:
		strings.write_string(b, "alphaGen wave ")
		strings.write_string(b, shader_wave_func_name(alpha.func))
		strings.write_byte(b, ' ')
		shader_write_f32(b, alpha.base)
		strings.write_byte(b, ' ')
		shader_write_f32(b, alpha.amp)
		strings.write_byte(b, ' ')
		shader_write_f32(b, alpha.phase)
		strings.write_byte(b, ' ')
		shader_write_f32(b, alpha.freq)
	case .Portal:
		strings.write_string(b, "alphaGen portal")
	case .OneMinusVertex:
		strings.write_string(b, "alphaGen oneMinusVertex")
	case .Unknown:
		strings.write_string(b, "alphaGen")
		if len(alpha.unknown) > 0 {
			strings.write_byte(b, ' ')
			strings.write_string(b, alpha.unknown)
		}
	}
}

@(private)
shader_write_tc_gen :: proc(b: ^strings.Builder, tcg: Shader_TcGen_Kind, unknown: string) {
	switch tcg {
	case .None:
		return
	case .Base:
		strings.write_string(b, "tcGen base")
	case .Environment:
		strings.write_string(b, "tcGen environment")
	case .Unknown:
		strings.write_string(b, "tcGen")
		if len(unknown) > 0 {
			strings.write_byte(b, ' ')
			strings.write_string(b, unknown)
		}
	}
}

@(private)
shader_write_tc_mod :: proc(b: ^strings.Builder, m: Shader_TcMod) {
	switch m.kind {
	case .Scroll:
		strings.write_string(b, "tcMod scroll ")
		shader_write_f32(b, m.s)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.t)
	case .Scale:
		strings.write_string(b, "tcMod scale ")
		shader_write_f32(b, m.s)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.t)
	case .Rotate:
		strings.write_string(b, "tcMod rotate ")
		shader_write_f32(b, m.angle)
	case .Stretch:
		strings.write_string(b, "tcMod stretch ")
		strings.write_string(b, shader_wave_func_name(m.func))
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.base)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.amp)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.phase)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.freq)
	case .Turb:
		strings.write_string(b, "tcMod turb ")
		shader_write_f32(b, m.base)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.amp)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.phase)
		strings.write_byte(b, ' ')
		shader_write_f32(b, m.freq)
	}
}

@(private)
shader_write_stage_item :: proc(b: ^strings.Builder, item: ^Shader_Stage_Item) {
	if item.kind == .Raw {
		strings.write_string(b, item.raw_text)
		return
	}
	if !item.dirty {
		strings.write_string(b, item.raw_text)
		return
	}
	switch item.kind {
	case .Raw:
		return
	case .Map:
		shader_write_map(b, item.map_data)
	case .Blend:
		shader_write_blend(b, item.blend)
	case .RgbGen:
		shader_write_rgb_gen(b, item.rgb_gen)
	case .AlphaGen:
		shader_write_alpha_gen(b, item.alpha_gen)
	case .AlphaFunc:
		strings.write_string(b, "alphaFunc")
		if len(item.alpha_func.func) > 0 {
			strings.write_byte(b, ' ')
			strings.write_string(b, item.alpha_func.func)
		}
	case .TcGen:
		shader_write_tc_gen(b, item.tc_gen, item.tc_gen_unknown)
	case .TcMod:
		shader_write_tc_mod(b, item.tc_mod)
	}
}

@(private)
shader_write_stage :: proc(b: ^strings.Builder, stage: ^Shader_Stage) {
	if stage == nil do return
	if len(stage.open_raw) > 0 {
		strings.write_string(b, stage.open_raw)
	} else {
		strings.write_byte(b, '{')
	}
	for i in 0 ..< len(stage.items) {
		shader_write_stage_item(b, &stage.items[i])
	}
	if len(stage.close_raw) > 0 {
		strings.write_string(b, stage.close_raw)
	}
}

@(private)
shader_write_block_item :: proc(b: ^strings.Builder, item: ^Shader_Block_Item) {
	if item.kind == .Raw {
		strings.write_string(b, item.raw_text)
		return
	}
	if item.kind == .Stage {
		if item.stage != nil do shader_write_stage(b, item.stage)
		return
	}
	if !item.dirty {
		strings.write_string(b, item.raw_text)
		return
	}
	switch item.kind {
	case .Raw:
		return
	case .SurfaceParm:
		strings.write_string(b, "surfaceparm ")
		strings.write_string(b, item.name)
	case .Cull:
		strings.write_string(b, "cull ")
		strings.write_string(b, item.cull)
	case .EditorImage:
		strings.write_string(b, "qer_editorimage ")
		strings.write_string(b, item.editorimage)
	case .Stage:
		if item.stage != nil do shader_write_stage(b, item.stage)
	}
}

@(private)
shader_write_block :: proc(b: ^strings.Builder, block: ^Shader_Block) {
	if block == nil do return
	if block.name_dirty {
		strings.write_string(b, block.name)
		strings.write_string(b, block.header_tail_raw)
	} else if len(block.header_raw) > 0 {
		strings.write_string(b, block.header_raw)
	} else {
		strings.write_string(b, block.name)
		strings.write_string(b, " {")
	}
	for i in 0 ..< len(block.items) {
		shader_write_block_item(b, &block.items[i])
	}
	if len(block.close_raw) > 0 {
		strings.write_string(b, block.close_raw)
	}
}

@(private)
shader_write_file_builder :: proc(b: ^strings.Builder, file: ^Shader_File) {
	if file == nil do return
	for i in 0 ..< len(file.items) {
		item := &file.items[i]
		if item.kind == .Raw {
			strings.write_string(b, item.raw_text)
		} else if item.kind == .Shader {
			if item.block != nil {
				shader_write_block(b, item.block)
			}
		}
	}
}

shader_file_to_string :: proc(file: ^Shader_File) -> string {
	b := strings.builder_make()
	defer strings.builder_destroy(&b)
	shader_write_file_builder(&b, file)
	return strings.clone(strings.to_string(b))
}
