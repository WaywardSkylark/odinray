// SPDX-License-Identifier: GPL-2.0-or-later
// Where bots can go in a level: navigation points (starts, pickups, jump pads, teleporters and path
// nodes between them) and the links a bot can take from one to another, for unr_export.odin and
// UT2004's writer to put in their maps. A player's cylinder is walked over the level's solids: first
// from the starts over a grid, to find the floor a bot can reach and come back from, then between
// every two points to link them. Units are the game's own; a place on the floor is its "feet".
package unreal

import "core:math"
import "core:slice"
import "src:games/quake"
import "src:levels"

// In UT99's units; UT2004's players and maps are a quarter bigger.
NAV_STEP     :: f64(25)    // the highest step walked up without a jump
NAV_JUMP     :: f64(50)    // the highest ledge jumped onto
NAV_DROP     :: f64(300)   // the longest fall a bot is sent down
NAV_FLAT     :: f64(0.7)   // a floor's least upward normal; steeper slides
NAV_REACH    :: f64(1000)  // links are shorter than this, as in the stock maps
NAV_SPACING  :: f64(350)   // how far a path node's own floor reaches
NAV_STRIDE   :: f64(16)
NAV_WIDEST   :: f64(130)   // more than any size below
NAV_LINKS    :: 16         // links a point keeps each way: the games' own arrays
NAV_PATCH    :: f64(192)   // a floor smaller than this square, with nothing on it, isn't worth a jump
NAV_MAX_CELLS  :: 1 << 17
NAV_MAX_POINTS :: 1200

// The sizes of player the stock maps' links are for, half the width and height, widest first; the
// last is a player of the game itself.
@(private = "file")
SIZES_UT99 := [5][2]f64{{70, 70}, {50, 70}, {37, 61}, {24, 52}, {18, 39}}
@(private = "file")
SIZES_UT2004 := [4][2]f64{{120, 120}, {72, 100}, {48, 80}, {26, 44}}

Nav_Kind :: enum {
	Path,       // a path node
	Start,
	Item,
	Pad,        // UT99: where a bot goes to run onto the jump pad; UT2004: the pad itself
	Landing,    // where the pad throws it
	Landed,     // UT99: the floor beyond, where it goes on
	Tele_In,
	Tele_Out,
}

Nav_Point :: struct {
	kind:  Nav_Kind,
	index: int,   // in the level's list of that kind; of the path nodes, its number
	at:    V3,    // the actor's place
	feet:  V3,
}

Nav_Link :: struct {
	from, to:                 int,
	distance, radius, height: int,    // the largest player it takes: half its width and height
	jump:                     bool,   // a jump up or a drop on the way
	special:                  bool,   // thrown by a pad or taken by a teleporter
}

Nav :: struct {
	points: [dynamic]Nav_Point,
	links:  [dynamic]Nav_Link,
}

// The heights at which a cylinder's feet would be inside a solid, over one place.
@(private = "file")
Span :: struct {
	lo, hi: f64,
	flat:   bool,   // its top can be stood on
}

// A pad or a teleporter: walking into it takes the bot to `to`.
@(private = "file")
Trigger :: struct {
	kind:   Nav_Kind,
	index:  int,
	feet:   V3,
	to:     V3,
	landed: bool,   // `to` is a floor to stand on
}

@(private = "file")
Cell :: struct {
	x, y:  int,
	feet:  V3,
	next:  [4]int,   // the cell a step each way leads to, -1 for none
	thrown: [4]bool, // through a pad or a teleporter
	leap:  [4]bool,  // by a jump or a drop
	other: int,      // the next cell over the same place, -1 for none
	good:  bool,     // a bot can come back from here
	small: bool,     // on a floor not worth a jump
	clear: int,      // steps to the nearest edge or wall
	owner: int,      // a point that walks straight here, -1 for none
}

