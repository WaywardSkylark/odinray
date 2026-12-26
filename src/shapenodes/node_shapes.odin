// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:math"

shape_too_many_points :: proc(err: ^Error) {
	err_set(err, "too many points (the limit is 200000).")
}

shape_input_number :: proc(inputs: []Value, idx: int) -> (f64, bool) {
	v := input_at(inputs, idx)
	if !is_finite_number_value(v) {
		return 0, false
	}
	return v.number, true
}

shape_input_shape :: proc(inputs: []Value, idx: int) -> (Shape, bool) {
	v := input_at(inputs, idx)
	if v.kind != .Shape || !is_valid_shape(v.shape) {
		return Shape{}, false
	}
	return v.shape, true
}

point3_is_finite :: proc(p: Point3) -> bool {
	return is_finite_f64(p.x) && is_finite_f64(p.y) && is_finite_f64(p.z)
}

shape_make_tri :: proc(a, b, c: int, uv_a, uv_b, uv_c: UV) -> Face {
	return Face{count = 3, corner = {a, b, c, 0}, uv = {uv_a, uv_b, uv_c, {}}}
}

shape_make_quad :: proc(a, b, c, d: int, uv_a, uv_b, uv_c, uv_d: UV) -> Face {
	return Face{count = 4, corner = {a, b, c, d}, uv = {uv_a, uv_b, uv_c, uv_d}}
}

// A rectangle whose corners start at the lower left, seen from outside.
shape_make_rect :: proc(a, b, c, d: int, w, h: f64) -> Face {
	return shape_make_quad(a, b, c, d, {0, 0}, {w, 0}, {w, h}, {0, h})
}

// Flat by position, for a face that looks up or down. Taking from 0 gives no minus zero.
shape_flat_uv :: proc(p: Point3, up: bool) -> UV {
	return {p.x, 0 - p.z if up else p.z}
}

// Whole repeats around a ring of flat sides, so the texture closes at the seam.
shape_ring_repeats :: proc(radius: f64, sides: int) -> f64 {
	return max(1, js_round(2 * f64(sides) * radius * math.sin(math.PI / f64(sides))))
}

// u at point j of a ring (j = sides is the seam again). Points run to the left seen from outside.
shape_ring_u :: proc(repeats: f64, sides: int, j: f64) -> f64 {
	return repeats * (f64(sides) - j) / f64(sides)
}

shape_face_reversed :: proc(f: Face) -> Face {
	out := Face{count = f.count}
	for c in 0..<f.count {
		out.corner[c] = f.corner[f.count - 1 - c]
		out.uv[c] = f.uv[f.count - 1 - c]
	}
	return out
}

Shape_Transform :: struct {
	m:  [3][3]f64,
	tr: [3]f64,
}

shape_make_transform :: proc(
	scale_x, scale_y, scale_z: f64,
	turn_x, turn_y, turn_z: f64,
	pos_x, pos_y, pos_z: f64,
) -> Shape_Transform {
	rx := turn_x * (math.PI / 180.0)
	ry := turn_y * (math.PI / 180.0)
	rz := turn_z * (math.PI / 180.0)
	cx := math.cos(rx)
	sx := math.sin(rx)
	cy := math.cos(ry)
	sy := math.sin(ry)
	cz := math.cos(rz)
	sz := math.sin(rz)

	// Matrix Rz * Ry * Rx, with scale folded into each column.
	r00 := cz * cy
	r01 := cz*sy*sx - sz*cx
	r02 := cz*sy*cx + sz*sx
	r10 := sz * cy
	r11 := sz*sy*sx + cz*cx
	r12 := sz*sy*cx - cz*sx
	r20 := -sy
	r21 := cy * sx
	r22 := cy * cx

	t := Shape_Transform{}
	t.m[0][0] = r00 * scale_x
	t.m[0][1] = r01 * scale_y
	t.m[0][2] = r02 * scale_z
	t.m[1][0] = r10 * scale_x
	t.m[1][1] = r11 * scale_y
	t.m[1][2] = r12 * scale_z
	t.m[2][0] = r20 * scale_x
	t.m[2][1] = r21 * scale_y
	t.m[2][2] = r22 * scale_z
	t.tr[0] = pos_x
	t.tr[1] = pos_y
	t.tr[2] = pos_z
	return t
}

