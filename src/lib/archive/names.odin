// SPDX-License-Identifier: GPL-2.0-or-later
package archive

import "core:slice"
import "core:strings"
import "core:unicode/utf8"

@(private)
fold :: proc(b:byte) -> byte {
	if b=='\\' do return '/'
	return 'A'<=b && b<='Z' ? b+32 : b
}

// The caller owns the result. Only ASCII letters fold in the game.
normalize :: proc(name:string, allocator:=context.allocator) -> string {
	buf:=make([]byte,len(name),allocator)
	for &b,i in buf do b=fold(name[i])
	return string(buf)
}

@(private)
reserved :: proc(part:string) -> bool {
	stem:=part
	if dot:=strings.index_byte(part,'.'); dot>=0 do stem=part[:dot]
	stem=strings.trim_right(stem," ")
	switch stem {
	case "con","prn","aux","nul","conin$","conout$","clock$": return true
	}
	if len(stem)>3 && (stem[:3]=="com" || stem[:3]=="lpt") {
		return len(stem)==4 && '0'<=stem[3] && stem[3]<='9' ||
		       stem[3:]=="¹" || stem[3:]=="²" || stem[3:]=="³"
	}
	return false
}

// Takes a normalized name. A single final slash denotes a directory.
unsafe_reason :: proc(key:string) -> string {
	if key=="" || key[0]=='/' do return "empty or absolute path"
	if !utf8.valid_string(key) do return "invalid UTF-8 in path"
	start:=0
	for i in 0..=len(key) {
		if i<len(key) && key[i]!='/' {
			b:=key[i]
			if b<32 || b==127 do return "control character in path"
			if strings.index_byte("<>:\"|?*",b)>=0 do return "drive or invalid path character"
			continue
		}
		if start==len(key) do break
		part:=key[start:i]
		if part=="" || part=="." || part==".." do return "empty or relative path component"
		if part[len(part)-1]=='.' || part[len(part)-1]==' ' do return "trailing dot or space"
		if reserved(part) do return "reserved device name"
		start=i+1
	}
	return ""
}

@(private)
record :: proc(a:^Archive,i:int, name:string) {
	e:=&a.entries[i]
	e.name=name
	if a.mode == .Catalog do return
	e.key=normalize(name,a.allocator)
	e.unsafe=unsafe_reason(e.key)
	e.directory=strings.has_suffix(e.key,"/")
	e.unsupported=e.method!=0 && e.method!=8
	e.previous=-1
	if j,ok:=a.index[e.key]; ok {
		e.previous=j
		e.duplicate=true
		a.entries[j].duplicate=true
	}
	a.index[e.key]=i
}

Order :: enum { Caller, Quake_III, Quake }

@(private)
basename :: proc(path:string) -> string {
	for i:=len(path)-1; i>=0; i-=1 {
		if path[i]=='/' || path[i]=='\\' do return path[i+1:]
	}
	return path
}

@(private)
path_char :: proc(b:byte) -> i8 {
	if b=='\\' || b==':' do return '/'
	return i8('a'<=b && b<='z' ? b-32 : b)
}

@(private)
before :: proc(a,b:^Archive) -> bool {
	x,y:=basename(a.path),basename(b.path)
	for i in 0..<min(len(x),len(y)) {
		if path_char(x[i])!=path_char(y[i]) do return path_char(x[i])<path_char(y[i])
	}
	return len(x)<len(y)
}

@(private)
number :: proc(a:^Archive) -> string {
	name:=basename(a.path)
	if len(name)<8 || !strings.equal_fold(name[:3],"pak") || !strings.equal_fold(name[len(name)-4:],".pak") do return ""
	n:=name[3:len(name)-4]
	for b in n { if b<'0' || b>'9' do return "" }
	for len(n)>1 && n[0]=='0' do n=n[1:]
	return n
}

// Sort in place, from lowest priority to highest. Unnumbered PAKs come first.
load_order :: proc(list:[]^Archive, order:Order) {
	switch order {
	case .Caller:
	case .Quake_III: slice.stable_sort_by(list,before)
	case .Quake:
		slice.stable_sort_by(list,proc(a,b:^Archive)->bool {
			x,y:=number(a),number(b)
			if len(x)!=len(y) do return len(x)<len(y)
			if x=="" do return before(a,b)
			return x<y
		})
	}
}

Match :: struct { archive:^Archive, index:int }

// Delete the returned array. Its archive pointers borrow the input archives until close.
// Winner first, then every hidden entry, including other copies in one archive.
lookup :: proc(list:[]^Archive, name:string, allocator:=context.allocator) -> (hits:[dynamic]Match) {
	context.allocator=allocator
	key:=normalize(name)
	defer delete(key)
	#reverse for a in list {
		if i,ok:=a.index[key]; ok {
			start:=len(hits)
			for i>=0 {
				append(&hits,Match{a,i})
				i=a.entries[i].previous
			}
			// Quake walks the directory forwards. Quake III prepends to hash chains.
			if a.format==.PAK do slice.reverse(hits[start:])
		}
	}
	return
}
