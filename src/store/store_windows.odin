// SPDX-License-Identifier: GPL-2.0-or-later
package store

import "core:fmt"
import "core:os"
import "core:strings"
import w "core:sys/windows"

Target :: struct { handle:w.HANDLE, path:string }

// Resolve links in the user-selected path once, before appending any member.
open_target :: proc(root:string) -> (Target,bool) {
	h:=w.CreateFileW(w.utf8_to_wstring(root),0,w.FILE_SHARE_READ|w.FILE_SHARE_WRITE,nil,
	                 w.OPEN_EXISTING,w.FILE_FLAG_BACKUP_SEMANTICS,nil)
	if h==w.INVALID_HANDLE_VALUE do return {},false
	buf:[32768]u16
	n:=w.GetFinalPathNameByHandleW(h,w.LPCWSTR(&buf[0]),len(buf),0)
	if n==0 || n>=len(buf) { w.CloseHandle(h); return {},false }
	abs:=w.utf16_to_utf8(buf[:n]) or_else ""
	base,_:=strings.replace_all(abs,"\\","/",context.temp_allocator)
	base=strings.trim_prefix(base,"//?/")
	if len(base)<3 || base[1]!=':' { w.CloseHandle(h); return {},false }
	return Target{h,base},true
}

close_target :: proc(target:Target) { w.CloseHandle(target.handle) }

// Keep every parent open without delete sharing. Inspect the directory
// itself, including junctions, before using it for the next component.
store :: proc(root:Target,name:string,data:[]byte,force:bool) -> bool {
	path:=fmt.tprintf("%s/%s",root.path,name)
	handles:[dynamic]w.HANDLE
	defer {
		#reverse for h in handles do w.CloseHandle(h)
		delete(handles)
	}
	rest:=path[3:]
	for part in strings.split_iterator(&rest,"/") {
		if part=="" do continue
		if rest=="" && !strings.has_suffix(name,"/") {
			return store_file(path,path[:len(path)-len(part)],data,force)
		}
		dir:=path[:len(path)-len(rest)-1]
		wide:=w.utf8_to_wstring(dir)
		if w.GetFileAttributesW(wide)==w.INVALID_FILE_ATTRIBUTES && os.make_directory(dir)!=nil do return false
		h:=w.CreateFileW(wide,0,w.FILE_SHARE_READ|w.FILE_SHARE_WRITE,nil,w.OPEN_EXISTING,
		                 w.FILE_FLAG_BACKUP_SEMANTICS|w.FILE_FLAG_OPEN_REPARSE_POINT,nil)
		if h==w.INVALID_HANDLE_VALUE do return false
		append(&handles,h)
		info:w.BY_HANDLE_FILE_INFORMATION
		if !w.GetFileInformationByHandle(h,&info) ||
		   info.dwFileAttributes & (w.FILE_ATTRIBUTE_DIRECTORY|w.FILE_ATTRIBUTE_REPARSE_POINT)!=w.FILE_ATTRIBUTE_DIRECTORY { return false }
	}
	return true
}

@(private)
store_file :: proc(path,dir:string,data:[]byte,force:bool) -> bool {
	attrs:=w.GetFileAttributesW(w.utf8_to_wstring(path))
	if attrs!=w.INVALID_FILE_ATTRIBUTES {
		if !force || attrs & (w.FILE_ATTRIBUTE_DIRECTORY|w.FILE_ATTRIBUTE_REPARSE_POINT)!=0 do return false
		f,err:=os.create_temp_file(dir,".extract-*")
		if err!=nil do return false
		tmp:=strings.clone(os.name(f),context.temp_allocator)
		defer _=os.remove(tmp)
		n,io:=os.write(f,data)
		return os.close(f)==nil && io==nil && n==len(data) && os.rename(tmp,path)==nil
	}
	f,err:=os.open(path,{.Create,.Excl,.Write})
	if err!=nil do return false
	n,io:=os.write(f,data)
	if os.close(f)==nil && io==nil && n==len(data) do return true
	_=os.remove(path)
	return false
}
