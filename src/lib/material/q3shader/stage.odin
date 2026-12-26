// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shader.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package q3shader

import "core:strconv"
import "core:strings"

@(private)
decimal :: proc(t:string) -> f64 {
	v,_:=strconv.parse_f64(t)
	return v
}
@(private)
num :: proc(c:^Cursor) -> f32 {return f32(decimal(word(c)))}

@(private)
vector :: proc(c:^Cursor, v:^Vec) -> bool {
	if word(c)!="(" {return false}
	for &x in v^ {
		t:=word(c)
		if t=="" {return false}
		x=f32(decimal(t))
	}
	return word(c)==")"
}

@(private)
wave :: proc(c:^Cursor,turb:=false) -> (w:Wave) {
	if !turb {
		switch key(c) {
		case "": return
		case "square": w.fn=.Square
		case "triangle": w.fn=.Triangle
		case "sawtooth": w.fn=.Saw
		case "inversesawtooth": w.fn=.Inverse
		case "noise": w.fn=.Noise
		case: w.fn=.Sin
		}
	}
	for p in ([4]^f32{&w.base,&w.amp,&w.phase,&w.freq}) {
		t:=word(c)
		if t=="" {return}
		p^=f32(decimal(t))
	}
	return
}

@(private)
modifier :: proc(c:^Cursor) -> (m:Mod) {
	line:=c.rest
	if i:=strings.index_byte(line,'\n'); i>=0 do line=line[:i]
	skip_line(c)
	sub:=Cursor{rest=line}
	switch key(&sub) {
	case "turb": m.kind=.Turb;m.wave=wave(&sub,true)
	case "stretch": m.kind=.Stretch;m.wave=wave(&sub)
	case "rotate": m.kind=.Rotate;m.rotate=num(&sub)
	case "scroll": m.kind=.Scroll;for &x in m.scroll do x=num(&sub)
	case "scale": m.kind=.Scale;for &x in m.scale do x=num(&sub)
	case "transform": m.kind=.Transform;for &x in m.transform do x=num(&sub)
	case "entitytranslate": m.kind=.Entity
	}
	return
}

@(private)
factor :: proc(t:string,src:bool) -> u32 {
	switch t {
	case "gl_zero": return 1
	case "gl_dst_color": if src {return 3}
	case "gl_one_minus_dst_color": if src {return 4}
	case "gl_src_color": if !src {return 3}
	case "gl_one_minus_src_color": if !src {return 4}
	case "gl_src_alpha": return 5
	case "gl_one_minus_src_alpha": return 6
	case "gl_dst_alpha": return 7
	case "gl_one_minus_dst_alpha": return 8
	case "gl_src_alpha_saturate": if src {return 9}
	}
	return 2
}

@(private)
stage :: proc(c:^Cursor,s:^Shader,p:^Stage) -> bool {
	write:=true
	explicit:=false
	blend,atest,depth:u32
	flags:=0
	if !s.no_mips do flags|=MIP
	if !s.no_picmip do flags|=PICMIP
	for {
		k:=key(c,true)
		if k=="" {return false}
		if k[0]=='}' {break}
		switch k {
		case "map","clampmap","videomap":
			t:=word(c)
			if t=="" {return false}
			p.images[0]=t
			p.flags[0]=flags
			if k=="videomap" {
				p.video=true
				p.flags[0]=0
			} else if k=="clampmap" {
				p.flags[0]|=CLAMP
			} else if strings.equal_fold(t,"$lightmap") {
				p.lightmap=true;p.flags[0]=0;p.images[0]="$lightmap"
			} else if strings.equal_fold(t,"$whiteimage") {
				p.flags[0]=0;p.images[0]="$whiteimage"
			}
		case "animmap":
			t:=word(c)
			if t=="" {return false}
			p.speed=f32(decimal(t))
			for {
				name:=word(c)
				if name=="" {break}
				if p.animation==len(p.images) {continue}
				p.images[p.animation]=name
				p.flags[p.animation]=flags
				p.animation+=1
			}
		case "alphafunc":
			switch key(c) {
			case "":return false
			case "gt0":atest=GT0
			case "lt128":atest=LT128
			case "ge128":atest=GE128
			case:atest=0
			}
		case "depthfunc":
			switch key(c) {
			case "":return false
			case "equal":depth=EQUAL
			case "lequal":depth=0
			}
		case "detail":p.detail=true
		case "depthwrite":write=true;explicit=true
		case "blendfunc":
			mode:=key(c)
			switch mode {
			case "":continue
			case "add":blend=0x22
			case "filter":blend=0x13
			case "blend":blend=0x65
			case:
				blend=(blend&0xf0)|factor(mode,true)
				dst:=key(c)
				if dst=="" {continue}
				blend=(blend&15)|(factor(dst,false)<<4)
			}
			if !explicit do write=false
		case "rgbgen":
			switch key(c) {
			case "wave": p.rgb=.Wave;p.rgb_wave=wave(c)
			case "const":
				p.rgb=.Const
				v:Vec
				_ = vector(c,&v)
				for x,i in v do p.color[i]=byte(int(255*x))
			case "identity":p.rgb=.Identity
			case "identitylighting":p.rgb=.Identity_Lighting
			case "entity":p.rgb=.Entity
			case "oneminusentity":p.rgb=.Inverse_Entity
			case "vertex":
				p.rgb=.Vertex
				if p.alpha==.Identity do p.alpha=.Vertex
			case "exactvertex":p.rgb=.Exact
			case "lightingdiffuse":p.rgb=.Diffuse
			case "oneminusvertex":p.rgb=.Inverse_Vertex
			}
		case "alphagen":
			switch key(c) {
			case "wave":p.alpha=.Wave;p.alpha_wave=wave(c)
			case "const":p.alpha=.Const;p.color[3]=byte(int(255*decimal(word(c))))
			case "identity":p.alpha=.Identity
			case "entity":p.alpha=.Entity
			case "oneminusentity":p.alpha=.Inverse_Entity
			case "vertex":p.alpha=.Vertex
			case "lightingspecular":p.alpha=.Specular
			case "oneminusvertex":p.alpha=.Inverse_Vertex
			case "portal":
				p.alpha=.Portal
				t:=word(c)
				s.portal_range=t=="" ? 256 : f32(decimal(t))
			}
		case "texgen","tcgen":
			switch key(c) {
			case "environment":p.tc=.Environment
			case "lightmap":p.tc=.Lightmap
			case "texture","base":p.tc=.Texture
			case "vector":
				p.tc=.Vector
				for &v in p.vectors do _=vector(c,&v)
			}
		case "tcmod":
			if p.mod_count>=len(p.mods) {return false}
			p.mods[p.mod_count]=modifier(c)
			p.mod_count+=1
		case:return false
		}
	}
	if p.rgb==.Bad {
		src:=blend&15
		p.rgb=src==0 || src==2 || src==5 ? .Identity_Lighting : .Identity
	}
	if blend==0x12 {blend=0;write=true}
	if p.alpha==.Identity && (p.rgb==.Identity || p.rgb==.Diffuse) do p.alpha=.Skip
	p.state=blend|atest|depth
	if write do p.state|=DEPTH_WRITE
	return true
}
