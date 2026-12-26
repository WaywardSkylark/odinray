// SPDX-License-Identifier: GPL-2.0-or-later
package md3

import "core:math"
import "core:mem"
import "core:strings"

// Convert a Quake-space position and unit normal to the disk fields.
// The caller chooses axes, winding and any smoothing across split surfaces.
pack_point :: proc(position,normal:Vec) -> (p:Point,err:string) {
	if !valid_vec(normal) do return {},"Invalid MD3 normal"
	for x,i in position {
		if !finite(x) || abs(x)*64>32767 do return {},"MD3 position out of range"
		p.xyz[i]=i16(math.round(x*64))
	}
	if normal.x==0 && normal.y==0 {
		p.normal=normal.z>0 ? 0 : 128
	} else {
		a:=int(math.atan2(normal.y,normal.x)*255/(2*math.PI))&255
		b:=int(math.acos(clamp(normal.z,-1,1))*255/(2*math.PI))&255
		p.normal=u16(a<<8|b)
	}
	return
}

@(private)
put :: proc(dst:[]byte,src:[]$T) {
	copy(dst,mem.slice_to_bytes(src))
}

// Returns an owned file. Delete the result with allocator. The model and
// its frame-major arrays are borrowed only for the call. Header metadata
// is optional. Sizes and offsets are recomputed. As in the mesh exporter,
// surface names are shortened to 63 bytes to reserve the terminator.
write :: proc(m:^Model,allocator:=context.allocator) -> (data:[]byte,err:string) {
	n:=len(m.frames)
	if n<1 || n>1024 || m.tag_count<0 || m.tag_count>16 || len(m.tags)!=n*m.tag_count ||
	   len(m.surfaces)>1024 {return nil,"MD3 counts"}
	h:=Header{magic={'I','D','P','3'},version=15,frames=i32(n),tags=i32(m.tag_count),
	          surfaces=i32(len(m.surfaces)),frame_at=108}
	if m.header!=nil {h.name,h.flags,h.skins=m.header.name,m.header.flags,m.header.skins}
	h.tag_at=h.frame_at+i32(n*size_of(Frame))
	h.surface_at=h.tag_at+i32(len(m.tags)*size_of(Tag))
	h.end=h.surface_at
	for &s in m.surfaces {
		if len(s.shaders)>256 || len(s.indices)>8192*3 || len(s.indices)%3!=0 ||
		   len(s.uv)>4096 || len(s.points)!=n*len(s.uv) {return nil,"MD3 surface counts"}
		if strings.index_byte(s.name,0)>=0 do return nil,"MD3 surface name"
		h.end+=i32(108+68*len(s.shaders)+4*len(s.indices)+8*len(s.uv)+8*len(s.points))
		if h.end>MAX_FILE do return nil,"MD3 length"
	}
	data=make_aligned([]byte,h.end,align_of(Header),allocator)   // read needs it, and arenas pack bytes
	(cast(^Header)raw_data(data))^=h
	put(data[h.frame_at:],m.frames)
	put(data[h.tag_at:],m.tags)
	tail:=data[h.surface_at:]
	for &s in m.surfaces {
		v:=cast(^Surface_Header)raw_data(tail)
		v^={magic=h.magic,flags=s.flags,frames=h.frames,shaders=i32(len(s.shaders)),vertices=i32(len(s.uv)),
		    triangles=i32(len(s.indices)/3),shader_at=108}
		copy(v.name[:63],s.name)
		v.index_at=v.shader_at+68*v.shaders
		v.uv_at=v.index_at+12*v.triangles
		v.point_at=v.uv_at+8*v.vertices
		v.end=v.point_at+8*v.vertices*v.frames
		put(tail[v.shader_at:],s.shaders)
		put(tail[v.index_at:],s.indices)
		put(tail[v.uv_at:],s.uv)
		put(tail[v.point_at:],s.points)
		tail=tail[v.end:]
	}
	check,msg:=read(data,allocator)
	if msg!="" {
		delete(data,allocator)
		return nil,msg
	}
	destroy(&check,allocator)
	return
}
