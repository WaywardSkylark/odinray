// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:math"
import "core:strings"

@(private)
shader_is_space :: proc(c: u8) -> bool {
	return c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\v' || c == '\f'
}

shader_eq_ci :: proc(a, b: string) -> bool {
	if len(a) != len(b) do return false
	for i in 0 ..< len(a) {
		ca := a[i]
		cb := b[i]
		if ca >= 'A' && ca <= 'Z' do ca = u8(ca + 32)
		if cb >= 'A' && cb <= 'Z' do cb = u8(cb + 32)
		if ca != cb do return false
	}
	return true
}

shader_is_valid_word :: proc(s: string) -> bool {
	if len(s) == 0 do return false
	for i in 0 ..< len(s) {
		c := s[i]
		if c <= 0x20 || c == 0x7F do return false
		if c == '{' || c == '}' || c == '"' do return false
		if c == '/' && i + 1 < len(s) && (s[i + 1] == '/' || s[i + 1] == '*') do return false
	}
	return true
}

@(private)
shader_is_gl_token :: proc(tok: string) -> bool {
	if len(tok) <= 3 do return false
	if !shader_eq_ci(tok[:3], "GL_") do return false
	return true
}

@(private)
shader_skip_trivia :: proc(s: string, pos: int) -> int {
	i := pos
	for i < len(s) {
		if i == 0 && len(s) >= 3 && s[0] == 0xEF && s[1] == 0xBB && s[2] == 0xBF {
			i = 3
			continue
		}
		c := s[i]
		if shader_is_space(c) {
			i += 1
			continue
		}
		if c == '/' && i + 1 < len(s) && s[i + 1] == '/' {
			i += 2
			for i < len(s) && s[i] != '\n' {
				i += 1
			}
			continue
		}
		if c == '/' && i + 1 < len(s) && s[i + 1] == '*' {
			i += 2
			closed := false
			for i + 1 < len(s) {
				if s[i] == '*' && s[i + 1] == '/' {
					i += 2
					closed = true
					break
				}
				i += 1
			}
			if !closed do i = len(s)
			continue
		}
		break
	}
	return i
}

@(private)
shader_read_token_end :: proc(s: string, start: int) -> (end: int, ok: bool) {
	if start >= len(s) do return start, false
	c := s[start]
	if shader_is_space(c) do return start, false
	if c == '{' || c == '}' do return start, false
	if c == '/' && start + 1 < len(s) && (s[start + 1] == '/' || s[start + 1] == '*') do return start, false
	i := start
	if c == '"' {
		i += 1
		for i < len(s) {
			if s[i] == '\\' && i + 1 < len(s) {
				i += 2
				continue
			}
			if s[i] == '"' {
				i += 1
				break
			}
			if s[i] == '\n' do break
			i += 1
		}
		return i, i > start
	}
	for i < len(s) {
		cc := s[i]
		if shader_is_space(cc) do break
		if cc == '{' || cc == '}' do break
		if cc == '/' && i + 1 < len(s) && (s[i + 1] == '/' || s[i + 1] == '*') do break
		i += 1
	}
	return i, i > start
}

@(private)
Shader_Scan_Token :: struct {
	text:  string,
	start: int,
	end:   int,
}

