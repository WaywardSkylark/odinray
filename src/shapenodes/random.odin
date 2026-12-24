// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:fmt"
import "core:math/rand"
import "core:strings"

// A formula for Bend by formula, made up from twists, swellings, waves and noise. Points in the
// same place move together, so a closed shape stays closed. The same seed gives the same formula.
random_formula :: proc(seed: u64, allocator := context.allocator) -> string {
	state := rand.create(seed)
	context.random_generator = rand.default_random_generator(&state)

	wave :: proc() -> string {
		size, often, start := rand.float64_range(0.05, 0.35), rand.float64_range(1, 6), rand.float64_range(0, 6)
		axis := rand.choice([]string{"x", "y", "z"})
		switch rand.int_max(4) {
		case 0: return fmt.tprintf("%.2f*sin(%.2f*%s + %.2f)", size, often, axis, start)
		case 1: return fmt.tprintf("%.2f*abs(sin(%.2f*%s + %.2f))", size, often, axis, start)
		case 2: return fmt.tprintf("%.2f*sin(%.2f*x)*cos(%.2f*z + %.2f)", size, often, rand.float64_range(1, 6), start)
		}
		return fmt.tprintf("%.2f*(noise(%.2f*x + y, %.2f*z, %d) - 0.5)", 2 * size, often, often, rand.int_max(1000))
	}

	x, y, z := "x", "y", "z"
	turn := rand.float64_range(0.3, 1.5)
	switch rand.int_max(3) {
	case 0:   // twist round the upright line
		x = fmt.tprintf("x*cos(%.2f*y) - z*sin(%.2f*y)", turn, turn)
		z = fmt.tprintf("z*cos(%.2f*y) + x*sin(%.2f*y)", turn, turn)
	case 1:   // swell and shrink going up
		swell := fmt.tprintf("(1 + %.2f*sin(%.2f*y + %.2f))", rand.float64_range(0.1, 0.5), rand.float64_range(1, 5), rand.float64_range(0, 6))
		x, z = fmt.tprintf("x*%s", swell), fmt.tprintf("z*%s", swell)
	}
	if rand.int_max(2) == 0 do x = fmt.tprintf("%s + %s", x, wave())
	if rand.int_max(2) == 0 do z = fmt.tprintf("%s + %s", z, wave())
	return strings.clone(fmt.tprintf("[%s, %s + %s, %s]", x, y, wave(), z), allocator)
}
