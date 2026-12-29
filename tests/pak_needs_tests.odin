// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:fmt"
import "core:os"
import "core:slice"
import "core:strings"
import "core:testing"
import pak "src:lib/archive"
import "src:lib/bsp/q3bsp"
import "src:lib/models/md3"
import "src:lib/needs"

// ---- made-up files

Named :: struct { name:string, flags:i32 }

@(private="file")
put_name :: proc(field:[]byte,s:string) { copy(field[:len(field)-1],s) }

// The smallest map the reader takes, with one surface for each shader.
make_map :: proc(shaders:[]Named,entities:string,fog:="") -> []byte {
	context.allocator=context.temp_allocator
	lumps:[17][dynamic]byte
	add :: proc(l:^[dynamic]byte,v:$T) { v:=v; append(l,..(cast([^]byte)&v)[:size_of(T)]) }
	append(&lumps[0],entities)
	append(&lumps[0],0)
	for s,i in shaders {
		d:q3bsp.Shader
		put_name(d.name[:],s.name)
		d.flags=s.flags
		add(&lumps[1],d)
		add(&lumps[13],q3bsp.Surface{shader=i32(i),fog= -1,kind=1,vertices=3,indices=3,lightmap= -3})
	}
	add(&lumps[2],q3bsp.Disk_Plane{normal={0,0,1}})
	add(&lumps[3],q3bsp.Node{children={-1,-1}})
	add(&lumps[4],q3bsp.Leaf{cluster= -1,area= -1})
	add(&lumps[7],q3bsp.Model{surfaces=i32(len(shaders)),brushes=1})
	add(&lumps[8],q3bsp.Disk_Brush{count=6})
	for _ in 0..<6 do add(&lumps[9],q3bsp.Side{})
	for _ in 0..<3 do add(&lumps[10],q3bsp.Vertex{normal={0,0,1}})
	for i in i32(0)..<3 do add(&lumps[11],i)
	if fog!="" {
		f:q3bsp.Fog
		put_name(f.name[:],fog)
		add(&lumps[12],f)
	}
	h:=q3bsp.Header{version=46}
	copy(h.magic[:],"IBSP")
	out:=make([dynamic]byte,size_of(h))
	for l,i in lumps {
		for len(out)%4!=0 do append(&out,0)
		h.lumps[i]={i32(len(out)),i32(len(l))}
		append(&out,..l[:])
	}
	copy(out[:],(cast([^]byte)&h)[:size_of(h)])
	return out[:]
}

@(private="file")
make_model :: proc(t:^testing.T,shaders:..string) -> []byte {
	context.allocator=context.temp_allocator
	list:=make([]md3.Shader,len(shaders))
	for s,i in shaders do put_name(list[i].name[:],s)
	m:md3.Model
	m.frames=make([]md3.Frame,1)
	m.surfaces=make([]md3.Surface,1)
	m.surfaces[0]={name="body",shaders=list,indices={0,1,2},uv=make([]md3.UV,3),points=make([]md3.Point,3)}
	data,err:=md3.write(&m)
	testing.expect_value(t,err,"")
	return data
}

file :: proc(name:string,data:string="x") -> pak.Input { return {name=name,data=transmute([]byte)data} }

@(private="file")
Packs :: struct { dir:string, list:[4]pak.Archive, ptr:[dynamic]^pak.Archive, files:needs.Files }

// Each list of files becomes a package, from low to high priority.
@(private="file")
packs :: proc(t:^testing.T,p:^Packs,format:pak.Format,lists:..[]pak.Input,loc:=#caller_location) {
	p.dir=scratch(t)
	for l,i in lists {
		path:=fmt.tprintf("%s/p%d.%s",p.dir,i,format==.PAK ? "pak" : "pk3")
		testing.expect(t,pak.write(path,format,l)==nil,loc=loc)
		err:pak.Error
		p.list[i],err=pak.open(path,mode=.Inspect)
		testing.expect(t,err==nil,loc=loc)
		append(&p.ptr,&p.list[i])
	}
	needs.open(&p.files,p.ptr[:])
}

@(private="file")
close_packs :: proc(t:^testing.T,p:^Packs) {
	needs.close(&p.files)
	for a in p.ptr do pak.close(a)
	delete(p.ptr)
	cleanup(t,p.dir)
}

