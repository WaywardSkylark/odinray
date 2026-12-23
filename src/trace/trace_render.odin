// SPDX-License-Identifier: GPL-2.0-or-later
package trace

import "core:math"
import "core:mem"
import "core:os"
import "core:sync"
import "core:thread"
import "core:time"
import "src:maths"
import "src:scene"
import "src:texture"

// A stable hash for one block of one pass: the jitter does not depend on tile order.
@(private)
hash3 :: proc(a, b, c: u64) -> u64 {
	x := a + 0x9E3779B97F4A7C15
	x = (x ~ (x >> 30)) * 0xBF58476D1CE4E5B9
	x = (x ~ (x >> 27)) * 0x94D049BB133111EB
	x ~= b + 0xD1B54A32D192ED03
	x = (x ~ (x >> 31)) * 0x9E3779B97F4A7C15
	x ~= c + 0x2545F4914F6CDD1D
	x = (x ~ (x >> 29)) * 0xBF58476D1CE4E5B9
	return x
}

@(private)
add_pass_blocks :: proc(r: ^Renderer, coarse: bool) {
	if !coarse {
		r.blocks[0] = 1
		r.block_count = 1
		return
	}
	maxdim := max(r.w, r.h)
	first := min(128, max(1, maxdim / 4))
	res := [4]int{first, max(1, maxdim / 4), max(1, maxdim / 2), maxdim}
	last := 1 << 30
	r.block_count = 0
	for v in res {
		if v <= 0 do continue
		b := (maxdim + v - 1) / v
		if b < 1 do b = 1
		if b > last do continue
		if r.block_count > 0 && r.blocks[r.block_count - 1] == b do continue
		if r.block_count >= len(r.blocks) do break
		r.blocks[r.block_count] = b
		r.block_count += 1
		last = b
	}
	if r.block_count == 0 {
		r.blocks[0] = 1
		r.block_count = 1
	}
}

@(private)
free_pass_jobs :: proc(r: ^Renderer) {
	p := &r.retired_jobs
	for p^ != nil {
		if sync.atomic_load(&p^.refs) == 0 {
			dead := p^
			p^ = dead.next_retired
			free(dead)
		} else {
			p = &p^.next_retired
		}
	}
}

// A new pass and its workers. The workers pull tiles from an atomic counter, so the
// owner adds only one small task per worker, no matter how many tiles there are.
@(private)
start_pass :: proc(r: ^Renderer, index: int) {
	block := 1
	if index < r.block_count do block = r.blocks[index]
	tx := (r.w + TILE - 1) / TILE
	ty := (r.h + TILE - 1) / TILE

	job := new(PassJob)
	job.snap = r.snap
	job.edit = r.snap.edit
	job.token = sync.atomic_load(r.edit_now)
	job.live = r.edit_now
	job.pass = index
	job.block = block
	job.seed = hash3(r.seed, u64(index), 0) if block > 1 else hash3(r.seed, u64(r.full_samples), 1)
	job.pixel_seed = hash3(r.seed, 0, 2)
	job.sample = index if block > 1 else r.full_samples
	job.total = tx * ty
	job.refs = 1
	if show, filter := clean_wanted(r, r.full_samples + 1); block == 1 && show {
		clean_make(r.snap)
		job.clean_first = 0 if filter else CLEAN_ROUNDS + 1
		job.clean_rounds = CLEAN_ROUNDS + 2 - job.clean_first
		done := f32(r.full_samples) / f32(r.max_passes)
		job.clean_strength = 1 - done * done   // less and less, so the finished picture is no jump
	}
	r.pass_job = job

	// A coarse look replaces the picture, and the first full pass starts from zero.
	// Later full passes add to a copy of the completed picture; the end swaps, in O(1).
	if len(r.snap.accum) > 0 {
		if block > 1 || r.full_samples == 0 {
			mem.set(&r.snap.partial[0], 0, len(r.snap.partial) * size_of(Vec3))
			if len(r.snap.ids) > 0 do mem.set(&r.snap.ids[0], 0, len(r.snap.ids) * size_of(u32))   // the first full pass fills them again
		} else {
			mem.copy(&r.snap.partial[0], &r.snap.accum[0], len(r.snap.accum) * size_of(Vec3))
		}
	}
	for _ in 0 ..< r.workers {
		sync.atomic_add(&job.refs, 1)
		sync.atomic_add(&r.snap.refs, 1)
		thread.pool_add_task(r.pool, context.allocator, pass_task, rawptr(job), index)
	}
	sync.atomic_sub(&job.refs, 1)   // the owner's reference
}