shape_apply_transform :: proc(t: Shape_Transform, p: Point3) -> Point3 {
	return Point3{
		x = t.m[0][0]*p.x + t.m[0][1]*p.y + t.m[0][2]*p.z + t.tr[0],
		y = t.m[1][0]*p.x + t.m[1][1]*p.y + t.m[1][2]*p.z + t.tr[1],
		z = t.m[2][0]*p.x + t.m[2][1]*p.y + t.m[2][2]*p.z + t.tr[2],
	}
}

compute_box :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	w, wok := shape_input_number(inputs, 0)
	h, hok := shape_input_number(inputs, 1)
	d, dok := shape_input_number(inputs, 2)
	if !wok || !hok || !dok {
		err_set(err, "the width, height and depth must be numbers.")
		return Value{}, false
	}
	if w <= 0 || h <= 0 || d <= 0 {
		err_set(err, "the width, height and depth must be greater than zero.")
		return Value{}, false
	}
	hw := w * 0.5
	hh := h * 0.5
	hd := d * 0.5
	points := make([]Point3, 8)
	points[0] = Point3{-hw, -hh, -hd}
	points[1] = Point3{hw, -hh, -hd}
	points[2] = Point3{hw, hh, -hd}
	points[3] = Point3{-hw, hh, -hd}
	points[4] = Point3{-hw, -hh, hd}
	points[5] = Point3{hw, -hh, hd}
	points[6] = Point3{hw, hh, hd}
	points[7] = Point3{-hw, hh, hd}
	faces := make([]Face, 6)
	faces[0] = shape_make_rect(4, 5, 6, 7, w, h)
	faces[1] = shape_make_rect(1, 0, 3, 2, w, h)
	faces[2] = shape_make_rect(5, 1, 2, 6, d, h)
	faces[3] = shape_make_rect(0, 4, 7, 3, d, h)
	faces[4] = shape_make_quad(3, 7, 6, 2, {0, d}, {0, 0}, {w, 0}, {w, d})
	faces[5] = shape_make_rect(0, 1, 5, 4, w, d)
	return value_shape_take(points, faces), true
}

