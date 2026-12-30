// SPDX-License-Identifier: GPL-2.0-or-later
// Read, verify, create and edit Quake PAK and Quake III PK3 files without
// extracting them. Classic ZIP only, stored and raw deflate. No split or
// encrypted archives. Names are limited to 55 bytes in PAK and 255 in PK3.
// Directory data is limited to 32 MiB, individual payloads to 256 MiB.
// PAK must be smaller than 2 GiB, PK3 smaller than 4 GiB with <=65535 members.
//
//     a, err := archive.open(path)
//     if err != nil do return err
//     defer archive.close(&a)
//     return archive.check(&a)
//
// PK3 checks adapted from iOdinquake3's files package.
package archive

import "core:compress/deflate"
import "core:encoding/endian"
import "core:hash"
import "core:mem"
import "core:os"
import "core:strings"

// shortcut: same bounds as the engine. ZIP64 and split ZIPs are outside PK3.
MAX_MEMBER :: 256<<20
MAX_DIRECTORY :: 32<<20

Format :: enum { PAK, PK3 }
// Names, keys and unsafe reasons are borrowed until close. Treat entries as read-only.
Entry :: struct {
	name, key: string,
	offset, packed, size: int,
	method, flags: u16,
	crc: u32, // Only PK3 stores CRCs.
	previous: int,
	duplicate, directory, unsupported: bool,
	unsafe: string,
}

// Inspect keeps individual errors for check_member. Catalog also skips the
// normalized index for clients that maintain their own. In Catalog, use
// name and numeric fields only. Catalog reads follow the PK3 directory
// method and sizes, ignore CRCs and use the local header only for its
// signature and name/extra lengths. Range and decoded size checks remain.
// Use Strict or Inspect for verification. Neither read-only mode can be saved.
Mode :: enum { Strict, Inspect, Catalog }

Archive :: struct {
	mode: Mode,
	issues: map[int]string,
	directory_error: string,
	path:string,
	format:Format,
	entries:[]Entry,
	index:map[string]int,
	file:^os.File,
	info:os.File_Info,
	directory:[]byte,
	start:int,
	prefix:int, // bytes before the first ZIP member, or directory if empty
	allocator:mem.Allocator,
}

// Copy the name so diagnostics survive a failed open or a closed archive.
Failure :: struct { reason:string, member:[256]byte, length:int }
Error :: union { Failure }

@(private)
fail :: proc(reason:string, member:="" ) -> Error {
	f:=Failure{reason=reason}
	f.length=copy(f.member[:],member)
	return f
}

// Release the file and all of its directory storage.
close :: proc(a:^Archive) {
	if a.file!=nil do os.close(a.file)
	if a.allocator.procedure==nil do return
	context.allocator=a.allocator
	for e in a.entries do delete(e.key)
	delete(a.issues)
	delete(a.index)
	delete(a.entries)
	delete(a.directory)
	delete(a.path)
	os.file_info_delete(a.info,a.allocator)
	a^={}
}

@(private)
word :: proc(b:[]byte,i:int) -> u16 { return endian.unchecked_get_u16le(b[i:]) }
@(private)
long :: proc(b:[]byte,i:int) -> u32 { return endian.unchecked_get_u32le(b[i:]) }
@(private)
read_at :: proc(f:^os.File,at:int,buf:[]byte) -> bool {
	if len(buf)==0 do return true
	n,err:=os.read_at(f,buf,i64(at))
	return err==nil && n==len(buf)
}

// Open the directory only. The caller closes the result on success.
open :: proc(path:string, allocator:=context.allocator, mode:=Mode.Strict) -> (a:Archive, err:Error) {
	context.allocator=allocator
	a.mode=mode
	a.allocator=allocator
	err=load(&a,path)
	if err!=nil do close(&a)
	return
}