// ---------------------------------------------------------------- workers

@(private)
pass_task :: proc(task: thread.Task) {
	job := cast(^PassJob)task.data
	snap := job.snap
	for sync.atomic_load(job.live) == job.token {
		i := sync.atomic_add(&job.next_tile, 1)
		round := i / job.total   // 0 traces, the rest filter
		if round > job.clean_rounds do break
		if round > 0 do clean_wait(job, round * job.total)
		start := time.tick_now()
		if round == 0 {
			render_tile(job, snap, i)
			count_flush()   // before the tile counts as done, so a finished pass has all its rays
		} else do clean_tile(job, snap, i % job.total, job.clean_first + round - 1)
		sync.atomic_add(&job.trace_ns if round == 0 else &job.clean_ns, i64(time.tick_since(start)))
		if done := sync.atomic_add(&job.tiles_done, 1) + 1; done % job.total == 0 {
			sync.atomic_add(&job.wake, 1)
			sync.futex_broadcast(&job.wake)
		}
	}
	sync.atomic_sub(&job.refs, 1)
	sync.atomic_sub(&snap.refs, 1)
}

@(private)
render_tile :: proc(job: ^PassJob, snap: ^Snapshot, index: int) {
	fs := &snap.scene
	aspect := f32(snap.w) / f32(snap.h)
	tx := (snap.w + TILE - 1) / TILE
	x0 := (index % tx) * TILE
	y0 := (index / tx) * TILE
	x1 := min(x0 + TILE, snap.w)
	y1 := min(y0 + TILE, snap.h)
	block := job.block
	if block < 1 do block = 1

	if block == 1 {
		for y in y0 ..< y1 {
			if sync.atomic_load(job.live) != job.token do return
			for x in x0 ..< x1 {
				rng := maths.rng_spread(hash3(job.pixel_seed, u64(x), u64(y)), u32(job.sample))
				jx := f32(x) + maths.rng_f32(&rng)
				jy := f32(y) + maths.rng_f32(&rng)
				ray := scene.camera_ray(fs.camera, jx / f32(snap.w), jy / f32(snap.h), aspect)
				count_ray(.Camera)
				if len(snap.guides) > 0 {
					seen := Seen{color = 1}
					c := radiance(fs, ray, &rng, u64(job.sample), &seen)
					guide_add(fs, &snap.guides[y * snap.w + x], seen, c, job.sample == 0)
					snap.partial[y * snap.w + x] += c
				} else {
					snap.partial[y * snap.w + x] += radiance(fs, ray, &rng, u64(job.sample))
				}
				// The outline's id picture: the thing under the pixel's centre, found once.
				// resolve may read a pixel while it is written; either value is a whole id.
				if job.sample == 0 && fs.sky.outline && len(snap.ids) > 0 {
					centre := scene.camera_ray(fs.camera, (f32(x) + 0.5) / f32(snap.w), (f32(y) + 0.5) / f32(snap.h), aspect)
					if h, ok := hit_copy(fs, centre, 1e-4); ok do snap.ids[y * snap.w + x] = h.node
				}
			}
		}
		return
	}

	// A coarse look is one ray per block: every pixel of the block gets that colour.
	by := (y0 / block) * block
	for by < y1 {
		if sync.atomic_load(job.live) != job.token do return
		bh := min(block, snap.h - by)
		bx := (x0 / block) * block
		for bx < x1 {
			bw := min(block, snap.w - bx)
			ry0 := max(y0, by)
			ry1 := min(y1, by + bh)
			rx0 := max(x0, bx)
			rx1 := min(x1, bx + bw)
			if rx0 < rx1 && ry0 < ry1 {
				rng := maths.rng_seed(hash3(job.seed, u64(bx), u64(by)))
				jx := f32(bx) + maths.rng_f32(&rng) * f32(bw)
				jy := f32(by) + maths.rng_f32(&rng) * f32(bh)
				ray := scene.camera_ray(fs.camera, jx / f32(snap.w), jy / f32(snap.h), aspect)
				count_ray(.Camera)
				c := radiance(fs, ray, &rng, u64(job.sample))
				for yy in ry0 ..< ry1 {
					for xx in rx0 ..< rx1 do snap.partial[yy * snap.w + xx] += c
				}
			}
			bx += block
		}
		by += block
	}
}

