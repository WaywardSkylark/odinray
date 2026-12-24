// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:image"
@(require) import "core:image/jpeg"
@(require) import "core:image/png"
@(require) import "core:image/tga"
import "core:math"
import "core:os"
import "core:path/filepath"
import "core:strings"

@(private)
SHADER_PREVIEW_MAX_TEXTURE :: 4096

@(private)
SHADER_PREVIEW_PI :: 3.14159265358979323846

@(private)
SHADER_PREVIEW_TAU :: 6.28318530717958647692

Shader_Preview_Cache_Entry :: struct {
	token:   string,
	pixels:  []u8,
	width:   int,
	height:  int,
	missing: bool,
}

Shader_Preview :: struct {
	open_pixels: []u8,
	open_w:      int,
	open_h:      int,
	shader_dir:  string,
	cache:       [dynamic]Shader_Preview_Cache_Entry,
	missing:     [dynamic]string,
}

@(private)
Shader_Preview_Sampler_Kind :: enum {
	White,
	Lightmap,
	Image,
	Checker,
}

@(private)
Shader_Preview_Sampler :: struct {
	kind:   Shader_Preview_Sampler_Kind,
	pixels: []u8,
	width:  int,
	height: int,
	clamp:  bool,
}

@(private)
Shader_Preview_Blend_Factor :: enum {
	Zero,
	One,
	Src_Alpha,
	One_Minus_Src_Alpha,
	Dst_Color,
	One_Minus_Dst_Color,
	Src_Color,
	One_Minus_Src_Color,
	Dst_Alpha,
	One_Minus_Dst_Alpha,
	Src_Alpha_Saturate,
}

@(private)
Shader_Preview_Stage_Plan :: struct {
	tc_gen:        Shader_TcGen_Kind,
	tc_mods:       [dynamic]Shader_TcMod,
	map_kind:      Shader_Map_Kind,
	map_sampler:   Shader_Preview_Sampler,
	anim_samplers: [dynamic]Shader_Preview_Sampler,
	anim_freq:     f32,
	rgb_gen:       Shader_RgbGen,
	alpha_gen:     Shader_AlphaGen,
	alpha_func:    Shader_AlphaFunc,
	blend_src:     Shader_Preview_Blend_Factor,
	blend_dst:     Shader_Preview_Blend_Factor,
}

@(private)
shader_preview_is_finite :: proc(v: f32) -> bool {
	return !math.is_nan(v) && !math.is_inf(v, 0)
}

@(private)
shader_preview_clamp01 :: proc(v: f32) -> f32 {
	if !shader_preview_is_finite(v) do return 0
	if v < 0 do return 0
	if v > 1 do return 1
	return v
}

@(private)
shader_preview_to_byte :: proc(v: f32) -> u8 {
	x := shader_preview_clamp01(v)
	return u8(clamp(int(math.round(x * 255.0)), 0, 255))
}

@(private)
shader_preview_safe_int :: proc(v: f32) -> int {
	if !shader_preview_is_finite(v) do return 0
	if v > 1000000000.0 do return 1000000000
	if v < -1000000000.0 do return -1000000000
	return int(v)
}

@(private)
shader_preview_mix32 :: proc(x: u32) -> u32 {
	h := x
	h ~= h >> 16
	h *= u32(0x7feb352d)
	h ~= h >> 15
	h *= u32(0x846ca68b)
	h ~= h >> 16
	return h
}

@(private)
shader_preview_wave :: proc(fn: Shader_Wave_Func, phase, time, freq: f32) -> f32 {
	t := phase + time * freq
	if !shader_preview_is_finite(t) do return 0
	floor_t := math.floor(t)
	if !shader_preview_is_finite(floor_t) do return 0
	frac := t - floor_t
	if !shader_preview_is_finite(frac) do return 0
	switch fn {
	case .Sin:
		v := math.sin(SHADER_PREVIEW_TAU * frac)
		if !shader_preview_is_finite(v) do return 0
		return v
	case .Triangle:
		v: f32 = 0
		if frac < 0.25 {
			v = 4.0 * frac
		} else if frac < 0.75 {
			v = 2.0 - 4.0 * frac
		} else {
			v = 4.0 * frac - 4.0
		}
		if !shader_preview_is_finite(v) do return 0
		return v
	case .Square:
		if frac < 0.5 do return 1
		return -1
	case .Sawtooth:
		if !shader_preview_is_finite(frac) do return 0
		return frac
	case .InverseSawtooth:
		v := 1.0 - frac
		if !shader_preview_is_finite(v) do return 0
		return v
	case .Noise:
		n := math.floor(t * 1024.0)
		if !shader_preview_is_finite(n) do return 0
		if n > 1000000000000000.0 do n = 1000000000000000.0
		if n < -1000000000000000.0 do n = -1000000000000000.0
		k := i64(n)
		bits := u32(k) ~ u32(u64(k) >> 32)
		h := shader_preview_mix32(bits)
		v := (f32(h >> 8) / 16777216.0) * 2.0 - 1.0
		if !shader_preview_is_finite(v) do return 0
		return v
	}
	return 0
}

