// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:testing"
import pak "src:lib/archive"

@(test)
deterministic :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	x:[8192]byte
	y:=[1]byte{45}
	for format in pak.Format {
		first:=fmt.tprintf("%s/first%d",dir,int(format))
		second:=fmt.tprintf("%s/second%d",dir,int(format))
		inputs:=[3]pak.Input{{name="Z",data=x[:]},{name="a",data=y[:]},{name="empty"}}
		testing.expect(t,pak.write(first,format,inputs[:])==nil)
		inputs[0],inputs[1]=inputs[1],inputs[0]
		testing.expect(t,pak.write(second,format,inputs[:])==nil)
		testing.expect(t,pak.write(first,format,nil)!=nil)
		a,ea:=os.read_entire_file(first,context.allocator)
		defer delete(a)
		b,eb:=os.read_entire_file(second,context.allocator)
		defer delete(b)
		testing.expect(t,ea==nil && eb==nil && string(a)==string(b))
		p,err:=pak.open(first)
		defer pak.close(&p)
		testing.expect(t,err==nil && len(p.entries)==3)
		testing.expect(t,p.entries[0].name=="a" && p.entries[0].method==0 && p.entries[1].size==0)
		testing.expect(t,p.entries[2].name=="Z" && (p.entries[2].method==8)==(format==.PK3))
	}
}

@(test)
preflight :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	path:=fmt.tprintf("%s/out",dir)
	items:=[2]pak.Input{{name="a"},{name="A"}}
	testing.expect(t,pak.write(path,.PK3,items[:])!=nil)
	items[0].name="../x"
	testing.expect(t,pak.write(path,.PAK,items[:1])!=nil)
	items[0].name="12345678901234567890123456789012345678901234567890123456"
	testing.expect(t,pak.write(path,.PAK,items[:1])!=nil)
	many:=make([]pak.Input,65536)
	defer delete(many)
	testing.expect(t,pak.write(path,.PK3,many)!=nil)
	testing.expect(t,!os.exists(path))
}
