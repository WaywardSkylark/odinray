// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:fmt"
import "core:os"
import "core:strings"
import "src:lib/savefile"

Shader_Map_Kind :: enum {
	None,
	Map,
	ClampMap,
	Lightmap,
	Whiteimage,
	AnimMap,
}

Shader_Map :: struct {
	kind:   Shader_Map_Kind,
	path:   string,
	frames: [dynamic]string,
	freq:   f32,
}

Shader_Blend_Kind :: enum {
	None,
	Add,
	Filter,
	Blend,
	GlPair,
}

Shader_Blend :: struct {
	kind: Shader_Blend_Kind,
	src:  string,
	dst:  string,
}

Shader_Wave_Func :: enum {
	Sin,
	Triangle,
	Square,
	Sawtooth,
	InverseSawtooth,
	Noise,
}

Shader_RgbGen_Kind :: enum {
	None,
	Identity,
	Vertex,
	ExactVertex,
	Const,
	Wave,
	LightingDiffuse,
	Entity,
	IdentityLighting,
	OneMinusVertex,
	OneMinusEntity,
	Unknown,
}

Shader_RgbGen :: struct {
	kind:    Shader_RgbGen_Kind,
	color:   [3]f32,
	func:    Shader_Wave_Func,
	base:    f32,
	amp:     f32,
	phase:   f32,
	freq:    f32,
	unknown: string,
}

Shader_AlphaGen_Kind :: enum {
	None,
	Identity,
	Vertex,
	Const,
	Wave,
	Portal,
	OneMinusVertex,
	Unknown,
}

Shader_AlphaGen :: struct {
	kind:    Shader_AlphaGen_Kind,
	alpha:   f32,
	func:    Shader_Wave_Func,
	base:    f32,
	amp:     f32,
	phase:   f32,
	freq:    f32,
	unknown: string,
}

Shader_AlphaFunc :: struct {
	has:  bool,
	func: string,
}

Shader_TcGen_Kind :: enum {
	None,
	Base,
	Environment,
	Unknown,
}

Shader_TcMod_Kind :: enum {
	Scroll,
	Scale,
	Rotate,
	Stretch,
	Turb,
}

Shader_TcMod :: struct {
	kind:  Shader_TcMod_Kind,
	s:     f32,
	t:     f32,
	angle: f32,
	func:  Shader_Wave_Func,
	base:  f32,
	amp:   f32,
	phase: f32,
	freq:  f32,
}

Shader_Stage_Item_Kind :: enum {
	Raw,
	Map,
	Blend,
	RgbGen,
	AlphaGen,
	AlphaFunc,
	TcGen,
	TcMod,
}

// One ordered entry in a stage body. Raw entries hold verbatim source chunks;
// known entries keep their original statement text in raw_text and are only
// replaced by canonical text when dirty is set by a setter (or when new).
Shader_Stage_Item :: struct {
	kind:       Shader_Stage_Item_Kind,
	raw_text:   string,
	dirty:      bool,
	map_data:   Shader_Map,
	blend:      Shader_Blend,
	rgb_gen:    Shader_RgbGen,
	alpha_gen:  Shader_AlphaGen,
	alpha_func: Shader_AlphaFunc,
	tc_gen:         Shader_TcGen_Kind,
	tc_gen_unknown: string,
	tc_mod:         Shader_TcMod,
}

// A stage block. open_raw and close_raw preserve the original braces exactly;
// has_close is false for an unterminated stage at end of input.
Shader_Stage :: struct {
	open_raw:  string,
	items:     [dynamic]Shader_Stage_Item,
	has_close: bool,
	close_raw: string,
}

Shader_Block_Item_Kind :: enum {
	Raw,
	SurfaceParm,
	Cull,
	EditorImage,
	Stage,
}

// One ordered entry in a shader body. Raw entries hold verbatim source chunks;
// SurfaceParm/Cull/EditorImage keep their original statement in raw_text and
// emit canonical text only when dirty. Stage entries own a Stage pointer.
Shader_Block_Item :: struct {
	kind:        Shader_Block_Item_Kind,
	raw_text:    string,
	dirty:       bool,
	name:        string,
	cull:        string,
	editorimage: string,
	stage:       ^Shader_Stage,
}

