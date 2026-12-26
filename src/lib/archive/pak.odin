// SPDX-License-Identifier: GPL-2.0-or-later
package archive

import "core:strings"

// The returned name borrows the directory record.
@(private)
parse_pak_entry :: proc(b: []byte, start, n, size: int, e: ^Entry) -> (string, Error) {
	k := strings.index_byte(string(b[:56]), 0)
	if k <= 0 do return "", fail("empty or unterminated PAK name", string(b[:56]))
	name := string(b[:k])
	e.offset, e.size = int(long(b, 56)), int(long(b, 60))
	e.packed = e.size
	end := e.offset + e.size
	if e.offset < 12 || end > size || (end > start && e.offset < start+n) {
		return "", fail("invalid PAK member range", name)
	}
	if e.size > MAX_MEMBER do return "", fail("member exceeds 256 MiB", name)
	return name, nil
}

// Borrow the first matching readable range until data changes or is freed.
// This lookup skips broken records. All 56 name bytes can be significant.
// Unlike open, it makes no allocation proportional to the payload or directory,
// so the only size limit here is the supplied buffer.
find_pak :: proc(data: []byte, wanted: string) -> ([]byte, Error) {
	if len(data) < 12 || string(data[:4]) != "PACK" do return nil, fail("invalid PAK header")
	start, n := int(long(data, 4)), int(long(data, 8))
	if n%64 != 0 || start+n > len(data) do return nil, fail("invalid PAK directory range")
	next: for at := start; at < start+n; at += 64 {
		b := data[at:at+64]
		k := strings.index_byte(string(b[:56]), 0)
		if k < 0 do k = 56
		if k == 0 || k != len(wanted) do continue
		for i in 0..<k {
			if fold(b[i]) != fold(wanted[i]) do continue next
		}
		pos, size := int(long(b, 56)), int(long(b, 60))
		if pos+size <= len(data) do return data[pos:pos+size], nil
	}
	return nil, fail("member not found", wanted)
}