@(private)
load :: proc(a:^Archive,path:string) -> Error {
	allocator:=a.allocator
	f,io:=os.open(path)
	if io!=nil do return fail("cannot open package")
	a.file=f
	info,se:=os.fstat(f,allocator)
	if se!=nil do return fail("cannot stat package")
	a.info=info
	a.path=strings.clone(path)
	if info.type!=.Regular || info.size<12 || info.size>0xffff_ffff do return fail("invalid package size or type")
	h:[12]byte
	if !read_at(f,0,h[:]) do return fail("cannot read header")
	if string(h[:4])=="PACK" {
		a.format=.PAK
		a.start=int(long(h[:],4))
		n:=int(long(h[:],8))
		if info.size>0x7fff_ffff || a.start<12 || n%64!=0 || n>MAX_DIRECTORY || a.start+n>int(info.size) {
			return fail("invalid PAK directory range")
		}
		return directory(a,n,n/64,0)
	} else {
		a.format=.PK3
		return zip_end(a,int(info.size))
	}
}

@(private)
zip_end :: proc(a:^Archive,size:int) -> Error {
	tail:=make([]byte,min(size,65535+22))
	defer delete(tail)
	if !read_at(a.file,size-len(tail),tail) do return fail("cannot read package tail")
	for i:=len(tail)-22; i>=0; i-=1 {
		end:=tail[i:]
		if long(end,0)!=0x06054b50 || int(word(end,20))+22!=len(end) do continue
		count,n:=int(word(end,10)),int(long(end,12))
		a.start=size-len(end)-n
		base:=a.start-int(long(end,16))
		if long(end,4)!=0 || int(word(end,8))!=count do return fail("split PK3 directory")
		if base<0 || n>MAX_DIRECTORY || count*46>n do return fail("invalid PK3 directory range")
		a.prefix=a.start
		return directory(a,n,count,base)
	}
	return fail("missing PACK header or ZIP end record")
}

@(private)
directory :: proc(a:^Archive,n,count,base:int) -> Error {
	a.directory=make([]byte,n)
	if !read_at(a.file,a.start,a.directory) do return fail("truncated directory")
	a.entries=make([]Entry,count)
	if a.mode != .Catalog do a.index = make(map[string]int, count)
	b := a.directory
	for &e, i in a.entries {
		if a.format == .PAK {
			name, err := parse_pak_entry(b[:64], a.start, n, int(a.info.size), &e)
			if f, bad := err.(Failure); bad {
				if a.mode == .Strict do return err
				a.issues[i] = f.reason
				name = string(b[:min(f.length, 56)])
			}
			record(a, i, name)
			b = b[64:]
			continue
		}
		if len(b) < 46 || long(b, 0) != 0x02014b50 {
			return broken_tail(a, i, "invalid central directory header")
		}
		k := int(word(b, 28))
		next := 46+k+int(word(b, 30))+int(word(b, 32))
		name := string(b[46:min(len(b), 46+k)])
		if next > len(b) {
			if a.mode == .Strict do return fail("invalid central directory entry", name)
			return broken_tail(a, i, "truncated central directory entry")
		}
		e.offset = base + int(long(b, 42))
		// Some self-extracting archives include the program in every
		// offset. Others count from the beginning of the appended ZIP.
		a.prefix = min(a.prefix, e.offset)
		e.packed, e.size = int(long(b, 20)), int(long(b, 24))
		e.crc, e.flags, e.method = long(b, 16), word(b, 8), word(b, 10)
		// In Catalog the local name may be shorter. Check its actual
		// length in packed_bytes before allocating or reading the payload.
		name_bytes := a.mode == .Catalog ? 0 : k
		reason := ""
		switch {
		case k < 1 || k >= 256 || strings.index_byte(name, 0) >= 0: reason = "invalid PK3 name"
		case word(b, 34) != 0: reason = "split PK3 member"
		case e.offset+30+name_bytes+e.packed > a.start: reason = "invalid packed range"
		case e.packed > MAX_MEMBER || e.size > MAX_MEMBER: reason = "member exceeds 256 MiB"
		case e.flags&1 != 0: reason = "encrypted member"
		case e.method == 0 && e.size != e.packed: reason = "stored size mismatch"
		}
		if reason != "" {
			if a.mode == .Strict do return fail(reason, name)
			a.issues[i] = reason
		}
		record(a, i, name)
		b = b[next:]
	}
	if len(b) != 0 do return broken_tail(a, count, "unexpected bytes in directory")
	return nil
}