@(private = "file")
Walker :: struct {
	brushes:  []Csg_Brush,
	near:     map[[2]int][dynamic]int,   // brushes by square of the plan
	spans:    [dynamic]Span,
	triggers: [dynamic]Trigger,
	reach:    f64,   // a trigger's half width
	sizes:    [][2]f64,
	r, half:  f64,   // half a player's width and height
	step, jump, drop: f64,   // NAV_STEP and the others in the game's units
	pads:     bool,  // a jump pad is a point of its own (UT2004)
	grid:     f64,
	bottom:   f64,   // the level's lowest place: the rock below it is no floor for bots
	cells:    [dynamic]Cell,
	at:       map[[2]int]int,
}

@(private = "file")
SQUARE :: f64(256)

@(private = "file")
WAYS := [4][2]int{{1, 0}, {0, 1}, {-1, 0}, {0, -1}}

@(private = "file")
square_of :: proc(x, y: f64) -> [2]int { return {int(math.floor(x / SQUARE)), int(math.floor(y / SQUARE))} }

@(private = "file")
flat_len :: proc(a: V3) -> f64 { return math.sqrt(a.x * a.x + a.y * a.y) }

@(private = "file")
length3 :: proc(a: V3) -> f64 { return math.sqrt(dot3(a, a)) }

// The spans over (x, y) for a cylinder of radius r and height tall: each solid grown by it.
@(private = "file")
look :: proc(w: ^Walker, x, y, r, tall: f64) {
	clear(&w.spans)
	list, ok := w.near[square_of(x, y)]
	if !ok do return
	brushes: for bi in list {
		b := &w.brushes[bi]
		if x <= b.lo.x - r || x >= b.hi.x + r || y <= b.lo.y - r || y >= b.hi.y + r do continue
		s := Span{b.lo.z - tall, b.hi.z, true}
		for pl in b.planes {
			n := pl.n
			room := pl.d + math.sqrt(n.x * n.x + n.y * n.y) * r - n.x * x - n.y * y
			switch {
			case n.z > 1e-4:
				if h := room / n.z; h < s.hi do s.hi, s.flat = h, n.z >= NAV_FLAT
			case n.z < -1e-4:
				s.lo = max(s.lo, room / n.z - tall)
			case room <= 1e-6:
				continue brushes
			}
		}
		if s.hi > s.lo + 1e-6 do append(&w.spans, s)
	}
}

// The floor a player whose feet are at z comes to stand on over the place looked at: up to `up`
// higher, or below.
@(private = "file")
stand :: proc(w: ^Walker, z, up: f64) -> (floor: f64, flat, ok: bool) {
	EPS :: f64(0.01)
	at := z
	climb: for {
		for s in w.spans do if at > s.lo + EPS && at < s.hi - EPS {
			at, flat = s.hi, s.flat
			if at > z + up do return
			continue climb
		}
		break
	}
	floor, ok = -math.INF_F64, false
	for s in w.spans do if s.hi <= at + EPS && (s.hi > floor + EPS || (s.hi > floor - EPS && s.flat)) {
		floor, flat, ok = max(s.hi, floor), s.flat, true
	}
	return
}

@(private = "file")
trigger_at :: proc(w: ^Walker, feet: V3) -> int {
	for t, i in w.triggers {
		if flat_len(feet - t.feet) < w.reach + w.r && abs(feet.z - t.feet.z) < 2 * w.half do return i
	}
	return -1
}

@(private = "file")
Walk :: struct {
	ok, jump: bool,
	feet:     V3,
	hit:      int,   // the pad or teleporter walked into, where the walk ends; -1 for none
}