// ---------------------------------------------------------------- the public surface

Quality :: enum { Draft, Normal, Fine }

quality_options :: proc(q: Quality) -> (scale: int, refine: bool, max_passes: int, lamp_samples: int, diffuse_bounce: bool) {
	switch q {
	case .Draft:  return 2, false, 16, 1, false
	case .Normal: return 1, false, MAX_PASSES, 1, false
	case .Fine:   return 1, false, 128, 2, false   // four lamp samples took 200 s on the lamp example for little gain
	}
	return 1, false, MAX_PASSES, 1, false
}

make_renderer_quality :: proc(w, h: int, q: Quality) -> Renderer {
	scale, refine, passes, lamps, diffuse := quality_options(q)
	settle := q == .Normal
	return make_renderer(w, h, true, true, passes, 0, diffuse, scale, refine, 4, settle, lamps)
}

make_renderer :: proc(w, h: int, coarse := true, bvh := true, max_passes := MAX_PASSES, seed: u64 = 0, diffuse_bounce := false, scale := 1, refine := false, draft_passes := 4, settle := true, lamp_samples := 1, lamp_exhaustive := false) -> Renderer {
	s := scale
	if s != 2 && s != 4 do s = 1
	tw := max(1, w / s)
	th := max(1, h / s)
	r := Renderer{w = tw, h = th, out_w = w, out_h = h, scale = s, base_scale = s}
	r.workers = max(1, os.get_processor_core_count() - 1)
	r.use_bvh = bvh
	r.max_passes = max_passes
	r.seed = seed
	r.diffuse_bounce = diffuse_bounce
	r.lamp_exhaustive = lamp_exhaustive
	r.refine = refine
	r.draft_passes = max(1, draft_passes)
	r.coarse = coarse
	r.settle = settle
	r.lamp_samples = 1 if lamp_samples != 2 && lamp_samples != 4 else lamp_samples
	r.spare = new(Snapshot)
	r.spare.w = tw
	r.spare.h = th
	r.spare.accum = make([]Vec3, tw * th)
	r.spare.partial = make([]Vec3, tw * th)
	r.spare.ids = make([]u32, tw * th)
	// Touch both buffers once here, not on the first frame inside step.
	mem.set(&r.spare.accum[0], 0, len(r.spare.accum) * size_of(Vec3))
	mem.set(&r.spare.partial[0], 0, len(r.spare.partial) * size_of(Vec3))
	r.edit_now = new(u64)
	r.tex_generation = texture.texture_cache_generation()
	r.pool = new(thread.Pool)
	thread.pool_init(r.pool, context.allocator, r.workers)
	thread.pool_start(r.pool)
	add_pass_blocks(&r, coarse)
	if s > 1 {
		r.bx0 = make([]int, w); r.bx1 = make([]int, w); r.bwx = make([]f32, w)
		ratio_x := f32(tw) / f32(w)
		ratio_y := f32(th) / f32(h)
		for x in 0 ..< w {
			fx := (f32(x) + 0.5) * ratio_x - 0.5
			x0 := clamp(int(math.floor(fx)), 0, tw - 1)
			r.bx0[x] = x0
			r.bx1[x] = min(x0 + 1, tw - 1)
			r.bwx[x] = clamp(fx - f32(x0), 0, 1)
		}
		r.by0 = make([]int, h); r.by1 = make([]int, h); r.bwy = make([]f32, h)
		for y in 0 ..< h {
			fy := (f32(y) + 0.5) * ratio_y - 0.5
			y0 := clamp(int(math.floor(fy)), 0, th - 1)
			r.by0[y] = y0
			r.by1[y] = min(y0 + 1, th - 1)
			r.bwy[y] = clamp(fy - f32(y0), 0, 1)
		}
	}
	return r
}