// A record with unknown length ends the walk. Never guess where the next starts.
@(private)
broken_tail :: proc(a: ^Archive, count: int, reason: string) -> Error {
	if a.mode == .Strict || count == 0 do return fail(reason)
	a.directory_error = reason
	if count != len(a.entries) {
		prefix := make([]Entry, count, a.allocator)
		copy(prefix, a.entries[:count])
		delete(a.entries, a.allocator)
		a.entries = prefix
	}
	return nil
}

@(private)
packed_bytes :: proc(a:^Archive,e:Entry) -> ([]byte,Error) {
	at:=e.offset
	if a.format==.PK3 {
		h:[30]byte
		if at < 0 || at+30 > a.start || !read_at(a.file, at, h[:]) || long(h[:], 0) != 0x04034b50 {
			return nil, fail("invalid local header", e.name)
		}
		name_len := int(word(h[:], 26))
		if a.mode != .Catalog {
			if word(h[:], 8) != e.method || word(h[:], 6)&1 != 0 || name_len != len(e.name) {
				return nil, fail("invalid local header", e.name)
			}
			if word(h[:], 6)&8 == 0 && (long(h[:], 14) != e.crc ||
			   int(long(h[:], 18)) != e.packed || int(long(h[:], 22)) != e.size) {
				return nil, fail("local CRC or size mismatch", e.name)
			}
		}
		at += 30 + name_len + int(word(h[:], 28))
		if at+e.packed>a.start do return nil,fail("local data crosses directory",e.name)
	}
	buf:=make([]byte,e.packed)
	if !read_at(a.file,at,buf) {
		delete(buf)
		return nil,fail("truncated member",e.name)
	}
	return buf,nil
}

// The caller deletes the returned bytes with allocator. No result on failure.
read :: proc(a:^Archive,i:int,allocator:=context.allocator) -> (data:[]byte,err:Error) {
	context.allocator=allocator
	if i<0 || i>=len(a.entries) do return nil,fail("invalid member index")
	e:=a.entries[i]
	if reason, bad := a.issues[i]; bad do return nil, fail(reason,e.name)
	if e.method!=0 && e.method!=8 do return nil,fail("unsupported compression method",e.name)
	src:=packed_bytes(a,e) or_return
	if e.method==0 {
		data=src
	} else {
		defer delete(src)
		out:[dynamic]byte
		defer delete(out)
		status:=deflate.decompress_raw_from_bytes(&out,src,e.size,{max_output_size=max(1,e.size)})
		if status!=nil || len(out)!=e.size do return nil,fail("invalid deflate stream or size",e.name)
		data=make([]byte,len(out))
		copy(data,out[:])
	}
	if a.format==.PK3 && a.mode!=.Catalog && hash.crc32(data)!=e.crc {
		delete(data)
		return nil,fail("CRC mismatch",e.name)
	}
	return
}

// Use this in a loop to collect all errors instead of stopping at the first.
check_member :: proc(a:^Archive,i:int,allocator:=context.allocator) -> Error {
	data:=read(a,i,allocator) or_return
	delete(data,allocator)
	return nil
}

check :: proc(a:^Archive,allocator:=context.allocator) -> Error {
	if a.directory_error != "" do return fail(a.directory_error)
	for _,i in a.entries {
		check_member(a,i,allocator) or_return
	}
	return nil
}