@(private)
shader_preview_eval_wave_clamped :: proc(fn: Shader_Wave_Func, base, amp, phase, freq, time: f32) -> f32 {
	b := base
	a := amp
	ph := phase
	fr := freq
	if !shader_preview_is_finite(b) do b = 0
	if !shader_preview_is_finite(a) do a = 0
	if !shader_preview_is_finite(ph) do ph = 0
	if !shader_preview_is_finite(fr) do fr = 0
	w := shader_preview_wave(fn, ph, time, fr)
	return shader_preview_clamp01(b + a * w)
}

@(private)
shader_preview_has_open :: proc(p: ^Shader_Preview) -> bool {
	if p == nil do return false
	if p.open_pixels == nil || len(p.open_pixels) == 0 do return false
	if p.open_w <= 0 || p.open_h <= 0 do return false
	if p.open_w > (max(int) / 4) / p.open_h do return false
	need := p.open_w * p.open_h * 4
	return len(p.open_pixels) >= need
}

@(private)
shader_preview_is_builtin_token :: proc(token: string) -> bool {
	return shader_eq_ci(token, "$lightmap") || shader_eq_ci(token, "$whiteimage")
}

@(private)
shader_preview_is_open_token :: proc(token: string) -> bool {
	return shader_eq_ci(token, "$open")
}

@(private)
shader_preview_clear_open :: proc(p: ^Shader_Preview) {
	if p == nil do return
	if p.open_pixels != nil do delete(p.open_pixels)
	p.open_pixels = nil
	p.open_w = 0
	p.open_h = 0
}

@(private)
shader_preview_clear_cache :: proc(p: ^Shader_Preview) {
	if p == nil do return
	for i in 0 ..< len(p.cache) {
		if len(p.cache[i].token) > 0 do delete(p.cache[i].token)
		if p.cache[i].pixels != nil do delete(p.cache[i].pixels)
	}
	delete(p.cache)
	p.cache = nil
}

@(private)
shader_preview_clear_missing :: proc(p: ^Shader_Preview) {
	if p == nil do return
	for i in 0 ..< len(p.missing) {
		if len(p.missing[i]) > 0 do delete(p.missing[i])
	}
	delete(p.missing)
	p.missing = nil
}

shader_preview_init :: proc(p: ^Shader_Preview, open_pixels: []u8, open_w, open_h: int, shader_dir: string) {
	if p == nil do return
	p^ = Shader_Preview{}
	shader_preview_set_open(p, open_pixels, open_w, open_h)
	shader_preview_set_shader_dir(p, shader_dir)
}

shader_preview_destroy :: proc(p: ^Shader_Preview) {
	if p == nil do return
	shader_preview_clear_open(p)
	if len(p.shader_dir) > 0 do delete(p.shader_dir)
	shader_preview_clear_cache(p)
	shader_preview_clear_missing(p)
	p^ = Shader_Preview{}
}

shader_preview_set_open :: proc(p: ^Shader_Preview, open_pixels: []u8, open_w, open_h: int) {
	if p == nil do return
	shader_preview_clear_open(p)
	if len(open_pixels) == 0 || open_w <= 0 || open_h <= 0 do return
	if open_w > (max(int) / 4) / open_h do return
	need := open_w * open_h * 4
	if need <= 0 || len(open_pixels) < need do return
	copied := make([]u8, need)
	if copied == nil do return
	copy(copied, open_pixels[:need])
	p.open_pixels = copied
	p.open_w = open_w
	p.open_h = open_h
}

shader_preview_set_shader_dir :: proc(p: ^Shader_Preview, shader_dir: string) {
	if p == nil do return
	if p.shader_dir == shader_dir do return
	new_dir := ""
	if len(shader_dir) > 0 do new_dir = strings.clone(shader_dir)
	if len(p.shader_dir) > 0 do delete(p.shader_dir)
	p.shader_dir = new_dir
	shader_preview_clear_cache(p)
	shader_preview_clear_missing(p)
}

@(private)
shader_preview_load_image_file :: proc(path: string) -> (width, height: int, pixels: []u8, ok: bool) {
	data, read_err := os.read_entire_file(path, context.allocator)
	defer delete(data)
	if read_err != nil do return 0, 0, nil, false
	if len(data) == 0 do return 0, 0, nil, false
	kind := image.which(data)
	if kind != .PNG && kind != .TGA && kind != .JPEG do return 0, 0, nil, false
	img, img_err := image.load_from_bytes(data, {.alpha_add_if_missing}, context.allocator)
	if img_err != nil || img == nil {
		// The PNG loader returns its partially built image on errors; TGA/JPEG
		// already destroy their image and return a stale pointer or nil.
		if kind == .PNG && img != nil do image.destroy(img)
		return 0, 0, nil, false
	}
	defer image.destroy(img)
	if img.which != .PNG && img.which != .TGA && img.which != .JPEG do return 0, 0, nil, false
	width = img.width
	height = img.height
	if width < 1 || height < 1 || width > SHADER_PREVIEW_MAX_TEXTURE || height > SHADER_PREVIEW_MAX_TEXTURE {
		return 0, 0, nil, false
	}
	if img.depth != 8 do return 0, 0, nil, false
	if img.channels < 1 || img.channels > 4 do return 0, 0, nil, false
	need := width * height * img.channels
	if len(img.pixels) < need do return 0, 0, nil, false
	out := make([]u8, width * height * 4)
	if out == nil do return 0, 0, nil, false
	for i in 0 ..< width * height {
		base := i * img.channels
		r, g, b, a := u8(0), u8(0), u8(0), u8(255)
		switch img.channels {
		case 1:
			r = img.pixels[base]
			g = r
			b = r
		case 2:
			r = img.pixels[base]
			g = r
			b = r
			a = img.pixels[base + 1]
		case 3:
			r = img.pixels[base]
			g = img.pixels[base + 1]
			b = img.pixels[base + 2]
		case 4:
			r = img.pixels[base]
			g = img.pixels[base + 1]
			b = img.pixels[base + 2]
			a = img.pixels[base + 3]
		}
		out[i * 4] = r
		out[i * 4 + 1] = g
		out[i * 4 + 2] = b
		out[i * 4 + 3] = a
	}
	pixels = out
	ok = true
	return
}