// A shader block. header_raw is the exact original name-through-'{' text;
// header_tail_raw is the original text after the name through '{', used when
// name_dirty is set so the new name preserves original trivia/comments.
Shader_Block :: struct {
	name:            string,
	name_dirty:      bool,
	header_raw:      string,
	header_tail_raw: string,
	items:           [dynamic]Shader_Block_Item,
	has_close:       bool,
	close_raw:       string,
}

Shader_File_Item_Kind :: enum {
	Raw,
	Shader,
}

// One ordered top-level entry. Raw entries hold verbatim text chunks;
// Shader entries own a Shader_Block pointer.
Shader_File_Item :: struct {
	kind:     Shader_File_Item_Kind,
	raw_text: string,
	block:    ^Shader_Block,
}

// Ordered top-level items; writing with no edits reproduces the input bytes.
Shader_File :: struct {
	items: [dynamic]Shader_File_Item,
}

@(private)
shader_free_str :: proc(s: ^string) {
	if len(s^) > 0 do delete(s^)
	s^ = ""
}

@(private)
shader_clone_str :: proc(s: string) -> string {
	if len(s) == 0 do return ""
	return strings.clone(s)
}

@(private)
shader_rgb_gen_clone_for_set :: proc(src: Shader_RgbGen) -> Shader_RgbGen {
	dst := src
	dst.unknown = ""
	if src.kind == .Unknown do dst.unknown = shader_clone_str(src.unknown)
	return dst
}

@(private)
shader_alpha_gen_clone_for_set :: proc(src: Shader_AlphaGen) -> Shader_AlphaGen {
	dst := src
	dst.unknown = ""
	if src.kind == .Unknown do dst.unknown = shader_clone_str(src.unknown)
	return dst
}

@(private)
shader_map_clear :: proc(m: ^Shader_Map) {
	for i in 0 ..< len(m.frames) {
		if len(m.frames[i]) > 0 do delete(m.frames[i])
	}
	delete(m.frames)
	m.frames = nil
	shader_free_str(&m.path)
	m.kind = .None
	m.freq = 0
}

@(private)
shader_clone_map :: proc(src: Shader_Map) -> Shader_Map {
	dst := Shader_Map{
		kind = src.kind,
		path = shader_clone_str(src.path),
		freq = src.freq,
	}
	if len(src.frames) > 0 {
		dst.frames = make([dynamic]string, 0, len(src.frames))
		for frame in src.frames {
			append(&dst.frames, shader_clone_str(frame))
		}
	}
	return dst
}

@(private)
shader_stage_item_destroy :: proc(item: ^Shader_Stage_Item) {
	if item == nil do return
	shader_free_str(&item.raw_text)
	shader_map_clear(&item.map_data)
	shader_free_str(&item.blend.src)
	shader_free_str(&item.blend.dst)
	shader_free_str(&item.alpha_func.func)
	shader_free_str(&item.rgb_gen.unknown)
	shader_free_str(&item.alpha_gen.unknown)
	shader_free_str(&item.tc_gen_unknown)
	item^ = Shader_Stage_Item{}
}

@(private)
shader_clone_stage_item :: proc(src: Shader_Stage_Item) -> Shader_Stage_Item {
	dst := Shader_Stage_Item{
		kind = src.kind,
		raw_text = shader_clone_str(src.raw_text),
		dirty = src.dirty,
		map_data = shader_clone_map(src.map_data),
		rgb_gen = src.rgb_gen,
		alpha_gen = src.alpha_gen,
		tc_gen = src.tc_gen,
		tc_gen_unknown = shader_clone_str(src.tc_gen_unknown),
		tc_mod = src.tc_mod,
	}
	dst.rgb_gen.unknown = shader_clone_str(src.rgb_gen.unknown)
	dst.alpha_gen.unknown = shader_clone_str(src.alpha_gen.unknown)
	dst.blend = Shader_Blend{
		kind = src.blend.kind,
		src = shader_clone_str(src.blend.src),
		dst = shader_clone_str(src.blend.dst),
	}
	dst.alpha_func = Shader_AlphaFunc{
		has = src.alpha_func.has,
		func = shader_clone_str(src.alpha_func.func),
	}
	return dst
}

@(private)
shader_stage_destroy :: proc(stage: ^Shader_Stage) {
	if stage == nil do return
	for i in 0 ..< len(stage.items) {
		shader_stage_item_destroy(&stage.items[i])
	}
	delete(stage.items)
	stage.items = nil
	shader_free_str(&stage.open_raw)
	shader_free_str(&stage.close_raw)
	stage.has_close = false
}

