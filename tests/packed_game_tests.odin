// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:hash"
import "core:os"
import "core:testing"
import pak "src:lib/archive"
import "src:lib/updates"

small_game :: proc(t:^testing.T,path,program:string) {
	f,e:=os.create(path)
	if !testing.expect(t,e==nil) do return
	defer os.close(f)
	when ODIN_OS!=.Windows { testing.expect(t,os.fchmod(f,(transmute(os.Permissions)u32(0o750)))==nil) }
	w:updates.Writer
	defer delete(w.dir)
	testing.expect(t,updates.start(&w,f,transmute([]byte)program))
	data_set:=[3]string{"one","Example 0.1.0-demo\n","three"}
	for name,i in ([3]string{"a.txt","licenses.txt","z.txt"}) {
		data:=transmute([]byte)data_set[i]
		testing.expect(t,updates.begin(&w,{name=name,crc=int(hash.crc32(data)),size=len(data),packed=len(data)}) && updates.write(f,data))
	}
	testing.expect(t,updates.finish(&w))
}

@(test)
packed_game :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	for program,i in ([2]string{"MZ test","\x7fELF test"}) {
		path:=fmt.tprintf("%s/game%d",dir,i)
		dst:=fmt.tprintf("%s/copy%d",dir,i)
		small_game(t,path,program)
		original,_:=os.read_entire_file(path,context.allocator)
		defer delete(original)
		a,e:=pak.open(path)
		defer pak.close(&a)
		if !testing.expect(t,e==nil && pak.is_game(path)) do return
		edit:=pak.begin(&a)
		defer pak.discard(&edit)
		testing.expect(t,pak.save(&edit)!=nil)
		if !testing.expect(t,pak.save_game(&edit,dst)==nil) do return
		b,_:=os.read_entire_file(dst,context.allocator)
		defer delete(b)
		testing.expect(t,string(b)==string(original))
		a,e=pak.open(dst)
		if !testing.expect(t,e==nil) do return
		edit=pak.begin(&a)
		testing.expect(t,pak.remove(&edit,1)==nil && pak.save_game(&edit)!=nil)
		pak.discard(&edit)
		edit=pak.begin(&a)
		testing.expect(t,pak.rename(&edit,0,"Y/new")==nil && pak.remove(&edit,2)==nil)
		pak.add(&edit,{name="B",data=transmute([]byte)string("new bytes")})
		testing.expect(t,pak.save_game(&edit,path)!=nil)
		if !testing.expect(t,pak.save_game(&edit)==nil) do return
		a,e=pak.open(dst)
		if !testing.expect(t,e==nil && len(a.entries)==3 && a.entries[0].name=="b" && a.entries[2].name=="y/new") do return
		edit=pak.begin(&a)
		testing.expect(t,pak.replace(&edit,0,{data=transmute([]byte)string("updated")})==nil && pak.save_game(&edit)==nil)
		a,e=pak.open(dst)
		if !testing.expect(t,e==nil && pak.check(&a)==nil && pak.is_game(dst)) do return
		data,bad:=pak.read(&a,0)
		defer delete(data)
		testing.expect(t,bad==nil && string(data)=="updated")
		when ODIN_OS!=.Windows { testing.expect(t,a.info.mode & os.Permissions_All==(transmute(os.Permissions)u32(0o750))) }
		out,_:=os.read_entire_file(dst,context.allocator)
		defer delete(out)
		testing.expect(t,string(out[:len(program)])==program)
		src,_:=os.read_entire_file(path,context.allocator)
		defer delete(src)
		testing.expect(t,string(src)==string(original))
	}
}