@(private)
shader_preview_try_candidate :: proc(dir, name: string, absolute: bool) -> (width, height: int, pixels: []u8, ok: bool) {
	if len(name) == 0 do return 0, 0, nil, false
	if absolute do return shader_preview_load_image_file(name)
	if len(dir) == 0 do return 0, 0, nil, false
	joined, join_err := filepath.join({dir, name}, context.allocator)
	if join_err != .None {
		if len(joined) > 0 do delete(joined)
		return 0, 0, nil, false
	}
	if len(joined) == 0 do return 0, 0, nil, false
	defer delete(joined)
	return shader_preview_load_image_file(joined)
}

@(private)
shader_preview_try_token_in_dir :: proc(
	dir, token, stem: string,
	has_ext: bool,
	absolute: bool,
) -> (width, height: int, pixels: []u8, ok: bool) {
	token_ext := filepath.ext(filepath.base(token))
	if has_ext {
		w, h, px, good := shader_preview_try_candidate(dir, token, absolute)
		if good do return w, h, px, true
		if px != nil do delete(px)
	}
	base_name := stem if has_ext else token
	exts := [3]string{".tga", ".jpg", ".png"}
	for ext in exts {
		if has_ext && ext == token_ext do continue
		name := strings.concatenate({base_name, ext}, context.allocator)
		if len(name) == 0 do continue
		w, h, px, good := shader_preview_try_candidate(dir, name, absolute)
		delete(name)
		if good do return w, h, px, true
		if px != nil do delete(px)
	}
	return 0, 0, nil, false
}

@(private)
shader_preview_load_file_token :: proc(shader_dir, token: string) -> (width, height: int, pixels: []u8, ok: bool) {
	if len(token) == 0 do return 0, 0, nil, false
	token_ext := filepath.ext(filepath.base(token))
	has_ext := len(token_ext) > 0
	stem := token
	if has_ext do stem = token[:len(token) - len(token_ext)]
	if filepath.is_abs(token) {
		return shader_preview_try_token_in_dir("", token, stem, has_ext, true)
	}
	if len(shader_dir) == 0 {
		return shader_preview_try_token_in_dir(".", token, stem, has_ext, false)
	}
	w, h, px, good := shader_preview_try_token_in_dir(shader_dir, token, stem, has_ext, false)
	if good do return w, h, px, true
	if px != nil do delete(px)
	parent_source := shader_dir
	for len(parent_source) > 1 && (parent_source[len(parent_source) - 1] == '/' || parent_source[len(parent_source) - 1] == '\\') {
		parent_source = parent_source[:len(parent_source) - 1]
	}
	parent := filepath.dir(parent_source)
	if len(parent) > 0 && parent != shader_dir {
		return shader_preview_try_token_in_dir(parent, token, stem, has_ext, false)
	}
	return 0, 0, nil, false
}

@(private)
shader_preview_ensure_cache_entry :: proc(p: ^Shader_Preview, token: string) -> int {
	if p == nil || len(token) == 0 do return -1
	for i in 0 ..< len(p.cache) {
		if p.cache[i].token == token do return i
	}
	entry := Shader_Preview_Cache_Entry{
		token = strings.clone(token),
		missing = true,
	}
	width, height, pixels, loaded := shader_preview_load_file_token(p.shader_dir, token)
	if loaded && pixels != nil {
		entry.width = width
		entry.height = height
		entry.pixels = pixels
		entry.missing = false
	} else if pixels != nil {
		delete(pixels)
	}
	append(&p.cache, entry)
	return len(p.cache) - 1
}

@(private)
shader_preview_missing_has :: proc(p: ^Shader_Preview, token: string) -> bool {
	if p == nil do return false
	for i in 0 ..< len(p.missing) {
		if p.missing[i] == token do return true
	}
	return false
}

@(private)
shader_preview_prepare_token :: proc(p: ^Shader_Preview, token: string) {
	if p == nil || len(token) == 0 do return
	if shader_preview_is_builtin_token(token) do return
	if shader_preview_is_open_token(token) {
		if !shader_preview_has_open(p) && !shader_preview_missing_has(p, token) {
			append(&p.missing, strings.clone(token))
		}
		return
	}
	idx := shader_preview_ensure_cache_entry(p, token)
	if idx < 0 do return
	if p.cache[idx].missing && !shader_preview_missing_has(p, token) {
		append(&p.missing, strings.clone(token))
	}
}