// Walks a cylinder straight from `from` to the place over (x, y).
@(private = "file")
walk :: proc(w: ^Walker, from: V3, x, y: f64, size := [2]f64{}) -> Walk {
	r, tall := w.r, 2 * w.half
	if size.x > 0 do r, tall = size.x, 2 * size.y
	out := Walk{feet = from, hit = -1}
	look(w, from.x, from.y, r, tall)
	z, flat, ok := stand(w, from.z, w.step + r)
	if !ok || !flat || abs(z - from.z) > w.step + r do return out
	inside := trigger_at(w, from)
	d := V3{x - from.x, y - from.y, 0}
	n := max(1, int(math.ceil(flat_len(d) / NAV_STRIDE)))
	for i in 1 ..= n {
		p := from + d * (f64(i) / f64(n))
		look(w, p.x, p.y, r, tall)
		floor, level, found := stand(w, z, w.jump)
		if !found || !level || z - floor > w.drop || floor < w.bottom do return out
		if abs(floor - z) > w.step do out.jump = true
		z = floor
		out.feet = {p.x, p.y, z}
		if hit := trigger_at(w, out.feet); hit >= 0 && hit != inside {
			out.hit, out.ok = hit, true
			return out
		} else if hit < 0 {
			inside = -1
		}
	}
	out.ok = true
	return out
}

// The floor under a thing whose own middle or foot is at `at`, `low` above the floor when it stands.
@(private = "file")
settle :: proc(w: ^Walker, at: V3, low: f64, fall := f64(0)) -> (feet: V3, ok: bool) {
	fall := fall if fall > 0 else w.drop
	look(w, at.x, at.y, w.r, 2 * w.half)
	z, flat, found := stand(w, at.z - low, w.step + w.r)
	return {at.x, at.y, z}, found && flat && at.z - low - z <= fall && z >= w.bottom
}

// Whether a player can walk away from here, onto the grid's floor.
@(private = "file")
leads_on :: proc(w: ^Walker, feet: V3) -> bool {
	for way in WAYS do if walk(w, feet, feet.x + 2 * w.grid * f64(way.x), feet.y + 2 * w.grid * f64(way.y)).ok do return true
	return false
}

@(private = "file")
cell_at :: proc(w: ^Walker, x, y: int, feet: V3) -> int {
	first := w.at[{x, y}] or_else -1
	for i := first; i >= 0; i = w.cells[i].other do if abs(w.cells[i].feet.z - feet.z) < w.step do return i
	if len(w.cells) >= NAV_MAX_CELLS do return -1
	append(&w.cells, Cell{x = x, y = y, feet = feet, next = {-1, -1, -1, -1}, other = first, owner = -1})
	w.at[{x, y}] = len(w.cells) - 1
	return len(w.cells) - 1
}

// The grid's cell beside a place on the floor: one there is already, or (add) a new one.
@(private = "file")
cell_near :: proc(w: ^Walker, feet: V3, add: bool) -> int {
	x0, y0 := int(math.floor(feet.x / w.grid)), int(math.floor(feet.y / w.grid))
	for k in 0 ..< 4 {
		x, y := x0 + k & 1, y0 + k >> 1
		s := walk(w, feet, f64(x) * w.grid, f64(y) * w.grid)
		if !s.ok || s.jump || s.hit >= 0 do continue
		if add do return cell_at(w, x, y, s.feet)
		for i := w.at[{x, y}] or_else -1; i >= 0; i = w.cells[i].other do if abs(w.cells[i].feet.z - s.feet.z) < w.step && w.cells[i].good do return i
	}
	return -1
}

// A cell of the largest floor whose every part leads to every other (Kosaraju's two passes), -1 for none.
@(private = "file")
roam :: proc(w: ^Walker, back: [][dynamic]int) -> int {
	n := len(w.cells)
	seen := make([]bool, n, context.temp_allocator)
	done := make([dynamic]int, 0, n, context.temp_allocator)   // each cell after all it leads to
	stack := make([dynamic][2]int, 0, 256, context.temp_allocator)
	for root in 0 ..< n do if !seen[root] {
		seen[root] = true
		append(&stack, [2]int{root, 0})
		for len(stack) > 0 {
			top := &stack[len(stack) - 1]
			if top[1] == 4 {
				append(&done, pop(&stack)[0])
				continue
			}
			to := w.cells[top[0]].next[top[1]]
			top[1] += 1
			if to >= 0 && !seen[to] {
				seen[to] = true
				append(&stack, [2]int{to, 0})
			}
		}
	}
	best, most := -1, 0
	group := make([dynamic]int, 0, n, context.temp_allocator)
	#reverse for root in done do if seen[root] {
		clear(&group)
		append(&group, root)
		seen[root] = false
		for q := 0; q < len(group); q += 1 do for i in back[group[q]] do if seen[i] {
			seen[i] = false
			append(&group, i)
		}
		if len(group) > most do best, most = root, len(group)
	}
	return best
}

