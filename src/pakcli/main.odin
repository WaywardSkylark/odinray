// SPDX-License-Identifier: GPL-2.0-or-later
package pakcli

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:strings"
import pak "src:lib/archive"

help :: `odinray pak help
odinray pak list|check PACKAGE [--json]
odinray pak needs PACKAGE... [--from FILE|SHADER|PLAYER|PACKAGE] [--json]
odinray pak hidden PACKAGE... [--json]
odinray pak extract PACKAGE DIRECTORY [MEMBER] [--force]
odinray pak pack OUTPUT.pak|OUTPUT.pk3 DIRECTORY
odinray pak compare PACKAGE OTHER
odinray pak add|replace PACKAGE MEMBER FILE
odinray pak remove PACKAGE MEMBER
odinray pak rename PACKAGE MEMBER NEW_NAME

For edits to a finished game, append --as NEW_FILE to keep the original.
Updates from the makers may refuse a changed game.
Use copies outside the game installation. Pack creates a new file.
Extract and compare use the winning member for each normalized name.
Needs and hidden take packages from low to high priority, or game folders.`

problem :: proc(err:pak.Error) -> int {
	if f,ok:=err.(pak.Failure); ok {
		fmt.eprintln(string(f.member[:f.length]),f.reason)
		return 1
	}
	return 0
}

Row :: struct {
	using entry:pak.Entry,
	error,warning:string,
}

Report :: struct {
	format:string,
	members:[]Row,
	error,member:string,
	ok:bool,
}

send :: proc(r:Report) -> int {
	b,e:=json.marshal(r)
	defer delete(b)
	if e!=nil { fmt.eprintln("cannot encode report"); return 1 }
	fmt.println(string(b))
	return r.ok ? 0 : 1
}

inspect :: proc(a:^pak.Archive,check,machine:bool) -> int {
	r:=Report{format=a.format==.PAK ? "PAK" : "PK3",ok=true}
	if a.prefix>0 && pak.is_game(a.path) do r.format="Boxer"
	r.members=make([]Row,len(a.entries))
	defer delete(r.members)
	for e,i in a.entries {
		row:=&r.members[i]
		row.entry=e
		if check {
			if a.format==.PK3 && len(e.name)>=64 do row.warning="name exceeds Quake III limit of 63 bytes"
			if f,bad:=pak.check_member(a,i).(pak.Failure); bad do row.error=f.reason
			if e.unsafe!="" || row.error!="" do r.ok=false
		}
		if machine do continue
		if !check {
			fmt.printf("%d %d %d %d %08x %q %q",e.offset,e.packed,e.size,e.method,e.crc,e.name,e.key)
		} else if e.unsafe!="" || row.error!="" || row.warning!="" || e.duplicate {
			fmt.printf("%q",e.name)
		} else { continue }
		if e.duplicate do fmt.print(" [duplicate]")
		if e.unsupported do fmt.print(" [unsupported]")
		if e.unsafe!="" do fmt.print(" [",e.unsafe,"]")
		if row.warning!="" do fmt.print(" [warning: ",row.warning,"]")
		if row.error!="" do fmt.print(" [",row.error,"]")
		fmt.println()
	}
	if a.directory_error!="" {
		r.error=a.directory_error
		r.ok=false
		if !machine do fmt.eprintln(r.error)
	}
	if machine do return send(r)
	if check do fmt.println(len(a.entries),"checked",r.ok ? "OK" : "failed")
	return r.ok ? 0 : 1
}

winner :: proc(a:^pak.Archive,i:int) -> bool {
	e:=a.entries[i]
	return a.format==.PAK ? e.previous<0 : a.index[e.key]==i
}

find :: proc(a:^pak.Archive,name:string) -> int {
	list:=[1]^pak.Archive{a}
	hits:=pak.lookup(list[:],name)
	defer delete(hits)
	return len(hits)>0 ? hits[0].index : -1
}

compare :: proc(a:^pak.Archive,path:string) -> int {
	b,err:=pak.open(path)
	if err!=nil do return problem(err)
	defer pak.close(&b)
	result:=0
	for e,i in a.entries {
		if e.directory || !winner(a,i) do continue
		j:=find(&b,e.key)
		if j<0 { fmt.println("only left",e.name); result=1; continue }
		x,ex:=pak.read(a,i)
		if ex!=nil do return problem(ex)
		defer delete(x)
		y,ey:=pak.read(&b,j)
		if ey!=nil do return problem(ey)
		defer delete(y)
		if string(x)!=string(y) { fmt.println("different",e.name); result=1 }
	}
	for e,i in b.entries {
		if !e.directory && winner(&b,i) && e.key not_in a.index {
			fmt.println("only right",e.name)
			result=1
		}
	}
	return result
}

