// SPDX-License-Identifier: GPL-2.0-or-later
// BSP layouts and collision rules adapted from Quake III Arena.
// Copyright (C) 1999-2005 Id Software, Inc.
// Quake III IBSP v46, little-endian, up to 128 MiB, 256 models and
// 256 areas. Checks lump ranges and references, without building collision.
// Error strings are constants and need no freeing.
//   level, err := q3bsp.read(bytes)
//   if err == "" { defer q3bsp.destroy(&level) /* use level.vertices */ }
package q3bsp

Vec :: [3]f32
Bounds :: [2]Vec
Lump :: struct { offset, size: i32 }
Header :: struct { magic: [4]byte, version: i32, lumps: [17]Lump }
Shader :: struct { name: [64]byte, flags, contents: i32 }
Disk_Plane :: struct { normal: Vec, dist: f32 }
Node :: struct { plane: i32, children: [2]i32, bounds: [2][3]i32 }
Leaf :: struct {
	cluster, area: i32,
	bounds: [2][3]i32,
	first_surface, surfaces, first_brush, brushes: i32,
}
Model :: struct {
	bounds: Bounds,
	first_surface, surfaces, first_brush, brushes: i32,
}
Disk_Brush :: struct { first, count, shader: i32 }
Side :: struct { plane, shader: i32 }
Vertex :: struct { xyz: Vec, st, light: [2]f32, normal: Vec, color: [4]byte }
Fog :: struct { name: [64]byte, brush, visible: i32 }
Surface :: struct {
	shader, fog, kind: i32,
	first_vertex, vertices, first_index, indices: i32,
	lightmap, x, y, width, height: i32,
	origin: Vec, axes: [3]Vec,
	columns, rows: i32,
}
#assert(size_of(Header)==144 && size_of(Vertex)==44 && size_of(Surface)==104)
#assert(ODIN_ENDIAN == .Little)

// All views borrow the aligned data or the corrected surface directory
// until destroy. The caller may discard the original input after read.
Map :: struct {
	data: []byte,
	entities: string,
	shaders: []Shader,
	planes: []Disk_Plane,
	nodes: []Node,
	leaves: []Leaf,
	leaf_surfaces, leaf_brushes: []i32,
	models: []Model,
	brushes: []Disk_Brush,
	sides: []Side,
	vertices: []Vertex,
	indices: []i32,
	fogs: []Fog,
	surfaces: []Surface,
	surface_copy: []Surface,
	lightmaps: [][128*128*3]byte,
	lightgrid: [][8]byte,
	visibility: []byte,
	clusters, stride, areas: int,
}

// Release a successful read using its allocator.
destroy :: proc(w:^Map, allocator:=context.allocator) {
	delete(w.surface_copy,allocator)
	delete(w.data,allocator)
	w^={}
}

@(private)
view :: proc(b: []byte, $T: typeid) -> []T {
	return (cast([^]T)raw_data(b))[:len(b)/size_of(T)]
}

// Borrow the name up to its first NUL. Map compilers may leave the
// remaining bytes uninitialized. Loaded shader and fog names always fit.
name :: proc(raw: []byte) -> (string,bool) #optional_ok {
	for b,i in raw {
		if b==0 do return string(raw[:i]),true
	}
	return "",false
}

@(private)
valid :: #force_inline proc(i: i32, n: int) -> bool { return i >= 0 && int(i) < n }
@(private)
span :: proc(first,count: i32, n: int) -> bool {
	return first >= 0 && count >= 0 && int(first)+int(count) <= n
}

@(private)
finite :: proc(v: Vec) -> bool {
	for x in v {
		if !(abs(x) <= 1e10) { return false }
	}
	return true
}