@(private)
shader_scan_statement :: proc(s: string, start: int) -> (tokens: [dynamic]Shader_Scan_Token, last_end: int, next_pos: int) {
	tokens = make([dynamic]Shader_Scan_Token, 0, 8)
	i := start
	last_end = start
	for {
		at_line_end := false
		for i < len(s) {
			c := s[i]
			if c == ' ' || c == '\t' || c == '\r' || c == '\v' || c == '\f' {
				i += 1
				continue
			}
			if c == '\n' {
				at_line_end = true
				break
			}
			if c == '/' && i + 1 < len(s) && s[i + 1] == '/' {
				i += 2
				for i < len(s) && s[i] != '\n' {
					i += 1
				}
				continue
			}
			if c == '/' && i + 1 < len(s) && s[i + 1] == '*' {
				i += 2
				closed := false
				for i + 1 < len(s) {
					if s[i] == '*' && s[i + 1] == '/' {
						i += 2
						closed = true
						break
					}
					i += 1
				}
				if !closed do i = len(s)
				continue
			}
			break
		}
		if at_line_end {
			next_pos = i
			return
		}
		if i >= len(s) {
			next_pos = i
			return
		}
		c := s[i]
		if c == '{' || c == '}' {
			next_pos = i
			return
		}
		tok_start := i
		if c == '"' {
			i += 1
			for i < len(s) {
				if s[i] == '\\' && i + 1 < len(s) {
					i += 2
					continue
				}
				if s[i] == '"' {
					i += 1
					break
				}
				if s[i] == '\n' do break
				i += 1
			}
		} else {
			for i < len(s) {
				cc := s[i]
				if shader_is_space(cc) do break
				if cc == '{' || cc == '}' do break
				if cc == '/' && i + 1 < len(s) && (s[i + 1] == '/' || s[i + 1] == '*') do break
				i += 1
			}
		}
		append(&tokens, Shader_Scan_Token{text = s[tok_start:i], start = tok_start, end = i})
		last_end = i
		if i >= len(s) {
			next_pos = i
			return
		}
	}
}

@(private)
shader_parse_f32 :: proc(tok: string) -> (v: f32, ok: bool) {
	if len(tok) == 0 do return 0, false
	i := 0
	neg := false
	c := tok[i]
	if c == '+' || c == '-' {
		neg = c == '-'
		i += 1
	}
	if i >= len(tok) do return 0, false
	int_digits := 0
	frac_digits := 0
	val: f64 = 0
	for i < len(tok) && tok[i] >= '0' && tok[i] <= '9' {
		val = val * 10.0 + f64(tok[i] - '0')
		i += 1
		int_digits += 1
	}
	frac_scale: f64 = 1
	if i < len(tok) && tok[i] == '.' {
		i += 1
		for i < len(tok) && tok[i] >= '0' && tok[i] <= '9' {
			val = val * 10.0 + f64(tok[i] - '0')
			frac_scale = frac_scale * 10.0
			i += 1
			frac_digits += 1
		}
	}
	if int_digits == 0 && frac_digits == 0 do return 0, false
	if i < len(tok) && (tok[i] == 'e' || tok[i] == 'E') {
		i += 1
		exp_neg := false
		if i < len(tok) && (tok[i] == '+' || tok[i] == '-') {
			exp_neg = tok[i] == '-'
			i += 1
		}
		exp_digits := 0
		exp := 0
		for i < len(tok) && tok[i] >= '0' && tok[i] <= '9' {
			if exp < 100000 do exp = exp * 10 + int(tok[i] - '0')
			i += 1
			exp_digits += 1
		}
		if exp_digits == 0 do return 0, false
		if exp_neg do exp = -exp
		if exp > 400 do return 0, false
		if exp < -400 do exp = -400
		for exp > 0 {
			val = val * 10.0
			exp -= 1
		}
		for exp < 0 {
			val = val / 10.0
			exp += 1
		}
	}
	if i != len(tok) do return 0, false
	val = val / frac_scale
	if neg do val = -val
	v = f32(val)
	if math.is_nan(v) || math.is_inf(v, 0) do return 0, false
	return v, true
}

@(private)
shader_parse_wave_func :: proc(tok: string) -> (fn: Shader_Wave_Func, ok: bool) {
	if shader_eq_ci(tok, "sin") do return .Sin, true
	if shader_eq_ci(tok, "triangle") do return .Triangle, true
	if shader_eq_ci(tok, "square") do return .Square, true
	if shader_eq_ci(tok, "sawtooth") do return .Sawtooth, true
	if shader_eq_ci(tok, "inversesawtooth") do return .InverseSawtooth, true
	if shader_eq_ci(tok, "noise") do return .Noise, true
	return .Sin, false
}

