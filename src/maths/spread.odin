// SPDX-License-Identifier: GPL-2.0-or-later
// Numbers spread evenly over a pixel's passes, in place of white noise: the first two dimensions of
// the Sobol sequence, shuffled anew for every pair of numbers a pass asks for (the method: Burley,
// "Practical Hash-based Owen Scrambling", 2020; the hash: Vegdahl, "Building a Better LK Hash", 2021).
// Any number is still even over [0, 1), so means don't change.
package maths

import "core:math/bits"

// The numbers of pass `index` for one pixel. Every pass of the pixel gives the same seed.
rng_spread :: proc(seed: u64, index: u32) -> Rng {
	r := rng_seed(seed)
	r.spread, r.index = true, index
	return r
}

// The next two numbers belong together (a point on a disk, a lamp, a pixel): take them from a new
// pair. Does nothing to white noise.
rng_pair :: proc(r: ^Rng) { r.half = false }

@(private)
spread_f32 :: proc(r: ^Rng) -> f32 {
	if r.half {
		r.half = false
		return r.second
	}
	a, b := rng_u32(r), rng_u32(r)   // this pair's own shuffles; the same in every pass
	i := owen_reversed(r.index, a)   // another order, in which the first 2, 4, 8... passes are still a whole set
	r.half, r.second = true, to_unit(owen_reversed(sobol_second(i), b))
	return to_unit(bits.reverse_bits(owen(i, a ~ 0x9E3779B9)))
}

@(private)
to_unit :: proc(x: u32) -> f32 { return f32(x >> 8) / f32(1 << 24) }

// The second Sobol dimension of i, as 32 bits after the point.
@(private)
sobol_second :: proc(i: u32) -> u32 {
	x := i
	x ~= x >> 16
	x ~= (x >> 8) & 0x00FF00FF
	x ~= (x >> 4) & 0x0F0F0F0F
	x ~= (x >> 2) & 0x33333333
	x ~= (x >> 1) & 0x55555555
	return bits.reverse_bits(x)
}

// Owen's shuffle of a number's bits, lowest first: a bit is flipped by the bits below it only.
@(private)
owen :: proc(v, seed: u32) -> u32 {
	x := v
	x ~= x * 0x3D20ADEA
	x += seed
	x *= (seed >> 16) | 1
	x ~= x * 0x05526C56
	x ~= x * 0x53A22864
	return x
}

// The same, highest bit first: for numbers after the point.
@(private)
owen_reversed :: proc(v, seed: u32) -> u32 { return bits.reverse_bits(owen(bits.reverse_bits(v), seed)) }
