// SPDX-License-Identifier: GPL-2.0-or-later
package shapenodes

Type :: enum {
	Number,
	Boolean,
	Shape,
	Any,
}

Value_Kind :: enum {
	None,
	Number,
	Boolean,
	List,   // inside a formula only
	Shape,
}

SHAPE_MAX_POINTS :: 200000

Point3 :: struct {
	x, y, z: f64,
}

// A corner's place on the texture: one unit is one repeat, u to the right seen from outside, v up.
UV :: [2]f64

Face :: struct {
	count:  int,
	corner: [4]int,
	uv:     [4]UV,   // per corner, as a point on an edge or a seam has several
}

Shape :: struct {
	points: []Point3,
	faces:  []Face,
}

Value :: struct {
	kind:    Value_Kind,
	number:  f64,
	boolean: bool,
	list:    []f64,
	shape:   Shape,
}

type_label :: proc(t: Type) -> string {
	switch t {
	case .Number:
		return "number"
	case .Boolean:
		return "true/false"
	case .Shape:
		return "shape"
	case .Any:
		return "anything"
	}
	return ""
}

value_number :: proc "contextless" (n: f64) -> Value {
	return Value{kind = .Number, number = n}
}

value_boolean :: proc "contextless" (b: bool) -> Value {
	return Value{kind = .Boolean, boolean = b}
}

value_list_take :: proc(xs: []f64) -> Value {
	return Value{kind = .List, list = xs}
}

value_shape_take :: proc(points: []Point3, faces: []Face) -> Value {
	return Value{kind = .Shape, shape = Shape{points = points, faces = faces}}
}

value_clone :: proc(v: Value) -> Value {
	switch v.kind {
	case .None:
		return Value{}
	case .Number:
		return Value{kind = .Number, number = v.number}
	case .Boolean:
		return Value{kind = .Boolean, boolean = v.boolean}
	case .List:
		if v.list == nil {
			return Value{kind = .List, list = make([]f64, 0)}
		}
		out := make([]f64, len(v.list))
		copy(out, v.list)
		return Value{kind = .List, list = out}
	case .Shape:
		return Value{kind = .Shape, shape = shape_clone(v.shape)}
	}
	return Value{}
}

value_destroy :: proc(v: ^Value) {
	if v == nil {
		return
	}
	#partial switch v.kind {
	case .List:
		if v.list != nil {
			delete(v.list)
		}
	case .Shape:
		shape_destroy(&v.shape)
	}
	v^ = Value{}
}

is_valid_list :: proc(xs: []f64) -> bool {
	for x in xs {
		if !is_finite_f64(x) {
			return false
		}
	}
	return true
}

value_matches_type :: proc(v: Value, t: Type) -> bool {
	switch t {
	case .Number:
		return v.kind == .Number && is_finite_f64(v.number)
	case .Boolean:
		return v.kind == .Boolean
	case .Shape:
		return v.kind == .Shape && is_valid_shape(v.shape)
	case .Any:
		return true
	}
	return false
}

describe_value :: proc(v: Value) -> string {
	if v.kind == .None {
		return "nothing"
	}
	if v.kind == .Number && is_finite_f64(v.number) {
		return "a number"
	}
	if v.kind == .Boolean {
		return "true/false"
	}
	if v.kind == .List && is_valid_list(v.list) {
		return "a list"
	}
	if v.kind == .Shape && is_valid_shape(v.shape) {
		return "a shape"
	}
	return "something else"
}

shapes_equal :: proc(a, b: Shape) -> bool {
	return values_equal(Value{kind = .Shape, shape = a}, Value{kind = .Shape, shape = b})
}

values_equal :: proc(a, b: Value) -> bool {
	if a.kind != b.kind {
		return false
	}
	switch a.kind {
	case .None:
		return true
	case .Number:
		return a.number == b.number
	case .Boolean:
		return a.boolean == b.boolean
	case .List:
		if len(a.list) != len(b.list) {
			return false
		}
		for i in 0..<len(a.list) {
			if !(a.list[i] == b.list[i]) {
				return false
			}
		}
		return true
	case .Shape:
		if len(a.shape.points) != len(b.shape.points) {
			return false
		}
		for i in 0..<len(a.shape.points) {
			pa := a.shape.points[i]
			pb := b.shape.points[i]
			if pa.x != pb.x || pa.y != pb.y || pa.z != pb.z {
				return false
			}
		}
		if len(a.shape.faces) != len(b.shape.faces) {
			return false
		}
		for i in 0..<len(a.shape.faces) {
			fa := a.shape.faces[i]
			fb := b.shape.faces[i]
			if fa.count != fb.count {
				return false
			}
			for c in 0..<fa.count {
				if fa.corner[c] != fb.corner[c] || fa.uv[c] != fb.uv[c] {
					return false
				}
			}
		}
		return true
	}
	return false
}