@(private)
shader_clone_value_after_keyword :: proc(raw, keyword: string) -> string {
	if len(raw) <= len(keyword) do return ""
	rest := strings.trim_space(raw[len(keyword):])
	if len(rest) == 0 do return ""
	return strings.clone(rest)
}

@(private)
shader_parse_rgb_const_values :: proc(tokens: []Shader_Scan_Token) -> (color: [3]f32, ok: bool) {
	if len(tokens) == 0 do return color, false
	vals: [3]string
	count := 0
	open_seen := false
	close_seen := false
	for tok in tokens {
		if close_seen do return color, false
		t := tok.text
		if len(t) > 0 && t[0] == '(' {
			if open_seen || count != 0 do return color, false
			open_seen = true
			t = t[1:]
		}
		if len(t) > 0 && t[len(t) - 1] == ')' {
			if !open_seen || close_seen do return color, false
			close_seen = true
			t = t[:len(t) - 1]
		}
		if len(t) > 0 {
			if count >= 3 do return color, false
			vals[count] = t
			count += 1
		}
		if close_seen && count != 3 do return color, false
	}
	if open_seen != close_seen do return color, false
	if count != 3 do return color, false
	r, r_ok := shader_parse_f32(vals[0])
	if !r_ok do return color, false
	g, g_ok := shader_parse_f32(vals[1])
	if !g_ok do return color, false
	b, b_ok := shader_parse_f32(vals[2])
	if !b_ok do return color, false
	color = [3]f32{r, g, b}
	return color, true
}

@(private)
shader_parse_block_statement :: proc(tokens: []Shader_Scan_Token, raw: string) -> (item: Shader_Block_Item, ok: bool) {
	if len(tokens) == 0 do return item, false
	kw := tokens[0].text
	if shader_eq_ci(kw, "surfaceparm") {
		if len(tokens) != 2 do return item, false
		item = Shader_Block_Item{
			kind = .SurfaceParm,
			raw_text = strings.clone(raw),
			name = strings.clone(tokens[1].text),
		}
		return item, true
	}
	if shader_eq_ci(kw, "cull") {
		if len(tokens) != 2 do return item, false
		item = Shader_Block_Item{
			kind = .Cull,
			raw_text = strings.clone(raw),
			cull = strings.clone(tokens[1].text),
		}
		return item, true
	}
	if shader_eq_ci(kw, "qer_editorimage") {
		if len(tokens) != 2 do return item, false
		item = Shader_Block_Item{
			kind = .EditorImage,
			raw_text = strings.clone(raw),
			editorimage = strings.clone(tokens[1].text),
		}
		return item, true
	}
	return item, false
}

