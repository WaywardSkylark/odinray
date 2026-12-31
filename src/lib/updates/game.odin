// SPDX-License-Identifier: GPL-2.0-or-later
// Deterministic, attached ZIP32 games. All arithmetic uses widened offsets.
package updates

import "core:compress/deflate"
import "core:crypto/sha2"
import "core:encoding/endian"
import "core:hash"
import "core:os"
import "core:strings"
import "core:unicode"
import "core:unicode/utf8"

#assert(size_of(int)>=8)
LIMIT :: 256<<20
MAX_FILE :: 0xffff_fffe
Digest :: [32]byte
Member :: struct {
	name:string,
	method,crc,packed,size,offset:int,
}
Game :: struct {
	file:^os.File,
	length,program:int,
	directory:[]byte,
	entries:[]Member,
	index:map[string]int,
	notices:[dynamic]byte,
	name,version:string,
	windows:bool,
}

// Pakdin writes "name version" followed by LF. Names may have several
// words, separated by single ASCII spaces, as in the first release.
valid_identity :: proc(name,version:string)->bool {
	if len(name)==0 || len(name)+1+len(version)>2048 || !utf8.valid_string(name) { return false }
	space:=true
	for c in name {
		if unicode.is_control(c) || (c!=' ' && unicode.is_space(c)) { return false }
		if c==' ' && space { return false }
		space=c==' '
	}
	_,ok:=parse(version)
	return !space && ok
}

close_game :: proc(g:^Game) {
	if g.file!=nil do os.close(g.file)
	delete(g.notices)
	delete(g.directory)
	delete(g.entries)
	delete(g.index)
	g^={}
}

read :: proc(f:^os.File, offset:int, data:[]byte)->bool {
	if len(data)==0 do return true
	n,e:=os.read_at(f,data,i64(offset))
	return e==nil && n==len(data)
}

digest :: proc(f:^os.File)->(d:Digest,ok:bool) {
	size,e:=os.file_size(f)
	if e!=nil || size<=0 || size>MAX_FILE do return
	buf:=make([]byte,256<<10)
	defer delete(buf)
	h:sha2.Context_256
	sha2.init_256(&h)
	for at:=0;at<int(size);at+=len(buf) {
		part:=buf[:min(len(buf),int(size)-at)]
		if !read(f,at,part) do return
		sha2.update(&h,part)
	}
	sha2.final(&h,d[:])
	return d,true
}

word :: proc(b:[]byte,i:int)->int { return int(endian.unchecked_get_u16le(b[i:])) }
long :: proc(b:[]byte,i:int)->int { return int(endian.unchecked_get_u32le(b[i:])) }
set16 :: proc(b:[]byte,i,v:int) { endian.unchecked_put_u16le(b[i:],u16(v)) }
set32 :: proc(b:[]byte,i,v:int) { endian.unchecked_put_u32le(b[i:],u32(v)) }

safe :: proc(path:string)->bool {
    if len(path)==0 || len(path)>=256 || path[0]=='/' || path[len(path)-1]=='/' ||
       strings.contains(path,"//") || strings.contains(path,"..") ||
       strings.contains_any(path,"\\:\"<>|?*") || !utf8.valid_string(path) { return false }
    for b in transmute([]byte)path do if b<32 || b==127 { return false }
    rest:=path
    for part in strings.split_iterator(&rest,"/") {
        if part=="." || part=="" || strings.has_suffix(part,".") || strings.has_suffix(part," ") { return false }
        stem:=part
        if dot:=strings.index_byte(part,'.');dot>=0 do stem=part[:dot]
        stem=strings.trim_right(stem," ")
        switch stem {
        case "con","nul","prn","aux","conin$","clock$","conout$":return false
        }
        if strings.has_prefix(stem,"com") || strings.has_prefix(stem,"lpt") {
            switch stem[3:] {
            case "0","1","2","3","4","5","6","7","8","9","¹","²","³":return false
            }
        }
    }
    return true
}

valid :: proc(m:Member)->bool {
	if m.size<0 || m.size>LIMIT || m.packed<0 || m.packed>LIMIT ||
	   !(m.method==8 || m.method==0 && m.size==m.packed) || !safe(m.name) { return false }
	for c in m.name do if c>='A' && c<='Z' { return false }
	return true
}