compute_ball :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	radius, rok := shape_input_number(inputs, 0)
	detail_raw, dok := shape_input_number(inputs, 1)
	if !rok || !dok {
		err_set(err, "the radius and detail must be numbers.")
		return Value{}, false
	}
	if radius <= 0 {
		err_set(err, "the radius must be greater than zero.")
		return Value{}, false
	}
	detail_r := js_round(detail_raw)
	if !is_finite_f64(detail_r) || detail_r < 3 {
		err_set(err, "the detail must be at least 3.")
		return Value{}, false
	}
	if detail_r > f64(SHAPE_MAX_POINTS) {
		shape_too_many_points(err)
		return Value{}, false
	}
	detail := int(detail_r)
	if detail > SHAPE_MAX_POINTS / detail {
		shape_too_many_points(err)
		return Value{}, false
	}
	point_count := detail*(detail-1) + 2
	if point_count > SHAPE_MAX_POINTS {
		shape_too_many_points(err)
		return Value{}, false
	}
	face_count := detail * detail
	points := make([]Point3, point_count)
	faces := make([]Face, face_count)

	points[0] = Point3{0, radius, 0}
	bottom_pole := point_count - 1
	points[bottom_pole] = Point3{0, -radius, 0}

	for k in 1..<detail {
		theta := math.PI * f64(k) / f64(detail)
		ring_r := radius * math.sin(theta)
		ring_y := radius * math.cos(theta)
		ring_start := 1 + (k-1)*detail
		for j in 0..<detail {
			phi := 2.0 * math.PI * f64(j) / f64(detail)
			points[ring_start+j] = Point3{ring_r * math.cos(phi), ring_y, ring_r * math.sin(phi)}
		}
	}

	// Around by the widest ring, up by the straight lines from ring to ring; a pole's corner sits in
	// the middle above or below its side.
	repeats := shape_ring_repeats(radius * math.sin(math.PI * f64(detail/2) / f64(detail)), detail)
	band := 2 * radius * math.sin(math.PI / f64(2*detail))

	fi := 0
	// Top cap: triangles from the top pole to the first ring.
	ring1 := 1
	for j in 0..<detail {
		jn := j + 1
		if jn == detail {
			jn = 0
		}
		v := band * f64(detail-1)
		faces[fi] = shape_make_tri(0, ring1+jn, ring1+j,
			{shape_ring_u(repeats, detail, f64(j)+0.5), band * f64(detail)},
			{shape_ring_u(repeats, detail, f64(j+1)), v}, {shape_ring_u(repeats, detail, f64(j)), v})
		fi += 1
	}
	// Middle bands: quads between neighbouring rings.
	for k in 1..<detail-1 {
		upper := 1 + (k-1)*detail
		lower := 1 + k*detail
		v0 := band * f64(detail-k)
		v1 := band * f64(detail-k-1)
		for j in 0..<detail {
			jn := j + 1
			if jn == detail {
				jn = 0
			}
			u0 := shape_ring_u(repeats, detail, f64(j))
			u1 := shape_ring_u(repeats, detail, f64(j+1))
			faces[fi] = shape_make_quad(upper+j, upper+jn, lower+jn, lower+j, {u0, v0}, {u1, v0}, {u1, v1}, {u0, v1})
			fi += 1
		}
	}
	// Bottom cap: triangles from the last ring to the bottom pole.
	last_ring := 1 + (detail-2)*detail
	for j in 0..<detail {
		jn := j + 1
		if jn == detail {
			jn = 0
		}
		faces[fi] = shape_make_tri(bottom_pole, last_ring+j, last_ring+jn,
			{shape_ring_u(repeats, detail, f64(j)+0.5), 0},
			{shape_ring_u(repeats, detail, f64(j)), band}, {shape_ring_u(repeats, detail, f64(j+1)), band})
		fi += 1
	}
	return value_shape_take(points, faces), true
}