@(private)
shader_parse_stage_statement :: proc(tokens: []Shader_Scan_Token, raw: string) -> (item: Shader_Stage_Item, ok: bool) {
	if len(tokens) == 0 do return item, false
	kw := tokens[0].text

	if shader_eq_ci(kw, "map") || shader_eq_ci(kw, "clampmap") {
		if len(tokens) != 2 do return item, false
		val := tokens[1].text
		m: Shader_Map
		if shader_eq_ci(kw, "map") && shader_eq_ci(val, "$lightmap") {
			m.kind = .Lightmap
		} else if shader_eq_ci(kw, "map") && shader_eq_ci(val, "$whiteimage") {
			m.kind = .Whiteimage
		} else if shader_eq_ci(kw, "clampmap") {
			m.kind = .ClampMap
			m.path = strings.clone(val)
		} else {
			m.kind = .Map
			m.path = strings.clone(val)
		}
		item = Shader_Stage_Item{
			kind = .Map,
			raw_text = strings.clone(raw),
			map_data = m,
		}
		return item, true
	}

	if len(tokens) == 1 {
		if shader_eq_ci(kw, "$lightmap") {
			item = Shader_Stage_Item{
				kind = .Map,
				raw_text = strings.clone(raw),
				map_data = Shader_Map{kind = .Lightmap},
			}
			return item, true
		}
		if shader_eq_ci(kw, "$whiteimage") {
			item = Shader_Stage_Item{
				kind = .Map,
				raw_text = strings.clone(raw),
				map_data = Shader_Map{kind = .Whiteimage},
			}
			return item, true
		}
	}

	if shader_eq_ci(kw, "animMap") {
		if len(tokens) < 3 do return item, false
		freq, freq_ok := shader_parse_f32(tokens[1].text)
		if !freq_ok do return item, false
		m := Shader_Map{kind = .AnimMap, freq = freq}
		for i in 2 ..< len(tokens) {
			append(&m.frames, strings.clone(tokens[i].text))
		}
		item = Shader_Stage_Item{
			kind = .Map,
			raw_text = strings.clone(raw),
			map_data = m,
		}
		return item, true
	}

	if shader_eq_ci(kw, "blendFunc") {
		if len(tokens) == 2 {
			v := tokens[1].text
			b: Shader_Blend
			if shader_eq_ci(v, "add") {
				b.kind = .Add
			} else if shader_eq_ci(v, "filter") {
				b.kind = .Filter
			} else if shader_eq_ci(v, "blend") {
				b.kind = .Blend
			} else {
				return item, false
			}
			item = Shader_Stage_Item{
				kind = .Blend,
				raw_text = strings.clone(raw),
				blend = b,
			}
			return item, true
		}
		if len(tokens) == 3 {
			if !shader_is_gl_token(tokens[1].text) || !shader_is_gl_token(tokens[2].text) do return item, false
			b := Shader_Blend{
				kind = .GlPair,
				src = strings.clone(tokens[1].text),
				dst = strings.clone(tokens[2].text),
			}
			item = Shader_Stage_Item{
				kind = .Blend,
				raw_text = strings.clone(raw),
				blend = b,
			}
			return item, true
		}
		return item, false
	}

	if shader_eq_ci(kw, "rgbGen") {
		g: Shader_RgbGen
		parsed := false
		if len(tokens) == 2 {
			v := tokens[1].text
			if shader_eq_ci(v, "identity") {
				g.kind = .Identity
				parsed = true
			} else if shader_eq_ci(v, "vertex") {
				g.kind = .Vertex
				parsed = true
			} else if shader_eq_ci(v, "exactVertex") {
				g.kind = .ExactVertex
				parsed = true
			} else if shader_eq_ci(v, "identityLighting") {
				g.kind = .IdentityLighting
				parsed = true
			} else if shader_eq_ci(v, "lightingDiffuse") {
				g.kind = .LightingDiffuse
				parsed = true
			} else if shader_eq_ci(v, "entity") {
				g.kind = .Entity
				parsed = true
			} else if shader_eq_ci(v, "oneMinusVertex") {
				g.kind = .OneMinusVertex
				parsed = true
			} else if shader_eq_ci(v, "oneMinusEntity") {
				g.kind = .OneMinusEntity
				parsed = true
			}
		} else if len(tokens) >= 3 && shader_eq_ci(tokens[1].text, "const") {
			color, color_ok := shader_parse_rgb_const_values(tokens[2:])
			if color_ok {
				g = Shader_RgbGen{kind = .Const, color = color}
				parsed = true
			}
		} else if len(tokens) == 7 && shader_eq_ci(tokens[1].text, "wave") {
			fn, fn_ok := shader_parse_wave_func(tokens[2].text)
			base, base_ok := shader_parse_f32(tokens[3].text)
			amp, amp_ok := shader_parse_f32(tokens[4].text)
			phase, phase_ok := shader_parse_f32(tokens[5].text)
			freq, freq_ok := shader_parse_f32(tokens[6].text)
			if fn_ok && base_ok && amp_ok && phase_ok && freq_ok {
				g = Shader_RgbGen{
					kind = .Wave,
					func = fn,
					base = base,
					amp = amp,
					phase = phase,
					freq = freq,
				}
				parsed = true
			}
		}
		if !parsed {
			g = Shader_RgbGen{
				kind = .Unknown,
				unknown = shader_clone_value_after_keyword(raw, kw),
			}
		}
		item = Shader_Stage_Item{
			kind = .RgbGen,
			raw_text = strings.clone(raw),
			rgb_gen = g,
		}
		return item, true
	}

	if shader_eq_ci(kw, "alphaGen") {
		g: Shader_AlphaGen
		parsed := false
		if len(tokens) == 2 {
			v := tokens[1].text
			if shader_eq_ci(v, "identity") {
				g.kind = .Identity
				parsed = true
			} else if shader_eq_ci(v, "vertex") {
				g.kind = .Vertex
				parsed = true
			} else if shader_eq_ci(v, "portal") {
				g.kind = .Portal
				parsed = true
			} else if shader_eq_ci(v, "oneMinusVertex") {
				g.kind = .OneMinusVertex
				parsed = true
			}
		} else if len(tokens) == 3 && shader_eq_ci(tokens[1].text, "const") {
			a, a_ok := shader_parse_f32(tokens[2].text)
			if a_ok {
				g = Shader_AlphaGen{kind = .Const, alpha = a}
				parsed = true
			}
		} else if len(tokens) == 7 && shader_eq_ci(tokens[1].text, "wave") {
			fn, fn_ok := shader_parse_wave_func(tokens[2].text)
			base, base_ok := shader_parse_f32(tokens[3].text)
			amp, amp_ok := shader_parse_f32(tokens[4].text)
			phase, phase_ok := shader_parse_f32(tokens[5].text)
			freq, freq_ok := shader_parse_f32(tokens[6].text)
			if fn_ok && base_ok && amp_ok && phase_ok && freq_ok {
				g = Shader_AlphaGen{
					kind = .Wave,
					func = fn,
					base = base,
					amp = amp,
					phase = phase,
					freq = freq,
				}
				parsed = true
			}
		}
		if !parsed {
			g = Shader_AlphaGen{
				kind = .Unknown,
				unknown = shader_clone_value_after_keyword(raw, kw),
			}
		}
		item = Shader_Stage_Item{
			kind = .AlphaGen,
			raw_text = strings.clone(raw),
			alpha_gen = g,
		}
		return item, true
	}

	if shader_eq_ci(kw, "alphaFunc") {
		if len(tokens) != 2 do return item, false
		af := Shader_AlphaFunc{has = true, func = strings.clone(tokens[1].text)}
		item = Shader_Stage_Item{
			kind = .AlphaFunc,
			raw_text = strings.clone(raw),
			alpha_func = af,
		}
		return item, true
	}

	if shader_eq_ci(kw, "tcGen") {
		g: Shader_TcGen_Kind
		g = .Unknown
		if len(tokens) == 2 {
			v := tokens[1].text
			if shader_eq_ci(v, "base") {
				g = .Base
			} else if shader_eq_ci(v, "environment") {
				g = .Environment
			}
		}
		item = Shader_Stage_Item{
			kind = .TcGen,
			raw_text = strings.clone(raw),
			tc_gen = g,
		}
		if g == .Unknown {
			item.tc_gen_unknown = shader_clone_value_after_keyword(raw, kw)
		}
		return item, true
	}

	if shader_eq_ci(kw, "tcMod") {
		if len(tokens) < 2 do return item, false
		sub := tokens[1].text
		m: Shader_TcMod
		if shader_eq_ci(sub, "scroll") {
			if len(tokens) != 4 do return item, false
			s, s_ok := shader_parse_f32(tokens[2].text)
			if !s_ok do return item, false
			t, t_ok := shader_parse_f32(tokens[3].text)
			if !t_ok do return item, false
			m = Shader_TcMod{kind = .Scroll, s = s, t = t}
		} else if shader_eq_ci(sub, "scale") {
			if len(tokens) != 4 do return item, false
			s, s_ok := shader_parse_f32(tokens[2].text)
			if !s_ok do return item, false
			t, t_ok := shader_parse_f32(tokens[3].text)
			if !t_ok do return item, false
			m = Shader_TcMod{kind = .Scale, s = s, t = t}
		} else if shader_eq_ci(sub, "rotate") {
			if len(tokens) != 3 do return item, false
			angle, angle_ok := shader_parse_f32(tokens[2].text)
			if !angle_ok do return item, false
			m = Shader_TcMod{kind = .Rotate, angle = angle}
		} else if shader_eq_ci(sub, "stretch") {
			if len(tokens) != 7 do return item, false
			fn, fn_ok := shader_parse_wave_func(tokens[2].text)
			if !fn_ok do return item, false
			base, base_ok := shader_parse_f32(tokens[3].text)
			if !base_ok do return item, false
			amp, amp_ok := shader_parse_f32(tokens[4].text)
			if !amp_ok do return item, false
			phase, phase_ok := shader_parse_f32(tokens[5].text)
			if !phase_ok do return item, false
			freq, freq_ok := shader_parse_f32(tokens[6].text)
			if !freq_ok do return item, false
			m = Shader_TcMod{
				kind = .Stretch,
				func = fn,
				base = base,
				amp = amp,
				phase = phase,
				freq = freq,
			}
		} else if shader_eq_ci(sub, "turb") {
			if len(tokens) != 6 do return item, false
			base, base_ok := shader_parse_f32(tokens[2].text)
			if !base_ok do return item, false
			amp, amp_ok := shader_parse_f32(tokens[3].text)
			if !amp_ok do return item, false
			phase, phase_ok := shader_parse_f32(tokens[4].text)
			if !phase_ok do return item, false
			freq, freq_ok := shader_parse_f32(tokens[5].text)
			if !freq_ok do return item, false
			m = Shader_TcMod{
				kind = .Turb,
				func = .Sin,
				base = base,
				amp = amp,
				phase = phase,
				freq = freq,
			}
		} else {
			return item, false
		}
		item = Shader_Stage_Item{
			kind = .TcMod,
			raw_text = strings.clone(raw),
			tc_mod = m,
		}
		return item, true
	}

	return item, false
}