@(private)
shader_clone_stage :: proc(src: Shader_Stage) -> Shader_Stage {
	dst := Shader_Stage{
		open_raw = shader_clone_str(src.open_raw),
		has_close = src.has_close,
		close_raw = shader_clone_str(src.close_raw),
	}
	if len(src.items) > 0 {
		dst.items = make([dynamic]Shader_Stage_Item, 0, len(src.items))
		for i in 0 ..< len(src.items) {
			append(&dst.items, shader_clone_stage_item(src.items[i]))
		}
	}
	return dst
}

@(private)
shader_block_item_destroy :: proc(item: ^Shader_Block_Item) {
	if item == nil do return
	shader_free_str(&item.raw_text)
	shader_free_str(&item.name)
	shader_free_str(&item.cull)
	shader_free_str(&item.editorimage)
	if item.stage != nil {
		shader_stage_destroy(item.stage)
		free(item.stage)
		item.stage = nil
	}
	item^ = Shader_Block_Item{}
}

@(private)
shader_clone_block_item :: proc(src: Shader_Block_Item) -> Shader_Block_Item {
	dst := Shader_Block_Item{
		kind = src.kind,
		raw_text = shader_clone_str(src.raw_text),
		dirty = src.dirty,
		name = shader_clone_str(src.name),
		cull = shader_clone_str(src.cull),
		editorimage = shader_clone_str(src.editorimage),
	}
	if src.stage != nil {
		stage := new(Shader_Stage)
		stage^ = shader_clone_stage(src.stage^)
		dst.stage = stage
	}
	return dst
}

@(private)
shader_block_destroy :: proc(block: ^Shader_Block) {
	if block == nil do return
	for i in 0 ..< len(block.items) {
		shader_block_item_destroy(&block.items[i])
	}
	delete(block.items)
	block.items = nil
	shader_free_str(&block.name)
	shader_free_str(&block.header_raw)
	shader_free_str(&block.header_tail_raw)
	shader_free_str(&block.close_raw)
	block.name_dirty = false
	block.has_close = false
}

@(private)
shader_clone_block :: proc(src: Shader_Block) -> Shader_Block {
	dst := Shader_Block{
		name = shader_clone_str(src.name),
		name_dirty = src.name_dirty,
		header_raw = shader_clone_str(src.header_raw),
		header_tail_raw = shader_clone_str(src.header_tail_raw),
		has_close = src.has_close,
		close_raw = shader_clone_str(src.close_raw),
	}
	if len(src.items) > 0 {
		dst.items = make([dynamic]Shader_Block_Item, 0, len(src.items))
		for i in 0 ..< len(src.items) {
			append(&dst.items, shader_clone_block_item(src.items[i]))
		}
	}
	return dst
}

shader_file_read :: proc(path: string) -> (file: Shader_File, ok: bool, message: string) {
	data, read_err := os.read_entire_file(path, context.allocator)
	if read_err != nil {
		return Shader_File{}, false, "could not read the shader file"
	}
	defer delete(data)
	file = shader_file_parse(string(data))
	return file, true, ""
}

shader_file_write :: proc(file: ^Shader_File, path: string, overwrite := false) -> (ok: bool, message: string) {
	if file == nil do return false, "no shader file to write"
	if !overwrite && os.exists(path) do return false, "that file already exists"
	text := shader_file_to_string(file)
	defer delete(text)
	if savefile.write(path, transmute([]u8)text) != nil {
		return false, "could not write the shader file"
	}
	return true, ""
}

shader_file_destroy :: proc(file: ^Shader_File) {
	if file == nil do return
	for i in 0 ..< len(file.items) {
		item := &file.items[i]
		shader_free_str(&item.raw_text)
		if item.kind == .Shader && item.block != nil {
			shader_block_destroy(item.block)
			free(item.block)
			item.block = nil
		}
	}
	delete(file.items)
	file.items = nil
	file^ = Shader_File{}
}