compute_tube :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	bottom_radius, brok := shape_input_number(inputs, 0)
	top_radius, trok := shape_input_number(inputs, 1)
	height, hok := shape_input_number(inputs, 2)
	sides_raw, sok := shape_input_number(inputs, 3)
	if !brok || !trok || !hok || !sok {
		err_set(err, "the radii, height and sides must be numbers.")
		return Value{}, false
	}
	if bottom_radius < 0 || top_radius < 0 {
		err_set(err, "the radii cannot be negative.")
		return Value{}, false
	}
	if bottom_radius == 0 && top_radius == 0 {
		err_set(err, "at least one radius must be greater than zero.")
		return Value{}, false
	}
	if height <= 0 {
		err_set(err, "the height must be greater than zero.")
		return Value{}, false
	}
	sides_r := js_round(sides_raw)
	if !is_finite_f64(sides_r) || sides_r < 3 {
		err_set(err, "the sides must be at least 3.")
		return Value{}, false
	}
	if sides_r > f64(SHAPE_MAX_POINTS) {
		shape_too_many_points(err)
		return Value{}, false
	}
	sides := int(sides_r)
	both := bottom_radius > 0 && top_radius > 0
	point_count: int
	face_count: int
	if both {
		if sides > (SHAPE_MAX_POINTS-2)/2 {
			shape_too_many_points(err)
			return Value{}, false
		}
		point_count = 2*sides + 2
		face_count = 3 * sides
	} else {
		if sides > SHAPE_MAX_POINTS-2 {
			shape_too_many_points(err)
			return Value{}, false
		}
		point_count = sides + 2
		face_count = 2 * sides
	}
	points := make([]Point3, point_count)
	faces := make([]Face, face_count)
	half_h := height * 0.5
	// The length up the middle of a side, which leans in when the radii differ.
	slant := math.hypot(height, (bottom_radius - top_radius) * math.cos(math.PI / f64(sides)))
	repeats := shape_ring_repeats(max(bottom_radius, top_radius), sides)

	if both {
		top_start := sides
		bottom_center := 2 * sides
		top_center := 2*sides + 1
		for j in 0..<sides {
			phi := 2.0 * math.PI * f64(j) / f64(sides)
			c := math.cos(phi)
			s := math.sin(phi)
			points[j] = Point3{bottom_radius * c, -half_h, bottom_radius * s}
			points[top_start+j] = Point3{top_radius * c, half_h, top_radius * s}
		}
		points[bottom_center] = Point3{0, -half_h, 0}
		points[top_center] = Point3{0, half_h, 0}
		fi := 0
		for j in 0..<sides {
			jn := j + 1
			if jn == sides {
				jn = 0
			}
			u0 := shape_ring_u(repeats, sides, f64(j))
			u1 := shape_ring_u(repeats, sides, f64(j+1))
			faces[fi] = shape_make_quad(j, top_start+j, top_start+jn, jn, {u0, 0}, {u0, slant}, {u1, slant}, {u1, 0})
			fi += 1
		}
		for j in 0..<sides {
			jn := j + 1
			if jn == sides {
				jn = 0
			}
			faces[fi] = shape_make_tri(bottom_center, j, jn, {}, shape_flat_uv(points[j], false), shape_flat_uv(points[jn], false))
			fi += 1
		}
		for j in 0..<sides {
			jn := j + 1
			if jn == sides {
				jn = 0
			}
			faces[fi] = shape_make_tri(top_center, top_start+jn, top_start+j, {}, shape_flat_uv(points[top_start+jn], true), shape_flat_uv(points[top_start+j], true))
			fi += 1
		}
	} else if top_radius == 0 {
		// Cone with its tip at the top.
		center_bottom := sides
		tip := sides + 1
		for j in 0..<sides {
			phi := 2.0 * math.PI * f64(j) / f64(sides)
			points[j] = Point3{bottom_radius * math.cos(phi), -half_h, bottom_radius * math.sin(phi)}
		}
		points[center_bottom] = Point3{0, -half_h, 0}
		points[tip] = Point3{0, half_h, 0}
		fi := 0
		for j in 0..<sides {
			jn := j + 1
			if jn == sides {
				jn = 0
			}
			faces[fi] = shape_make_tri(j, tip, jn, {shape_ring_u(repeats, sides, f64(j)), 0},
				{shape_ring_u(repeats, sides, f64(j)+0.5), slant}, {shape_ring_u(repeats, sides, f64(j+1)), 0})
			fi += 1
		}
		for j in 0..<sides {
			jn := j + 1
			if jn == sides {
				jn = 0
			}
			faces[fi] = shape_make_tri(center_bottom, j, jn, {}, shape_flat_uv(points[j], false), shape_flat_uv(points[jn], false))
			fi += 1
		}
	} else {
		// Cone with its tip at the bottom.
		center_top := sides
		tip := sides + 1
		for j in 0..<sides {
			phi := 2.0 * math.PI * f64(j) / f64(sides)
			points[j] = Point3{top_radius * math.cos(phi), half_h, top_radius * math.sin(phi)}
		}
		points[center_top] = Point3{0, half_h, 0}
		points[tip] = Point3{0, -half_h, 0}
		fi := 0
		for j in 0..<sides {
			jn := j + 1
			if jn == sides {
				jn = 0
			}
			faces[fi] = shape_make_tri(tip, j, jn, {shape_ring_u(repeats, sides, f64(j)+0.5), 0},
				{shape_ring_u(repeats, sides, f64(j)), slant}, {shape_ring_u(repeats, sides, f64(j+1)), slant})
			fi += 1
		}
		for j in 0..<sides {
			jn := j + 1
			if jn == sides {
				jn = 0
			}
			faces[fi] = shape_make_tri(center_top, jn, j, {}, shape_flat_uv(points[jn], true), shape_flat_uv(points[j], true))
			fi += 1
		}
	}
	return value_shape_take(points, faces), true
}