shader_preview_prepare :: proc(p: ^Shader_Preview, block: ^Shader_Block) -> (ok: bool, message: string) {
	if p == nil do return true, ""
	shader_preview_clear_missing(p)
	if block == nil do return true, ""
	stage_count := shader_block_stage_count(block)
	for si in 0 ..< stage_count {
		stage := shader_block_stage_at(block, si)
		if stage == nil do continue
		item_count := shader_stage_item_count(stage)
		for ii in 0 ..< item_count {
			item := shader_stage_item_at(stage, ii)
			if item == nil do continue
			if item.kind != .Map do continue
			m := item.map_data
			if m.kind == .Map || m.kind == .ClampMap {
				shader_preview_prepare_token(p, m.path)
			} else if m.kind == .AnimMap {
				for frame in m.frames {
					shader_preview_prepare_token(p, frame)
				}
			}
		}
	}
	return true, ""
}

shader_preview_missing_count :: proc(p: ^Shader_Preview) -> int {
	if p == nil do return 0
	return len(p.missing)
}

shader_preview_missing_at :: proc(p: ^Shader_Preview, index: int) -> string {
	if p == nil || index < 0 || index >= len(p.missing) do return ""
	return p.missing[index]
}

@(private)
shader_preview_has_prefix_ci :: proc(s, prefix: string) -> bool {
	if len(s) < len(prefix) do return false
	return shader_eq_ci(s[:len(prefix)], prefix)
}

@(private)
shader_preview_parse_blend_factor :: proc(token: string) -> (factor: Shader_Preview_Blend_Factor, ok: bool) {
	name := token
	if len(name) >= 3 && shader_preview_has_prefix_ci(name, "GL_") do name = name[3:]
	if shader_eq_ci(name, "ONE") do return .One, true
	if shader_eq_ci(name, "ZERO") do return .Zero, true
	if shader_eq_ci(name, "SRC_ALPHA") do return .Src_Alpha, true
	if shader_eq_ci(name, "ONE_MINUS_SRC_ALPHA") do return .One_Minus_Src_Alpha, true
	if shader_eq_ci(name, "DST_COLOR") do return .Dst_Color, true
	if shader_eq_ci(name, "ONE_MINUS_DST_COLOR") do return .One_Minus_Dst_Color, true
	if shader_eq_ci(name, "SRC_COLOR") do return .Src_Color, true
	if shader_eq_ci(name, "ONE_MINUS_SRC_COLOR") do return .One_Minus_Src_Color, true
	if shader_eq_ci(name, "DST_ALPHA") do return .Dst_Alpha, true
	if shader_eq_ci(name, "ONE_MINUS_DST_ALPHA") do return .One_Minus_Dst_Alpha, true
	if shader_eq_ci(name, "SRC_ALPHA_SATURATE") do return .Src_Alpha_Saturate, true
	return .One, false
}

@(private)
shader_preview_resolve_blend :: proc(bl: Shader_Blend) -> (src_factor, dst_factor: Shader_Preview_Blend_Factor) {
	switch bl.kind {
	case .None:
		return .One, .Zero
	case .Add:
		return .One, .One
	case .Filter:
		return .Dst_Color, .Zero
	case .Blend:
		return .Src_Alpha, .One_Minus_Src_Alpha
	case .GlPair:
		sf, sok := shader_preview_parse_blend_factor(bl.src)
		if !sok do sf = .One
		df, dok := shader_preview_parse_blend_factor(bl.dst)
		if !dok do df = .Zero
		return sf, df
	}
	return .One, .Zero
}

@(private)
shader_preview_make_sampler :: proc(p: ^Shader_Preview, token: string, clamp: bool) -> Shader_Preview_Sampler {
	if len(token) == 0 do return Shader_Preview_Sampler{kind = .Checker}
	if shader_eq_ci(token, "$lightmap") do return Shader_Preview_Sampler{kind = .Lightmap}
	if shader_eq_ci(token, "$whiteimage") do return Shader_Preview_Sampler{kind = .White}
	if shader_preview_is_open_token(token) {
		if shader_preview_has_open(p) {
			return Shader_Preview_Sampler{
				kind = .Image,
				pixels = p.open_pixels,
				width = p.open_w,
				height = p.open_h,
				clamp = clamp,
			}
		}
		return Shader_Preview_Sampler{kind = .Checker}
	}
	if p == nil do return Shader_Preview_Sampler{kind = .Checker}
	idx := shader_preview_ensure_cache_entry(p, token)
	if idx < 0 do return Shader_Preview_Sampler{kind = .Checker}
	entry := &p.cache[idx]
	if entry.missing || entry.pixels == nil || len(entry.pixels) == 0 || entry.width <= 0 || entry.height <= 0 {
		return Shader_Preview_Sampler{kind = .Checker}
	}
	return Shader_Preview_Sampler{
		kind = .Image,
		pixels = entry.pixels,
		width = entry.width,
		height = entry.height,
		clamp = clamp,
	}
}

