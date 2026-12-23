// SPDX-License-Identifier: GPL-2.0-or-later
// Vectors, rays and per-thread random numbers. Imports nothing from the project.
package maths

import "core:math"
import "core:math/linalg"

Vec3 :: [3]f32
Mat4 :: matrix[4, 4]f32
Ray  :: struct { origin, dir: Vec3 }   // dir is unit length

ray_at :: proc(r: Ray, t: f32) -> Vec3 { return r.origin + r.dir * t }

dot       :: proc(a, b: Vec3) -> f32  { return linalg.dot(a, b) }
cross     :: proc(a, b: Vec3) -> Vec3 { return linalg.cross(a, b) }
length    :: proc(a: Vec3) -> f32     { return linalg.length(a) }
normalize :: proc(a: Vec3) -> Vec3    { return linalg.normalize(a) }

// One of these per worker thread: a shared random state costs most of the speed.
Rng :: struct {
	state:  u64,
	spread: bool,   // evenly spread over the passes instead of white noise: see spread.odin
	half:   bool,   // second is still to be given
	index:  u32,
	second: f32,
}

rng_seed :: proc(seed: u64) -> Rng {
	r := Rng{state = seed * 0x9E3779B97F4A7C15 + 0xD1B54A32D192ED03}
	_ = rng_u32(&r)
	return r
}

rng_u32 :: proc(r: ^Rng) -> u32 {   // xorshift64*
	x := r.state
	x ~= x >> 12
	x ~= x << 25
	x ~= x >> 27
	r.state = x
	return u32((x * 0x2545F4914F6CDD1D) >> 32)
}

// In [0, 1).
rng_f32 :: proc(r: ^Rng) -> f32 { return spread_f32(r) if r.spread else f32(rng_u32(r) >> 8) / f32(1 << 24) }

// Linear light to an sRGB byte.
to_srgb8 :: proc "contextless" (v: f32) -> u32 {
	c := clamp(v, 0, 1)
	s := c * 12.92 if c <= 0.0031308 else 1.055 * math.pow(c, 1.0 / 2.4) - 0.055
	return u32(s * 255 + 0.5)
}

// to_srgb8 costs a pow() per channel, far too slow per pixel, so pack_rgb looks it up instead.
// 4096 steps is exact enough for 8-bit output. Filled before main runs, then only read, so any
// thread may use it.
@(private) SRGB_STEPS :: 4096
@(private) srgb_table: [SRGB_STEPS]u8

@(init, private)
fill_srgb_table :: proc "contextless" () {
	for i in 0 ..< SRGB_STEPS do srgb_table[i] = u8(to_srgb8(f32(i) / (SRGB_STEPS - 1)))
}

// A linear colour as the framebuffer's 0x00RRGGBB.
pack_rgb :: proc(c: Vec3) -> u32 {
	r := u32(srgb_table[int(clamp(c.r, 0, 1) * (SRGB_STEPS - 1) + 0.5)])
	g := u32(srgb_table[int(clamp(c.g, 0, 1) * (SRGB_STEPS - 1) + 0.5)])
	b := u32(srgb_table[int(clamp(c.b, 0, 1) * (SRGB_STEPS - 1) + 0.5)])
	return r << 16 | g << 8 | b
}
