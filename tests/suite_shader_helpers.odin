// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:testing"
import "src:texsuite"

// Synthetic two-shader text with comments, unknown directives, odd spacing,
// inline comments and trailing top-level text. Every single-field edit test
// uses this fixture so unrelated bytes can be compared exactly.
SHADER_EDIT_FIXTURE :: `// leading top-level comment
textures/first // header trivia
{
    // leading block comment
    surfaceparm nolightmap
    surfaceparm trans
    q3map_bounce 1
    cull  back // keep cull comment
    qer_editorimage textures/first_ed /* keep editor comment */
    {
        map textures/first_map.tga
        // stage one comment
        blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
        rgbGen wave sin 0.5 0.25 0.0 2.0
        alphaGen const 0.75
        alphaFunc GE128
        tcGen base
        tcMod scroll 0.25 -0.5
        tcMod rotate 45
        q3map_unknown_stage foo // keep unknown
    }
    // between stages
    {
        clampmap textures/first_clamp.tga
        blendFunc add
        rgbGen exactVertex
        alphaGen vertex
        tcMod scale 2 3
    }
}
textures/second /* header comment */
{
    surfaceparm  metal // second parm inline
    cull none
    qer_editorimage textures/second_ed.tga
    {
        map $lightmap
        blendFunc blend
        rgbGen lightingDiffuse
        alphaGen oneMinusVertex
        tcMod stretch triangle 1 0.1 0 0.5
        tcMod turb 0.125 0.25 0.375 0.5
    }
}
unknown top-level trailing line
`

SHADER_ROUNDTRIP_TEXT :: `// leading bytes that are not a shader
some unknown top-level words and "quoted text" /* plus a block comment */
textures/room/wall
{
	// odd indentation below
	qer_editorimage textures/room/wall_editor.tga // editor image inline
	q3map_material Stone
	deformVertexes wave 100 sin 0 5 0 1
	surfaceparm nolightmap
	surfaceparm  metal
	cull  back

	{
		map textures/room/wall.tga
		blendFunc GL_SRC_ALPHA GL_ONE_MINUS_SRC_ALPHA
		rgbGen wave sin 0.5 0.25 0.0 2.0
		tcMod scroll 0.25 -0.5
		q3map_stage_unknown foo bar
		tcGen bogusForm
		tcMod wobble 1 2
		/* block comment inside stage */
	}
	/* comment between stages */
	{
		clampmap textures/room/clamp.tga
		blendFunc add
		alphaGen const 0.75
		alphaFunc GE128
	}
}
graphics/sky /* inline name comment */
{
	cull none
	$lightmap
	{
		map $whiteimage
		blendFunc filter
		rgbGen wave triangle 0.5 0.25 0.0 2.0
		alphaGen wave noise 1 0 0 1
		tcMod rotate 45
		tcMod stretch square 1 0.1 0 0.5
		tcMod turb 0.125 0.25 0.375 0.5
		tcMod scale 2 3
		animMap 4 textures/room/a.tga textures/room/b.tga
	}
	{
		map $lightmap
	}
}
// trailing top-level bytes with no braces
just some words
`

// Malformed known lines and unknown directives mixed with a final known map and
// cull. Everything except those two known statements must survive edits raw.
SHADER_UNKNOWN_TEXT :: `textures/unknown {
    surfaceparm
    cull
    qer_editorimage
    surfaceparm solid extra
    cull back extra
    q3map_lightmapSampleOffset 1
    deformVertexes wave 100 sin 0 1 0 0
    {
        map
        map textures/ok.tga extra
        clampmap
        animMap 2
        animMap nope textures/a.tga
        $lightmap extra
        blendFunc
        blendFunc bogus
        blendFunc GL_SRC_ALPHA
        blendFunc GL_SRC_ALPHA not_a_gl_token
        blendFunc add extra
        rgbGen bogus
        rgbGen const 1 2
        rgbGen const 1 2 nope
        rgbGen wave sin 0 1 0
        rgbGen wave bogus 0 1 0 1
        alphaGen bogus
        alphaGen const
        alphaGen const nope
        alphaGen wave sin 0 1 0
        alphaFunc
        tcGen
        tcGen world
        tcMod
        tcMod scroll 1
        tcMod scale 1 nope
        tcMod rotate
        tcMod stretch bogus 1 2 3 4
        tcMod turb 1 2 3
        tcMod wobble 1 2
        // keep trailing comment
        map textures/after_unknown.tga
    }
    cull front
}
`

