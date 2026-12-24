// SPDX-License-Identifier: GPL-2.0-or-later
package texsuite

import "core:fmt"
import "core:image"
@(require) import "core:image/png"
@(require) import "core:image/tga"
import "core:os"
import "core:path/filepath"
import "core:strings"

@(private)
atlas_load_picture_with_label :: proc(path: string, label: string) -> (pic: Atlas_Picture, ok: bool, message: string) {
	show := label
	if show == "" {
		show = filepath.base(path)
		if show == "" || show == "." do show = "picture"
	}
	if path == "" {
		message = "the file path is empty"
		return
	}
	abs_path, abs_err := filepath.abs(path, context.allocator)
	resolved := ""
	if abs_err == nil && len(abs_path) > 0 {
		resolved = abs_path
	} else {
		if len(abs_path) > 0 do delete(abs_path)
		resolved = strings.clone(path)
	}
	name := ""
	pixels: []u8
	width, height := 0, 0
	defer {
		if !ok {
			if len(resolved) > 0 do delete(resolved)
			if len(name) > 0 do delete(name)
			if pixels != nil do delete(pixels)
		}
	}
	ext := filepath.ext(filepath.base(path))
	is_texlab := strings.equal_fold(ext, ".texlab")
	if is_texlab {
		doc, doc_ok, doc_message := load_doc(path)
		if !doc_ok {
			detail := doc_message
			if detail == "" do detail = "could not load the document"
			message = fmt.tprintf("%s: %s", show, detail)
			return
		}
		width = doc.width
		height = doc.height
		if width < 1 || height < 1 || width > ATLAS_MAX_SIZE || height > ATLAS_MAX_SIZE {
			doc_destroy(&doc)
			message = fmt.tprintf("%s: the picture is too large (%d x %d)", show, width, height)
			return
		}
		pixels = render(&doc)
		doc_destroy(&doc)
		if pixels == nil || len(pixels) < width * height * 4 {
			message = fmt.tprintf("%s: could not render the picture", show)
			return
		}
	} else {
		data, read_err := os.read_entire_file(path, context.allocator)
		if read_err != nil {
			message = fmt.tprintf("%s: could not read the picture", show)
			return
		}
		defer delete(data)
		if len(data) == 0 {
			message = fmt.tprintf("%s: not a readable PNG or TGA picture", show)
			return
		}
		img, img_err := image.load_from_bytes(data, {.alpha_add_if_missing}, context.allocator)
		if img_err != nil || img == nil {
			message = fmt.tprintf("%s: not a readable PNG or TGA picture", show)
			return
		}
		defer image.destroy(img)
		if img.which != .PNG && img.which != .TGA {
			message = fmt.tprintf("%s: not a readable PNG or TGA picture", show)
			return
		}
		width = img.width
		height = img.height
		if width < 1 || height < 1 {
			message = fmt.tprintf("%s: the picture has no pixels", show)
			return
		}
		if width > ATLAS_MAX_SIZE || height > ATLAS_MAX_SIZE {
			message = fmt.tprintf("%s: the picture is too large (%d x %d)", show, width, height)
			return
		}
		if img.depth != 8 {
			message = fmt.tprintf("%s: only 8-bit pictures are supported", show)
			return
		}
		if img.channels < 1 || img.channels > 4 {
			message = fmt.tprintf("%s: unsupported picture channel count", show)
			return
		}
		need := width * height * img.channels
		if len(img.pixels) < need {
			message = fmt.tprintf("%s: the picture data is short", show)
			return
		}
		pixels = make([]u8, width * height * 4)
		if pixels == nil {
			message = fmt.tprintf("%s: could not allocate the picture pixels", show)
			return
		}
		for i in 0 ..< width * height {
			base := i * img.channels
			r, g, b, a := u8(0), u8(0), u8(0), u8(255)
			switch img.channels {
			case 1:
				r, g, b = img.pixels[base], img.pixels[base], img.pixels[base]
			case 2:
				r, g, b = img.pixels[base], img.pixels[base], img.pixels[base]
				a = img.pixels[base + 1]
			case 3:
				r, g, b = img.pixels[base], img.pixels[base + 1], img.pixels[base + 2]
			case 4:
				r, g, b, a = img.pixels[base], img.pixels[base + 1], img.pixels[base + 2], img.pixels[base + 3]
			}
			pixels[i * 4] = r
			pixels[i * 4 + 1] = g
			pixels[i * 4 + 2] = b
			pixels[i * 4 + 3] = a
		}
	}
	base_name := filepath.base(path)
	extension := filepath.ext(base_name)
	stem := base_name
	if len(extension) > 0 && len(extension) <= len(base_name) {
		stem = base_name[:len(base_name) - len(extension)]
	}
	if len(stem) == 0 do stem = "picture"
	name = strings.clone(stem)
	if len(name) == 0 {
		message = fmt.tprintf("%s: could not allocate the picture name", show)
		return
	}
	pic = Atlas_Picture{
		name   = name,
		path   = resolved,
		width  = width,
		height = height,
		pixels = pixels,
	}
	ok = true
	return
}

atlas_load_picture :: proc(path: string) -> (pic: Atlas_Picture, ok: bool, message: string) {
	label := filepath.base(path)
	if path == "" || label == "." do label = "picture"
	return atlas_load_picture_with_label(path, label)
}
