// SPDX-License-Identifier: GPL-2.0-or-later
package archive

import "core:compress/deflate"
import "core:encoding/endian"
import "core:hash"
import "core:os"
import "core:slice"
import "core:strings"

// Inputs borrow their strings and bytes. A nonempty path selects a disk file.
Input :: struct {
	name:string,
	data:[]byte,
	path:string,
}

@(private)
Item :: struct {
	input:Input,
	source:^Archive,
	index:int,
	key:string,
	size:int,
	crc:u32,
}

@(private)
limits :: proc(format:Format,items:[]Item,sort:bool) -> (directory_size:int,err:Error) {
	if format==.PK3 && len(items)>65535 do return 0,fail("too many PK3 members")
	if format==.PAK && len(items)>MAX_DIRECTORY/64 do return 0,fail("PAK directory exceeds 32 MiB")
	total:=format==.PAK ? 12 : 22
	for &it in items {
		name:=it.input.name
		k:=len(name)
		if k==0 || k>(format==.PAK ? 55 : 255) do return 0,fail("invalid member name length",name)
		it.key=normalize(name)
		if it.source!=nil {
			e:=it.source.entries[it.index]
			if e.unsupported do return 0,fail("unsupported compression method",name)
			it.size=e.size
			total+=e.packed
		} else {
			it.size=len(it.input.data)
			if it.input.path!="" {
				info,io:=os.stat(it.input.path,context.allocator)
				if io!=nil do return 0,fail("cannot stat input",name)
				defer os.file_info_delete(info,context.allocator)
				if info.type!=.Regular do return 0,fail("input is not a regular file",name)
				it.size=int(info.size)
			}
			if it.size<0 || it.size>MAX_MEMBER do return 0,fail("member exceeds 256 MiB",name)
			total+=it.size
		}
		if it.source==nil || name!=it.source.entries[it.index].name {
			if reason:=unsafe_reason(it.key); reason!="" do return 0,fail(reason,name)
			if strings.has_suffix(it.key,"/") && it.size!=0 do return 0,fail("nonempty directory entry",name)
		}
		if format==.PAK {
			directory_size+=64
			total+=64
			if total>0x7fff_ffff do return 0,fail("PAK exceeds 2 GiB limit",name)
		} else {
			directory_size+=46+k
			total+=76+2*k
		}
	}
	// Preserve existing collisions, but never introduce a new one.
	existing:=make(map[string]bool)
	defer delete(existing)
	for it in items {
		original:=it.source!=nil && it.input.name==it.source.entries[it.index].name
		if prior,ok:=existing[it.key]; ok && !(prior && original) {
			return 0,fail("duplicate member name",it.input.name)
		}
		existing[it.key]=original
	}
	// Script discovery depends on directory order. Only new packages sort.
	if sort do slice.stable_sort_by(items,proc(a,b:Item)->bool { return a.key<b.key })
	// Only count compressed lengths twice if the stored upper bound does not fit.
	if format==.PK3 && total>0xffff_ffff {
		for &it in items {
			if it.source!=nil do continue
			p:=payload(&it,format) or_return
			defer release(p)
			total+=len(p.bytes)-it.size
			if total<=0xffff_ffff do break
		}
		if total>0xffff_ffff do return 0,fail("PK3 exceeds 4 GiB limit")
	}
	return
}

@(private)
Payload :: struct {
	bytes,owned:[]byte,
	compressed:[dynamic]byte,
	method,flags:u16,
}

@(private)
release :: proc(p:Payload) {
	delete(p.owned)
	delete(p.compressed)
}

@(private)
payload :: proc(it:^Item,format:Format) -> (p:Payload,err:Error) {
	defer if err!=nil do release(p)
	if it.source!=nil {
		e:=it.source.entries[it.index]
		p.owned=packed_bytes(it.source,e) or_return
		p.bytes=p.owned
		p.method=e.method
		p.flags=e.flags & 0x800
		it.crc=format==.PAK ? hash.crc32(p.bytes) : e.crc
		return
	}
	p.bytes=it.input.data
	if path:=it.input.path; path!="" {
		f,io:=os.open(path)
		if io!=nil do return p,fail("cannot open input",it.input.name)
		defer os.close(f)
		p.owned=make([]byte,it.size)
		info,se:=os.fstat(f,context.allocator)
		if se!=nil do return p,fail("cannot stat open input",it.input.name)
		defer os.file_info_delete(info,context.allocator)
		if info.size!=i64(it.size) || !read_at(f,0,p.owned) do return p,fail("input changed or unreadable",it.input.name)
		p.bytes=p.owned
	}
	it.crc=hash.crc32(p.bytes)
	if format==.PK3 {
		p.flags=0x800
		if len(p.bytes)>0 {
			if deflate.compress_raw_to_dynamic(&p.compressed,p.bytes)!=nil do return p,fail("deflate failed",it.input.name)
			if len(p.compressed)<len(p.bytes) {
				p.method=8
				p.bytes=p.compressed[:]
			}
		}
	}
	return
}


