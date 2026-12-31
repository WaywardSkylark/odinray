// SPDX-License-Identifier: GPL-2.0-or-later
package updates

import "core:hash"
import "core:os"

Writer :: struct {
	file:^os.File,
	at,count:int,
	last:string,
	dir:[dynamic]byte,
}

write :: proc(f:^os.File,b:[]byte)->bool {
	if len(b)==0 do return true
	n,e:=os.write(f,b)
	return e==nil && n==len(b)
}

start :: proc(w:^Writer,f:^os.File,program:[]byte)->bool {
	w.file=f
	w.at=len(program)
	return w.at>0 && w.at<=LIMIT && write(f,program)
}

// Names are borrowed until the next append. No compression or extraction here.
begin :: proc(w:^Writer,m:Member)->bool {
	if !valid(m) || m.name<=w.last || w.count>=65534 ||
	   w.at+30+len(m.name)+m.packed>MAX_FILE { return false }
	h:=header(m)
	c:[46]byte
	set32(c[:],0,0x02014b50)
	set16(c[:],4,20)
	copy(c[6:32],h[4:])
	set32(c[:],42,w.at)
	append(&w.dir,..c[:])
	append(&w.dir,..transmute([]byte)m.name)
	w.at+=30+len(m.name)+m.packed
	w.count+=1
	w.last=m.name
	return write(w.file,h[:]) && write(w.file,transmute([]byte)m.name)
}

finish :: proc(w:^Writer)->bool {
	if w.at+len(w.dir)+34>MAX_FILE || w.count==0 { return false }
	e:[34]byte
	set32(e[:],0,0x06054b50)
	set16(e[:],8,w.count)
	set16(e[:],10,w.count)
	set32(e[:],12,len(w.dir))
	set32(e[:],16,w.at)
	set16(e[:],20,12)
	copy(e[22:30],transmute([]byte)string("Pakdin01"))
	set32(e[:],30,int(hash.crc32(w.dir[:])))
	return write(w.file,w.dir[:]) && write(w.file,e[:]) && os.sync(w.file)==nil
}

transfer :: proc(src,dst:^os.File,at,n:int,buf:[]byte)->bool {
	for off:=0;off<n;off+=len(buf) {
		p:=buf[:min(n-off,len(buf))]
		if !read(src,at+off,p) || !write(dst,p) { return false }
	}
	return true
}

copy_member :: proc(w:^Writer,g:^Game,m:Member,buf:[]byte)->bool {
	return len(buf)>0 && begin(w,m) && transfer(g.file,w.file,m.offset+30+len(m.name),m.packed,buf)
}
