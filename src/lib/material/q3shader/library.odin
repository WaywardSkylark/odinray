// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shader.c and q_shared.c.
// Copyright (C) 1999-2005 Id Software, Inc.
// Quake III shader scripts. Tokens are limited to 1023 bytes in engine
// mode, shaders to eight stages, three deforms and four modifiers per stage.
//   lib: q3shader.Library
//   defer q3shader.destroy(&lib)
//   q3shader.add(&lib, text)
//   q3shader.index_files(&lib)
//   body, ok := q3shader.lookup(&lib, "textures/wall")
package q3shader

import "core:strings"

Definition :: struct { name, body: string, winner: bool }
Library :: struct {
	files: [dynamic][dynamic]byte,
	definitions: [dynamic]Definition,
	index: map[string]int,
}

// Copy one script in search order before calling index_files. The caller
// can release text immediately. Use the same allocator for all library calls.
add :: proc(lib:^Library, text:string, allocator:=context.allocator) {
	context.allocator=allocator
	n:=len(text)
	if i:=strings.index_byte(text,0);i>=0 do n=i
	data:[dynamic]byte
	append(&data,text[:n])
	append(&lib.files,data)
}

// Releases all scripts, names and definitions. Invalidates lookup results.
destroy :: proc(lib: ^Library, allocator:=context.allocator) {
	context.allocator=allocator
	for data in lib.files do delete(data)
	for k in lib.index do delete(k)
	delete(lib.index)
	delete(lib.files)
	delete(lib.definitions)
	lib^ = {}
}

// Set split_braces for mesh importers that accept tightly packed scripts.
Cursor :: struct { rest: string, lower: [64]byte, split_braces:bool }
@(private)
skip_line :: proc(c: ^Cursor) {
	i := strings.index_byte(c.rest,'\n')
	c.rest = i < 0 ? "" : c.rest[i+1:]
}

// Borrows a token from the original text. By default stop at a newline.
word :: proc(c: ^Cursor, multiline := false) -> string {
	s := c.rest
	defer c.rest = s
	for len(s)>0 {
		lines := false
		for len(s)>0 && s[0]<=32 {
			if s[0]=='\n' do lines=true
			s=s[1:]
		}
		if len(s)==0 || (!multiline && lines) { return "" }
		if strings.has_prefix(s,"//") {
			i:=strings.index_byte(s,'\n')
			s=i<0 ? "" : s[i:]
			continue
		}
		if strings.has_prefix(s,"/*") {
			i:=strings.index(s[2:],"*/")
			s=i<0 ? "" : s[i+4:]
			continue
		}
		if s[0]=='"' {
			s=s[1:]
			i:=strings.index_byte(s,'"')
			if i<0 do i=len(s)
			v:=s[:min(1023,i)]
			s=s[min(i+1,len(s)):]
			return v
		}
		i:=1
		if !c.split_braces || (s[0]!='{' && s[0]!='}') {
			for i<len(s) && s[i]>32 {
				if c.split_braces && (s[i]=='{' || s[i]=='}' ||
				   strings.has_prefix(s[i:],"//") || strings.has_prefix(s[i:],"/*")) {break}
				i+=1
			}
		}
		v:=s[:min(i,1023)]
		s=s[i:]
		return v
	}
	return ""
}

// Only for immediate keyword dispatch. Names borrow the script itself.
@(private)
key :: proc(c: ^Cursor, multiline := false) -> string {
	v:=word(c,multiline)
	if len(v)>len(c.lower) { return v }
	for i in 0..<len(v) {
		b:=v[i]
		c.lower[i]=b>='A' && b<='Z' ? b+32 : b
	}
	return string(c.lower[:len(v)])
}

@(private)
section :: proc(c: ^Cursor) -> bool {
	if word(c,true)!="{" {return false}
	depth:=1
	for depth>0 {
		switch word(c,true) {
		case "": return false
		case "{": depth+=1
		case "}": depth-=1
		}
	}
	return true
}

@(private)
compress :: proc(data: []byte) -> string {
	n:=0
	space:byte
	for i:=0; i<len(data); {
		b:=data[i]
		i+=1
		if b=='/' && i<len(data) {
			if data[i]=='/' {
				for i<len(data) && data[i]!='\n' do i+=1
				continue
			}
			if data[i]=='*' {
				j:=strings.index(string(data[i+1:]),"*/")
				i=j<0 ? len(data) : i+j+3
				continue
			}
		}
		if b=='\n' || b=='\r' {space='\n';continue}
		if b==' ' || b=='\t' {if space==0 do space=' ';continue}
		if space!=0 {data[n]=space;n+=1;space=0}
		data[n]=b;n+=1
		if b=='"' {
			for i<len(data) {
				data[n]=data[i];n+=1;i+=1
				if data[n-1]=='"' {break}
			}
		}
	}
	return string(data[:n])
}

// A single broken section discards its entire file. Reverse file order,
// then first definition within a file, matches ScanAndLoadShaderFiles.
// Call once after adding all files. Definitions borrow library storage.
// Returns the number of discarded scripts.
index_files :: proc(lib: ^Library, allocator:=context.allocator) -> (discarded:int) {
	context.allocator=allocator
	#reverse for data in lib.files {
		c:=Cursor{rest=string(data[:])}
		ok:=true
		for word(&c,true)!="" {
			if !section(&c) {ok=false;break}
		}
		if !ok {discarded+=1;continue}
		c.rest=compress(data[:])
		for {
			name:=word(&c,true)
			if name=="" {break}
			start:=c.rest
			if !section(&c) {break}
			k:=strings.to_lower(name)
			winner:=!(k in lib.index)
			if winner {lib.index[k]=len(lib.definitions)} else {delete(k)}
			append(&lib.definitions,Definition{name,start[:len(start)-len(c.rest)],winner})
		}
	}
	return
}

// The returned body borrows from lib until destroy.
lookup :: proc(lib:^Library,name:string) -> (string,bool) {
	k:=strings.to_lower(name)
	defer delete(k)
	i,ok:=lib.index[k]
	if !ok {return "",false}
	return lib.definitions[i].body,true
}