@(private)
emit :: proc(f:^os.File,b:[]byte,name:="") -> Error {
	if len(b)==0 do return nil
	n,io:=os.write(f,b)
	if io!=nil || n!=len(b) do return fail("package write failed",name)
	return nil
}

@(private)
encode :: proc(f:^os.File,items:[]Item,format:Format,n:int) -> Error {
	dir:=make([]byte,n)
	defer delete(dir)
	d:=dir
	at:=0
	if format==.PAK {
		h:[12]byte
		copy(h[:],"PACK")
		start:=12
		for it in items do start+=it.size
		endian.unchecked_put_u32le(h[4:],u32(start))
		endian.unchecked_put_u32le(h[8:],u32(n))
		emit(f,h[:]) or_return
		at=12
	}
	for &it in items {
		name:=it.input.name
		p:=payload(&it,format) or_return
		defer release(p)
		if format==.PAK {
			copy(d[:56],name)
			endian.unchecked_put_u32le(d[56:],u32(at))
			endian.unchecked_put_u32le(d[60:],u32(it.size))
			d=d[64:]
		} else {
			h:[30+255]byte
			endian.unchecked_put_u32le(h[:],0x04034b50)
			endian.unchecked_put_u16le(h[4:],20)
			endian.unchecked_put_u16le(h[6:],p.flags)
			endian.unchecked_put_u16le(h[8:],p.method)
			endian.unchecked_put_u16le(h[12:],33) // 1980-01-01
			endian.unchecked_put_u32le(h[14:],it.crc)
			endian.unchecked_put_u32le(h[18:],u32(len(p.bytes)))
			endian.unchecked_put_u32le(h[22:],u32(it.size))
			endian.unchecked_put_u16le(h[26:],u16(len(name)))
			copy(h[30:],name)
			endian.unchecked_put_u32le(d,0x02014b50)
			endian.unchecked_put_u16le(d[4:],20)
			copy(d[6:32],h[4:30])
			endian.unchecked_put_u32le(d[42:],u32(at))
			copy(d[46:],name)
			d=d[46+len(name):]
			emit(f,h[:30+len(name)],name) or_return
			at+=30+len(name)
			if at+len(p.bytes)+n+22>0xffff_ffff do return fail("PK3 exceeds 4 GiB limit",name)
		}
		emit(f,p.bytes,name) or_return
		at+=len(p.bytes)
	}
	emit(f,dir) or_return
	if format==.PK3 {
		end:[22]byte
		endian.unchecked_put_u32le(end[:],0x06054b50)
		endian.unchecked_put_u16le(end[8:],u16(len(items)))
		endian.unchecked_put_u16le(end[10:],u16(len(items)))
		endian.unchecked_put_u32le(end[12:],u32(n))
		endian.unchecked_put_u32le(end[16:],u32(at))
		emit(f,end[:]) or_return
	}
	return nil
}

@(private)
verify :: proc(path:string,items:[]Item) -> Error {
	a:=open(path) or_return
	defer close(&a)
	if len(a.entries)!=len(items) do return fail("wrong output member count")
	for it,i in items {
		b:=read(&a,i) or_return
		defer delete(b)
		if a.entries[i].name!=it.input.name || len(b)!=it.size || hash.crc32(b)!=it.crc {
			return fail("output verification failed",it.input.name)
		}
	}
	return nil
}

@(private)
stage :: proc(path:string,format:Format,items:[]Item,sort:bool,game:^Archive=nil) -> (tmp:string,err:Error) {
	defer for it in items do delete(it.key)
	n:=limits(format,items,sort) or_return
	dir:=os.dir(path)
	f,io:=os.create_temp_file(dir=="" ? "." : dir,".package-*")
	if io!=nil do return "",fail("cannot create temporary package")
	tmp=strings.clone(os.name(f))
	defer {
		if f!=nil do os.close(f)
		if err!=nil {
			_=os.remove(tmp)
			delete(tmp)
			tmp=""
		}
	}
	if game!=nil do encode_game(f,game,items) or_return
	else do encode(f,items,format,n) or_return
	sync_err:=os.sync(f)
	close_err:=os.close(f)
	f=nil
	if sync_err!=nil || close_err!=nil do return tmp,fail("cannot finish package")
	verify(tmp,items) or_return
	if game!=nil do verify_game(tmp,game) or_return
	return
}

// Link only after verification so a concurrently created destination wins.
write :: proc(path:string,format:Format,inputs:[]Input,allocator:=context.allocator) -> Error {
	context.allocator=allocator
	items:=make([]Item,len(inputs))
	defer delete(items)
	for input,i in inputs do items[i].input=input
	tmp:=stage(path,format,items,true) or_return
	defer delete(tmp)
	defer _=os.remove(tmp)
	if os.link(tmp,path)!=nil && !rename_new(tmp,path) do return fail("cannot create package or destination exists")
	return nil
}