// The floor bots reach from the starts and come back from, to a start or to the largest floor they can
// roam (a start may be a perch there is no way back up to).
@(private = "file")
flood :: proc(w: ^Walker, starts: []V3) {
	for s in starts do cell_near(w, s, true)
	seeds := len(w.cells)
	for i := 0; i < len(w.cells); i += 1 {
		for way, k in WAYS {
			c := w.cells[i]
			x, y := c.x + way.x, c.y + way.y
			s := walk(w, c.feet, f64(x) * w.grid, f64(y) * w.grid)
			if !s.ok do continue
			if s.hit < 0 {
				w.cells[i].next[k] = cell_at(w, x, y, s.feet)
				w.cells[i].leap[k] = s.jump
			} else if w.triggers[s.hit].landed {
				w.cells[i].next[k] = cell_near(w, w.triggers[s.hit].to, true)
				w.cells[i].thrown[k] = true
			}
		}
	}
	back := make([][dynamic]int, len(w.cells), context.temp_allocator)
	for &b in back do b = make([dynamic]int, 0, 4, context.temp_allocator)
	for c, i in w.cells do for n in c.next do if n >= 0 do append(&back[n], i)
	queue := make([dynamic]int, 0, len(w.cells), context.temp_allocator)
	for i in 0 ..< seeds {
		w.cells[i].good = true
		append(&queue, i)
	}
	if i := roam(w, back); i >= 0 && !w.cells[i].good {
		w.cells[i].good = true
		append(&queue, i)
	}
	for q := 0; q < len(queue); q += 1 do for i in back[queue[q]] do if !w.cells[i].good {
		w.cells[i].good = true
		append(&queue, i)
	}
	// how far each lies from an edge or a wall, for nodes in the middle of the floor
	clear(&queue)
	for &c, i in w.cells {
		c.clear = -1
		for n in c.next do if n < 0 do c.clear = 0
		if c.clear == 0 do append(&queue, i)
	}
	for q := 0; q < len(queue); q += 1 do for i in back[queue[q]] do if w.cells[i].clear < 0 {
		w.cells[i].clear = w.cells[queue[q]].clear + 1
		append(&queue, i)
	}
}

// Marks the floors walked over without a jump that are small and hold none of `held`'s cells: steps on a
// statue, the top of a crate.
@(private = "file")
mark_small :: proc(w: ^Walker, held: []int) {
	least := int(NAV_PATCH * NAV_PATCH / (w.grid * w.grid))
	seen := make([]bool, len(w.cells), context.temp_allocator)
	keep := make([]bool, len(w.cells), context.temp_allocator)
	for c in held do if c >= 0 do keep[c] = true
	patch := make([dynamic]int, 0, 256, context.temp_allocator)
	for root in 0 ..< len(w.cells) do if !seen[root] {
		clear(&patch)
		append(&patch, root)
		seen[root] = true
		kept := false
		for q := 0; q < len(patch); q += 1 {
			c := w.cells[patch[q]]
			kept |= keep[patch[q]]
			for n, k in c.next do if n >= 0 && !c.leap[k] && !c.thrown[k] && !seen[n] {
				seen[n] = true
				append(&patch, n)
			}
		}
		if len(patch) < least && !kept do for i in patch do w.cells[i].small = true
	}
}