destroy :: proc(r: ^Renderer) {
	if r.edit_now != nil do sync.atomic_store(r.edit_now, ~u64(0))
	if r.snap != nil {
		sync.atomic_sub(&r.snap.refs, 1)
		r.snap.next_retired = r.retired
		r.retired = r.snap
		r.snap = nil
	}
	if r.pool != nil {
		thread.pool_finish(r.pool)
		thread.pool_destroy(r.pool)
		free(r.pool)
		r.pool = nil
	}
	for r.retired != nil {
		s := r.retired
		r.retired = s.next_retired
		free_snapshot(s)
	}
	for r.retired_jobs != nil {
		j := r.retired_jobs
		r.retired_jobs = j.next_retired
		free(j)
	}
	if r.pass_job != nil {
		free(r.pass_job)
		r.pass_job = nil
	}
	if r.spare != nil {
		free_snapshot(r.spare)
		r.spare = nil
	}
	free_height_cache(&r.height_cache)
	free_mesh_cache(&r.mesh_cache)
	delete(r.preview)
	for &f in r.settle_frames do delete(f.samples)
	delete(r.bx0); delete(r.bx1); delete(r.bwx)
	delete(r.by0); delete(r.by1); delete(r.bwy)
	if r.edit_now != nil {
		free(r.edit_now)
		r.edit_now = nil
	}
}

// How many full-resolution samples are in the picture (the coarse looks are not counted).
samples :: proc(r: ^Renderer) -> int { return r.full_samples }

@(private)
settle_check :: proc(r: ^Renderer) -> bool {
	if !r.settle || r.scale != 1 || r.full_samples < 8 || r.snap == nil do return false
	nx := (r.w + 3) / 4
	ny := (r.h + 3) / 4
	cur := &r.settle_frames[r.full_samples % 5]
	if len(cur.samples) != nx * ny {
		delete(cur.samples)
		cur.samples = make([]u32, nx * ny)
	}
	inv := 1 / f32(r.full_samples)
	stops := r.snap.scene.sky.exposure
	for sy in 0 ..< ny {
		for sx in 0 ..< nx {
			c := r.snap.accum[(sy * 4) * r.w + sx * 4] * inv
			if stops != 0 do c = scene.exposure_color(c, stops)
			cur.samples[sy * nx + sx] = maths.pack_rgb(c)
		}
	}
	cur.pass = r.full_samples
	cur.valid = true
	old := &r.settle_frames[(r.full_samples - 4) % 5]
	if !old.valid || old.pass != r.full_samples - 4 do return false
	differ := 0
	for p, i in cur.samples {
		q := old.samples[i]
		if abs(int(p >> 16 & 0xff) - int(q >> 16 & 0xff)) > 1 ||
		   abs(int(p >> 8 & 0xff) - int(q >> 8 & 0xff)) > 1 ||
		   abs(int(p & 0xff) - int(q & 0xff)) > 1 {
			differ += 1
		}
	}
	return differ * 1000 < len(cur.samples)
}

progress :: proc(r: ^Renderer) -> f32 {
	if r.settled do return 1
	if r.refine && r.base_scale > 1 {
		if !r.refined {
			return 0.5 * min(1, f32(r.full_samples) / f32(r.draft_passes))
		}
		return 0.5 + 0.5 * min(1, f32(r.full_samples) / f32(max(r.max_passes, 1)))
	}
	return min(1, f32(r.full_samples) / f32(max(r.max_passes, 1)))
}

done :: proc(r: ^Renderer) -> bool {
	if r.refine && !r.refined && r.scale > 1 do return false
	return r.started && (r.settled || r.full_samples >= r.max_passes) && r.pass_job == nil
}