@(private)
shader_try_block_line :: proc(s: string, token_pos: int) -> (item: Shader_Block_Item, ok: bool, last_end: int, next_pos: int) {
	tokens, le, np := shader_scan_statement(s, token_pos)
	defer delete(tokens)
	last_end = le
	next_pos = np
	if len(tokens) == 0 do return item, false, last_end, next_pos
	parsed, parsed_ok := shader_parse_block_statement(tokens[:], s[token_pos:last_end])
	item = parsed
	ok = parsed_ok
	return
}

@(private)
shader_try_stage_line :: proc(s: string, token_pos: int) -> (item: Shader_Stage_Item, ok: bool, last_end: int, next_pos: int) {
	tokens, le, np := shader_scan_statement(s, token_pos)
	defer delete(tokens)
	last_end = le
	next_pos = np
	if len(tokens) == 0 do return item, false, last_end, next_pos
	parsed, parsed_ok := shader_parse_stage_statement(tokens[:], s[token_pos:last_end])
	item = parsed
	ok = parsed_ok
	return
}

@(private)
shader_parse_block_body :: proc(block: ^Shader_Block, s: string, pos: ^int) {
	raw_start := pos^
	for {
		token_pos := shader_skip_trivia(s, pos^)
		if token_pos >= len(s) {
			if token_pos > raw_start {
				append(&block.items, Shader_Block_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			pos^ = len(s)
			block.has_close = false
			block.close_raw = ""
			return
		}
		if s[token_pos] == '}' {
			if token_pos > raw_start {
				append(&block.items, Shader_Block_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			block.has_close = true
			block.close_raw = strings.clone("}")
			pos^ = token_pos + 1
			return
		}
		if s[token_pos] == '{' {
			if token_pos > raw_start {
				append(&block.items, Shader_Block_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			stage := new(Shader_Stage)
			stage^ = Shader_Stage{}
			stage.open_raw = strings.clone("{")
			stage.has_close = false
			stage.close_raw = ""
			body_pos := token_pos + 1
			shader_parse_stage_body(stage, s, &body_pos)
			append(&block.items, Shader_Block_Item{kind = .Stage, stage = stage})
			pos^ = body_pos
			raw_start = pos^
			continue
		}
		item, ok, last_end, next_pos := shader_try_block_line(s, token_pos)
		if ok {
			if token_pos > raw_start {
				append(&block.items, Shader_Block_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			append(&block.items, item)
			pos^ = last_end
			raw_start = last_end
			continue
		}
		if next_pos > token_pos {
			pos^ = next_pos
		} else if last_end > token_pos {
			pos^ = last_end
		} else {
			pos^ = token_pos + 1
		}
	}
}

@(private)
shader_parse_stage_body :: proc(stage: ^Shader_Stage, s: string, pos: ^int) {
	raw_start := pos^
	for {
		token_pos := shader_skip_trivia(s, pos^)
		if token_pos >= len(s) {
			if token_pos > raw_start {
				append(&stage.items, Shader_Stage_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			pos^ = len(s)
			stage.has_close = false
			stage.close_raw = ""
			return
		}
		if s[token_pos] == '}' {
			if token_pos > raw_start {
				append(&stage.items, Shader_Stage_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			stage.has_close = true
			stage.close_raw = strings.clone("}")
			pos^ = token_pos + 1
			return
		}
		if s[token_pos] == '{' {
			pos^ = token_pos + 1
			continue
		}
		item, ok, last_end, next_pos := shader_try_stage_line(s, token_pos)
		if ok {
			if token_pos > raw_start {
				append(&stage.items, Shader_Stage_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			append(&stage.items, item)
			pos^ = last_end
			raw_start = last_end
			continue
		}
		if next_pos > token_pos {
			pos^ = next_pos
		} else if last_end > token_pos {
			pos^ = last_end
		} else {
			pos^ = token_pos + 1
		}
	}
}

shader_file_parse :: proc(text: string) -> Shader_File {
	file: Shader_File
	s := text
	pos := 0
	raw_start := 0
	for {
		token_pos := shader_skip_trivia(s, pos)
		if token_pos >= len(s) {
			if token_pos > raw_start {
				append(&file.items, Shader_File_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			break
		}
		if s[token_pos] == '{' || s[token_pos] == '}' {
			pos = token_pos + 1
			continue
		}
		name_end, name_ok := shader_read_token_end(s, token_pos)
		if !name_ok || name_end <= token_pos {
			pos = token_pos + 1
			continue
		}
		after_name := shader_skip_trivia(s, name_end)
		if after_name < len(s) && s[after_name] == '{' {
			if token_pos > raw_start {
				append(&file.items, Shader_File_Item{
					kind = .Raw,
					raw_text = strings.clone(s[raw_start:token_pos]),
				})
			}
			block := new(Shader_Block)
			block^ = Shader_Block{}
			block.name = strings.clone(s[token_pos:name_end])
			block.name_dirty = false
			block.header_raw = strings.clone(s[token_pos:after_name + 1])
			block.header_tail_raw = strings.clone(s[name_end:after_name + 1])
			block.has_close = false
			block.close_raw = ""
			body_pos := after_name + 1
			shader_parse_block_body(block, s, &body_pos)
			pos = body_pos
			raw_start = pos
			append(&file.items, Shader_File_Item{kind = .Shader, block = block})
			continue
		}
		pos = name_end
		if pos <= token_pos do pos = token_pos + 1
	}
	return file
}
