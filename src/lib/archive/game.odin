// SPDX-License-Identifier: GPL-2.0-or-later
package archive

import "core:os"
import "../updates"

// A ZIP prefix by itself is not evidence of an editable game.
is_game :: proc(path:string) -> bool {
	g:updates.Game
	if !updates.open_game(&g,path) do return false
	updates.close_game(&g)
	return true
}

// Save to a new name, or replace the original when destination is empty.
// Like save, consumes the edit only on success.
save_game :: proc(edit:^Edit,destination:="",allocator:=context.allocator) -> Error {
	context.allocator=allocator
	a:=edit.archive
	if a==nil || a.file==nil || a.mode!=.Strict || a.prefix==0 do return fail("expected a writable game")
	if !unchanged(a) do return fail("game changed on disk")
	path:=destination if destination!="" else a.path
	items:=make([]Item,len(edit.items))
	defer delete(items)
	copy(items,edit.items[:])
	tmp:=stage(path,.PK3,items,true,a) or_return
	defer delete(tmp)
	defer _=os.remove(tmp)
	if !unchanged(a) do return fail("game changed on disk")
	if destination!="" {
		if os.link(tmp,path)!=nil && !rename_new(tmp,path) do return fail("choose a new, unused game filename")
	} else {
		when ODIN_OS==.Windows {
			os.close(a.file)
			a.file=nil
			defer if a.path!="" do a.file,_=os.open(a.path)
		}
		if !unchanged(a) do return fail("game changed on disk")
		if os.rename(tmp,a.path)!=nil do return fail("cannot replace game. Close it if running or use Save as...")
	}
	discard(edit)
	close(a)
	return nil
}

@(private)
encode_game :: proc(out:^os.File,a:^Archive,items:[]Item) -> Error {
	g:updates.Game
	if !updates.open_game(&g,a.path) do return fail("not a Pakdin game. This attached ZIP is read-only")
	defer updates.close_game(&g)
	if g.program!=a.prefix || len(g.entries)!=len(a.entries) do return fail("game directory changed")
	kept:=false
	for &it in items {
		if it.key=="licenses.txt" {
			if it.source==a && a.entries[it.index].name==it.input.name && it.input.name==it.key do kept=true
		}
		it.input.name=it.key
	}
	if !kept do return fail("licenses.txt is read-only")
	buf:=make([]byte,256<<10)
	defer delete(buf)
	w:=updates.Writer{file=out,at=g.program}
	defer delete(w.dir)
	if !updates.transfer(g.file,out,0,g.program,buf) do return fail("cannot copy program")
	for &it in items {
		if it.source==nil {
			p:=payload(&it,.PK3) or_return
			defer release(p)
			m:=updates.Member{name=it.key,method=int(p.method),crc=int(it.crc),packed=len(p.bytes),size=it.size}
			if !updates.begin(&w,m) || !updates.write(out,p.bytes) do return fail("cannot write game member",it.key)
		} else {
			m:=g.entries[it.index]
			it.crc=u32(m.crc)
			// Renaming changes the new header length, not the source data position.
			at:=m.offset+30+len(m.name)
			m.name=it.key
			if !updates.begin(&w,m) || !updates.transfer(g.file,out,at,m.packed,buf) do return fail("cannot copy game member",it.key)
		}
	}
	if !updates.permissions(&g,out) || !updates.finish(&w) do return fail("cannot finish game")
	return nil
}

@(private)
verify_game :: proc(path:string,a:^Archive) -> Error {
	g:updates.Game
	if !updates.open_game(&g,path) do return fail("invalid saved game")
	defer updates.close_game(&g)
	if g.program!=a.prefix do return fail("program length changed")
	buf:=make([]byte,256<<10)
	defer delete(buf)
	half:=len(buf)/2
	for off:=0;off<a.prefix;off+=half {
		n:=min(half,a.prefix-off)
		x,y:=buf[:n],buf[half:half+n]
		if !updates.read(a.file,off,x) || !updates.read(g.file,off,y) || string(x)!=string(y) do return fail("program verification failed")
	}
	when ODIN_OS!=.Windows {
		info,e:=os.fstat(g.file,context.allocator)
		if e!=nil do return fail("cannot check permissions")
		defer os.file_info_delete(info,context.allocator)
		if info.mode & os.Permissions_All != a.info.mode & os.Permissions_All do return fail("cannot preserve game permissions")
	}
	return nil
}
