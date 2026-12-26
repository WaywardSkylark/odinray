// SPDX-License-Identifier: GPL-2.0-or-later
// Minimal deterministic ZIP/PK3 writer using stored (uncompressed) entries.
package quake3

import "core:fmt"
import "core:hash"
import "core:os"

Zip_Entry :: struct {
	name: string,
	data: []u8,
}

zip_local_sig :: u32(0x04034b50)
zip_central_sig :: u32(0x02014b50)
zip_eocd_sig :: u32(0x06054b50)
zip_version :: u16(20)
zip_dos_date :: u16(0x0021) // 1980-01-01

zip_append_le16 :: proc(out: ^[dynamic]u8, value: u16) {
	append(out, u8(value), u8(value >> 8))
}

zip_append_le32 :: proc(out: ^[dynamic]u8, value: u32) {
	append(out, u8(value), u8(value >> 8), u8(value >> 16), u8(value >> 24))
}

// Build a stored-method ZIP archive. Sizes and entry counts fit the classic ZIP limits;
// no zip64 records or directory entries are generated. Caller deletes the returned slice.
build_pk3 :: proc(entries: []Zip_Entry) -> []u8 {
	out: [dynamic]u8
	out.allocator = context.allocator
	for entry in entries {
		name_len := u16(len(entry.name))
		size := u32(len(entry.data))
		crc := hash.crc32(entry.data)
		zip_append_le32(&out, zip_local_sig)
		zip_append_le16(&out, zip_version)
		zip_append_le16(&out, 0) // general purpose flags
		zip_append_le16(&out, 0) // compression method: stored
		zip_append_le16(&out, 0) // modification time
		zip_append_le16(&out, zip_dos_date)
		zip_append_le32(&out, crc)
		zip_append_le32(&out, size) // compressed size
		zip_append_le32(&out, size) // uncompressed size
		zip_append_le16(&out, name_len)
		zip_append_le16(&out, 0) // extra field length
		append(&out, ..transmute([]u8)entry.name)
		append(&out, ..entry.data)
	}

	central_offset := u32(len(out))
	local_offset := u32(0)
	for entry in entries {
		name_len := u16(len(entry.name))
		size := u32(len(entry.data))
		crc := hash.crc32(entry.data)
		zip_append_le32(&out, zip_central_sig)
		zip_append_le16(&out, zip_version) // version made by
		zip_append_le16(&out, zip_version) // version needed
		zip_append_le16(&out, 0)           // general purpose flags
		zip_append_le16(&out, 0)           // compression method: stored
		zip_append_le16(&out, 0)           // modification time
		zip_append_le16(&out, zip_dos_date)
		zip_append_le32(&out, crc)
		zip_append_le32(&out, size) // compressed size
		zip_append_le32(&out, size) // uncompressed size
		zip_append_le16(&out, name_len)
		zip_append_le16(&out, 0) // extra field length
		zip_append_le16(&out, 0) // comment length
		zip_append_le16(&out, 0) // disk number start
		zip_append_le16(&out, 0) // internal attributes
		zip_append_le32(&out, 0) // external attributes
		zip_append_le32(&out, local_offset)
		append(&out, ..transmute([]u8)entry.name)
		local_offset += u32(30 + len(entry.name) + len(entry.data))
	}

	central_size := u32(len(out) - int(central_offset))
	count := u16(len(entries))
	zip_append_le32(&out, zip_eocd_sig)
	zip_append_le16(&out, 0) // number of this disk
	zip_append_le16(&out, 0) // disk with central directory
	zip_append_le16(&out, count)
	zip_append_le16(&out, count)
	zip_append_le32(&out, central_size)
	zip_append_le32(&out, central_offset)
	zip_append_le16(&out, 0) // comment length
	return out[:]
}

// The comment at the end of every PK3 odinray writes: this and the CRC-32 of all before the comment, in 8 hex digits.
@(private = "file")
PK3_MARK :: "written by odinray "

// Whether the file is there and not as write_pk3 left it: something else wrote or changed it.
pk3_changed :: proc(path: string) -> bool {
	if !os.exists(path) do return false
	data, err := os.read_entire_file(path, context.allocator)
	if err != nil do return true
	defer delete(data)
	n := len(data) - len(PK3_MARK) - 8
	if n < 0 do return true
	buf: [len(PK3_MARK) + 8]u8
	return string(data[n:]) != fmt.bprintf(buf[:], "%s%08x", PK3_MARK, hash.crc32(data[:n]))
}

// Write a PK3 archive to path, with the mark that pk3_changed looks for. On failure message is a plain error owned by
// the caller.
write_pk3 :: proc(path: string, entries: []Zip_Entry) -> (ok: bool, message: string) {
	bytes := build_pk3(entries)
	defer delete(bytes)
	bytes[len(bytes) - 2] = len(PK3_MARK) + 8   // the comment's length, the last field
	marked := fmt.aprintf("%s%s%08x", string(bytes), PK3_MARK, hash.crc32(bytes))
	defer delete(marked)
	if err := os.write_entire_file(path, marked); err != nil {
		return false, fmt.aprintf("could not write %s: %v", path, err)
	}
	return true, ""
}
