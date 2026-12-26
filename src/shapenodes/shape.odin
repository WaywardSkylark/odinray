// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

import "core:fmt"
import "core:strings"
import "src:lib/savefile"

shape_empty_points :: proc() -> []Point3 {
	buf := make([]Point3, 1)
	return buf[:0]
}

shape_empty_faces :: proc() -> []Face {
	buf := make([]Face, 1)
	return buf[:0]
}

shape_clone :: proc(s: Shape) -> Shape {
	points: []Point3
	if len(s.points) == 0 {
		if s.points != nil {
			points = shape_empty_points()
		}
	} else {
		points = make([]Point3, len(s.points))
		copy(points, s.points)
	}
	faces: []Face
	if len(s.faces) == 0 {
		if s.faces != nil {
			faces = shape_empty_faces()
		}
	} else {
		faces = make([]Face, len(s.faces))
		copy(faces, s.faces)
	}
	return Shape{points = points, faces = faces}
}

shape_destroy :: proc(s: ^Shape) {
	if s == nil {
		return
	}
	if s.points != nil {
		delete(s.points)
	}
	if s.faces != nil {
		delete(s.faces)
	}
	s^ = Shape{}
}

is_valid_shape :: proc(s: Shape) -> bool {
	if s.points == nil || s.faces == nil {
		return false
	}
	if len(s.points) > SHAPE_MAX_POINTS {
		return false
	}
	for p in s.points {
		if !is_finite_f64(p.x) || !is_finite_f64(p.y) || !is_finite_f64(p.z) {
			return false
		}
	}
	for f in s.faces {
		if f.count != 3 && f.count != 4 {
			return false
		}
		for c in 0..<f.count {
			idx := f.corner[c]
			if idx < 0 || idx >= len(s.points) {
				return false
			}
			if !is_finite_f64(f.uv[c].x) || !is_finite_f64(f.uv[c].y) {
				return false
			}
		}
	}
	return true
}

shape_to_obj :: proc(shape: Shape) -> string {
	sb := strings.builder_make()
	strings.write_string(&sb, "# OdinRay shape nodes\n")
	for p in shape.points {
		fmt.sbprintf(&sb, "v %.17g %.17g %.17g\n", p.x, p.y, p.z)
	}
	// Equal coordinates are written once; OBJ counts v from the bottom, as we do.
	seen := make(map[UV]int)
	defer delete(seen)
	numbers := make([][4]int, len(shape.faces))
	defer delete(numbers)
	for f, i in shape.faces {
		for c in 0 ..< f.count {
			number, known := seen[f.uv[c]]
			if !known {
				number = len(seen) + 1
				seen[f.uv[c]] = number
				fmt.sbprintf(&sb, "vt %.17g %.17g\n", f.uv[c].x, f.uv[c].y)
			}
			numbers[i][c] = number
		}
	}
	for f, i in shape.faces {
		strings.write_string(&sb, "f")
		for c in 0 ..< f.count do fmt.sbprintf(&sb, " %d/%d", f.corner[c] + 1, numbers[i][c])
		strings.write_string(&sb, "\n")
	}
	return builder_finish(&sb)
}

shape_save_obj :: proc(shape: Shape, path: string, err: ^Error) -> bool {
	err_clear(err)
	if !is_valid_shape(shape) {
		err_set(err, "the shape is not valid.")
		return false
	}
	if len(shape.faces) == 0 {
		err_set(err, "the shape is empty.")
		return false
	}
	text := shape_to_obj(shape)
	defer free_owned_string(text)
	if savefile.write(path, transmute([]byte)text) != nil {
		err_set(err, "could not write the shape file.")
		return false
	}
	return true
}
