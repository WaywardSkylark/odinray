// SPDX-License-Identifier: GPL-2.0-or-later
package pakcli

import "core:encoding/json"
import "core:fmt"
import "core:os"
import "core:path/filepath"
import "core:strings"
import pak "src:lib/archive"
import "src:lib/needs"

// The packages named on the command line, in the order they load.
Set :: struct {
	list:  [dynamic]^pak.Archive,
	from:  [dynamic]int,      // which argument each came from
	loose: [dynamic]string,   // folders with files outside packages
}

close_set :: proc(s:^Set) {
	for a in s.list { pak.close(a); free(a) }
	delete(s.list)
	delete(s.from)
	for l in s.loose do delete(l)
	delete(s.loose)
}

open_one :: proc(s:^Set,path:string,arg:int) -> bool {
	a,err:=pak.open(path,mode=.Inspect)
	if f,bad:=err.(pak.Failure); bad {
		fmt.eprintln(path,f.reason)
		return false
	}
	append(&s.list,new_clone(a))
	append(&s.from,arg)
	if a.directory_error!="" do fmt.eprintln(path,a.directory_error)
	return true
}

// A package, or a game folder with the PK3 files in Quake III's order.
open_arg :: proc(s:^Set,path:string,arg:int) -> bool {
	if !os.is_directory(path) do return open_one(s,path,arg)
	items,err:=os.read_all_directory_by_path(path,context.allocator)
	if err!=nil { fmt.eprintln(path,"cannot read folder"); return false }
	defer os.file_info_slice_delete(items,context.allocator)
	first,loose:=len(s.list),false
	for item in items {
		if item.type==.Directory do loose=true
		else if len(item.name)>4 && strings.equal_fold(item.name[len(item.name)-4:],".pk3") {
			open_one(s,item.fullpath,arg) or_return
		}
	}
	if len(s.list)==first { fmt.eprintln(path,"has no PK3 packages"); return false }
	pak.load_order(s.list[first:],.Quake_III)
	if loose do append(&s.loose,strings.clone(path))
	return true
}

package_name :: proc(s:^Set,at:needs.Place) -> string {
	return at.archive<0 ? "-" : filepath.base(s.list[at.archive].path)
}

entry_name :: proc(s:^Set,at:needs.Place) -> string { return s.list[at.archive].entries[at.entry].key }

lower_name :: proc(v:any) -> string { return strings.to_lower(fmt.tprint(v),context.temp_allocator) }

names_of :: proc(s:^Set) -> []string {
	out:=make([]string,len(s.list),context.temp_allocator)
	for a,i in s.list do out[i]=filepath.base(a.path)
	return out
}

plural :: proc(n:int,one,many:string) -> string { return fmt.tprintf("%d %s",n,n==1 ? one : many) }

print_loose :: proc(s:^Set) {
	for l in s.loose do fmt.printfln("Only packages are read. The folders in %s are not, and the engine takes files there first.",l)
}

emit :: proc(v:any) -> bool {
	b,err:=json.marshal(v)
	defer delete(b)
	if err!=nil { fmt.eprintln("cannot encode report"); return false }
	fmt.println(string(b))
	return true
}

needs_command :: proc(args:[]string) -> int {
	verb:=args[0]
	from:=""
	machine:=false
	paths:[dynamic]string
	defer delete(paths)
	for i:=1; i<len(args); i+=1 {
		switch {
		case args[i]=="--json" && !machine: machine=true
		case args[i]=="--from" && verb=="needs" && from=="" && i+1<len(args) && args[i+1]!="":
			i+=1
			from=args[i]
		case args[i]=="" || strings.has_prefix(args[i],"--"): return 2
		case: append(&paths,args[i])
		}
	}
	if len(paths)==0 do return 2
	set:Set
	defer close_set(&set)
	for path,i in paths do if !open_arg(&set,path,i) do return 1
	files:needs.Files
	needs.open(&files,set.list[:])
	defer needs.close(&files)
	if verb=="hidden" do return show_hidden(&set,&files,machine)

	whole:[dynamic]int
	defer delete(whole)
	arg:= -1
	for path,i in paths do if from==path || (from!="" && from==filepath.base(path)) do arg=i
	if from=="" || arg>=0 {
		for a,i in set.from do if from=="" || a==arg do append(&whole,i)
	}
	starts:=[1]string{from}
	r,bad:=needs.find(&files,len(whole)>0 ? nil : starts[:],whole[:])
	if bad>=0 {
		fmt.eprintln(from,"is no file, shader, player folder or package here")
		return 1
	}
	defer needs.destroy(&r)
	ok:=true
	for f in r.files do if f.state==.Missing || f.state==.Damaged do ok=false
	for p in r.problems do if !p.note do ok=false
	if machine { if !send_needs(&set,&r,ok) do return 1 }
	else do print_needs(&set,&r)
	return ok ? 0 : 1
}

