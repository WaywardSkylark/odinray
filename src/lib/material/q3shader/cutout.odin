// SPDX-License-Identifier: GPL-2.0-or-later
package q3shader

import "core:strings"

@(private)
stem :: proc(name:string) -> string {
	for suffix in ([4]string{".jpg",".jpeg",".png",".tga"}) {
		if len(name)>=len(suffix) && strings.equal_fold(name[len(name)-len(suffix):],suffix) {
			return name[:len(name)-len(suffix)]
		}
	}
	return name
}

@(private)
same_path :: proc(a,b:string) -> bool {
	if len(a)!=len(b) do return false
	for i in 0..<len(a) {
		x,y:=a[i],b[i]
		if x=='\\' do x='/'
		if y=='\\' do y='/'
		if x>='A' && x<='Z' do x+=32
		if y>='A' && y<='Z' do y+=32
		if x!=y do return false
	}
	return true
}

// Mesh import only. Find the first matching section with an alpha test,
// using the last recognized test within that section. Accept compact braces
// and unknown directives. Match any supplied
// path against the full script name or its stem, ignoring ASCII case and
// slash direction. Pass both the image path and its stem when applicable.
// Returns GT0, LT128, GE128 or zero. No arguments are retained.
cutout :: proc(text:string, names:..string) -> u32 {
	c:=Cursor{rest=text,split_braces=true}
	for c.rest!="" {
		name:=word(&c,true)
		if name=="{" || name=="}" do continue
		for {
			v:=word(&c,true)
			if v=="" && c.rest=="" do return 0
			if v=="{" do break
		}
		depth:=1
		result:u32
		// In multiline mode an empty token can be a quoted string.
		// Only exhausting the input ends the scan. A missing closing
		// brace still leaves the last recognized alpha test in effect.
		for depth>0 && c.rest!="" {
			switch key(&c,true) {
			case "{":depth+=1
			case "}":depth-=1
			case "alphafunc":
				switch key(&c,true) {
				case "gt0":result=GT0
				case "lt128":result=LT128
				case "ge128":result=GE128
				}
			}
		}
		if result!=0 {
			base:=stem(name)
			for want in names {
				if same_path(name,want) || same_path(base,want) do return result
			}
		}
	}
	return 0
}