// Gives a point the cells near it that no point has and it walks straight to.
@(private = "file")
cover :: proc(w: ^Walker, feet: V3, point: int, spacing: f64) {
	for i in 0 ..< len(w.cells) {
		c := w.cells[i]
		if !c.good || c.owner >= 0 || flat_len(c.feet - feet) > spacing do continue
		s := walk(w, feet, c.feet.x, c.feet.y)
		if s.ok && !s.jump && s.hit < 0 && abs(s.feet.z - c.feet.z) < w.step do w.cells[i].owner = point
	}
}

@(private = "file")
add_node :: proc(w: ^Walker, nav: ^Nav, cell, number: int, spacing: f64) {
	feet := w.cells[cell].feet
	append(&nav.points, Nav_Point{.Path, number, feet + {0, 0, w.half + 11}, feet})   // the stock maps' nodes lie so high
	w.cells[cell].owner = len(nav.points) - 1
	cover(w, feet, len(nav.points) - 1, spacing)
}

// Links every two points of which one is `first` or later, where a player can walk from one to the other.
@(private = "file")
link_points :: proc(w: ^Walker, nav: ^Nav, first: int, open_landing: []bool) {
	thrown :: proc(w: ^Walker, k: Nav_Kind) -> bool { return k == .Tele_In || (k == .Pad && w.pads) }   // no walking on from it
	for a, i in nav.points {
		if thrown(w, a.kind) || (a.kind == .Landing && !open_landing[a.index]) do continue
		for b, j in nav.points {
			if i == j || max(i, j) < first || (b.kind == .Landing && !open_landing[b.index]) do continue
			far := length3(b.at - a.at)
			if far < 1 || far >= NAV_REACH do continue
			s := walk(w, a.feet, b.feet.x, b.feet.y)
			if !s.ok do continue
			if s.hit >= 0 {
				t := w.triggers[s.hit]
				if !thrown(w, b.kind) || t.kind != b.kind || t.index != b.index do continue
			} else if abs(s.feet.z - b.feet.z) > w.step {
				continue
			}
			l := Nav_Link{from = i, to = j, distance = int(far), radius = int(w.r), height = int(w.half), jump = s.jump}
			for size in w.sizes[:len(w.sizes) - 1] {
				big := walk(w, a.feet, b.feet.x, b.feet.y, size)
				if big.ok && big.jump == s.jump && big.hit == s.hit {
					l.radius, l.height = int(size.x), int(size.y)
					break
				}
			}
			append(&nav.links, l)
		}
	}
}

// Whether each point can be reached from each other one over the links.
@(private = "file")
reachable :: proc(nav: ^Nav) -> [][]bool {
	n := len(nav.points)
	out := make([][dynamic]int, n, context.temp_allocator)
	for &o in out do o = make([dynamic]int, 0, 8, context.temp_allocator)
	for l in nav.links do append(&out[l.from], l.to)
	seen := make([][]bool, n, context.temp_allocator)
	queue := make([dynamic]int, 0, n, context.temp_allocator)
	for i in 0 ..< n {
		seen[i] = make([]bool, n, context.temp_allocator)
		clear(&queue)
		append(&queue, i)
		seen[i][i] = true
		for q := 0; q < len(queue); q += 1 do for j in out[queue[q]] do if !seen[i][j] {
			seen[i][j] = true
			append(&queue, j)
		}
	}
	return seen
}

// Whether bots reach every point from a start, and come back from it to where most points come back to.
@(private = "file")
whole :: proc(nav: ^Nav) -> bool {
	reach := reachable(nav)
	hub, most := -1, 0
	for i in 0 ..< len(nav.points) {
		n := 0
		for row in reach do if row[i] do n += 1
		if n > most do hub, most = i, n
	}
	for p, i in nav.points do if p.kind != .Start {
		if !reach[i][hub] do return false
		from_start := false
		for q, k in nav.points do if q.kind == .Start && reach[k][i] do from_start = true
		if !from_start do return false
	}
	return true
}