@(private="file")
find_one :: proc(t:^testing.T,r:^needs.Result,name:string,loc:=#caller_location) -> int {
	for f,i in r.files do if f.name==name do return i
	testing.expectf(t,false,"%s is not in the result",name,loc=loc)
	return 0
}

@(private="file")
state :: proc(t:^testing.T,r:^needs.Result,name:string,want:needs.State,path:="",loc:=#caller_location) {
	f:=r.files[find_one(t,r,name,loc)]
	testing.expectf(t,f.state==want,"%s is %v",name,f.state,loc=loc)
	if path!="" do testing.expect_value(t,f.path,path,loc=loc)
}

@(private="file")
count :: proc(r:^needs.Result,want:needs.State) -> (n:int) {
	for f in r.files do if f.state==want do n+=1
	return
}

SCRIPT :: `// a comment with { a brace
textures/t/fan
{
	{
		animMap 5 textures/t/fan1.tga textures/t/fan2.tga
	}
	{
		map $lightmap
	}
	{
		clampmap textures/t/rim.tga
	}
	{
		videomap intro.roq
	}
}
textures/t/dusk
{
	skyparms env/dusk 512 -
}
textures/t/cloudy
{
	skyparms full 512 -
	{
		map textures/t/cloud.jpg
	}
}
textures/t/mist
{
	surfaceparm fog
	fogparms ( 1 1 1 ) 300
}
`

@(private="file")
SIDES := [6]string{"rt","lf","bk","ft","up","dn"}

// Everything there: a map with a sky, fog, animation, video, sounds, a model, a skin of a player.
@(private="file")
whole_game :: proc(t:^testing.T) -> [dynamic]pak.Input {
	list:=make([dynamic]pak.Input,context.temp_allocator)
	level:=make_map({{"textures/t/stone",0},{"textures/T\\Fan",0},{"textures/t/dusk",0x84},{"textures/t/cloudy",4},{"textures/common/caulk",0x80},{"noshader",0},{"$whiteimage",0}},`
{ "classname" "worldspawn" "music" "music/begin.wav music/loop" }
{ "noise" "sound/wind" "classname" "target_speaker" }
{ "classname" "target_speaker" "noise" "*falling1.wav" }
{ "classname" "func_door" "model" "*1" "model2" "models/m/door.md3" }
{ "classname" "misc_model" "model" "models/m/built_in.md3" }
{ "classname" "target_relay" "targetShaderName" "textures/t/stone" "targetShaderNewName" "textures/t/stone2" }`,"textures/t/mist")
	append(&list,file("maps/Tower.bsp",string(level)),file("maps/tower.aas"),file("levelshots/tower.jpg"))
	append(&list,file("scripts/arenas.txt",`{ map "other" } { map "TOWER" bots "x" }`),file("scripts/t.shader",SCRIPT))
	append(&list,file("textures/t/stone.jpg"),file("textures/t/stone2.png"),file("textures/t/fan1.jpg"),file("textures/t/fan2.tga"))
	append(&list,file("textures/t/rim.tga"),file("textures/t/cloud.tga"),file("video/intro.roq"))
	for side in SIDES do append(&list,file(fmt.tprintf("env/dusk_%s.jpg",side)))
	append(&list,file("music/begin.wav"),file("music/loop.ogg"),file("sound/wind.wav"))
	append(&list,file("models/m/door.md3",string(make_model(t,"models/m/door.tga"))),file("models/m/door_1.md3",string(make_model(t,"models/m/door"))))
	append(&list,file("models/m/door_flash.md3",string(make_model(t,"*white"))),file("models/m/door.tga"))
	return list
}

@(private="file")
player_files :: proc(t:^testing.T,list:^[dynamic]pak.Input) {
	for part in ([3]string{"lower","upper","head"}) {
		append(list,file(fmt.tprintf("models/players/bo/%s.md3",part),string(make_model(t,"models/players/old/name.tga"))))
		append(list,file(fmt.tprintf("models/players/bo/%s_default.skin",part),"tag_torso,\nbody, \"models/players/bo/bo.tga\" // x\n"))
	}
	append(list,file("models/players/bo/bo.tga"),file("models/players/bo/icon_default.tga"),file("models/players/bo/animation.cfg"))
}

// ---- tests