// Returns an owned map. Call destroy on success. Normalization of
// unused fields and missing lightmaps never changes the caller's bytes.
read :: proc(bytes:[]byte, allocator:=context.allocator) -> (level:Map, err:string) {
	context.allocator=allocator
	w:Map
	defer if err!="" do destroy(&w,allocator)
	if len(bytes)<size_of(Header) || len(bytes)>128*1024*1024 {
		return {},"BSP size"
	}
	header: Header
	copy((cast([^]byte)&header)[:size_of(Header)],bytes[:size_of(Header)])
	if string(header.magic[:]) != "IBSP" || header.version != 46 {
		return {},"BSP header"
	}
	widths := [17]int{1,72,16,36,48,4,4,40,12,8,44,4,72,104,49152,8,1}
	w.data = make_aligned([]byte,len(bytes),align_of(Header))
	copy(w.data,bytes)
	b: [17][]byte
	for l,i in header.lumps {
		a,z := int(l.offset),int(l.size)
		if a<0 || z<0 || a+z>len(bytes) || z%widths[i]!=0 || (i==7 && z/widths[i]>256) ||
		   (z>0 && (a<size_of(Header) || a%4!=0)) {
			return {},"BSP lump range or size"
		}
		if z==0 do continue
		for other in header.lumps[:i] {
			if other.size>0 && a<int(other.offset)+int(other.size) && int(other.offset)<a+z {
				return {},"overlapping BSP lumps"
			}
		}
		b[i]=w.data[a:a+z]
	}
	if len(b[0])==0 || b[0][len(b[0])-1]!=0 { return {},"BSP entities" }
	w.entities=string(b[0][:len(b[0])-1])
	w.shaders=view(b[1],Shader)
	planes:=view(b[2],Disk_Plane)
	w.nodes=view(b[3],Node)
	w.leaves=view(b[4],Leaf)
	w.leaf_surfaces=view(b[5],i32)
	w.leaf_brushes=view(b[6],i32)
	w.models=view(b[7],Model)
	brushes:=view(b[8],Disk_Brush)
	w.sides=view(b[9],Side)
	w.vertices=view(b[10],Vertex)
	w.indices=view(b[11],i32)
	w.fogs=view(b[12],Fog)
	w.surfaces=view(b[13],Surface)
	w.lightmaps=view(b[14],[49152]byte)
	w.lightgrid=view(b[15],[8]byte)
	if len(w.shaders)==0 || len(planes)==0 || len(w.nodes)==0 || len(w.models)==0 || len(w.leaves)==0 {
		return {},"missing BSP structure"
	}
	for &s in w.shaders {
		_,ok:=name(s.name[:])
		if !ok { return {},"BSP shader name" }
	}
	w.planes=planes
	for p in planes {
		if !finite(p.normal) || !(abs(p.dist)<=1e10) { return {},"BSP plane" }
	}
	for s in w.sides {
		if !valid(s.plane,len(planes)) || !valid(s.shader,len(w.shaders)) { return {},"BSP brush side" }
	}
	w.brushes=brushes
	for d in brushes {
		if d.count<6 || !span(d.first,d.count,len(w.sides)) || !valid(d.shader,len(w.shaders)) {
			return {},"BSP brush"
		}
	}
	for m in w.models {
		if !finite(m.bounds[0]) || !finite(m.bounds[1]) || !span(m.first_surface,m.surfaces,len(w.surfaces)) ||
		   !span(m.first_brush,m.brushes,len(brushes)) { return {},"BSP model" }
	}
	for i in w.leaf_surfaces {
		if !valid(i,len(w.surfaces)) { return {},"BSP leaf surface" }
	}
	for i in w.leaf_brushes {
		if !valid(i,len(brushes)) { return {},"BSP leaf brush" }
	}
	for l in w.leaves {
		if !span(l.first_surface,l.surfaces,len(w.leaf_surfaces)) || !span(l.first_brush,l.brushes,len(w.leaf_brushes)) ||
		   l.cluster < -1 || l.cluster>=128*1024*1024 || l.area < -1 || l.area>=256 {
			return {},"BSP leaf"
		}
		w.clusters=max(w.clusters,int(l.cluster)+1)
		w.areas=max(w.areas,int(l.area)+1)
	}
	seen:=make([]bool,len(w.nodes))
	defer delete(seen)
	if !tree(&w,seen,0,0) { return {},"BSP node tree" }
	// Some flares have a zero fog field even when no fog table exists.
	// Keep the checksum bytes intact and expose only usable indices.
	if len(w.fogs)==0 {
		for s,i in w.surfaces {
			if s.kind==4 && s.fog==0 {
				if w.surface_copy==nil {
					w.surface_copy=make([]Surface,len(w.surfaces))
					copy(w.surface_copy,w.surfaces)
					w.surfaces=w.surface_copy
				}
				w.surfaces[i].fog= -1
			}
		}
	}
	if reason:=check_surfaces(&w); reason!="" { return {},reason }
	if len(b[16])>0 {
		vis:=view(b[16],i32)
		if len(vis)<2 || int(vis[0])<w.clusters || int(vis[1])<(int(vis[0])+7)/8 ||
		   int(vis[0])*int(vis[1])!=len(b[16])-8 { return {},"BSP visibility" }
		w.clusters,w.stride=int(vis[0]),int(vis[1])
		w.visibility=b[16][8:]
	} else {
		w.stride=(w.clusters+31) &~ 31
	}
	return w,""
}

