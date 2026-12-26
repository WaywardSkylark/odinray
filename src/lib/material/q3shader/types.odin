// SPDX-License-Identifier: GPL-2.0-or-later
// Numeric values follow renderergl1/tr_local.h.
package q3shader

Vec :: [3]f32
Function :: enum { None, Sin, Square, Triangle, Saw, Inverse, Noise }
Wave :: struct { fn: Function, base, amp, phase, freq: f32 }
Deform_Type :: enum { None, Wave, Normals, Bulge, Move, Shadow, Sprite, Sprite2, Text0, Text1, Text2, Text3, Text4, Text5, Text6, Text7 }
Deform :: struct { kind: Deform_Type, move: Vec, wave: Wave, spread: f32, bulge: Vec }
RGB :: enum { Bad, Identity_Lighting, Identity, Entity, Inverse_Entity, Exact, Vertex, Inverse_Vertex, Wave, Diffuse, Fog, Const }
Alpha :: enum { Identity, Skip, Entity, Inverse_Entity, Vertex, Inverse_Vertex, Specular, Wave, Portal, Const }
TC :: enum { Bad, Identity, Lightmap, Texture, Environment, Fog, Vector }
Mod_Type :: enum { None, Transform, Turb, Scroll, Scale, Stretch, Rotate, Entity }
Mod :: struct { kind: Mod_Type, wave: Wave, transform: [6]f32, scale, scroll: [2]f32, rotate: f32 }
Cull :: enum { Front, Back, Both }
Fog_Adjust :: enum { None, RGB, Alpha, RGBA }
DEPTH_WRITE :: 0x100
DEPTH_OFF :: 0x10000
EQUAL :: 0x20000
GT0 :: 0x10000000
LT128 :: 0x20000000
GE128 :: 0x40000000
MIP :: 1
PICMIP :: 2
CLAMP :: 64

Stage :: struct {
	state: u32,
	rgb: RGB,
	alpha: Alpha,
	tc: TC,
	detail, lightmap, video: bool,
	animation: int,
	speed: f32,
	color: [4]byte,
	rgb_wave, alpha_wave: Wave,
	vectors: [2]Vec,
	images: [8]string,
	flags: [8]int,
	mods: [4]Mod,
	mod_count: int,
	adjust: Fog_Adjust,
}

Shader :: struct {
	surface, contents: u32,
	cull: Cull,
	no_mips, no_picmip, offset, merge, sky: bool,
	sort, clamp_time, portal_range: f32,
	fog: Vec,
	depth, height: f32,
	outer, inner: string,
	sun: [6]f32,
	has_sun: bool,
	deforms: [3]Deform,
	deform_count: int,
	stages: [8]Stage,
	count: int,
}

finish :: proc(s:^Shader,no_detail:=false) {
	if no_detail {
		n:=0
		for &stage,i in s.stages[:s.count] {
			if stage.detail {continue}
			if i!=n do s.stages[n]=stage
			n+=1
		}
		s.count=n
	}
	if s.sky {s.sort=2}
	if s.offset && s.sort==0 {s.sort=4}
	for &p in s.stages[:s.count] {
		if p.images[0]=="" {continue}
		if p.tc==.Bad do p.tc=p.lightmap ? .Lightmap : .Texture
		if p.state&255==0 || s.stages[0].state&255==0 {continue}
		switch p.state&255 {
		case 0x22,0x41: p.adjust=.RGB
		case 0x65: p.adjust=.Alpha
		case 0x62: p.adjust=.RGBA
		}
		if s.sort==0 do s.sort=p.state&DEPTH_WRITE!=0 ? 5 : 9
	}
	if s.sort==0 do s.sort=3
	if s.count==0 && !s.sky do s.sort=7
}

// The returned shader borrows name for as long as its image is used.
implicit :: proc(name:string, lm:int, mip:=true) -> (s:Shader) {
	s.count=1
	p:=&s.stages[0]
	p.state=DEPTH_WRITE
	switch lm {
	case -1: p.rgb=.Diffuse
	case -3: p.rgb=.Exact;p.alpha=.Skip
	case -4: p.rgb=.Vertex;p.alpha=.Vertex;p.state=DEPTH_OFF|0x65
	case:
		s.count=2
		p.lightmap=lm>=0
		p.rgb=p.lightmap ? .Identity : .Identity_Lighting
		p.images[0]=p.lightmap ? "$lightmap" : "$whiteimage"
		p=&s.stages[1]
		p.rgb=.Identity
		p.state=0x13
	}
	p.images[0]=name
	p.flags[0]=mip ? MIP|PICMIP : CLAMP
	finish(&s)
	return
}