shader_find :: proc(haystack, needle: string) -> int {
	if len(needle) == 0 do return 0
	if len(needle) > len(haystack) do return -1
	for i in 0 ..< len(haystack) - len(needle) + 1 {
		if haystack[i:i + len(needle)] == needle do return i
	}
	return -1
}

shader_contains :: proc(haystack, needle: string) -> bool {
	return shader_find(haystack, needle) >= 0
}

shader_bytes_are_text :: proc(bytes: []u8, text: string) -> bool {
	if len(bytes) != len(text) do return false
	for i in 0 ..< len(bytes) {
		if bytes[i] != text[i] do return false
	}
	return true
}

shader_expect_text :: proc(t: ^testing.T, file: ^texsuite.Shader_File, expected, what: string) {
	got := texsuite.shader_file_to_string(file)
	defer delete(got)
	testing.expectf(t, got == expected, "%s: text mismatch\nwant:\n%s\ngot:\n%s", what, expected, got)
}

shader_expect_roundtrip :: proc(t: ^testing.T, text, what: string) {
	file := texsuite.shader_file_parse(text)
	defer texsuite.shader_file_destroy(&file)
	shader_expect_text(t, &file, text, what)

	written := texsuite.shader_file_to_string(&file)
	defer delete(written)
	again := texsuite.shader_file_parse(written)
	defer texsuite.shader_file_destroy(&again)
	shader_expect_text(t, &again, text, what)
}

// Asserts that `edited` is exactly `original` with the first occurrence of
// `old` replaced by `new`. This proves comments, unknown directives, spacing
// and every other raw byte survived an edit untouched.
shader_expect_edit :: proc(t: ^testing.T, original, edited, old, new, what: string) {
	idx := shader_find(original, old)
	if !testing.expectf(t, idx >= 0, "%s: edit anchor not found: %s", what, old) do return
	prefix := original[:idx]
	suffix := original[idx + len(old):]
	want_len := len(prefix) + len(new) + len(suffix)
	if !testing.expectf(t, len(edited) == want_len, "%s: edited length %d, want %d", what, len(edited), want_len) do return
	testing.expectf(t, edited[:len(prefix)] == prefix, "%s: bytes before edited span changed", what)
	got_mid := edited[len(prefix):len(prefix) + len(new)]
	testing.expectf(t, got_mid == new, "%s: edited span mismatch: got %s want %s", what, got_mid, new)
	testing.expectf(t, edited[len(prefix) + len(new):] == suffix, "%s: bytes after edited span changed", what)
}

shader_f32_near :: proc(got, want, tol: f32) -> bool {
	diff := got - want
	if diff < 0 do diff = -diff
	return diff <= tol
}

shader_expect_f32 :: proc(t: ^testing.T, got, want, tol: f32, what: string) {
	testing.expectf(t, shader_f32_near(got, want, tol), "%s: got %v want %v (tol %v)", what, got, want, tol)
}

shader_expect_frames :: proc(t: ^testing.T, got, want: []string, what: string) {
	if !testing.expectf(t, len(got) == len(want), "%s: frame count %d want %d", what, len(got), len(want)) do return
	for i in 0 ..< len(want) {
		testing.expectf(t, got[i] == want[i], "%s: frame %d got %s want %s", what, i, got[i], want[i])
	}
}

shader_expect_stage_map_path :: proc(t: ^testing.T, stage: ^texsuite.Shader_Stage, path, what: string) {
	item := texsuite.shader_stage_find_item(stage, .Map)
	if !testing.expectf(t, item != nil, "%s: stage has no map item", what) do return
	testing.expectf(t, item.map_data.kind == .Map && item.map_data.path == path,
		"%s: map got kind %v path %s, want map %s", what, item.map_data.kind, item.map_data.path, path)
}
