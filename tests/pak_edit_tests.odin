// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:testing"
import pak "src:lib/archive"

@(test)
changes :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	for format in pak.Format {
		path:=fmt.tprintf("%s/test%d",dir,int(format))
		data:[4096]byte
		items:=[3]pak.Input{{name="a",data=data[:]},{name="b"},{name="c"}}
		testing.expect(t,pak.write(path,format,items[:])==nil)
		before,io:=os.read_entire_file(path,context.allocator)
		defer delete(before)
		testing.expect(t,io==nil)
		a,err:=pak.open(path)
		defer pak.close(&a)
		testing.expect(t,err==nil)
		n:=a.entries[0].packed
		edit:=pak.begin(&a)
		defer pak.discard(&edit)
		testing.expect(t,pak.remove(&edit,1)==nil)
		testing.expect(t,pak.replace(&edit,1,{data=data[:3]})==nil)
		testing.expect(t,pak.rename(&edit,0,"zz")==nil)
		pak.add(&edit,{name="b"})
		testing.expect(t,pak.save(&edit)==nil)
		after,io2:=os.read_entire_file(path,context.allocator)
		defer delete(after)
		testing.expect(t,io2==nil)
		i,j:=12,12
		if format==.PK3 { i,j=31,32 }
		testing.expect(t,string(before[i:i+n])==string(after[j:j+n]))
		b,err2:=pak.open(path)
		defer pak.close(&b)
		testing.expect(t,err2==nil && len(b.entries)==3)
		testing.expect(t,b.entries[0].name=="zz" && b.entries[1].name=="c" && b.entries[1].size==3 && b.entries[2].name=="b")
	}
}

@(test)
failed_verification :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	path:=fmt.tprintf("%s/test",dir)
	b:=fixture()
	b[31]='b'
	testing.expect(t,os.write_entire_file(path,b[:])==nil)
	a,err:=pak.open(path)
	defer pak.close(&a)
	testing.expect(t,err==nil)
	edit:=pak.begin(&a)
	defer pak.discard(&edit)
	pak.add(&edit,{name="a"})
	f,ok:=pak.save(&edit).(pak.Failure)
	testing.expect(t,ok && f.reason=="CRC mismatch")
	out,io:=os.read_entire_file(path,context.allocator)
	defer delete(out)
	testing.expect(t,io==nil && string(b[:])==string(out))
	entries,se:=os.read_all_directory_by_path(dir,context.allocator)
	defer os.file_info_slice_delete(entries,context.allocator)
	testing.expect(t,se==nil && len(entries)==1)
}

@(test)
changed_target :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	path:=fmt.tprintf("%s/test",dir)
	testing.expect(t,pak.write(path,.PK3,nil)==nil)
	a,err:=pak.open(path)
	defer pak.close(&a)
	testing.expect(t,err==nil)
	edit:=pak.begin(&a)
	defer pak.discard(&edit)
	b:=fixture()
	testing.expect(t,os.write_entire_file(path,b[:])==nil)
	testing.expect(t,pak.save(&edit)!=nil)
	out,io:=os.read_entire_file(path,context.allocator)
	defer delete(out)
	testing.expect(t,io==nil && string(b[:])==string(out))
}

@(test)
guard_zip_prefix :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	for absolute in ([2]bool{false,true}) {
		path:=fmt.tprintf("%s/%v.pk3",dir,absolute)
		zip:=fixture()
		if absolute {
			pak_put32(zip[74:],4)
			pak_put32(zip[95:],36)
		}
		before:[105]byte
		copy(before[:],"stub")
		copy(before[4:],zip[:])
		testing.expect(t,os.write_entire_file(path,before[:])==nil)
		a,err:=pak.open(path)
		defer pak.close(&a)
		if !testing.expect(t,err==nil && a.prefix==4 && pak.check(&a)==nil) do return
		edit:=pak.begin(&a)
		defer pak.discard(&edit)
		testing.expect(t,pak.remove(&edit,0)==nil)
		testing.expect(t,pak.save(&edit)!=nil)
		after,io:=os.read_entire_file(path,context.allocator)
		defer delete(after)
		testing.expect(t,io==nil && string(before[:])==string(after))
	}
}