print_needs :: proc(s:^Set,r:^needs.Result) {
	count:[needs.State]int
	for f in r.files {
		count[f.state]+=1
		fmt.printf("%-10s %-46s ",lower_name(f.kind),f.path=="" || f.kind==.Shader || f.kind==.Player ? f.name : f.path)
		switch {
		case f.state==.Missing: fmt.print("- MISSING")
		case f.state==.Absent: fmt.print("- absent")
		case:
			fmt.print(package_name(s,f.at))
			if f.state==.Damaged do fmt.print(" DAMAGED")
			if f.kind==.Shader do fmt.printf(", %s",f.path)
			else if f.kind!=.Player && f.path!=f.name do fmt.printf(", asked for as %s",f.name)
		}
		fmt.println()
	}
	for f,i in r.files do if f.state==.Missing {
		fmt.printf("\nmissing %s %s",lower_name(f.kind),f.name)
		if f.kind==.Picture do fmt.print(" (no .tga, .jpg, .jpeg or .png)")
		if f.kind==.Sound do fmt.print(" (no .wav or .ogg)")
		fmt.println()
		users:=needs.users(r,{i})
		defer delete(users)
		for u in users {
			n:=r.files[u]
			fmt.printf("  %s %s",lower_name(n.kind),n.name)
			for l in r.links do if l.from==u && l.to==i {
				fmt.printf(", %s",lower_name(l.how))
				if l.detail!="" do fmt.printf(" %s",l.detail)
				if l.times>1 do fmt.printf(" x%d",l.times)
			}
			fmt.printfln("  (%s%s)",n.kind==.Shader ? fmt.tprintf("%s in ",n.path) : "",package_name(s,n.at))
		}
	}
	if len(r.problems)>0 do fmt.println()
	for p in r.problems do fmt.printfln("%s %s in %s: %s",p.note ? "note" : "damaged",p.path,package_name(s,p.at),p.text)
	fmt.println()
	print_loose(s)
	fmt.println(needs.GAME_CODE)
	fmt.printfln("%s, %d missing, %d absent, %d damaged",plural(len(r.files),"file or shader","files and shaders"),count[.Missing],count[.Absent],count[.Damaged])
}

send_needs :: proc(s:^Set,r:^needs.Result,ok:bool) -> bool {
	Row :: struct { kind,state:string, start:bool, name,path:string, pack:int `json:"package"`, size,why:int }
	Join :: struct { from,to:int, how:string, times:int, detail:string, optional:bool }
	Trouble :: struct { file:int, path:string, pack:int `json:"package"`, text:string, note:bool }
	report:struct {
		packages:[]string, ok:bool, files:[]Row, links:[]Join, problems:[]Trouble,
		loose:[]string, game_code:string,
	}
	report.packages,report.ok,report.loose,report.game_code=names_of(s),ok,s.loose[:],needs.GAME_CODE
	report.files=make([]Row,len(r.files),context.temp_allocator)
	for f,i in r.files do report.files[i]={lower_name(f.kind),lower_name(f.state),f.start,f.name,f.path,f.at.archive,f.size,f.why}
	report.links=make([]Join,len(r.links),context.temp_allocator)
	for l,i in r.links do report.links[i]={l.from,l.to,lower_name(l.how),l.times,l.detail,l.optional}
	report.problems=make([]Trouble,len(r.problems),context.temp_allocator)
	for p,i in r.problems do report.problems[i]={p.file,p.path,p.at.archive,p.text,p.note}
	return emit(report)
}

show_hidden :: proc(s:^Set,files:^needs.Files,machine:bool) -> int {
	list:=needs.hidden(files)
	defer needs.delete_hidden(list)
	Spot :: struct { pack:int `json:"package"`, path:string }
	Row :: struct { kind,name:string, winner:Spot, losers:[]Spot, same:bool }
	rows:=make([]Row,len(list),context.temp_allocator)
	same,lower_wins:=0,false
	for h,i in list {
		losers:=make([]Spot,len(h.losers),context.temp_allocator)
		for l,k in h.losers {
			losers[k]={l.archive,entry_name(s,l)}
			if h.kind==.Shader && h.winner.archive<l.archive do lower_wins=true
		}
		rows[i]={lower_name(h.kind),h.name,{h.winner.archive,entry_name(s,h.winner)},losers,h.same}
		if h.same do same+=1
	}
	if machine {
		return emit(struct { packages:[]string, hidden:[]Row, loose:[]string }{names_of(s),rows,s.loose[:]}) ? 0 : 1
	}
	for row,i in rows {
		fmt.printf("%-7s %-46s ",row.kind,row.name)
		if row.kind=="shader" do fmt.printf("%s in ",row.winner.path)
		fmt.printf("%s hides",package_name(s,list[i].winner))
		for l,k in row.losers {
			fmt.print(k>0 ? ", " : " ")
			if list[i].losers[k]==list[i].winner { fmt.print("a later one in it"); continue }
			if row.kind=="shader" do fmt.printf("%s in ",l.path)
			fmt.print(package_name(s,list[i].losers[k]))
		}
		fmt.println(row.same ? ", same contents" : "")
	}
	if len(rows)>0 do fmt.println()
	if lower_wins do fmt.println("Shaders go the other way round from files: in scripts with different names the LOWER package wins.")
	print_loose(s)
	fmt.printfln("%s, %d with the same contents",plural(len(rows),"name","names"),same)
	return 0
}