@(private)
tree :: proc(w: ^Map, seen: []bool, n: i32, depth: int) -> bool {
	if n<0 { return -1-int(n)<len(w.leaves) }
	if !valid(n,len(w.nodes)) || seen[n] || depth>=256 { return false }
	seen[n]=true
	node:=w.nodes[n]
	return valid(node.plane,len(w.planes)) && tree(w,seen,node.children[0],depth+1) && tree(w,seen,node.children[1],depth+1)
}

// Validate and normalize surface fields in place on a constructed map.
check_surfaces :: proc(w: ^Map) -> string {
	for &v in w.vertices {
		if !finite(v.xyz) || !finite(v.normal) { return "BSP vertex" }
		// Some map compilers leave NaN here. Quake III loads those maps.
		if !texture_pair(v.st) do v.st={}
		if !texture_pair(v.light) do v.light={}
	}
	for &f in w.fogs {
		_,ok:=name(f.name[:])
		if !ok || !valid(f.brush,len(w.brushes)) { return "BSP fog" }
		if !valid(f.visible,int(w.brushes[f.brush].count)) do f.visible= -1
	}
	for &s in w.surfaces {
		// Fields the surface kind does not use can hold anything in maps from
		// other compilers. Quake III never reads them.
		if s.kind==2 || s.kind==4 do s.first_index,s.indices=0,0
		if !finite(s.origin) do s.origin={}
		for &v in s.axes {
			if !finite(v) do v={}
		}
		// Without its lightmap a surface keeps its vertex light.
		if int(s.lightmap)>=len(w.lightmaps) do s.lightmap= -3
		if !valid(s.shader,len(w.shaders)) || s.fog < -1 || int(s.fog)>=len(w.fogs) ||
		   s.kind<1 || s.kind>4 || !span(s.first_vertex,s.vertices,len(w.vertices)) ||
		   !span(s.first_index,s.indices,len(w.indices)) || s.indices%3!=0 { return "BSP surface" }
		if s.kind==2 && (s.columns<3 || s.columns>129 || s.rows<3 || s.rows>129 ||
		   s.columns%2==0 || s.rows%2==0 || s.rows*s.columns!=s.vertices || s.vertices>1024) { return "BSP patch" }
		for index in w.indices[s.first_index:s.first_index+s.indices] {
			if !valid(index,int(s.vertices)) { return "BSP triangle index" }
		}
	}
	return ""
}

// Texture coordinates may have a much larger exponent than world positions.
@(private)
texture_pair :: proc(v:[2]f32)->bool {
	for x in v {
		if (transmute(u32)x)&0x7f800000==0x7f800000 do return false
	}
	return true
}