header :: proc(m:Member)->(b:[30]byte) {
	set32(b[:],0,0x04034b50)
	set16(b[:],4,20)
	set16(b[:],6,0x800)
	set16(b[:],8,m.method)
	set16(b[:],12,33)
	set32(b[:],14,m.crc)
	set32(b[:],18,m.packed)
	set32(b[:],22,m.size)
	set16(b[:],26,len(m.name))
	return
}

open_game :: proc(g:^Game,path:string)->(ok:bool) {
	defer if !ok do close_game(g)
	f,e:=os.open(path)
	if e!=nil { return false }
	g.file=f
	size,err:=os.file_size(f)
	if err!=nil || size<34 || size>MAX_FILE { return false }
	g.length=int(size)
	end:[34]byte
	if !read(f,g.length-34,end[:]) || long(end[:],0)!=0x06054b50 || long(end[:],4)!=0 ||
	   word(end[:],20)!=12 || string(end[22:30])!="Pakdin01" { return false }
	n,bytes,start:=word(end[:],10),long(end[:],12),long(end[:],16)
	if n==0 || n>=65535 || n!=word(end[:],8) || bytes>n*(46+255) ||
	   start+bytes+34!=g.length { return false }
	g.directory=make([]byte,bytes)
	d:=g.directory
	if !read(f,start,d) || int(hash.crc32(d))!=long(end[:],30) { return false }
	g.entries=make([]Member,n)
	g.index=make(map[string]int)
	at:=0
	for &m,i in g.entries {
		if len(d)<46 || long(d,0)!=0x02014b50 || word(d,4)!=20 ||
		   long(d,30)!=0 || long(d,34)!=0 || long(d,38)!=0 { return false }
		l:=word(d,28)
		if l>len(d)-46 { return false }
		m={string(d[46:46+l]),word(d,10),long(d,16),long(d,20),long(d,24),long(d,42)}
		if !valid(m) || (i>0 && g.entries[i-1].name>=m.name) { return false }
		if i==0 {
			at=m.offset
			g.program=at
			if at<2 || at>LIMIT { return false }
		}
		if m.offset!=at || at+30+l+m.packed>start { return false }
		b:[285]byte
		h:=header(m)
		if !read(f,at,b[:30+l]) || string(b[:30])!=string(h[:]) ||
		   string(d[6:32])!=string(h[4:]) || string(b[30:30+l])!=m.name { return false }
		g.index[m.name]=i
		at+=30+l+m.packed
		d=d[46+l:]
	}
	if len(d)!=0 || at!=start { return false }
	j,found:=g.index["licenses.txt"]
	if !found { return false }
	m:=g.entries[j]
	if m.size>16<<20 || m.packed>16<<20 { return false }
	raw:=make([]byte,m.packed)
	defer delete(raw)
	if !read(f,m.offset+30+len(m.name),raw) { return false }
	if m.method==8 {
		if deflate.decompress_raw(&g.notices,raw,m.size,{max_output_size=16<<20})!=nil { return false }
	} else { append(&g.notices,..raw) }
	text:=string(g.notices[:])
	k:=strings.index_byte(text,'\n')
	if int(hash.crc32(g.notices[:]))!=m.crc || k<3 || k>2048 { return false }
	// Pakdin generates this first line, including in the first release.
	s:=strings.last_index_byte(text[:k],' ')
	if s<=0 { return false }
	g.name,g.version=text[:s],text[s+1:k]
	sig:[2]byte
	if !read(f,0,sig[:]) { return false }
	g.windows=string(sig[:])=="MZ"
	return valid_identity(g.name,g.version)
}

// Preserve ordinary access bits independently of umask. Never propagate
// privilege bits to a different executable.
permissions :: proc(g:^Game,out:^os.File)->bool {
	when ODIN_OS!=.Windows {
		info,e:=os.fstat(g.file,context.allocator)
		if e!=nil do return false
		defer os.file_info_delete(info,context.allocator)
		// exFAT and NTFS mounts may impose permissions for the entire volume.
		_=os.fchmod(out,info.mode & os.Permissions_All)
	}
	return true
}
