// SPDX-License-Identifier: GPL-2.0-or-later
// Self-tests for deterministic terrain generation: ./build.sh test
package tests

import "core:testing"
import "src:terrain"

@(test)
terrain_is_deterministic :: proc(t: ^testing.T) {
	a := terrain.generate(33, 7, 0.5)
	defer delete(a)
	b := terrain.generate(33, 7, 0.5)
	defer delete(b)
	testing.expect(t, len(a) == 33 * 33 && len(b) == len(a), "size")
	for v, i in a do testing.expect(t, v == b[i], "same seed and size give the same heights")
}

@(test)
terrain_seeds_differ :: proc(t: ^testing.T) {
	a := terrain.generate(33, 7, 0.5)
	defer delete(a)
	b := terrain.generate(33, 8, 0.5)
	defer delete(b)
	different := 0
	for v, i in a do if v != b[i] do different += 1
	testing.expect(t, different > len(a) / 4, "different seeds differ")
}

@(test)
terrain_values_and_edges :: proc(t: ^testing.T) {
	a := terrain.generate(65, 123, 0.55)
	defer delete(a)
	for v in a do testing.expect(t, v >= 0 && v <= 1, "heights are in 0..1")
	for i in 0 ..< 65 {
		testing.expect(t, a[i] < 1e-5, "top row is near zero")
		testing.expect(t, a[64 * 65 + i] < 1e-5, "bottom row is near zero")
		testing.expect(t, a[i * 65] < 1e-5, "left column is near zero")
		testing.expect(t, a[i * 65 + 64] < 1e-5, "right column is near zero")
	}
}

@(test)
terrain_small_and_large :: proc(t: ^testing.T) {
	small := terrain.generate(2, 1, 0.5)
	defer delete(small)
	testing.expect(t, len(small) == 4, "res 2 has four heights")
	large := terrain.generate(1025, 99, 0.5)
	defer delete(large)
	testing.expect(t, len(large) == 1025 * 1025, "res 1025 has the right count")
}
