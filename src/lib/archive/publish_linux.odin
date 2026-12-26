// SPDX-License-Identifier: GPL-2.0-or-later
package archive

import "core:strings"
import l "core:sys/linux"

@(private)
rename_new :: proc(tmp,path:string) -> bool {
	src:=strings.clone_to_cstring(tmp)
	defer delete(src)
	dst:=strings.clone_to_cstring(path)
	defer delete(dst)
	return l.renameat2(l.AT_FDCWD,src,l.AT_FDCWD,dst,{.NOREPLACE})==.NONE
}