shader_file_clone :: proc(file: ^Shader_File) -> Shader_File {
	out: Shader_File
	if file == nil do return out
	if len(file.items) > 0 {
		out.items = make([dynamic]Shader_File_Item, 0, len(file.items))
		for item in file.items {
			if item.kind == .Raw {
				append(&out.items, Shader_File_Item{
					kind = .Raw,
					raw_text = shader_clone_str(item.raw_text),
				})
			} else if item.kind == .Shader {
				if item.block != nil {
					block := new(Shader_Block)
					block^ = shader_clone_block(item.block^)
					append(&out.items, Shader_File_Item{
						kind = .Shader,
						block = block,
					})
				} else {
					append(&out.items, Shader_File_Item{kind = .Shader, block = nil})
				}
			}
		}
	}
	return out
}

shader_file_equal :: proc(a, b: ^Shader_File) -> bool {
	if a == nil || b == nil do return a == b
	a_text := shader_file_to_string(a)
	defer delete(a_text)
	b_text := shader_file_to_string(b)
	defer delete(b_text)
	return a_text == b_text
}

shader_file_shader_count :: proc(file: ^Shader_File) -> int {
	if file == nil do return 0
	count := 0
	for item in file.items {
		if item.kind == .Shader do count += 1
	}
	return count
}

shader_file_shader_at :: proc(file: ^Shader_File, index: int) -> ^Shader_Block {
	if file == nil || index < 0 do return nil
	count := 0
	for i in 0 ..< len(file.items) {
		if file.items[i].kind == .Shader {
			if count == index do return file.items[i].block
			count += 1
		}
	}
	return nil
}

@(private)
shader_file_has_block_name :: proc(file: ^Shader_File, name: string) -> bool {
	if file == nil do return false
	for item in file.items {
		if item.kind == .Shader && item.block != nil {
			if item.block.name == name do return true
		}
	}
	return false
}

@(private)
shader_unique_block_name :: proc(file: ^Shader_File, base: string) -> string {
	if !shader_file_has_block_name(file, base) do return strings.clone(base)
	n := 2
	for {
		candidate := fmt.tprintf("%s_%d", base, n)
		if !shader_file_has_block_name(file, candidate) do return strings.clone(candidate)
		n += 1
	}
}

@(private)
shader_file_ends_with_newline :: proc(file: ^Shader_File) -> bool {
	if file == nil || len(file.items) == 0 do return true
	last := &file.items[len(file.items) - 1]
	if last.kind == .Raw {
		return len(last.raw_text) > 0 && last.raw_text[len(last.raw_text) - 1] == '\n'
	}
	if last.kind == .Shader && last.block != nil {
		if len(last.block.close_raw) > 0 {
			return last.block.close_raw[len(last.block.close_raw) - 1] == '\n'
		}
		if len(last.block.items) > 0 {
			it := &last.block.items[len(last.block.items) - 1]
			if it.kind == .Raw && len(it.raw_text) > 0 {
				return it.raw_text[len(it.raw_text) - 1] == '\n'
			}
		}
	}
	return false
}

shader_file_add_shader :: proc(file: ^Shader_File, name := "textures/new_shader") -> int {
	if file == nil do return -1
	base := name
	if len(base) == 0 do base = "textures/new_shader"
	if len(file.items) > 0 && !shader_file_ends_with_newline(file) {
		append(&file.items, Shader_File_Item{kind = .Raw, raw_text = strings.clone("\n")})
	}
	block := new(Shader_Block)
	block^ = Shader_Block{}
	block.name = shader_unique_block_name(file, base)
	block.name_dirty = true
	block.header_raw = ""
	block.header_tail_raw = strings.clone(" {")
	block.has_close = true
	block.close_raw = strings.clone("}\n")
	append(&block.items, Shader_Block_Item{kind = .Raw, raw_text = strings.clone("\n")})
	append(&file.items, Shader_File_Item{kind = .Shader, block = block})
	return shader_file_shader_count(file) - 1
}

shader_file_remove_shader :: proc(file: ^Shader_File, index: int) -> bool {
	if file == nil || index < 0 do return false
	count := 0
	for i in 0 ..< len(file.items) {
		if file.items[i].kind == .Shader {
			if count == index {
				shader_free_str(&file.items[i].raw_text)
				if file.items[i].block != nil {
					shader_block_destroy(file.items[i].block)
					free(file.items[i].block)
					file.items[i].block = nil
				}
				ordered_remove(&file.items, i)
				return true
			}
			count += 1
		}
	}
	return false
}

@(private)
shader_block_place_at :: proc(block: ^Shader_Block, index: int, value: Shader_Block_Item) {
	idx := clamp(index, 0, len(block.items))
	append(&block.items, value)
	i := len(block.items) - 1
	for i > idx {
		block.items[i] = block.items[i - 1]
		i -= 1
	}
	block.items[idx] = value
}

