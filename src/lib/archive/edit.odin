// SPDX-License-Identifier: GPL-2.0-or-later
package archive

import "core:os"

// The source archive, new names and input buffers must live through save.
// Indices refer to the current list. Removing a member shifts later indices.
Edit :: struct {
	archive:^Archive,
	items:[dynamic]Item,
}

// Discard the edit when done. A successful save discards it automatically.
begin :: proc(a:^Archive,allocator:=context.allocator) -> Edit {
	items:=make([dynamic]Item,len(a.entries),allocator)
	for e,i in a.entries do items[i]=Item{input={name=e.name},source=a,index=i}
	return {a,items}
}

discard :: proc(edit:^Edit) {
	delete(edit.items)
	edit^={}
}

// The new name, path and data are borrowed until save or discard.
add :: proc(edit:^Edit,input:Input) {
	append(&edit.items,Item{input=input})
}

// Borrow the new data or path until save or discard. Keep the existing name.
replace :: proc(edit:^Edit,i:int,input:Input) -> Error {
	if i<0 || i>=len(edit.items) do return fail("invalid member index")
	edit.items[i]=Item{input={name=edit.items[i].input.name,data=input.data,path=input.path}}
	return nil
}

// Borrow name until save or discard.
rename :: proc(edit:^Edit,i:int,name:string) -> Error {
	if i<0 || i>=len(edit.items) do return fail("invalid member index")
	edit.items[i].input.name=name
	return nil
}

remove :: proc(edit:^Edit,i:int) -> Error {
	if i<0 || i>=len(edit.items) do return fail("invalid member index")
	ordered_remove(&edit.items,i)
	return nil
}

@(private)
unchanged :: proc(a:^Archive) -> bool {
	info,err:=os.lstat(a.path,context.allocator)
	if err!=nil do return false
	defer os.file_info_delete(info,context.allocator)
	if info.type!=.Regular do return false
	// A path stat can omit the file index on Windows.
	f,io:=os.open(a.path)
	if io!=nil do return false
	defer os.close(f)
	current,se:=os.fstat(f,context.allocator)
	if se!=nil do return false
	defer os.file_info_delete(current,context.allocator)
	return current.inode==a.info.inode && current.device==a.info.device &&
	       current.size==a.info.size && current.modification_time==a.info.modification_time
}

// On success consumes the edit and closes its archive. Reopen to read the result.
save :: proc(edit:^Edit,allocator:=context.allocator) -> Error {
	context.allocator=allocator
	a:=edit.archive
	if a==nil || a.file==nil do return fail("source is closed")
	if a.mode != .Strict do return fail("cannot save a read-only inspection")
	if a.prefix>0 do return fail("cannot save as a package: this would remove the program before the ZIP")
	if !unchanged(a) do return fail("package changed on disk")
	items:=make([]Item,len(edit.items))
	defer delete(items)
	copy(items,edit.items[:])
	tmp:=stage(a.path,a.format,items,false) or_return
	defer delete(tmp)
	defer _=os.remove(tmp)
	// Windows will not replace a file held open without delete sharing.
	when ODIN_OS==.Windows {
		os.close(a.file)
		a.file=nil
		defer if a.path!="" do a.file,_=os.open(a.path)
	}
	if !unchanged(a) do return fail("package changed on disk")
	if os.rename(tmp,a.path)!=nil do return fail("cannot replace package")
	discard(edit)
	close(a)
	return nil
}
