// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:os"
import "core:strings"
import "core:sync"
import "core:testing"
import "src:texture"

@(private="file")
RLT_PNG22_B64 :: "iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAYAAABytg0kAAAAFElEQVR4nGP4z8DwHwRZGME0AwMAPv8GAPpcE7AAAAAASUVORK5CYII="

@(private="file")
rlt_bytes :: proc(b64: string) -> []u8 {
	data, err := base64.decode(b64, base64.DEC_TABLE, context.temp_allocator)
	if err != nil do return nil
	return data
}

@(private="file")
rlt_put_be32 :: proc(data: []u8, at: int, v: u32) {
	data[at], data[at + 1], data[at + 2], data[at + 3] = u8(v >> 24), u8(v >> 16), u8(v >> 8), u8(v)
}

@(private="file")
rlt_put_le16 :: proc(data: []u8, at: int, v: u16) {
	data[at], data[at + 1] = u8(v), u8(v >> 8)
}

@(private="file")
rlt_put_le32 :: proc(data: []u8, at: int, v: u32) {
	data[at], data[at + 1], data[at + 2], data[at + 3] = u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24)
}

@(test)
reader_limits_oversized_headers_rejected_before_decode :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()
	dir := test_temp_path(t, "reader-limits-headers")
	_ = os.make_directory(dir)
	root := strings.concatenate({dir, "/"}, context.temp_allocator)
	defer os.remove(root)

	png_huge := strings.concatenate({root, "huge.png"}, context.temp_allocator)
	png_ok := strings.concatenate({root, "ok.png"}, context.temp_allocator)
	jpg_huge := strings.concatenate({root, "huge.jpg"}, context.temp_allocator)
	bmp_huge := strings.concatenate({root, "huge.bmp"}, context.temp_allocator)
	tga_huge := strings.concatenate({root, "huge.tga"}, context.temp_allocator)
	defer os.remove(png_huge); defer os.remove(png_ok); defer os.remove(jpg_huge)
	defer os.remove(bmp_huge); defer os.remove(tga_huge)

	src := rlt_bytes(RLT_PNG22_B64)
	testing.expect(t, len(src) >= 24, "local sample PNG has an IHDR header")
	if len(src) < 24 do return

	// Header-only PNG declaring 16384x16384: rejected from the header, never decoded.
	png_header := make([]u8, 24, context.temp_allocator)
	copy(png_header, src[:24])
	rlt_put_be32(png_header, 16, 16384)
	rlt_put_be32(png_header, 20, 16384)
	_ = os.write_entire_file(png_huge, png_header)
	if _, ok, msg := texture.texture_load(png_huge); testing.expect(t, !ok, "oversized PNG header is refused") {
		testing.expectf(t, strings.contains(msg, "large") && strings.contains(msg, "16384x16384") && !strings.contains(msg, "not readable"), "oversized PNG header message: %s", msg)
	}

	// A valid tiny PNG still loads normally.
	_ = os.write_entire_file(png_ok, src)
	if tp, ok, msg := texture.texture_load(png_ok); testing.expectf(t, ok && tp != nil, "valid tiny PNG still loads: %s", msg) {
		testing.expectf(t, tp.width == 2 && tp.height == 2 && len(tp.pixels) == 16, "valid tiny PNG dimensions/pixels: %dx%d (%d bytes)", tp.width, tp.height, len(tp.pixels))
	}

	// Header-only JPEG declaring 16384x16384 via SOF0.
	jpg_header := [11]u8{0xFF, 0xD8, 0xFF, 0xC0, 0x00, 0x11, 0x08, 0x40, 0x00, 0x40, 0x00}
	_ = os.write_entire_file(jpg_huge, jpg_header[:])
	if _, ok, msg := texture.texture_load(jpg_huge); testing.expect(t, !ok, "oversized JPEG header is refused") {
		testing.expectf(t, strings.contains(msg, "large") && strings.contains(msg, "16384x16384") && !strings.contains(msg, "not readable"), "oversized JPEG header message: %s", msg)
	}

	// Header-only BMP declaring 16384x16384.
	bmp_header := make([]u8, 26, context.temp_allocator)
	bmp_header[0], bmp_header[1] = 'B', 'M'
	rlt_put_le32(bmp_header, 14, 40)
	rlt_put_le32(bmp_header, 18, 16384)
	rlt_put_le32(bmp_header, 22, 16384)
	_ = os.write_entire_file(bmp_huge, bmp_header)
	if _, ok, msg := texture.texture_load(bmp_huge); testing.expect(t, !ok, "oversized BMP header is refused") {
		testing.expectf(t, strings.contains(msg, "large") && strings.contains(msg, "16384x16384") && !strings.contains(msg, "not readable"), "oversized BMP header message: %s", msg)
	}

	// Header-only TGA declaring 16384x16384.
	tga_header := make([]u8, 18, context.temp_allocator)
	tga_header[2] = 2 // uncompressed true-colour
	rlt_put_le16(tga_header, 12, 16384)
	rlt_put_le16(tga_header, 14, 16384)
	_ = os.write_entire_file(tga_huge, tga_header)
	if _, ok, msg := texture.texture_load(tga_huge); testing.expect(t, !ok, "oversized TGA header is refused") {
		testing.expectf(t, strings.contains(msg, "large") && strings.contains(msg, "16384x16384") && !strings.contains(msg, "not readable"), "oversized TGA header message: %s", msg)
	}
}