@(private)
shader_block_insert_item :: proc(block: ^Shader_Block, item: Shader_Block_Item) {
	has_trailing := len(block.items) > 0 && block.items[len(block.items) - 1].kind == .Raw
	ins := len(block.items)
	if has_trailing do ins = len(block.items) - 1

	shader_block_place_at(block, ins, Shader_Block_Item{kind = .Raw, raw_text = strings.clone("\n    ")})
	shader_block_place_at(block, ins + 1, item)

	if has_trailing {
		trailing_idx := ins + 2
		trailing := block.items[trailing_idx].raw_text
		if len(trailing) == 0 || trailing[0] != '\n' {
			shader_block_place_at(block, trailing_idx, Shader_Block_Item{kind = .Raw, raw_text = strings.clone("\n")})
		}
	} else {
		append(&block.items, Shader_Block_Item{kind = .Raw, raw_text = strings.clone("\n")})
	}
}

shader_block_set_name :: proc(block: ^Shader_Block, name: string) {
	if block == nil do return
	if !shader_is_valid_word(name) do return
	if block.name == name do return
	new_name := shader_clone_str(name)
	shader_free_str(&block.name)
	block.name = new_name
	block.name_dirty = true
}

shader_block_surfaceparm_count :: proc(block: ^Shader_Block) -> int {
	if block == nil do return 0
	count := 0
	for item in block.items {
		if item.kind == .SurfaceParm do count += 1
	}
	return count
}

shader_block_surfaceparm_at :: proc(block: ^Shader_Block, index: int) -> string {
	if block == nil || index < 0 do return ""
	n := 0
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .SurfaceParm {
			if n == index do return block.items[i].name
			n += 1
		}
	}
	return ""
}

shader_block_add_surfaceparm :: proc(block: ^Shader_Block, name: string) -> bool {
	if block == nil do return false
	if !shader_is_valid_word(name) do return false
	item := Shader_Block_Item{
		kind = .SurfaceParm,
		raw_text = "",
		dirty = true,
		name = strings.clone(name),
	}
	shader_block_insert_item(block, item)
	return true
}

shader_block_remove_surfaceparm :: proc(block: ^Shader_Block, index: int) -> bool {
	if block == nil || index < 0 do return false
	n := 0
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .SurfaceParm {
			if n == index {
				shader_block_item_destroy(&block.items[i])
				ordered_remove(&block.items, i)
				return true
			}
			n += 1
		}
	}
	return false
}

shader_block_get_cull :: proc(block: ^Shader_Block) -> string {
	if block == nil do return ""
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .Cull do return block.items[i].cull
	}
	return ""
}

shader_block_set_cull :: proc(block: ^Shader_Block, value: string) {
	if block == nil do return
	if !shader_is_valid_word(value) do return
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .Cull {
			new_value := strings.clone(value)
			shader_free_str(&block.items[i].cull)
			block.items[i].cull = new_value
			block.items[i].dirty = true
			return
		}
	}
	item := Shader_Block_Item{
		kind = .Cull,
		raw_text = "",
		dirty = true,
		cull = strings.clone(value),
	}
	shader_block_insert_item(block, item)
}

shader_block_get_editorimage :: proc(block: ^Shader_Block) -> string {
	if block == nil do return ""
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .EditorImage do return block.items[i].editorimage
	}
	return ""
}

shader_block_set_editorimage :: proc(block: ^Shader_Block, path: string) {
	if block == nil do return
	if len(path) > 0 && !shader_is_valid_word(path) do return
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .EditorImage {
			if len(path) == 0 {
				shader_block_item_destroy(&block.items[i])
				ordered_remove(&block.items, i)
				return
			}
			new_path := strings.clone(path)
			shader_free_str(&block.items[i].editorimage)
			block.items[i].editorimage = new_path
			block.items[i].dirty = true
			return
		}
	}
	if len(path) == 0 do return
	item := Shader_Block_Item{
		kind = .EditorImage,
		raw_text = "",
		dirty = true,
		editorimage = strings.clone(path),
	}
	shader_block_insert_item(block, item)
}

shader_block_stage_count :: proc(block: ^Shader_Block) -> int {
	if block == nil do return 0
	count := 0
	for item in block.items {
		if item.kind == .Stage do count += 1
	}
	return count
}