// Where a bot can step from one point's floor to another's and no links lead there, puts a node on both sides.
@(private = "file")
join_points :: proc(w: ^Walker, nav: ^Nav, linked, nodes: ^int, open_landing: []bool) {
	for _ in 0 ..< 8 {
		first := len(nav.points)
		reach := reachable(nav)
		joined := make(map[[2]int]bool, 16, context.temp_allocator)
		for i in 0 ..< len(w.cells) {
			c := w.cells[i]
			if !c.good || c.owner < 0 || c.owner >= first do continue
			for n, k in c.next {
				if n < 0 || c.thrown[k] || !w.cells[n].good do continue
				o := w.cells[n].owner
				if o < 0 || o >= first || reach[c.owner][o] || joined[{c.owner, o}] || len(nav.points) + 2 > NAV_MAX_POINTS do continue
				joined[{c.owner, o}] = true
				for cell in ([2]int{i, n}) {
					p := w.cells[cell].owner
					if p >= 0 && length3(nav.points[p].feet - w.cells[cell].feet) < 1 do continue
					add_node(w, nav, cell, nodes^, 0)
					nodes^ += 1
				}
			}
		}
		if len(nav.points) == first do return
		link_points(w, nav, first, open_landing)
		linked^ = len(nav.points)
	}
}

// Leaves out a link when two shorter ones go nearly as straight, then keeps the shortest NAV_LINKS each way.
@(private = "file")
thin_links :: proc(nav: ^Nav) {
	slice.sort_by(nav.links[:], proc(a, b: Nav_Link) -> bool {
		if a.special != b.special do return a.special
		if a.distance != b.distance do return a.distance < b.distance
		return a.from < b.from || (a.from == b.from && a.to < b.to)
	})
	n := len(nav.points)
	length := make(map[[2]int]int, len(nav.links), context.temp_allocator)
	out := make([][dynamic]int, n, context.temp_allocator)
	for &o in out do o = make([dynamic]int, 0, 16, context.temp_allocator)
	come := make([]int, n, context.temp_allocator)
	kept := 0
	links: for l in nav.links {
		if len(out[l.from]) >= NAV_LINKS || come[l.to] >= NAV_LINKS do continue
		if !l.special do for via in out[l.from] {
			first := length[{l.from, via}]
			if second, ok := length[{via, l.to}]; ok && first < l.distance && second < l.distance && f64(first + second) <= 1.1 * f64(l.distance) do continue links
		}
		if !l.special do length[{l.from, l.to}] = l.distance
		append(&out[l.from], l.to)
		come[l.to] += 1
		nav.links[kept] = l
		kept += 1
	}
	resize(&nav.links, kept)
}

