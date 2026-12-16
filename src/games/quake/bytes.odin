// SPDX-License-Identifier: GPL-2.0-or-later
// Little-endian integer helpers shared by id Tech level formats.
package quake

read_le32 :: proc(b: []u8, at: int) -> u32 {
	if at < 0 || at + 4 > len(b) do return 0
	return u32(b[at]) | u32(b[at + 1]) << 8 | u32(b[at + 2]) << 16 | u32(b[at + 3]) << 24
}

write_le32 :: proc(b: []u8, at: int, v: u32) {
	if at < 0 || at + 4 > len(b) do return
	b[at] = u8(v)
	b[at + 1] = u8(v >> 8)
	b[at + 2] = u8(v >> 16)
	b[at + 3] = u8(v >> 24)
}

append_le32 :: proc(out: ^[dynamic]u8, v: u32) {
	append(out, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

read_le16 :: proc(b: []u8, at: int) -> u16 {
	if at < 0 || at + 2 > len(b) do return 0
	return u16(b[at]) | u16(b[at + 1]) << 8
}

read_i16 :: proc(b: []u8, at: int) -> i16 {
	return i16(read_le16(b, at))
}

read_f32 :: proc(b: []u8, at: int) -> f32 {
	return transmute(f32)read_le32(b, at)
}
