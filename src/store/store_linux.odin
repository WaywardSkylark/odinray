// SPDX-License-Identifier: GPL-2.0-or-later
package store

import "core:fmt"
import "core:math/rand"
import "core:strings"
import l "core:sys/linux"

// The caller chooses the root, which can itself be a link. Pin it once.
open_target :: proc(root:string) -> (l.Fd,bool) {
	path:=strings.clone_to_cstring(root,context.temp_allocator)
	fd,err:=l.openat(l.AT_FDCWD,path,{.DIRECTORY,.PATH})
	return fd,err==.NONE
}

close_target :: proc(fd:l.Fd) { l.close(fd) }

// Resolve one component at a time through an open directory. Never truncate
// existing files, even with force, since another path can link to that inode.
store :: proc(root:l.Fd,name:string,data:[]byte,force:bool) -> bool {
	dir:=root
	defer if dir!=root do l.close(dir)
	path:=name
	for part in strings.split_iterator(&path,"/") {
		if part=="" || part=="." do continue
		key:=strings.clone_to_cstring(part,context.temp_allocator)
		if path=="" && !strings.has_suffix(name,"/") {
			return store_file(dir,key,data,force)
		}
		next,err:=l.openat(dir,key,{.DIRECTORY,.NOFOLLOW,.PATH})
		if err==.ENOENT {
			mk:=l.mkdirat(dir,key,{.IRUSR,.IWUSR,.IXUSR,.IRGRP,.IWGRP,.IXGRP,.IROTH,.IWOTH,.IXOTH})
			if mk!=.NONE && mk!=.EEXIST do return false
			next,err=l.openat(dir,key,{.DIRECTORY,.NOFOLLOW,.PATH})
		}
		if err!=.NONE do return false
		if dir!=root do l.close(dir)
		dir=next
	}
	return true
}

@(private)
store_file :: proc(dir:l.Fd,key:cstring,data:[]byte,force:bool) -> bool {
	tmp:=key
	if force {
		info:l.Stat
		err:=l.fstatat(dir,key,&info,{.SYMLINK_NOFOLLOW})
		if err==.NONE {
			if !l.S_ISREG(info.mode) do return false
			tmp=strings.clone_to_cstring(fmt.tprintf(".extract-%x",rand.uint64()),context.temp_allocator)
		} else if err!=.ENOENT do return false
	}
	fd,io:=l.openat(dir,tmp,{.CREAT,.EXCL,.WRONLY,.NOFOLLOW},{.IRUSR,.IWUSR,.IRGRP,.IWGRP,.IROTH,.IWOTH})
	if io!=.NONE do return false
	n,err:=l.write(fd,data)
	close_err:=l.close(fd)
	if err!=.NONE || n!=len(data) || close_err!=.NONE || (tmp!=key && l.renameat(dir,tmp,dir,key)!=.NONE) {
		l.unlinkat(dir,tmp,{})
		return false
	}
	return true
}
