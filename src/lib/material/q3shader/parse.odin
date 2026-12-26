// SPDX-License-Identifier: GPL-2.0-or-later
// Adapted from Quake III Arena tr_shader.c.
// Copyright (C) 1999-2005 Id Software, Inc.
package q3shader

import "core:strings"

@(private)
surface :: proc(s:^Shader,k:string) {
	switch k {
	case "lava":s.contents|=8
	case "slime":s.contents|=16
	case "water":s.contents|=32
	case "fog":s.contents|=64
	case "areaportal":s.contents|=0x8000
	case "playerclip":s.contents|=0x10000
	case "monsterclip":s.contents|=0x20000
	case "clusterportal":s.contents|=0x100000
	case "donotenter":s.contents|=0x200000
	case "origin":s.contents|=0x1000000
	case "detail":s.contents|=0x8000000
	case "structural":s.contents|=0x10000000
	case "trans":s.contents|=0x20000000
	case "nodrop":s.contents|=0x80000000
	case "nodamage":s.surface|=1
	case "slick":s.surface|=2
	case "sky":s.surface|=4
	case "ladder":s.surface|=8
	case "noimpact":s.surface|=16
	case "nomarks":s.surface|=32
	case "flesh":s.surface|=64
	case "nodraw":s.surface|=128
	case "hint":s.surface|=256
	case "nolightmap":s.surface|=0x400
	case "pointlight":s.surface|=0x800
	case "metalsteps":s.surface|=0x1000
	case "nosteps":s.surface|=0x2000
	case "nonsolid":s.surface|=0x4000
	case "lightfilter":s.surface|=0x8000
	case "alphashadow":s.surface|=0x10000
	case "nodlight":s.surface|=0x20000
	case "dust":s.surface|=0x40000
	}
}

@(private)
deform :: proc(c:^Cursor,s:^Shader) {
	k:=key(c)
	if k=="" || s.deform_count==len(s.deforms) {return}
	d:=&s.deforms[s.deform_count]
	s.deform_count+=1
	switch k {
	case "projectionshadow":d.kind=.Shadow
	case "autosprite":d.kind=.Sprite
	case "autosprite2":d.kind=.Sprite2
	case "bulge":
		for &x in d.bulge do x=num(c)
		d.kind=.Bulge
	case "wave":
		v:=decimal(word(c))
		d.spread=v==0 ? 100 : f32(1/v)
		d.wave=wave(c)
		d.kind=.Wave
	case "normal":
		d.wave.amp=num(c)
		d.wave.freq=num(c)
		d.kind=.Normals
	case "move":
		for &x in d.move do x=num(c)
		d.wave=wave(c)
		d.kind=.Move
	case:
		if strings.has_prefix(k,"text") {
			d.kind=.Text0
			if len(k)>4 && k[4]>='0' && k[4]<='7' do d.kind=Deform_Type(int(Deform_Type.Text0)+int(k[4]-'0'))
		}
	}
}

// Parse before FinishShader so reference checks can distinguish explicit
// commands from defaults. Strings borrow body for as long as the shader is used.
parse :: proc(body:string,s:^Shader) -> bool {
	s^={}
	c:=Cursor{rest=body}
	if word(&c,true)!="{" {return false}
	for {
		k:=key(&c,true)
		if k=="" {return false}
		if k[0]=='}' {break}
		if k[0]=='{' {
			if s.count==len(s.stages) || !stage(&c,s,&s.stages[s.count]) {return false}
			s.count+=1
			continue
		}
		switch k {
		case "q3map_sun","q3map_sunext":
			s.has_sun=true
			for &x in s.sun do x=num(&c)
			skip_line(&c)
		case "deformvertexes":deform(&c,s)
		case "clamptime":s.clamp_time=num(&c)
		case "surfaceparm":surface(s,key(&c))
		case "nomipmaps":s.no_mips=true;s.no_picmip=true
		case "nopicmip":s.no_picmip=true
		case "polygonoffset":s.offset=true
		case "entitymergable":s.merge=true
		case "fogparms":
			if !vector(&c,&s.fog) {return false}
			v:=word(&c)
			if v!="" {s.depth=f32(decimal(v));skip_line(&c)}
		case "portal":s.sort=1
		case "skyparms":
			outer:=word(&c)
			if outer=="" {continue}
			if outer!="-" do s.outer=outer
			height:=word(&c)
			if height=="" {continue}
			s.height=f32(decimal(height))
			if s.height==0 do s.height=512
			inner:=word(&c)
			if inner=="" {continue}
			if inner!="-" do s.inner=inner
			s.sky=true
		case "light":_=word(&c)
		case "cull":
			switch key(&c) {
			case "none","twosided","disable":s.cull=.Both
			case "back","backside","backsided":s.cull=.Back
			}
		case "sort":
			t:=key(&c)
			switch t {
			case "portal":s.sort=1
			case "sky":s.sort=2
			case "opaque":s.sort=3
			case "decal":s.sort=4
			case "seethrough":s.sort=5
			case "banner":s.sort=6
			case "underwater":s.sort=8
			case "additive":s.sort=10
			case "nearest":s.sort=16
			case "":continue
			case:s.sort=f32(decimal(t))
			}
		case:
			if k=="tesssize" || strings.has_prefix(k,"qer") || strings.has_prefix(k,"q3map") {
				skip_line(&c)
			} else {return false}
		}
	}
	return s.count>0 || s.sky || s.contents&64!=0
}