@(private)
shader_preview_build_stage_plan :: proc(p: ^Shader_Preview, stage: ^Shader_Stage) -> Shader_Preview_Stage_Plan {
	plan := Shader_Preview_Stage_Plan{
		tc_gen = .Base,
		blend_src = .One,
		blend_dst = .Zero,
		map_sampler = Shader_Preview_Sampler{kind = .White},
	}
	if stage == nil do return plan
	seen_map := false
	seen_blend := false
	seen_rgb := false
	seen_alpha := false
	seen_af := false
	seen_tcgen := false
	item_count := shader_stage_item_count(stage)
	for i in 0 ..< item_count {
		item := shader_stage_item_at(stage, i)
		if item == nil do continue
		switch item.kind {
		case .Raw:
			continue
		case .Map:
			if !seen_map {
				seen_map = true
				m := item.map_data
				plan.map_kind = m.kind
				switch m.kind {
				case .None, .Whiteimage:
					plan.map_sampler = Shader_Preview_Sampler{kind = .White}
				case .Lightmap:
					plan.map_sampler = Shader_Preview_Sampler{kind = .Lightmap}
				case .Map:
					plan.map_sampler = shader_preview_make_sampler(p, m.path, false)
				case .ClampMap:
					plan.map_sampler = shader_preview_make_sampler(p, m.path, true)
				case .AnimMap:
					for frame in m.frames {
						append(&plan.anim_samplers, shader_preview_make_sampler(p, frame, false))
					}
					plan.anim_freq = m.freq
					if !shader_preview_is_finite(plan.anim_freq) do plan.anim_freq = 0
				}
			}
		case .Blend:
			if !seen_blend {
				seen_blend = true
				sf, df := shader_preview_resolve_blend(item.blend)
				plan.blend_src = sf
				plan.blend_dst = df
			}
		case .RgbGen:
			if !seen_rgb {
				seen_rgb = true
				plan.rgb_gen = item.rgb_gen
			}
		case .AlphaGen:
			if !seen_alpha {
				seen_alpha = true
				plan.alpha_gen = item.alpha_gen
			}
		case .AlphaFunc:
			if !seen_af {
				seen_af = true
				plan.alpha_func = item.alpha_func
			}
		case .TcGen:
			if !seen_tcgen {
				seen_tcgen = true
				if item.tc_gen == .Environment {
					plan.tc_gen = .Environment
				} else if item.tc_gen == .Base {
					plan.tc_gen = .Base
				}
			}
		case .TcMod:
			append(&plan.tc_mods, item.tc_mod)
		}
	}
	return plan
}

@(private)
shader_preview_sample :: proc(s: ^Shader_Preview_Sampler, uv: [2]f32) -> [4]f32 {
	if s == nil do return [4]f32{1, 1, 1, 1}
	switch s.kind {
	case .White:
		return [4]f32{1, 1, 1, 1}
	case .Lightmap:
		c: f32 = 230.0 / 255.0
		return [4]f32{c, c, c, 1}
	case .Checker:
		u := uv[0]
		v := uv[1]
		if !shader_preview_is_finite(u) do u = 0
		if !shader_preview_is_finite(v) do v = 0
		fx := math.floor(u * 8.0)
		fy := math.floor(v * 8.0)
		ix := shader_preview_safe_int(fx)
		iy := shader_preview_safe_int(fy)
		px := ix % 2
		if px < 0 do px += 2
		py := iy % 2
		if py < 0 do py += 2
		if (px + py) % 2 == 0 {
			return [4]f32{1, 0, 1, 1}
		}
		dark: f32 = 20.0 / 255.0
		return [4]f32{dark, dark, dark, 1}
	case .Image:
		if s.pixels == nil || len(s.pixels) == 0 || s.width <= 0 || s.height <= 0 {
			return [4]f32{1, 1, 1, 1}
		}
		u := uv[0]
		v := uv[1]
		if !shader_preview_is_finite(u) do u = 0
		if !shader_preview_is_finite(v) do v = 0
		ix, iy: int
		if s.clamp {
			if u < 0 do u = 0
			if u > 1 do u = 1
			if v < 0 do v = 0
			if v > 1 do v = 1
			ix = int(math.floor(u * f32(s.width)))
			iy = int(math.floor(v * f32(s.height)))
			if ix < 0 do ix = 0
			if ix >= s.width do ix = s.width - 1
			if iy < 0 do iy = 0
			if iy >= s.height do iy = s.height - 1
		} else {
			fu := u - math.floor(u)
			fv := v - math.floor(v)
			if !shader_preview_is_finite(fu) do fu = 0
			if !shader_preview_is_finite(fv) do fv = 0
			ix = int(math.floor(fu * f32(s.width))) % s.width
			iy = int(math.floor(fv * f32(s.height))) % s.height
			if ix < 0 do ix += s.width
			if iy < 0 do iy += s.height
		}
		base := (iy * s.width + ix) * 4
		if base < 0 || base + 3 >= len(s.pixels) do return [4]f32{1, 1, 1, 1}
		return [4]f32{
			f32(s.pixels[base]) / 255.0,
			f32(s.pixels[base + 1]) / 255.0,
			f32(s.pixels[base + 2]) / 255.0,
			f32(s.pixels[base + 3]) / 255.0,
		}
	}
	return [4]f32{1, 1, 1, 1}
}