@(test)
reader_limits_alias_retires_old_texture :: proc(t: ^testing.T) {
	sync.mutex_lock(&TEXTURE_TEST_LOCK)
	defer sync.mutex_unlock(&TEXTURE_TEST_LOCK)
	texture.texture_cache_clear()
	defer texture.texture_cache_clear()

	old_pixels := make([]u8, 2 * 2 * 4, context.allocator)
	for i in 0 ..< len(old_pixels) do old_pixels[i] = u8(i + 1)
	old := texture.texture_register_painted("reader-limits-old", 2, 2, old_pixels)
	old_width, old_height := old.width, old.height

	fresh_pixels := make([]u8, 4, context.allocator)
	fresh_pixels[0], fresh_pixels[1], fresh_pixels[2], fresh_pixels[3] = 9, 8, 7, 255
	fresh := texture.texture_register_painted("reader-limits-fresh", 1, 1, fresh_pixels)

	gen_before := texture.texture_cache_generation()
	texture.texture_alias("reader-limits-old", fresh)
	gen_after := texture.texture_cache_generation()
	testing.expectf(t, gen_after > gen_before, "alias bumps cache generation: %d -> %d", gen_before, gen_after)
	testing.expectf(t, texture.texture_lookup("reader-limits-old") == fresh, "alias replaces the cache mapping")

	// The replaced texture is retired, not freed, so it stays readable and unchanged.
	testing.expectf(t, old.width == old_width && old.height == old_height && len(old.pixels) == len(old_pixels), "old texture metadata survives alias")
	if len(old.pixels) == len(old_pixels) {
		for i in 0 ..< len(old.pixels) do testing.expectf(t, old.pixels[i] == u8(i + 1), "old texture pixel %d unchanged after alias", i)
	}

	// Aliasing the same pointer is a no-op and does not bump generation.
	gen_noop := texture.texture_cache_generation()
	texture.texture_alias("reader-limits-old", fresh)
	testing.expectf(t, texture.texture_cache_generation() == gen_noop, "same-pointer alias does not bump generation")
	testing.expectf(t, texture.texture_lookup("reader-limits-old") == fresh, "same-pointer alias keeps mapping")

	// Aliasing an absent name registers it and bumps generation.
	gen_add := texture.texture_cache_generation()
	texture.texture_alias("reader-limits-extra", fresh)
	testing.expectf(t, texture.texture_lookup("reader-limits-extra") == fresh, "alias registers an absent cache name")
	testing.expectf(t, texture.texture_cache_generation() > gen_add, "new alias mapping bumps generation")

	// Cache clear frees the retired texture and the aliased fresh texture once without bad frees.
	texture.texture_cache_clear()
	testing.expectf(t, texture.texture_lookup("reader-limits-old") == nil && texture.texture_lookup("reader-limits-extra") == nil && texture.texture_lookup("reader-limits-fresh") == nil, "cache clear removes all alias names")
}