// The points and links of a level for its bots (temp allocator). solids: what csg_faces is given, the
// rock around the room included. None without a start.
nav_build :: proc(lvl: ^levels.Level, solids: []Csg_Brush, game: quake.Item_Game) -> Nav {
	context.allocator = context.temp_allocator
	nav := Nav{make([dynamic]Nav_Point), make([dynamic]Nav_Link)}
	if len(solids) == 0 || len(lvl.spawns) == 0 do return nav
	w := Walker{brushes = solids, half = f64(player_half_height(game)), reach = f64(unreal_scale(game)), grid = 32}
	w.pads = game == .UT2004
	w.sizes = SIZES_UT2004[:] if game == .UT2004 else SIZES_UT99[:]
	w.r = w.sizes[len(w.sizes) - 1].x
	size := f64(unreal_scale(game) / UT99_SCALE)
	w.step, w.jump, w.drop = NAV_STEP * size, NAV_JUMP * size, NAV_DROP * size
	lo, hi := solids[0].lo, solids[0].hi
	for b, i in solids {
		for k in 0 ..< 3 do lo[k], hi[k] = min(lo[k], b.lo[k]), max(hi[k], b.hi[k])
		s0, s1 := square_of(b.lo.x - NAV_WIDEST, b.lo.y - NAV_WIDEST), square_of(b.hi.x + NAV_WIDEST, b.hi.y + NAV_WIDEST)
		for y in s0.y ..= s1.y do for x in s0.x ..= s1.x {
			if ({x, y} not_in w.near) do w.near[{x, y}] = make([dynamic]int)
			append(&w.near[{x, y}], i)
		}
	}
	w.bottom = lo.z
	if lvl.have_bounds do w.bottom = f64(to_unreal(lvl.lo, game).z) - 1
	w.grid = max(w.grid, max(hi.x - lo.x, hi.y - lo.y) / 256)
	spacing := max(NAV_SPACING, min(2 * NAV_SPACING, w.grid * 8))

	for j, i in lvl.jumps {
		t := Trigger{kind = .Pad, index = i, feet = to_v3(to_unreal(j.position, game))}
		t.to, t.landed = settle(&w, to_v3(to_unreal(j.landing, game)), w.half)
		append(&w.triggers, t)
	}
	for p, i in lvl.teleports {
		t := Trigger{kind = .Tele_In, index = i, feet = to_v3(to_unreal(p.position, game))}
		t.to, t.landed = settle(&w, to_v3(to_unreal(p.destination, game) + start_lift(game)), w.half)
		append(&w.triggers, t)
	}
	starts := make([dynamic]V3)
	for s, i in lvl.spawns {
		at := to_v3(to_unreal(s.position, game) + start_lift(game))
		feet, ok := settle(&w, at, w.half, math.INF_F64)   // a start in the air falls however far
		if !ok || !leads_on(&w, feet) {   // too steep to stand on, or a peak: the lowest floor round it, where a slide ends
			low := V3{0, 0, math.INF_F64}
			for ring in 1 ..= 16 do for k in 0 ..< 8 {
				a := f64(k) * math.TAU / 8
				to, stands := settle(&w, at + V3{math.cos(a), math.sin(a), 0} * f64(ring) * 48, w.half, math.INF_F64)
				if stands && to.z < low.z - w.step && leads_on(&w, to) do low = to
			}
			if low.z < math.INF_F64 do append(&starts, low)
		}
		if ok do append(&starts, feet)
		else do feet = at - {0, 0, w.half}
		append(&nav.points, Nav_Point{.Start, i, at, feet})
	}
	flood(&w, starts[:])
	held := make([dynamic]int)   // cells with something to go there for
	for f in starts do append(&held, cell_near(&w, f, false))

	for it, i in lvl.items {
		if item_class(game, it.kind) == "" do continue
		feet := settle(&w, to_v3(to_unreal(it.position, game)), 0) or_continue
		cell := cell_near(&w, feet, false)
		if cell < 0 do continue
		append(&held, cell)
		append(&nav.points, Nav_Point{.Item, i, feet + {0, 0, w.half + 1}, feet})
	}
	open_landing := make([]bool, len(lvl.jumps))
	tele := 120 if game == .UT2004 else 150   // as the stock maps' links between teleporters
	for t, ti in w.triggers {
		if !t.landed do continue
		append(&held, cell_near(&w, t.to, false))
		if t.kind == .Tele_In {
			if cell_near(&w, t.to, false) < 0 do continue
			append(&nav.points, Nav_Point{.Tele_In, t.index, t.feet + {0, 0, w.half}, t.feet})
			append(&nav.points, Nav_Point{.Tele_Out, t.index, to_v3(to_unreal(lvl.teleports[t.index].destination, game) + start_lift(game)), t.to})
			append(&nav.links, Nav_Link{from = len(nav.points) - 2, to = len(nav.points) - 1, distance = 100, radius = tele, height = tele, special = true})
			continue
		}
		landing := to_v3(to_unreal(lvl.jumps[t.index].landing, game))
		if w.pads {
			if cell_near(&w, t.to, false) < 0 do continue
			open_landing[t.index] = true
			append(&nav.points, Nav_Point{.Pad, t.index, t.feet, t.feet})
			append(&nav.points, Nav_Point{.Landing, t.index, landing, t.to})
			append(&nav.links, Nav_Link{from = len(nav.points) - 2, to = len(nav.points) - 1, distance = int(length3(landing - t.feet)), radius = 72, height = 100, special = true})
			continue
		}
		// The bot runs from the pad's far side toward the landing, over the pad.
		ahead := t.to - t.feet
		turn := math.atan2(ahead.y, ahead.x)
		TURNS := [8]f64{0, 45, -45, 90, -90, 135, -135, 180}
		pad, landed := V3{}, V3{}
		have_pad, have_landed := false, false
		for deg in TURNS {
			a := turn + math.to_radians(deg)
			dir := V3{math.cos(a), math.sin(a), 0}
			if !have_pad {
				feet, ok := settle(&w, t.feet - dir * (w.reach + w.r + 24), 0, w.step)
				if ok && cell_near(&w, feet, false) >= 0 && walk(&w, feet, t.feet.x, t.feet.y).hit == ti do pad, have_pad = feet, true
			}
			if !have_landed {
				to := t.to + dir * 80
				s := walk(&w, t.to, to.x, to.y)
				if s.ok && !s.jump && s.hit < 0 && cell_near(&w, s.feet, false) >= 0 do landed, have_landed = s.feet, true
			}
		}
		if !have_pad do continue
		n := len(nav.points)
		append(&nav.points, Nav_Point{.Pad, t.index, pad + {0, 0, w.half + 11}, pad})
		append(&nav.points, Nav_Point{.Landing, t.index, landing, t.to})
		append(&nav.links, Nav_Link{from = n, to = n + 1, distance = 500, radius = 60, height = 60, special = true})
		open_landing[t.index] = !have_landed   // no room beside it: on from the landing itself
		if have_landed {
			append(&nav.points, Nav_Point{.Landed, t.index, landed + {0, 0, w.half + 11}, landed})
			append(&nav.links, Nav_Link{from = n + 1, to = n + 2, distance = 500, radius = 60, height = 60, special = true})
		}
	}

	// Path nodes until every floor bots reach has a point that walks straight to it, the open floor first.
	for p, i in nav.points do if p.kind != .Tele_In && !(p.kind == .Pad && w.pads) && (p.kind != .Landing || open_landing[p.index]) do cover(&w, p.feet, i, spacing)
	order := make([]int, len(w.cells))
	for _, i in order do order[i] = i
	cells := w.cells[:]
	context.user_ptr = &cells
	slice.sort_by(order, proc(a, b: int) -> bool {
		cells := (cast(^[]Cell)context.user_ptr)^
		return cells[a].clear > cells[b].clear || (cells[a].clear == cells[b].clear && a < b)
	})
	mark_small(&w, held[:])
	nodes, linked := 0, 0
	for pass in 0 ..< 2 {
		for i in order do if w.cells[i].good && !w.cells[i].small && w.cells[i].owner < 0 && len(nav.points) < NAV_MAX_POINTS {
			add_node(&w, &nav, i, nodes, spacing)
			nodes += 1
		}
		link_points(&w, &nav, linked, open_landing)
		linked = len(nav.points)
		join_points(&w, &nav, &linked, &nodes, open_landing)
		// (a small floor may be the only way on to a larger one: then they all count)
		if pass == 1 || whole(&nav) do break
		for &c in w.cells do c.small = false
	}
	thin_links(&nav)

	// A point nothing links is no use to a bot; the starts are the game's own either way.
	used := make([]int, len(nav.points))
	for l in nav.links do used[l.from], used[l.to] = 1, 1
	kept := 0
	for p, i in nav.points {
		if used[i] == 0 && p.kind != .Start do continue
		used[i] = kept
		nav.points[kept] = p
		kept += 1
	}
	resize(&nav.points, kept)
	for &l in nav.links do l.from, l.to = used[l.from], used[l.to]
	return nav
}
