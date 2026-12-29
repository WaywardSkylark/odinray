// SPDX-License-Identifier: GPL-2.0-or-later
package pakcli

import "core:fmt"
import "core:os"
import "core:strings"
import pak "src:lib/archive"
import "src:store"

skipped :: proc(e:pak.Entry) {
	reason:=e.unsafe!="" ? e.unsafe : "unsupported method"
	fmt.eprintf("skipped %q (%s)\n",e.name,reason)
}

extract :: proc(a:^pak.Archive,root,member:string,force:bool) -> int {
	selected:=-1
	if member!="" {
		selected=find(a,member)
		if selected<0 { fmt.eprintln("member missing",member); return 1 }
		e:=a.entries[selected]
		if e.unsafe!="" || e.unsupported { skipped(e); return 1 }
	}
	if !os.is_dir(root) && os.make_directory_all(root)!=nil {
		fmt.eprintln("cannot create extraction folder")
		return 1
	}
	target,ok:=store.open_target(root)
	if !ok { fmt.eprintln("cannot open extraction folder"); return 1 }
	defer store.close_target(target)
	rejected:[dynamic]int
	defer {
		for i in rejected do skipped(a.entries[i])
		delete(rejected)
	}
	for e,i in a.entries {
		if selected>=0 && i!=selected do continue
		if e.unsafe!="" || e.unsupported {
			append(&rejected,i)
			continue
		}
		if !winner(a,i) do continue
		data,err:=pak.read(a,i)
		if err!=nil do return problem(err)
		defer delete(data)
		name,allocated:=strings.replace_all(e.name,"\\","/")
		defer if allocated do delete(name)
		if e.directory && len(data)>0 || !store.store(target,name,data,force) {
			fmt.eprintln("cannot extract (existing file, link or I/O error)",e.name)
			return 1
		}
	}
	return len(rejected)>0 ? 1 : 0
}