compute_grid :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	width, wok := shape_input_number(inputs, 0)
	depth, dok := shape_input_number(inputs, 1)
	cols_raw, cok := shape_input_number(inputs, 2)
	rows_raw, rok := shape_input_number(inputs, 3)
	if !wok || !dok || !cok || !rok {
		err_set(err, "the width, depth, columns and rows must be numbers.")
		return Value{}, false
	}
	if width <= 0 || depth <= 0 {
		err_set(err, "the width and depth must be greater than zero.")
		return Value{}, false
	}
	cols_r := js_round(cols_raw)
	rows_r := js_round(rows_raw)
	if !is_finite_f64(cols_r) || !is_finite_f64(rows_r) || cols_r < 1 || rows_r < 1 {
		err_set(err, "the columns and rows must be at least 1.")
		return Value{}, false
	}
	if cols_r > f64(SHAPE_MAX_POINTS) || rows_r > f64(SHAPE_MAX_POINTS) {
		shape_too_many_points(err)
		return Value{}, false
	}
	cols := int(cols_r)
	rows := int(rows_r)
	if cols+1 > SHAPE_MAX_POINTS/(rows+1) {
		shape_too_many_points(err)
		return Value{}, false
	}
	point_count := (cols + 1) * (rows + 1)
	face_count := cols * rows
	points := make([]Point3, point_count)
	faces := make([]Face, face_count)
	for r in 0..=rows {
		z := depth * (f64(r)/f64(rows) - 0.5)
		row_start := r * (cols + 1)
		for c in 0..=cols {
			x := width * (f64(c)/f64(cols) - 0.5)
			points[row_start+c] = Point3{x, 0, z}
		}
	}
	fi := 0
	for r in 0..<rows {
		row0 := r * (cols + 1)
		row1 := (r + 1) * (cols + 1)
		v0 := depth * f64(rows-r) / f64(rows)
		v1 := depth * f64(rows-r-1) / f64(rows)
		for c in 0..<cols {
			u0 := width * f64(c) / f64(cols)
			u1 := width * f64(c+1) / f64(cols)
			faces[fi] = shape_make_quad(row0+c, row1+c, row1+c+1, row0+c+1, {u0, v0}, {u0, v1}, {u1, v1}, {u1, v0})
			fi += 1
		}
	}
	return value_shape_take(points, faces), true
}

compute_move :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	shape, sok := shape_input_shape(inputs, 0)
	if !sok {
		err_set(err, "the shape is not valid.")
		return Value{}, false
	}
	nums: [9]f64
	for i in 0..<9 {
		v, ok := shape_input_number(inputs, 1+i)
		if !ok {
			err_set(err, "the position, turn and size must be numbers.")
			return Value{}, false
		}
		nums[i] = v
	}
	neg := 0
	if nums[6] < 0 {
		neg += 1
	}
	if nums[7] < 0 {
		neg += 1
	}
	if nums[8] < 0 {
		neg += 1
	}
	flip := (neg % 2) == 1
	tr := shape_make_transform(nums[6], nums[7], nums[8], nums[3], nums[4], nums[5], nums[0], nums[1], nums[2])
	points: []Point3
	if len(shape.points) > 0 {
		points = make([]Point3, len(shape.points))
	} else {
		points = shape_empty_points()
	}
	for i in 0..<len(shape.points) {
		np := shape_apply_transform(tr, shape.points[i])
		if !point3_is_finite(np) {
			delete(points)
			err_set(err, "the moved shape has a point that is not finite.")
			return Value{}, false
		}
		points[i] = np
	}
	faces: []Face
	if len(shape.faces) > 0 {
		faces = make([]Face, len(shape.faces))
	} else {
		faces = shape_empty_faces()
	}
	for i in 0..<len(shape.faces) {
		if flip {
			faces[i] = shape_face_reversed(shape.faces[i])
		} else {
			faces[i] = shape.faces[i]
		}
	}
	return value_shape_take(points, faces), true
}