shader_block_stage_at :: proc(block: ^Shader_Block, index: int) -> ^Shader_Stage {
	if block == nil || index < 0 do return nil
	n := 0
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .Stage {
			if n == index do return block.items[i].stage
			n += 1
		}
	}
	return nil
}

shader_block_add_stage :: proc(block: ^Shader_Block) -> int {
	if block == nil do return -1
	stage := new(Shader_Stage)
	stage^ = Shader_Stage{}
	stage.has_close = true
	stage.open_raw = strings.clone("{")
	stage.close_raw = strings.clone("}")

	append(&stage.items, Shader_Stage_Item{kind = .Raw, raw_text = strings.clone("\n        ")})
	append(&stage.items, Shader_Stage_Item{
		kind = .Map,
		raw_text = "",
		dirty = true,
		map_data = Shader_Map{kind = .Whiteimage},
	})
	append(&stage.items, Shader_Stage_Item{kind = .Raw, raw_text = strings.clone("\n    ")})

	item := Shader_Block_Item{kind = .Stage, raw_text = "", dirty = false, stage = stage}
	shader_block_insert_item(block, item)
	return shader_block_stage_count(block) - 1
}

shader_block_remove_stage :: proc(block: ^Shader_Block, index: int) -> bool {
	if block == nil || index < 0 do return false
	n := 0
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .Stage {
			if n == index {
				shader_block_item_destroy(&block.items[i])
				ordered_remove(&block.items, i)
				return true
			}
			n += 1
		}
	}
	return false
}

shader_block_move_stage :: proc(block: ^Shader_Block, index, delta: int) -> bool {
	if block == nil || index < 0 do return false
	positions: [dynamic]int
	defer delete(positions)
	for i in 0 ..< len(block.items) {
		if block.items[i].kind == .Stage do append(&positions, i)
	}
	if index >= len(positions) do return false
	target := index + delta
	if target < 0 || target >= len(positions) do return false
	if target == index do return true
	step := 1
	if delta < 0 do step = -1
	remaining := delta
	if remaining < 0 do remaining = -remaining
	cur := index
	for _ in 0 ..< remaining {
		nxt := cur + step
		pi := positions[cur]
		pj := positions[nxt]
		tmp := block.items[pi].stage
		block.items[pi].stage = block.items[pj].stage
		block.items[pj].stage = tmp
		cur = nxt
	}
	return true
}

@(private)
shader_stage_place_at :: proc(stage: ^Shader_Stage, index: int, value: Shader_Stage_Item) {
	idx := clamp(index, 0, len(stage.items))
	append(&stage.items, value)
	i := len(stage.items) - 1
	for i > idx {
		stage.items[i] = stage.items[i - 1]
		i -= 1
	}
	stage.items[idx] = value
}

@(private)
shader_stage_insert_item :: proc(stage: ^Shader_Stage, item: Shader_Stage_Item) {
	has_trailing := len(stage.items) > 0 && stage.items[len(stage.items) - 1].kind == .Raw
	ins := len(stage.items)
	if has_trailing do ins = len(stage.items) - 1

	shader_stage_place_at(stage, ins, Shader_Stage_Item{kind = .Raw, raw_text = strings.clone("\n        ")})
	shader_stage_place_at(stage, ins + 1, item)

	if has_trailing {
		trailing_idx := ins + 2
		trailing := stage.items[trailing_idx].raw_text
		if len(trailing) == 0 || trailing[0] != '\n' {
			shader_stage_place_at(stage, trailing_idx, Shader_Stage_Item{kind = .Raw, raw_text = strings.clone("\n")})
		}
	} else {
		append(&stage.items, Shader_Stage_Item{kind = .Raw, raw_text = strings.clone("\n")})
	}
}

@(private)
shader_stage_remove_first_kind :: proc(stage: ^Shader_Stage, kind: Shader_Stage_Item_Kind) -> bool {
	if stage == nil do return false
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == kind {
			shader_stage_item_destroy(&stage.items[i])
			ordered_remove(&stage.items, i)
			return true
		}
	}
	return false
}

shader_stage_item_count :: proc(stage: ^Shader_Stage) -> int {
	if stage == nil do return 0
	return len(stage.items)
}