@(private)
shader_preview_blend_factor_value :: proc(f: Shader_Preview_Blend_Factor, src_c, dst_c, src_a, dst_a: f32) -> f32 {
	switch f {
	case .Zero:
		return 0
	case .One:
		return 1
	case .Src_Alpha:
		return src_a
	case .One_Minus_Src_Alpha:
		return 1 - src_a
	case .Dst_Color:
		return dst_c
	case .One_Minus_Dst_Color:
		return 1 - dst_c
	case .Src_Color:
		return src_c
	case .One_Minus_Src_Color:
		return 1 - src_c
	case .Dst_Alpha:
		return dst_a
	case .One_Minus_Dst_Alpha:
		return 1 - dst_a
	case .Src_Alpha_Saturate:
		v := src_a
		t := 1 - dst_a
		if t < v do v = t
		if v < 0 do v = 0
		if v > 1 do v = 1
		return v
	}
	return 0
}

@(private)
shader_preview_apply_stage :: proc(
	plan: ^Shader_Preview_Stage_Plan,
	surface_uv: [2]f32,
	env_uv: [2]f32,
	light: f32,
	time: f32,
	dst_rgb: ^[3]f32,
	dst_a: ^f32,
) {
	_ = light // Ball shading is applied once to the final pixel, not per stage.
	cur_rgb := dst_rgb^
	cur_a := dst_a^
	uv := surface_uv
	if plan.tc_gen == .Environment do uv = env_uv
	for mi in 0 ..< len(plan.tc_mods) {
		m := plan.tc_mods[mi]
		old_u := uv[0]
		old_v := uv[1]
		new_u := old_u
		new_v := old_v
		switch m.kind {
		case .Scroll:
			su := m.s
			tv := m.t
			if !shader_preview_is_finite(su) do su = 0
			if !shader_preview_is_finite(tv) do tv = 0
			new_u = old_u + time * su
			new_v = old_v + time * tv
		case .Scale:
			su := m.s
			tv := m.t
			if !shader_preview_is_finite(su) do su = 1
			if !shader_preview_is_finite(tv) do tv = 1
			new_u = old_u * su
			new_v = old_v * tv
		case .Rotate:
			deg := m.angle
			if !shader_preview_is_finite(deg) do deg = 0
			ang := time * deg * (SHADER_PREVIEW_PI / 180.0)
			if shader_preview_is_finite(ang) {
				ca := math.cos(ang)
				sa := math.sin(ang)
				if shader_preview_is_finite(ca) && shader_preview_is_finite(sa) {
					dx := old_u - 0.5
					dy := old_v - 0.5
					new_u = 0.5 + ca * dx + sa * dy
					new_v = 0.5 - sa * dx + ca * dy
				}
			}
		case .Stretch:
			base := m.base
			amp := m.amp
			phase := m.phase
			freq := m.freq
			if shader_preview_is_finite(base) && shader_preview_is_finite(amp) && shader_preview_is_finite(phase) && shader_preview_is_finite(freq) {
				w := shader_preview_wave(m.func, phase, time, freq)
				scale := base + amp * w
				if shader_preview_is_finite(scale) && math.abs(scale) > 0.000001 {
					inv := 1.0 / scale
					if shader_preview_is_finite(inv) {
						new_u = (old_u - 0.5) * inv + 0.5
						new_v = (old_v - 0.5) * inv + 0.5
					}
				}
			}
		case .Turb:
			base := m.base
			amp := m.amp
			phase := m.phase
			freq := m.freq
			if shader_preview_is_finite(base) && shader_preview_is_finite(amp) && shader_preview_is_finite(phase) && shader_preview_is_finite(freq) {
				tt := phase + time * freq * SHADER_PREVIEW_TAU
				du := amp * math.sin(old_v * base * SHADER_PREVIEW_TAU + tt)
				dv := amp * math.cos(old_u * base * SHADER_PREVIEW_TAU + tt)
				if shader_preview_is_finite(du) && shader_preview_is_finite(dv) {
					new_u = old_u + du
					new_v = old_v + dv
				}
			}
		}
		if shader_preview_is_finite(new_u) && shader_preview_is_finite(new_v) {
			uv = [2]f32{new_u, new_v}
		} else {
			uv = [2]f32{old_u, old_v}
		}
	}

	tex: [4]f32
	if plan.map_kind == .AnimMap {
		if len(plan.anim_samplers) == 0 {
			tex = [4]f32{1, 1, 1, 1}
		} else {
			frame_index := 0
			if plan.anim_freq != 0 && shader_preview_is_finite(plan.anim_freq) {
				scaled := math.floor(time * plan.anim_freq)
				if shader_preview_is_finite(scaled) {
					n := f32(len(plan.anim_samplers))
					wrapped := scaled - math.floor(scaled / n) * n
					if shader_preview_is_finite(wrapped) {
						fi := int(wrapped) % len(plan.anim_samplers)
						if fi < 0 do fi += len(plan.anim_samplers)
						frame_index = fi
					}
				}
			}
			tex = shader_preview_sample(&plan.anim_samplers[frame_index], uv)
		}
	} else {
		tex = shader_preview_sample(&plan.map_sampler, uv)
	}

	rgb_mul := [3]f32{1, 1, 1}
	switch plan.rgb_gen.kind {
	case .Const:
		rgb_mul = [3]f32{
			shader_preview_clamp01(plan.rgb_gen.color[0]),
			shader_preview_clamp01(plan.rgb_gen.color[1]),
			shader_preview_clamp01(plan.rgb_gen.color[2]),
		}
	case .Wave:
		v := shader_preview_eval_wave_clamped(
			plan.rgb_gen.func,
			plan.rgb_gen.base,
			plan.rgb_gen.amp,
			plan.rgb_gen.phase,
			plan.rgb_gen.freq,
			time,
		)
		rgb_mul = [3]f32{v, v, v}
	case .OneMinusVertex, .OneMinusEntity:
		rgb_mul = [3]f32{0, 0, 0}
	case .None, .Identity, .Vertex, .ExactVertex, .Entity, .IdentityLighting, .LightingDiffuse, .Unknown:
		// Identity multiplier: the picture is unchanged. lightingDiffuse is
		// applied once by the final ball pass, not again per stage.
		rgb_mul = [3]f32{1, 1, 1}
	case:
		rgb_mul = [3]f32{1, 1, 1}
	}
	src_rgb := [3]f32{
		shader_preview_clamp01(tex[0] * rgb_mul[0]),
		shader_preview_clamp01(tex[1] * rgb_mul[1]),
		shader_preview_clamp01(tex[2] * rgb_mul[2]),
	}

	alpha_mul: f32 = 1
	switch plan.alpha_gen.kind {
	case .Const:
		alpha_mul = shader_preview_clamp01(plan.alpha_gen.alpha)
	case .Wave:
		alpha_mul = shader_preview_eval_wave_clamped(
			plan.alpha_gen.func,
			plan.alpha_gen.base,
			plan.alpha_gen.amp,
			plan.alpha_gen.phase,
			plan.alpha_gen.freq,
			time,
		)
	case .Portal:
		alpha_mul = 0.5
	case .OneMinusVertex:
		alpha_mul = 0
	case .None, .Identity, .Vertex, .Unknown:
		// Identity multiplier: texture alpha is kept as sampled.
		alpha_mul = 1
	case:
		alpha_mul = 1
	}
	src_a := shader_preview_clamp01(tex[3] * alpha_mul)

	if plan.alpha_func.has && len(plan.alpha_func.func) > 0 {
		discard := false
		if shader_eq_ci(plan.alpha_func.func, "GT0") {
			if src_a <= 0 do discard = true
		} else if shader_eq_ci(plan.alpha_func.func, "LT128") {
			if src_a * 255.0 >= 128.0 do discard = true
		} else if shader_eq_ci(plan.alpha_func.func, "GE128") {
			if src_a * 255.0 < 128.0 do discard = true
		}
		if discard do return
	}

	src_arr := [4]f32{src_rgb[0], src_rgb[1], src_rgb[2], src_a}
	dst_arr := [4]f32{cur_rgb[0], cur_rgb[1], cur_rgb[2], cur_a}
	out_arr: [4]f32
	for c in 0 ..< 4 {
		sc := src_arr[c]
		dc := dst_arr[c]
		sf := shader_preview_blend_factor_value(plan.blend_src, sc, dc, src_arr[3], dst_arr[3])
		df := shader_preview_blend_factor_value(plan.blend_dst, sc, dc, src_arr[3], dst_arr[3])
		out_arr[c] = shader_preview_clamp01(sc * sf + dc * df)
	}
	cur_rgb[0] = out_arr[0]
	cur_rgb[1] = out_arr[1]
	cur_rgb[2] = out_arr[2]
	cur_a = out_arr[3]
	dst_rgb^ = cur_rgb
	dst_a^ = cur_a
}

