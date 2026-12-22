// SPDX-License-Identifier: GPL-2.0-or-later
// Reading material pictures for the renderers: scene.picture_sampler, filled in at start.
package texture

import "core:fmt"
import "core:slice"
import "core:strings"
import "core:sync"
import "src:scene"

@(init, private = "file")
picture_sampler_install :: proc "contextless" () {
	scene.picture_sampler = picture_sample
	scene.picture_size = picture_size
}

@(private = "file")
picture_size :: proc(id: u32) -> (w, h: int) {
	tex := picture_texture(id)
	if tex == nil do return 0, 0
	return tex.width, tex.height
}

// The last picture this thread read, so a picture is looked up once, not at every pixel.
@(private = "file", thread_local)
picture_last: struct { id: u32, generation: u64, tex: ^Texture }

@(private = "file")
picture_texture :: proc(id: u32) -> ^Texture {
	generation := sync.atomic_load(&texture_generation)
	if picture_last.id != id || picture_last.generation != generation {
		name := scene.picture_name(id)
		tex := texture_lookup(name)   // a painted picture, or a file already read
		if tex == nil do tex, _, _ = texture_load(name)
		picture_last = {id, generation, tex}   // nil is remembered too: a missing file is not tried again at every pixel
	}
	return picture_last.tex
}

@(private = "file")
picture_sample :: proc(id: u32, uv: [2]f32) -> (colour: scene.Vec3, ok: bool) {
	tex := picture_texture(id)
	if tex == nil do return {}, false
	c := sample(tex, uv)
	return {c.x, c.y, c.z}, true
}

// A picture known only as a data: image (one read out of a game file) made a painted picture of
// its own, so that saving the scene writes it beside the scene as a file. Returns the new
// picture's number, or id itself when it is no such picture or cannot be read.
picture_adopt_embedded :: proc(id: u32) -> u32 {
	uri := scene.picture_name(id)
	if !strings.has_prefix(uri, "data:") do return id
	tex, ok, _ := texture_load(uri)
	if !ok || len(tex.pixels) < tex.width * tex.height * 4 do return id
	name: string
	for i := 1; ; i += 1 {
		name = fmt.tprintf("picture-%d.png", i)
		if texture_lookup(name) == nil do break
	}
	texture_register_painted(name, tex.width, tex.height, slice.clone(tex.pixels[:tex.width * tex.height * 4]))
	return scene.picture_intern(name)
}