@(test)
needs_follows_a_map :: proc(t:^testing.T) {
	list:=whole_game(t)
	p:Packs
	packs(t,&p,.PK3,list[:])
	defer close_packs(t,&p)
	r,bad:=needs.find(&p.files,{"maps/tower.bsp"})
	defer needs.destroy(&r)
	testing.expect_value(t,bad,-1)
	for f in r.files do testing.expectf(t,f.state!=.Missing && f.state!=.Damaged,"%s %v",f.name,f.state)
	state(t,&r,"textures/t/stone",.Found,"textures/t/stone.jpg")
	state(t,&r,"textures/t/fan1.tga",.Found,"textures/t/fan1.jpg")
	state(t,&r,"textures/t/cloud.jpg",.Found,"textures/t/cloud.tga")
	state(t,&r,"textures/t/stone2",.Found,"textures/t/stone2.png")
	state(t,&r,"env/dusk_up.tga",.Found,"env/dusk_up.jpg")
	state(t,&r,"video/intro.roq",.Found)
	state(t,&r,"music/loop",.Found,"music/loop.ogg")
	state(t,&r,"sound/wind.wav",.Found)
	state(t,&r,"models/m/door_1.md3",.Found)
	state(t,&r,"models/m/door_flash.md3",.Found)
	state(t,&r,"textures/t/mist",.Found,"scripts/t.shader")
	state(t,&r,"scripts/arenas.txt",.Found)
	state(t,&r,"maps/tower.aas",.Found)
	// The engine is content with the clouds of a sky without its box.
	state(t,&r,"full_rt.tga",.Absent)
	testing.expect_value(t,count(&r,.Absent),6)
	for f in r.files {
		for never in ([]string{"noshader","caulk","built_in","whiteimage","lightmap","white","falling","*"}) {
			testing.expectf(t,!strings.contains(f.name,never),"%s is no file",f.name)
		}
	}
	// All files but the player's are used here, so the list is what a package has to hold.
	for in_pack in list {
		used:=false
		for f in r.files do if strings.equal_fold(f.path,in_pack.name) do used=true
		testing.expectf(t,used,"%s is not listed",in_pack.name)
	}
}

@(test)
needs_names_all_users_of_a_missing_texture :: proc(t:^testing.T) {
	list:=whole_game(t)
	for f,i in list do if f.name=="textures/t/rim.tga" { ordered_remove(&list,i); break }
	p:Packs
	packs(t,&p,.PK3,list[:])
	defer close_packs(t,&p)
	for whole in ([2][]int{{},{0}}) {
		r,bad:=needs.find(&p.files,len(whole)>0 ? nil : {"MAPS\\tower.bsp"},whole)
		defer needs.destroy(&r)
		testing.expect_value(t,bad,-1)
		testing.expect_value(t,count(&r,.Missing),1)
		rim:=find_one(t,&r,"textures/t/rim.tga")
		testing.expect_value(t,r.files[rim].state,needs.State.Missing)
		users:=needs.users(&r,{rim})
		defer delete(users)
		testing.expect(t,len(users)==2 && r.files[users[0]].name=="textures/t/fan" && r.files[users[1]].name=="maps/tower.bsp")
		way:=needs.why(&r,rim)
		defer delete(way)
		testing.expect(t,len(way)==2 && r.links[way[0]].how==.Surface && r.links[way[1]].how==.Stage)
		testing.expect(t,len(way)==2 && r.files[r.links[way[0]].from].start && r.links[way[1]].to==rim)
	}
}

@(test)
needs_knows_players_and_unused_shaders :: proc(t:^testing.T) {
	list:=make([dynamic]pak.Input,context.temp_allocator)
	player_files(t,&list)
	append(&list,file("scripts/a.shader","never/used\n{\n{\nmap never/shipped.tga\n}\n}\nnever/used2\n{\nsurfaceparm trans\n}\n"))
	p:Packs
	packs(t,&p,.PK3,list[:])
	defer close_packs(t,&p)
	r,_:=needs.find(&p.files,nil,{0})
	defer needs.destroy(&r)
	testing.expect_value(t,count(&r,.Missing),0)
	state(t,&r,"models/players/bo",.Found)
	state(t,&r,"models/players/bo/upper_default.skin",.Found)
	state(t,&r,"models/players/bo/icon_default",.Found)
	// A skin replaces the shaders in a player's model, and nothing uses never/used.
	state(t,&r,"models/players/old/name.tga",.Absent)
	state(t,&r,"never/shipped.tga",.Absent)
	for n in r.problems do testing.expect(t,n.note)
	one,_:=needs.find(&p.files,{"never/used"})
	defer needs.destroy(&one)
	state(t,&one,"never/shipped.tga",.Missing)
	who,_:=needs.find(&p.files,{"models/players/bo/"})
	defer needs.destroy(&who)
	testing.expect_value(t,count(&who,.Found),1+3+1+3+1+1)
	none,bad:=needs.find(&p.files,{"never/used","maps/none.bsp"})
	testing.expect(t,bad==1 && len(none.files)==0)
}

