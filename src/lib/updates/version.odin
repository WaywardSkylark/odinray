// SPDX-License-Identifier: GPL-2.0-or-later
package updates

import "core:strings"

Version :: struct { fields:[4]int, suffix:string }

parse :: proc(s:string)->(v:Version,ok:bool) {
	if len(s)==0 || len(s)>128 do return
	part:=0
	digit:=false
	for c,i in s {
		switch {
		case c>='0' && c<='9':
			v.fields[part]=10*v.fields[part]+int(c-'0')
			if v.fields[part]>65535 do return
			digit=true
		case digit && c=='.' && part<3:
			digit=false
			part+=1
		case digit && c=='-' && i+1<len(s):
			v.suffix=s[i+1:]
			if v.suffix[0]=='.' || s[len(s)-1]=='.' || strings.contains(v.suffix,"..") do return
			for b in v.suffix {
				if !(b>='0' && b<='9' || b>='a' && b<='z' || b>='A' && b<='Z' || b=='.' || b=='-') do return
			}
			return v,true
		case: return
		}
	}
	return v,digit
}

numeric :: proc(s:string)->bool {
	for c in s do if c<'0' || c>'9' { return false }
	return true
}

newer :: proc(next,old:string)->bool {
	a,x:=parse(next)
	b,y:=parse(old)
	if !x || !y { return false }
	for f,i in a.fields do if f!=b.fields[i] do return f>b.fields[i]
	if a.suffix=="" || b.suffix=="" do return b.suffix!=""
	for len(a.suffix)>0 && len(b.suffix)>0 {
		u,_:=strings.split_iterator(&a.suffix,".")
		v,_:=strings.split_iterator(&b.suffix,".")
		if u==v do continue
		if numeric(u)!=numeric(v) do return numeric(v)
		if numeric(u) {
			u=strings.trim_left(u,"0")
			v=strings.trim_left(v,"0")
			if len(u)!=len(v) do return len(u)>len(v)
			if u==v do continue
		}
		return u>v
	}
	return len(a.suffix)>0
}