shader_preview_animates :: proc(block: ^Shader_Block) -> bool {
	if block == nil do return false
	stage_count := shader_block_stage_count(block)
	for si in 0 ..< stage_count {
		stage := shader_block_stage_at(block, si)
		if stage == nil do continue
		item_count := shader_stage_item_count(stage)
		for ii in 0 ..< item_count {
			item := shader_stage_item_at(stage, ii)
			if item == nil do continue
			if item.kind == .Map {
				m := item.map_data
				if m.kind == .AnimMap {
					if len(m.frames) > 1 && m.freq != 0 && shader_preview_is_finite(m.freq) do return true
				}
			} else if item.kind == .RgbGen {
				if item.rgb_gen.kind == .Wave {
					if item.rgb_gen.amp != 0 && item.rgb_gen.freq != 0 do return true
				}
			} else if item.kind == .AlphaGen {
				if item.alpha_gen.kind == .Wave {
					if item.alpha_gen.amp != 0 && item.alpha_gen.freq != 0 do return true
				}
			} else if item.kind == .TcMod {
				m := item.tc_mod
				if m.kind == .Scroll {
					if m.s != 0 || m.t != 0 do return true
				} else if m.kind == .Rotate {
					if m.angle != 0 do return true
				} else if m.kind == .Stretch {
					if m.amp != 0 && m.freq != 0 do return true
				} else if m.kind == .Turb {
					if m.amp != 0 && m.freq != 0 do return true
				}
			}
		}
	}
	return false
}