gather :: proc(list:^[dynamic]pak.Input,root,prefix:string) -> bool {
	children,err:=os.read_all_directory_by_path(root,context.allocator)
	if err!=nil do return false
	defer os.file_info_slice_delete(children,context.allocator)
	for child in children {
		if strings.contains(child.name,"\\") do return false
		path:=fmt.aprintf("%s/%s",root,child.name)
		name:=fmt.aprintf("%s%s",prefix,child.name)
		if child.type==.Regular {
			append(list,pak.Input{name=name,path=path})
		} else {
			defer delete(path)
			defer delete(name)
			if child.type!=.Directory || len(name)>=255 do return false
			sub:=fmt.aprintf("%s/",name)
			defer delete(sub)
			if !gather(list,path,sub) do return false
		}
	}
	return true
}

pack :: proc(path,dir:string) -> int {
	format:pak.Format
	switch {
	case strings.equal_fold(os.ext(path),".pak"): format=.PAK
	case strings.equal_fold(os.ext(path),".pk3"): format=.PK3
	case: return 2
	}
	list:[dynamic]pak.Input
	defer {
		for item in list { delete(item.name); delete(item.path) }
		delete(list)
	}
	info,io:=os.lstat(dir,context.allocator)
	if io!=nil { fmt.eprintln("cannot open input folder"); return 1 }
	defer os.file_info_delete(info,context.allocator)
	if info.type!=.Directory || !gather(&list,dir,"") { fmt.eprintln("cannot scan directory or unsupported file type"); return 1 }
	return problem(pak.write(path,format,list[:]))
}

run :: proc(argv:[]string) -> int {
	code:=command(argv)
	if code==2 do fmt.eprintln(help)
	return code
}

@(private)
command :: proc(argv:[]string) -> int {
	args:=argv
	if len(args)==0 { fmt.println(help); return 0 }
	prefix_json:=args[0]=="--json"
	if prefix_json {
		if len(args)<2 || (args[1]!="list" && args[1]!="check") do return 2
		args=args[1:]
	}
	verb:=args[0]
	if verb=="needs" || verb=="hidden" do return needs_command(args)
	if verb=="help" || verb=="--help" { fmt.println(help); return 0 }
	destination:=""
	if len(args)>=3 && args[len(args)-2]=="--as" {
		switch verb {
		case "add","remove","rename","replace":
		case: return 2
		}
		destination=args[len(args)-1]
		if destination=="" do return 2
		args=args[:len(args)-2]
	}
	machine,force:=prefix_json,false
	pos:[3]string
	n:=0
	for arg in args[1:] {
		if arg=="--json" && (verb=="list" || verb=="check") && !machine { machine=true; continue }
		if arg=="--force" && verb=="extract" && !force { force=true; continue }
		if n>=len(pos) || arg=="" || strings.has_prefix(arg,"--") do return 2
		pos[n]=arg
		n+=1
	}
	path,name,value:=pos[0],pos[1],pos[2]
	switch verb {
	case "pack": if n!=2 do return 2
		return pack(path,name)
	case "list","check": if n!=1 do return 2
	case "extract": if n!=2 && n!=3 do return 2
	case "remove","compare": if n!=2 do return 2
	case "add","replace","rename": if n!=3 do return 2
	case: return 2
	}
	a,err:=pak.open(path,mode=verb=="check" ? .Inspect : .Strict)
	if f,bad:=err.(pak.Failure); bad {
		if machine do return send({error=f.reason,member=string(f.member[:f.length])})
		return problem(err)
	}
	defer pak.close(&a)
	switch verb {
	case "list","check": return inspect(&a,verb=="check",machine)
	case "extract": return extract(&a,name,value,force)
	case "compare": return compare(&a,name)
	}
	edit:=pak.begin(&a)
	defer pak.discard(&edit)
	i:=find(&a,name)
	switch verb {
	case "add": pak.add(&edit,{name=name,path=value})
	case "replace": err=pak.replace(&edit,i,{path=value})
	case "remove": err=pak.remove(&edit,i)
	case "rename": err=pak.rename(&edit,i,value)
	}
	if err!=nil do return problem(err)
	if a.prefix>0 {
		fmt.eprintln("Updates from the makers may refuse a changed game.")
		return problem(pak.save_game(&edit,destination))
	}
	if destination!="" { fmt.eprintln("--as needs a finished game"); return 2 }
	return problem(pak.save(&edit))
}