compute_repeat :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	shape, sok := shape_input_shape(inputs, 0)
	if !sok {
		err_set(err, "the shape is not valid.")
		return Value{}, false
	}
	nums: [8]f64
	for i in 0..<8 {
		v, ok := shape_input_number(inputs, 1+i)
		if !ok {
			err_set(err, "the count, adds, turns and size factor must be numbers.")
			return Value{}, false
		}
		nums[i] = v
	}
	count_r := js_round(nums[0])
	if !is_finite_f64(count_r) || count_r < 0 {
		err_set(err, "the count must be zero or more.")
		return Value{}, false
	}
	if count_r > f64(SHAPE_MAX_POINTS) {
		shape_too_many_points(err)
		return Value{}, false
	}
	count := int(count_r)
	if count == 0 {
		return value_shape_take(shape_empty_points(), shape_empty_faces()), true
	}
	n_pts := len(shape.points)
	n_faces := len(shape.faces)
	if n_pts > 0 && count > SHAPE_MAX_POINTS/n_pts {
		shape_too_many_points(err)
		return Value{}, false
	}
	if n_pts == 0 && n_faces == 0 {
		return value_shape_take(shape_empty_points(), shape_empty_faces()), true
	}
	total_faces_64 := i64(n_faces) * i64(count)
	if total_faces_64 > i64(max(int)) {
		err_set(err, "the shape has too many faces.")
		return Value{}, false
	}
	total_pts := n_pts * count
	total_faces := int(total_faces_64)
	points := make([]Point3, total_pts)
	faces: []Face
	if total_faces > 0 {
		faces = make([]Face, total_faces)
	} else {
		faces = shape_empty_faces()
	}
	add_x := nums[1]
	add_y := nums[2]
	add_z := nums[3]
	turn_x := nums[4]
	turn_y := nums[5]
	turn_z := nums[6]
	size_factor := nums[7]
	for k in 0..<count {
		base_pt := k * n_pts
		base_face := k * n_faces
		if k == 0 {
			copy(points[base_pt:base_pt+n_pts], shape.points)
			copy(faces[base_face:base_face+n_faces], shape.faces)
			continue
		}
		kf := f64(k)
		px := kf * add_x
		py := kf * add_y
		pz := kf * add_z
		tx := kf * turn_x
		ty := kf * turn_y
		tz := kf * turn_z
		scale := math.pow(size_factor, kf)
		if !is_finite_f64(px) || !is_finite_f64(py) || !is_finite_f64(pz) ||
			!is_finite_f64(tx) || !is_finite_f64(ty) || !is_finite_f64(tz) ||
			!is_finite_f64(scale) {
			delete(points)
			delete(faces)
			err_set(err, "the repeated shape has a point that is not finite.")
			return Value{}, false
		}
		flip := scale < 0
		tr := shape_make_transform(scale, scale, scale, tx, ty, tz, px, py, pz)
		for i in 0..<n_pts {
			np := shape_apply_transform(tr, shape.points[i])
			if !point3_is_finite(np) {
				delete(points)
				delete(faces)
				err_set(err, "the repeated shape has a point that is not finite.")
				return Value{}, false
			}
			points[base_pt+i] = np
		}
		for i in 0..<n_faces {
			nf := shape.faces[i]
			if flip {
				nf = shape_face_reversed(nf)
			}
			for c in 0..<nf.count {
				nf.corner[c] += base_pt
			}
			faces[base_face+i] = nf
		}
	}
	return value_shape_take(points, faces), true
}