shader_preview_render :: proc(p: ^Shader_Preview, block: ^Shader_Block, time: f32, panel_size: int) -> []u8 {
	if p == nil || block == nil do return nil
	ps := panel_size
	if ps < 8 do ps = 8
	if ps > 512 do ps = 512
	width := ps * 2
	height := ps
	t := time
	if !shader_preview_is_finite(t) do t = 0

	plans: [dynamic]Shader_Preview_Stage_Plan
	defer {
		for i in 0 ..< len(plans) {
			delete(plans[i].tc_mods)
			delete(plans[i].anim_samplers)
		}
		delete(plans)
	}
	stage_count := shader_block_stage_count(block)
	for si in 0 ..< stage_count {
		stage := shader_block_stage_at(block, si)
		if stage == nil do continue
		append(&plans, shader_preview_build_stage_plan(p, stage))
	}

	pixels := make([]u8, width * height * 4)
	if pixels == nil do return nil
	bg_r: u8 = 24
	bg_g: u8 = 28
	bg_b: u8 = 36
	for i in 0 ..< width * height {
		pixels[i * 4] = bg_r
		pixels[i * 4 + 1] = bg_g
		pixels[i * 4 + 2] = bg_b
		pixels[i * 4 + 3] = 255
	}

	lx: f32 = -0.35
	ly: f32 = -0.45
	lz: f32 = 0.82
	ll := math.sqrt(lx * lx + ly * ly + lz * lz)
	lux, luy, luz: f32
	if ll > 0 && shader_preview_is_finite(ll) {
		lux = lx / ll
		luy = ly / ll
		luz = lz / ll
	} else {
		lux = 0
		luy = 0
		luz = 1
	}

	ball_angle := t * 1.0
	ball_ca := math.cos(ball_angle)
	ball_sa := math.sin(ball_angle)
	if !shader_preview_is_finite(ball_ca) || !shader_preview_is_finite(ball_sa) {
		ball_ca = 1
		ball_sa = 0
	}

	radius := 0.45 * f32(ps)
	cx := 1.5 * f32(ps)
	cy := 0.5 * f32(ps)
	bg_rf := f32(bg_r) / 255.0
	bg_gf := f32(bg_g) / 255.0
	bg_bf := f32(bg_b) / 255.0

	for y in 0 ..< height {
		py := f32(y) + 0.5
		for x in 0 ..< width {
			px := f32(x) + 0.5
			is_ball := x >= ps
			surface_uv: [2]f32
			env_uv: [2]f32
			light: f32 = 1.0
			if !is_ball {
				surface_uv = [2]f32{px / f32(ps), py / f32(ps)}
				env_uv = [2]f32{0.5, 0.5}
				light = 1.0
			} else {
				dx := (px - cx) / radius
				dy := (py - cy) / radius
				d2 := dx * dx + dy * dy
				if d2 > 1.0 do continue
				nz2 := 1.0 - d2
				if nz2 < 0 do nz2 = 0
				nz := math.sqrt(nz2)
				nx := dx
				ny := -dy
				dot := nx * lux + ny * luy + nz * luz
				if !shader_preview_is_finite(dot) do dot = 0
				if dot < 0 do dot = 0
				light = 0.45 + 0.55 * dot
				if light > 1.0 do light = 1.0
				if !shader_preview_is_finite(light) do light = 1.0

				tx := ball_ca * nx - ball_sa * nz
				ty := ny
				tz := ball_sa * nx + ball_ca * nz
				u := math.atan2(tx, tz) / SHADER_PREVIEW_TAU + 0.5
				cty := clamp(ty, -1.0, 1.0)
				v := math.acos(cty) / SHADER_PREVIEW_PI
				if !shader_preview_is_finite(u) do u = 0.5
				if !shader_preview_is_finite(v) do v = 0.5
				surface_uv = [2]f32{u, v}

				rx := 2.0 * nz * nx
				ry := 2.0 * nz * ny
				rz := 2.0 * nz * nz - 1.0
				eu := math.atan2(rx, rz) / SHADER_PREVIEW_TAU + 0.5
				cry := clamp(ry, -1.0, 1.0)
				ev := math.acos(cry) / SHADER_PREVIEW_PI
				if !shader_preview_is_finite(eu) do eu = 0.5
				if !shader_preview_is_finite(ev) do ev = 0.5
				env_uv = [2]f32{eu, ev}
			}

			dst_rgb := [3]f32{bg_rf, bg_gf, bg_bf}
			dst_a: f32 = 1.0
			for pi in 0 ..< len(plans) {
				shader_preview_apply_stage(&plans[pi], surface_uv, env_uv, light, t, &dst_rgb, &dst_a)
			}
			if is_ball {
				dst_rgb[0] = shader_preview_clamp01(dst_rgb[0] * light)
				dst_rgb[1] = shader_preview_clamp01(dst_rgb[1] * light)
				dst_rgb[2] = shader_preview_clamp01(dst_rgb[2] * light)
			} else {
				dst_rgb[0] = shader_preview_clamp01(dst_rgb[0])
				dst_rgb[1] = shader_preview_clamp01(dst_rgb[1])
				dst_rgb[2] = shader_preview_clamp01(dst_rgb[2])
			}
			idx := (y * width + x) * 4
			pixels[idx] = shader_preview_to_byte(dst_rgb[0])
			pixels[idx + 1] = shader_preview_to_byte(dst_rgb[1])
			pixels[idx + 2] = shader_preview_to_byte(dst_rgb[2])
			pixels[idx + 3] = 255
		}
	}
	return pixels
}