// Completed tasks stay in the pool until popped; pop them so the list does not grow.
@(private)
collect_done :: proc(r: ^Renderer) {
	for {
		_, ok := thread.pool_pop_done(r.pool)
		if !ok do break
	}
}

@(private)
free_retired :: proc(r: ^Renderer) {
	p := &r.retired
	for p^ != nil {
		if sync.atomic_load(&p^.refs) == 0 {
			dead := p^
			p^ = dead.next_retired
			if r.spare == nil && dead.w == r.w && dead.h == r.h {
				if dead.mesh_cache != nil do free_meshes(&dead.scene, dead.mesh_cache)
				dead.mesh_cache = nil
				r.spare = dead
			} else {
				free_snapshot(dead)
			}
		} else {
			p = &p^.next_retired
		}
	}
	prune_mesh_cache(&r.mesh_cache)
}

// Call once a frame. Starts a new picture when the scene changed, collects what is
// finished, and advances to the next pass. It hands out at most one task per worker.
step :: proc(r: ^Renderer, s: ^scene.Scene) -> bool {
	if r.pool == nil do return false

	changed := false
	gen := texture.texture_cache_generation()
	tex_changed := r.tex_generation != gen
	if tex_changed {
		r.tex_generation = gen
		// Only a geometry that actually holds ^Texture pointers must restart; scenes with
		// no textured mesh (and tests clearing the cache elsewhere) keep rendering.
		has_tex := false
		for c in r.mesh_cache {
			for t in c.geom.textures do if t != nil {
				has_tex = true
				break
			}
			if has_tex do break
		}
		if !has_tex do tex_changed = false
	}
	scene_changed := r.seen_edit != s.edit_count || r.seen_generation != s.generation
	restarted := !r.started || scene_changed || tex_changed
	if restarted {
		if r.refine && r.base_scale > 1 && scene_changed && (r.scale != r.base_scale || r.refined) {
			if r.spare != nil {
				free_snapshot(r.spare)
				r.spare = nil
			}
			delete(r.preview)
			r.preview = nil
			r.scale = r.base_scale
			r.w = max(1, r.out_w / r.base_scale)
			r.h = max(1, r.out_h / r.base_scale)
			r.refined = false
			r.passes = 0
			r.full_samples = 0
			add_pass_blocks(r, r.coarse)
		}
		r.started = true
		r.seen_edit = s.edit_count
		r.seen_generation = s.generation
		r.passes = 0
		r.full_samples = 0
		r.settled = false
		r.shown_pass, r.traced_ns = 0, 0
		for &f in r.settle_frames do f.valid = false

		old := r.snap
		r.job_token += 1
		sync.atomic_store(r.edit_now, r.job_token)
		r.snap = make_snapshot(r.w, r.h, s, s.edit_count, r.spare, r.use_bvh, r.diffuse_bounce, &r.height_cache, r.lamp_samples, &r.mesh_cache, r.lamp_exhaustive)
		r.spare = nil
		if old != nil {
			sync.atomic_sub(&old.refs, 1)
			old.next_retired = r.retired
			r.retired = old
		}
		if r.pass_job != nil {
			r.pass_job.next_retired = r.retired_jobs
			r.retired_jobs = r.pass_job
			r.pass_job = nil
		}
		start_pass(r, 0)
		changed = true
		// A whole pass can finish between start_pass and the check below, so the call
		// that restarts deliberately does not publish or advance a pass. The next step
		// does; passes == 0 right after an edit is then guaranteed, not timing-dependent.
	}

	collect_done(r)
	free_retired(r)
	free_pass_jobs(r)

	job := r.pass_job
	if !restarted && job != nil && sync.atomic_load(&job.tiles_done) >= job.total * (1 + job.clean_rounds) && sync.atomic_load(&job.refs) == 0 {
		r.snap.accum, r.snap.partial = r.snap.partial, r.snap.accum
		if job.block > 1 {
			r.passes = 1   // a coarse look replaces the previous one
		} else {
			r.full_samples += 1
			r.passes = r.full_samples
			if r.full_samples == 1 && r.preview != nil {
				delete(r.preview)
				r.preview = nil
			}
			if settle_check(r) do r.settled = true
			r.pass_ns = job.trace_ns
			r.traced_ns += r.pass_ns
			if job.clean_rounds > 0 {
				r.snap.work[1], r.snap.shown = r.snap.shown, r.snap.work[1]
				r.shown_pass = r.full_samples
			}
			if job.clean_rounds > 1 do r.traced_ns, r.clean_ns = 0, job.clean_ns
		}
		job.next_retired = r.retired_jobs
		r.retired_jobs = job
		r.pass_job = nil
		draft_done := r.refine && !r.refined && r.scale > 1 && r.full_samples >= min(r.draft_passes, r.max_passes)
		if r.full_samples < r.max_passes && !draft_done && !r.settled {
			start_pass(r, job.pass + 1)
		}
		changed = true
	}
	if r.refine && !r.refined && r.scale > 1 && r.full_samples >= min(r.draft_passes, r.max_passes) && r.pass_job == nil {
		// Keep the draft visible until the first full-resolution pass lands.
		if len(r.preview) != r.out_w * r.out_h {
			delete(r.preview)
			r.preview = make([]u32, r.out_w * r.out_h)
		}
		resolve(r, r.preview)
		r.draft_samples = r.full_samples
		r.refined = true
		r.settled = false
		for &f in r.settle_frames do f.valid = false
		if r.spare != nil {
			free_snapshot(r.spare)
			r.spare = nil
		}
		r.w = r.out_w
		r.h = r.out_h
		r.scale = 1
		r.passes = 0
		r.full_samples = 0
		r.started = false
		// Jump straight to the full-resolution pass; the preview covers the gap.
		r.blocks[0] = 1
		r.block_count = 1
		return step(r, s)
	}
	return changed
}

