// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/endian"
import "core:fmt"
import "core:os"
import "core:testing"
import pak "src:lib/archive"

scratch :: proc(t:^testing.T) -> string {
	dir,err:=os.make_directory_temp("","packages-*",context.allocator)
	testing.expect(t,err==nil)
	return dir
}

cleanup :: proc(t:^testing.T,dir:string) {
	testing.expect(t,os.remove_all(dir)==nil)
	delete(dir)
}

pak_put32 :: endian.unchecked_put_u32le

// Stored member "x" containing one byte, 'a'. Independent of the writer.
fixture :: proc() -> [101]byte {
	b:[101]byte
	pak_put32(b[:],0x04034b50)
	pak_put32(b[14:],0xe8b7be43)
	b[18],b[22],b[26],b[30],b[31]=1,1,1,'x','a'
	pak_put32(b[32:],0x02014b50)
	copy(b[48:62],b[14:28])
	b[78]='x'
	pak_put32(b[79:],0x06054b50)
	b[87],b[89],b[91],b[95]=1,1,47,32
	return b
}

@(test)
zip_checks :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	path:=fmt.tprintf("%s/test.pak",dir)
	for i in 0..<15 {
		b:=fixture()
		switch i {
		case 1: b[79]=0
		case 2: b[32]=0
		case 3: b[74]=255
		case 4: b[91]=48
		case 5: b[40]=1
		case 6: b[56]=2
		case 7: pak_put32(b[56:],pak.MAX_MEMBER+1); b[42]=8
		case 8: b[78]=0
		case 9: b[31]='b'
		case 10: b[28]=1
		case 11: b[6]=1
		case 12: b[14]=1
		case 13: b[42],b[8]=99,99
		case 14: b[6],b[40],b[14]=8,8,0
		}
		testing.expect(t,os.write_entire_file(path,b[:])==nil)
		a,err:=pak.open(path)
		defer pak.close(&a)
		if i>=1 && i<=8 {
			testing.expect(t,err!=nil)
			continue
		}
		testing.expect(t,err==nil && a.format==.PK3)
		testing.expect(t,a.entries[0].unsupported==(i==13))
		problem:=pak.check(&a)
		if i==0 || i==14 { testing.expect(t,problem==nil); continue }
		f,ok:=problem.(pak.Failure)
		testing.expect(t,ok && f.length==1 && f.member[0]=='x')
	}
}

@(test)
pak_directory :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	path:=fmt.tprintf("%s/pak10.pk3",dir)
	b:[12+64*4]byte
	copy(b[:],"PACK")
	b[4]=12
	pak_put32(b[8:],256)
	names:=[4]string{"A/b","a\\B","A/b","../bad"}
	for name,i in names {
		copy(b[12+64*i:],name)
		b[12+64*i+56]=12
	}
	for i in 0..<3 {
		if i==1 do b[68]=11
		if i==2 do b[8]=1
		testing.expect(t,os.write_entire_file(path,b[:])==nil)
		a,err:=pak.open(path)
		defer pak.close(&a)
		if i!=0 { testing.expect(t,err!=nil); continue }
		testing.expect(t,err==nil && a.format==.PAK)
		testing.expect(t,a.entries[0].duplicate && a.entries[2].duplicate && a.entries[3].unsafe!="")
		list:=[1]^pak.Archive{&a}
		hits:=pak.lookup(list[:],"A/B")
		defer delete(hits)
		testing.expect(t,len(hits)==3 && hits[0].index==0 && hits[2].index==2)
		a.format=.PK3
		zip_hits:=pak.lookup(list[:],"a/b")
		defer delete(zip_hits)
		testing.expect(t,len(zip_hits)==3 && zip_hits[0].index==2 && zip_hits[2].index==0)
	}
}

@(test)
paths :: proc(t:^testing.T) {
	names:=[?]string{"","/x","C:x","file:stream","x/..","../bad","\\x","a//b","x/./b","a\t","con.txt","LPT1","Aux /x","x/nul","COM².cfg","name."}
	for name in names {
		k:=pak.normalize(name)
		defer delete(k)
		testing.expect(t,pak.unsafe_reason(k)!="")
	}
	a,b:=pak.Archive{path="pak10.pak"},pak.Archive{path="PAK2.PAK"}
	list:=[2]^pak.Archive{&b,&a}
	pak.load_order(list[:],.Quake_III)
	testing.expect(t,list[1]==&b)
	pak.load_order(list[:],.Quake)
	testing.expect(t,list[1]==&a)
}