shader_stage_item_at :: proc(stage: ^Shader_Stage, index: int) -> ^Shader_Stage_Item {
	if stage == nil || index < 0 || index >= len(stage.items) do return nil
	return &stage.items[index]
}

shader_stage_find_item :: proc(stage: ^Shader_Stage, kind: Shader_Stage_Item_Kind) -> ^Shader_Stage_Item {
	if stage == nil do return nil
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == kind do return &stage.items[i]
	}
	return nil
}

shader_stage_get_blend :: proc(stage: ^Shader_Stage) -> Shader_Blend {
	item := shader_stage_find_item(stage, .Blend)
	if item != nil do return item.blend
	return Shader_Blend{}
}

shader_stage_get_rgb_gen :: proc(stage: ^Shader_Stage) -> Shader_RgbGen {
	item := shader_stage_find_item(stage, .RgbGen)
	if item != nil do return item.rgb_gen
	return Shader_RgbGen{}
}

shader_stage_get_alpha_gen :: proc(stage: ^Shader_Stage) -> Shader_AlphaGen {
	item := shader_stage_find_item(stage, .AlphaGen)
	if item != nil do return item.alpha_gen
	return Shader_AlphaGen{}
}

shader_stage_get_alpha_func :: proc(stage: ^Shader_Stage) -> Shader_AlphaFunc {
	item := shader_stage_find_item(stage, .AlphaFunc)
	if item != nil do return item.alpha_func
	return Shader_AlphaFunc{}
}

shader_stage_get_tc_gen :: proc(stage: ^Shader_Stage) -> Shader_TcGen_Kind {
	item := shader_stage_find_item(stage, .TcGen)
	if item != nil do return item.tc_gen
	return .None
}

shader_stage_get_tc_gen_unknown :: proc(stage: ^Shader_Stage) -> string {
	item := shader_stage_find_item(stage, .TcGen)
	if item != nil do return item.tc_gen_unknown
	return ""
}

shader_stage_get_map_kind :: proc(stage: ^Shader_Stage) -> Shader_Map_Kind {
	item := shader_stage_find_item(stage, .Map)
	if item != nil do return item.map_data.kind
	return .None
}

shader_stage_set_map :: proc(stage: ^Shader_Stage, m: Shader_Map) {
	if stage == nil do return
	if m.kind == .None {
		shader_stage_remove_first_kind(stage, .Map)
		return
	}
	if m.kind == .Map || m.kind == .ClampMap {
		if !shader_is_valid_word(m.path) do return
	} else if m.kind == .AnimMap {
		if len(m.frames) == 0 do return
		for frame in m.frames {
			if !shader_is_valid_word(frame) do return
		}
	}
	new_map := shader_clone_map(m)
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .Map {
			shader_map_clear(&stage.items[i].map_data)
			stage.items[i].map_data = new_map
			stage.items[i].dirty = true
			return
		}
	}
	item := Shader_Stage_Item{
		kind = .Map,
		raw_text = "",
		dirty = true,
		map_data = new_map,
	}
	shader_stage_insert_item(stage, item)
}

shader_stage_set_blend :: proc(stage: ^Shader_Stage, b: Shader_Blend) {
	if stage == nil do return
	if b.kind == .None {
		shader_stage_remove_first_kind(stage, .Blend)
		return
	}
	if b.kind == .GlPair {
		if !shader_is_valid_word(b.src) || !shader_is_valid_word(b.dst) do return
	}
	src := ""
	dst := ""
	if b.kind == .GlPair {
		src = shader_clone_str(b.src)
		dst = shader_clone_str(b.dst)
	}
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .Blend {
			shader_free_str(&stage.items[i].blend.src)
			shader_free_str(&stage.items[i].blend.dst)
			stage.items[i].blend = Shader_Blend{kind = b.kind, src = src, dst = dst}
			stage.items[i].dirty = true
			return
		}
	}
	item := Shader_Stage_Item{
		kind = .Blend,
		raw_text = "",
		dirty = true,
		blend = Shader_Blend{kind = b.kind, src = src, dst = dst},
	}
	shader_stage_insert_item(stage, item)
}