@(test)
needs_knows_what_hides_what :: proc(t:^testing.T) {
	low:=[]pak.Input{
		file("scripts/zz.shader","a/b\n{\n{\nmap a/low.tga\n}\n}\nA/B\n{\n{\nmap a/later.tga\n}\n}\n"),
		file("scripts/same.shader","c/d\n{\n{\nmap a/low.tga\n}\n}\n"),
		file("a/low.tga"),file("a/high.tga"),file("a/pic.tga","old"),file("a/equal.wav","same"),
	}
	high:=[]pak.Input{
		file("scripts/aa.shader","a/b\n{\n{\nmap a/high.tga\n}\n}\n"),
		file("scripts/same.shader","c/d\n{\n{\nmap a/high.tga\n}\n}\n"),
		file("a/pic.jpg"),file("A/Low.tga","new"),file("a/equal.wav","same"),
	}
	for format in pak.Format {
		p:Packs
		packs(t,&p,format,low,high)
		defer close_packs(t,&p)
		list:=needs.hidden(&p.files)
		defer needs.delete_hidden(list)
		testing.expect_value(t,len(list),4)
		names:=[4]string{"a/b","a/equal.wav","a/low.tga","scripts/same.shader"}
		for h,i in list {
			testing.expect_value(t,h.name,names[i])
			// Of files the higher package wins, of shaders in different scripts the lower one.
			testing.expect_value(t,h.winner.archive,i==0 ? 0 : 1)
			testing.expect_value(t,h.same,i==1)
			testing.expect_value(t,len(h.losers),i==0 ? 2 : 1)
		}
		testing.expect(t,list[0].losers[0].archive==0 && list[0].losers[1].archive==1)
		r,_:=needs.find(&p.files,{"a/b","c/d"})
		defer needs.destroy(&r)
		b,d:=find_one(t,&r,"a/b"),find_one(t,&r,"c/d")
		for l in r.links do if l.how==.Stage {
			testing.expect_value(t,r.files[l.to].name,l.from==b ? "a/low.tga" : "a/high.tga")
			testing.expect(t,l.from==b || l.from==d)
		}
	}
}

@(test)
needs_tells_of_a_picture_that_is_never_used :: proc(t:^testing.T) {
	level:=make_map({{"a/pic",0}},"")
	p:Packs
	packs(t,&p,.PK3,{file("a/pic.tga"),file("maps/x.bsp",string(level))},{file("a/pic.jpg")})
	defer close_packs(t,&p)
	r,_:=needs.find(&p.files,{"maps/x.bsp"})
	defer needs.destroy(&r)
	state(t,&r,"a/pic",.Found,"a/pic.tga")
	testing.expect_value(t,len(r.problems),1)
	if len(r.problems)==1 {
		testing.expect(t,r.problems[0].note && r.problems[0].path=="a/pic.jpg" && r.problems[0].at.archive==1)
	}
	// Without its extras a map is still complete.
	state(t,&r,"maps/x.aas",.Absent)
	state(t,&r,"levelshots/x",.Absent)
	state(t,&r,"scripts/x.arena",.Absent)
	testing.expect_value(t,count(&r,.Missing),0)
}

@(test)
needs_goes_on_after_damage :: proc(t:^testing.T) {
	list:=whole_game(t)
	player_files(t,&list)
	append(&list,file("maps/bad.bsp","IBSP"),file("models/bad.md3","IDP3"),file("scripts/bad.shader","good/one\n{\n}\nbad/one\n{\n{\n"))
	// Names that lead back to themselves.
	append(&list,file("scripts/ring.shader","ring/a\n{\n{\nmap ring/a\n}\n}\n"),file("models/r_flash_flash.md3",string(make_model(t,"ring/a"))),file("models/r_flash.md3",string(make_model(t,"ring/a"))))
	p:Packs
	packs(t,&p,.PK3,list[:])
	defer close_packs(t,&p)
	r,_:=needs.find(&p.files,nil,{0})
	defer needs.destroy(&r)
	state(t,&r,"maps/bad.bsp",.Damaged)
	state(t,&r,"models/bad.md3",.Damaged)
	state(t,&r,"textures/t/rim.tga",.Found)
	hurt:=0
	for n in r.problems do if !n.note {
		hurt+=1
		testing.expect(t,n.path=="maps/bad.bsp" || n.path=="models/bad.md3" || n.path=="scripts/bad.shader")
	}
	testing.expect_value(t,hurt,3)
}

