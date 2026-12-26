// SPDX-License-Identifier: GPL-2.0-or-later
package archive

import w "core:sys/windows"

@(private)
rename_new :: proc(tmp,path:string) -> bool {
	return bool(w.MoveFileExW(w.utf8_to_wstring(tmp),w.utf8_to_wstring(path),0))
}