shader_stage_set_rgb_gen :: proc(stage: ^Shader_Stage, rgb: Shader_RgbGen) {
	if stage == nil do return
	if rgb.kind == .None {
		shader_stage_remove_first_kind(stage, .RgbGen)
		return
	}
	new_gen := shader_rgb_gen_clone_for_set(rgb)
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .RgbGen {
			shader_free_str(&stage.items[i].rgb_gen.unknown)
			stage.items[i].rgb_gen = new_gen
			stage.items[i].dirty = true
			return
		}
	}
	item := Shader_Stage_Item{
		kind = .RgbGen,
		raw_text = "",
		dirty = true,
		rgb_gen = new_gen,
	}
	shader_stage_insert_item(stage, item)
}

shader_stage_set_alpha_gen :: proc(stage: ^Shader_Stage, alpha: Shader_AlphaGen) {
	if stage == nil do return
	if alpha.kind == .None {
		shader_stage_remove_first_kind(stage, .AlphaGen)
		return
	}
	new_gen := shader_alpha_gen_clone_for_set(alpha)
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .AlphaGen {
			shader_free_str(&stage.items[i].alpha_gen.unknown)
			stage.items[i].alpha_gen = new_gen
			stage.items[i].dirty = true
			return
		}
	}
	item := Shader_Stage_Item{
		kind = .AlphaGen,
		raw_text = "",
		dirty = true,
		alpha_gen = new_gen,
	}
	shader_stage_insert_item(stage, item)
}

shader_stage_set_alpha_func :: proc(stage: ^Shader_Stage, af: Shader_AlphaFunc) {
	if stage == nil do return
	if !af.has {
		shader_stage_remove_first_kind(stage, .AlphaFunc)
		return
	}
	fn := shader_clone_str(af.func)
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .AlphaFunc {
			shader_free_str(&stage.items[i].alpha_func.func)
			stage.items[i].alpha_func = Shader_AlphaFunc{has = true, func = fn}
			stage.items[i].dirty = true
			return
		}
	}
	item := Shader_Stage_Item{
		kind = .AlphaFunc,
		raw_text = "",
		dirty = true,
		alpha_func = Shader_AlphaFunc{has = true, func = fn},
	}
	shader_stage_insert_item(stage, item)
}

shader_stage_set_tc_gen :: proc(stage: ^Shader_Stage, tcg: Shader_TcGen_Kind) {
	if stage == nil do return
	if tcg == .None {
		shader_stage_remove_first_kind(stage, .TcGen)
		return
	}
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .TcGen {
			shader_free_str(&stage.items[i].tc_gen_unknown)
			stage.items[i].tc_gen = tcg
			stage.items[i].tc_gen_unknown = ""
			stage.items[i].dirty = true
			return
		}
	}
	item := Shader_Stage_Item{
		kind = .TcGen,
		raw_text = "",
		dirty = true,
		tc_gen = tcg,
		tc_gen_unknown = "",
	}
	shader_stage_insert_item(stage, item)
}

shader_stage_tcmod_count :: proc(stage: ^Shader_Stage) -> int {
	if stage == nil do return 0
	count := 0
	for item in stage.items {
		if item.kind == .TcMod do count += 1
	}
	return count
}

shader_stage_tcmod_at :: proc(stage: ^Shader_Stage, index: int) -> Shader_TcMod {
	if stage == nil || index < 0 do return Shader_TcMod{}
	n := 0
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .TcMod {
			if n == index do return stage.items[i].tc_mod
			n += 1
		}
	}
	return Shader_TcMod{}
}

shader_stage_add_tcmod :: proc(stage: ^Shader_Stage, tc_mod: Shader_TcMod) {
	if stage == nil do return
	item := Shader_Stage_Item{
		kind = .TcMod,
		raw_text = "",
		dirty = true,
		tc_mod = tc_mod,
	}
	shader_stage_insert_item(stage, item)
}

shader_stage_remove_tcmod :: proc(stage: ^Shader_Stage, index: int) -> bool {
	if stage == nil || index < 0 do return false
	n := 0
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .TcMod {
			if n == index {
				shader_stage_item_destroy(&stage.items[i])
				ordered_remove(&stage.items, i)
				return true
			}
			n += 1
		}
	}
	return false
}

shader_stage_set_tcmod :: proc(stage: ^Shader_Stage, index: int, tc_mod: Shader_TcMod) {
	if stage == nil || index < 0 do return
	n := 0
	for i in 0 ..< len(stage.items) {
		if stage.items[i].kind == .TcMod {
			if n == index {
				stage.items[i].tc_mod = tc_mod
				stage.items[i].dirty = true
				return
			}
			n += 1
		}
	}
}