compute_join :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	a, aok := shape_input_shape(inputs, 0)
	b, bok := shape_input_shape(inputs, 1)
	if !aok || !bok {
		err_set(err, "the shapes are not valid.")
		return Value{}, false
	}
	if len(a.points) > SHAPE_MAX_POINTS - len(b.points) {
		shape_too_many_points(err)
		return Value{}, false
	}
	if i64(len(a.faces)) + i64(len(b.faces)) > i64(max(int)) {
		err_set(err, "the shapes have too many faces.")
		return Value{}, false
	}
	point_count := len(a.points) + len(b.points)
	face_count := len(a.faces) + len(b.faces)
	points: []Point3
	if point_count > 0 {
		points = make([]Point3, point_count)
	} else {
		points = shape_empty_points()
	}
	copy(points[:len(a.points)], a.points)
	copy(points[len(a.points):], b.points)
	faces: []Face
	if face_count > 0 {
		faces = make([]Face, face_count)
	} else {
		faces = shape_empty_faces()
	}
	copy(faces[:len(a.faces)], a.faces)
	offset := len(a.points)
	for i in 0..<len(b.faces) {
		nf := b.faces[i]
		for c in 0..<nf.count {
			nf.corner[c] += offset
		}
		faces[len(a.faces)+i] = nf
	}
	return value_shape_take(points, faces), true
}

compute_bend_formula :: proc(inputs: []Value, node: ^Node, ctx: Compute_Context, err: ^Error) -> (Value, bool) {
	err_clear(err)
	shape, sok := shape_input_shape(inputs, 0)
	if !sok {
		err_set(err, "the shape is not valid.")
		return Value{}, false
	}
	formula_source := node_param_text_or(node, "formula", "[x, y, z]")
	if pv, ok := node_param_value(node, "formula"); ok && pv.kind == .Number {
		err_set(err, "The formula must be text.")
		return Value{}, false
	}
	once: Formula
	defer destroy_formula(&once)
	f, fok := formula_from(formula_source, ctx.data, &once, err)
	if !fok {
		return Value{}, false
	}
	if ctx.work != nil {
		// No part of a formula runs more than once for a point, so this is the most it can take.
		ctx.work^ = len(shape.points) * len(f.nodes)
		if ctx.work^ > ctx.work_left {
			err_set(err, "the formulas have too much to work out: use fewer points or a shorter formula.")
			return Value{}, false
		}
	}
	new_points: []Point3
	if len(shape.points) > 0 {
		new_points = make([]Point3, len(shape.points))
	} else {
		new_points = shape_empty_points()
	}
	count := len(shape.points)
	t := is_finite_f64(ctx.time) ? ctx.time : 0
	scope: Scope
	scope_set_slot_number(&scope, .T, t)
	scope_set_slot_number(&scope, .Count, f64(count))
	for i in 0..<count {
		p := shape.points[i]
		scope_set_slot_number(&scope, .X, p.x)
		scope_set_slot_number(&scope, .Y, p.y)
		scope_set_slot_number(&scope, .Z, p.z)
		scope_set_slot_number(&scope, .I, f64(i))
		res, eok := evaluate_formula_fast(f, &scope, err)
		if !eok {
			f_value_destroy(&res)
			delete(new_points)
			return Value{}, false
		}
		if res.kind != .List {
			f_value_destroy(&res)
			delete(new_points)
			err_set(err, "the formula must give a list of 3 numbers [x, y, z] for each point.")
			return Value{}, false
		}
		xs := f_value_list_data(&res)
		if len(xs) != 3 {
			f_value_destroy(&res)
			delete(new_points)
			err_set(err, "the formula must give a list of 3 numbers [x, y, z] for each point.")
			return Value{}, false
		}
		if !is_finite_f64(xs[0]) || !is_finite_f64(xs[1]) || !is_finite_f64(xs[2]) {
			f_value_destroy(&res)
			delete(new_points)
			err_set(err, "the formula gave a number that is not finite.")
			return Value{}, false
		}
		new_points[i] = Point3{xs[0], xs[1], xs[2]}
		f_value_destroy(&res)
	}
	faces: []Face
	if len(shape.faces) > 0 {
		faces = make([]Face, len(shape.faces))
		copy(faces, shape.faces)
	} else {
		faces = shape_empty_faces()
	}
	return value_shape_take(new_points, faces), true
}