// Write what there is so far as 0x00RRGGBB pixels, with the outline over it when that is on.
resolve :: proc(r: ^Renderer, out: []u32) {
	resolve_colour(r, out)
	if r.snap != nil && r.snap.scene.sky.outline && len(r.snap.ids) == r.w * r.h {
		scene.draw_outline(out, r.out_w, r.out_h, r.snap.ids, r.w, r.h)
	}
}

@(private)
resolve_colour :: proc(r: ^Renderer, out: []u32) {
	if r.snap == nil {
		for &p in out do p = 0
		return
	}
	if len(out) < r.out_w * r.out_h do return
	if r.refined && r.scale == 1 && r.full_samples == 0 && r.preview != nil {
		copy(out[:r.out_w * r.out_h], r.preview)
		return
	}
	accum, inv := r.snap.accum, 1 / f32(max(r.passes, 1))
	if r.shown_pass > 0 && !r.settled && r.full_samples < r.max_passes do accum, inv = r.snap.shown, 1
	stops := r.snap.scene.sky.exposure
	tw, th := r.w, r.h
	if r.scale == 1 {
		for y in 0 ..< r.out_h {
			for x in 0 ..< r.out_w {
				c := accum[y * tw + x] * inv
				if stops != 0 do c = scene.exposure_color(c, stops)
				out[y * r.out_w + x] = maths.pack_rgb(c)
			}
		}
		return
	}
	for y in 0 ..< r.out_h {
		y0, y1 := r.by0[y], r.by1[y]
		wy := r.bwy[y]
		for x in 0 ..< r.out_w {
			x0, x1 := r.bx0[x], r.bx1[x]
			wx := r.bwx[x]
			c00 := accum[y0 * tw + x0]
			c10 := accum[y0 * tw + x1]
			c01 := accum[y1 * tw + x0]
			c11 := accum[y1 * tw + x1]
			c := (c00 * (1 - wx) + c10 * wx) * (1 - wy) + (c01 * (1 - wx) + c11 * wx) * wy
			c *= inv
			if stops != 0 do c = scene.exposure_color(c, stops)
			out[y * r.out_w + x] = maths.pack_rgb(c)
		}
	}
}