// Any byte of any file can be wrong. Nothing may crash, hang or leak, and what is asked for stays listed.
@(test)
needs_survives_any_bytes :: proc(t:^testing.T) {
	list:=whole_game(t)
	player_files(t,&list)
	seed:u64=12345
	next :: proc(s:^u64) -> int { s^=s^*6364136223846793005+1442695040888963407; return int(s^>>33) }
	for round in 0..<150 {
		hurt:=slice.clone(list[:],context.temp_allocator)
		for &f in hurt do if len(f.data)>1 && next(&seed)%2==0 {
			bytes:=slice.clone(f.data,context.temp_allocator)
			if round%3==0 do bytes=bytes[:next(&seed)%len(bytes)]
			else do for _ in 0..<1+next(&seed)%6 do bytes[next(&seed)%len(bytes)]=byte(next(&seed))
			f.data=bytes
		}
		p:Packs
		packs(t,&p,.PK3,hurt)
		r,bad:=needs.find(&p.files,{"maps/tower.bsp"},{0})
		testing.expect(t,bad== -1 && len(r.files)>0 && r.files[0].name=="maps/tower.bsp")
		for f,i in r.files {
			way:=needs.why(&r,i)
			testing.expect(t,len(way)>0 || f.start)
			delete(way)
		}
		needs.destroy(&r)
		needs.delete_hidden(needs.hidden(&p.files))
		close_packs(t,&p)
	}
}

// A package whose stored bytes are damaged, not only the file in it.
@(test)
needs_reports_a_file_that_cannot_be_read :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	path:=fmt.tprintf("%s/x.pk3",dir)
	level:=make_map({{"a/pic",0}},"")
	testing.expect(t,pak.write(path,.PK3,{file("maps/x.bsp",string(level)),file("a/pic.tga")})==nil)
	bytes,err:=os.read_entire_file(path,context.temp_allocator)
	testing.expect(t,err==nil)
	for i in 60..<70 do bytes[i]~=0x55
	testing.expect(t,os.write_entire_file(path,bytes)==nil)
	a,open_err:=pak.open(path,mode=.Inspect)
	testing.expect(t,open_err==nil)
	defer pak.close(&a)
	files:needs.Files
	list:=[]^pak.Archive{&a}
	needs.open(&files,list)
	defer needs.close(&files)
	r,_:=needs.find(&files,nil,{0})
	defer needs.destroy(&r)
	state(t,&r,"maps/x.bsp",.Damaged)
}

// A name twice in one package: Quake takes the first in a PAK, Quake III the last in a PK3.
@(test)
needs_takes_the_right_one_of_two_in_a_pak :: proc(t:^testing.T) {
	dir:=scratch(t)
	defer cleanup(t,dir)
	b:[12+5+128]byte
	copy(b[:],"PACK")
	pak_put32(b[4:],17)
	pak_put32(b[8:],128)
	for i in 0..<2 {
		e:=b[17+64*i:]
		copy(e,"models/x.skin")
		pak_put32(e[56:],u32(12+2*i))
		pak_put32(e[60:],u32(2+i))   // 2 bytes, then 3
	}
	path:=fmt.tprintf("%s/x.pak",dir)
	testing.expect(t,os.write_entire_file(path,b[:])==nil)
	a,err:=pak.open(path)
	testing.expect(t,err==nil)
	defer pak.close(&a)
	files:needs.Files
	needs.open(&files,{&a})
	defer needs.close(&files)
	r,_:=needs.find(&files,{"models/x.skin"})
	defer needs.destroy(&r)
	testing.expect(t,len(r.files)==1 && r.files[0].size==2 && r.files[0].at.entry==0)
	list:=needs.hidden(&files)
	defer needs.delete_hidden(list)
	testing.expect(t,len(list)==1 && list[0].winner.entry==0 && len(list[0].losers)==1)
}
