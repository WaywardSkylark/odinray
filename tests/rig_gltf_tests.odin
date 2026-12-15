// SPDX-License-Identifier: GPL-2.0-or-later
package tests

import "core:encoding/base64"
import "core:math"
import "core:math/linalg"
import "core:os"
import "core:strings"
import "core:testing"
import "src:meshio"
import "src:scene"

@(test)
rig_gltf_reads_cesium_man :: proc(t: ^testing.T) {
	home := os.get_env("HOME", context.temp_allocator)
	path := strings.concatenate({home, "/.cache/odinray-demo/gltf/CesiumMan.gltf"}, context.temp_allocator)
	if !os.exists(path) do return
	m, ok, msg := meshio.load_gltf(path)
	defer scene.mesh_destroy(&m)
	testing.expectf(t, ok, "CesiumMan loads: %s", msg)
	if !ok do return
	testing.expectf(t, len(m.bones) == 19, "CesiumMan has 19 joints, got %d", len(m.bones))
	testing.expectf(t, len(m.skin) == len(m.positions), "one skin per point (%d vs %d)", len(m.skin), len(m.positions))
	bad_weights := 0
	for sk in m.skin {
		sum: f32
		for k in 0 ..< 4 do sum += sk.weight[k]
		if abs(sum - 1) > 1e-3 do bad_weights += 1
	}
	testing.expectf(t, bad_weights == 0, "weights sum to 1 (%d bad)", bad_weights)
	testing.expectf(t, len(m.frames) > 0, "animations baked some frames: %d", len(m.frames))
	testing.expectf(t, len(m.frame_names) == len(m.frames) + 1, "frame names aligned: %d names, %d frames", len(m.frame_names), len(m.frames))
	if len(m.frames) >= 2 {
		diff_rest := f32(0)
		diff_frames := f32(0)
		for p, pi in m.frames[0] do diff_rest = max(diff_rest, linalg.length(p - m.positions[pi]))
		for p, pi in m.frames[len(m.frames) - 1] do diff_frames = max(diff_frames, linalg.length(p - m.frames[0][pi]))
		testing.expectf(t, diff_rest > 1e-3 && diff_frames > 1e-3, "CesiumMan poses walk (rest %v, between frames %v)", diff_rest, diff_frames)
	}
	for b, i in m.bones {
		if b.parent >= 0 do testing.expectf(t, b.parent < i, "parents come first: bone %d parent %d", i, b.parent)
	}
	// Turning a bone moves weighted points in the rest shape.
	moved := false
	base := make([]scene.Vec3, len(m.positions))
	copy(base, m.positions[:])
	defer delete(base)
	quarter := linalg.quaternion_angle_axis_f32(0.5, {0, 1, 0})
	for &b in m.bones do b.turn = quarter
	scene.mesh_pose_update(&m)
	for p, i in m.positions {
		if linalg.length(m.posed[i] - p) > 1e-4 do moved = true
	}
	testing.expect(t, moved, "posing bones moves points")
}

@(private)
rig_gltf_box :: proc() -> scene.Mesh {
	m := scene.mesh_box({2, 2, 2})
	// Two groups so the skin has to be shared across primitives.
	for g in m.groups do delete(g)
	clear(&m.groups)
	append(&m.groups, strings.clone("A"), strings.clone("B"))
	for &f, fi in m.faces do f.group = u16(fi % 2)
	append(&m.bones,
		scene.Mesh_Bone{name = strings.clone("root"), parent = -1, rest = linalg.matrix4_translate(scene.Vec3{1, 0, 0}), turn = 1},
		scene.Mesh_Bone{name = strings.clone("tip"), parent = 0, rest = linalg.matrix4_translate(scene.Vec3{1, 1, 0}), turn = 1})
	for p, pi in m.positions {
		sk: scene.Mesh_Skin
		if pi % 2 == 0 {
			sk = scene.Mesh_Skin{bone = {0, 1, 0, 0}, weight = {0.25, 0.75, 0, 0}}
		} else {
			sk = scene.Mesh_Skin{bone = {1, 0, 0, 0}, weight = {1, 0, 0, 0}}
		}
		append(&m.skin, sk)
	}
	return m
}

@(private)
rig_gltf_mat_near :: proc(a, b: scene.Mat4, eps: f32 = 1e-4) -> bool {
	for c in 0 ..< 4 do for r in 0 ..< 4 do if abs(a[c][r] - b[c][r]) > eps do return false
	return true
}


@(private)
rig_put_u16 :: proc(buf: ^[dynamic]u8, v: u16) {
	append(buf, u8(v), u8(v >> 8))
}

@(private)
rig_put_u32 :: proc(buf: ^[dynamic]u8, v: u32) {
	append(buf, u8(v), u8(v >> 8), u8(v >> 16), u8(v >> 24))
}

@(private)
rig_put_f32 :: proc(buf: ^[dynamic]u8, v: f32) {
	rig_put_u32(buf, transmute(u32)v)
}

@(private)
rig_identity :: proc() -> scene.Mat4 {
	m: scene.Mat4
	for i in 0 ..< 4 do m[i][i] = 1
	return m
}

@(private)
rig_base64 :: proc(buf: []u8) -> string {
	s, _ := base64.encode(buf, base64.ENC_TABLE, context.temp_allocator)
	return s
}

@(private)
rig_basic_skinned_json :: proc() -> string {
	buf: [dynamic]u8
	buf.allocator = context.temp_allocator
	// positions
	for p in ([3][3]f32{{0,0,0},{1,0,0},{0,1,0}}) {
		rig_put_f32(&buf, p[0]); rig_put_f32(&buf, p[1]); rig_put_f32(&buf, p[2])
	}
	// JOINTS_0 u16: all bone 0
	for _ in 0 ..< 3 {
		for _ in 0 ..< 4 do rig_put_u16(&buf, 0)
	}
	// WEIGHTS_0: all 1 on bone 0
	for _ in 0 ..< 3 {
		rig_put_f32(&buf, 1); rig_put_f32(&buf, 0); rig_put_f32(&buf, 0); rig_put_f32(&buf, 0)
	}
	// inverseBindMatrices: translate(-1, 0, 0), so rest = meshWorld * translate(1,0,0) = translate(1,2,0)
	ibm := rig_identity()
	ibm[3][0] = -1
	for c in 0 ..< 4 do for r in 0 ..< 4 do rig_put_f32(&buf, ibm[c][r])
	b64 := rig_base64(buf[:])
	return strings.concatenate({`{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0,1]}],"nodes":[{"mesh":0,"skin":0,"name":"Mesh","translation":[0,2,0]},{"name":"Joint","translation":[1,2,0]}],"meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0,"JOINTS_0":1,"WEIGHTS_0":2}}]}],"skins":[{"joints":[1],"inverseBindMatrices":3}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},{"bufferView":1,"componentType":5123,"count":3,"type":"VEC4"},{"bufferView":2,"componentType":5126,"count":3,"type":"VEC4"},{"bufferView":3,"componentType":5126,"count":1,"type":"MAT4"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":24},{"buffer":0,"byteOffset":60,"byteLength":48},{"buffer":0,"byteOffset":108,"byteLength":64}],"buffers":[{"byteLength":172,"uri":"data:application/octet-stream;base64,`, b64, `"}]}`}, context.temp_allocator)
}

@(private)
rig_weights_json :: proc() -> string {
	buf: [dynamic]u8
	buf.allocator = context.temp_allocator
	for p in ([3][3]f32{{0,0,0},{1,0,0},{0,1,0}}) {
		rig_put_f32(&buf, p[0]); rig_put_f32(&buf, p[1]); rig_put_f32(&buf, p[2])
	}
	// JOINTS_0 u8, 3 vertices
	j0 := [3][4]u8{{0,1,0,1},{0,5,1,1},{0,1,0,0}}
	for row in j0 do for v in row do append(&buf, v)
	// WEIGHTS_0 float, with a NaN and a bad joint index
	w0 := [3][4]f32{{0.1,0.2,0.3,0.4},{0.5,0.3,transmute(f32)u32(0x7fc00000),0.2},{0.5,0.5,0,0}}
	for row in w0 do for v in row do rig_put_f32(&buf, v)
	// JOINTS_1 u16
	j1 := [3][4]u16{{0,1,0,0},{0,0,0,0},{0,0,0,0}}
	for row in j1 do for v in row do rig_put_u16(&buf, v)
	// WEIGHTS_1 normalized u16 (0.5)
	w1 := [3][4]u16{{32768,0,0,0},{0,0,0,0},{0,0,0,0}}
	for row in w1 do for v in row do rig_put_u16(&buf, v)
	// 2 inverse bind matrices, identity
	for _ in 0 ..< 2 do for c in 0 ..< 4 do for r in 0 ..< 4 do rig_put_f32(&buf, (1 if c == r else 0))
	b64 := rig_base64(buf[:])
	return strings.concatenate({`{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0,1,2]}],"nodes":[{"mesh":0,"skin":0,"name":"Mesh"},{"name":"A"},{"name":"B"}],"meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0,"JOINTS_0":1,"WEIGHTS_0":2,"JOINTS_1":3,"WEIGHTS_1":4}}]}],"skins":[{"joints":[1,2],"inverseBindMatrices":5}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},{"bufferView":1,"componentType":5121,"count":3,"type":"VEC4"},{"bufferView":2,"componentType":5126,"count":3,"type":"VEC4"},{"bufferView":3,"componentType":5123,"count":3,"type":"VEC4"},{"bufferView":4,"componentType":5123,"count":3,"type":"VEC4","normalized":true},{"bufferView":5,"componentType":5126,"count":2,"type":"MAT4"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":12},{"buffer":0,"byteOffset":48,"byteLength":48},{"buffer":0,"byteOffset":96,"byteLength":24},{"buffer":0,"byteOffset":120,"byteLength":24},{"buffer":0,"byteOffset":144,"byteLength":128}],"buffers":[{"byteLength":272,"uri":"data:application/octet-stream;base64,`, b64, `"}]}`}, context.temp_allocator)
}

@(private)
rig_anim_json :: proc(duration: f32) -> string {
	buf: [dynamic]u8
	buf.allocator = context.temp_allocator
	for p in ([3][3]f32{{0,0,0},{1,0,0},{0,1,0}}) {
		rig_put_f32(&buf, p[0]); rig_put_f32(&buf, p[1]); rig_put_f32(&buf, p[2])
	}
	for _ in 0 ..< 3 {
		for _ in 0 ..< 4 do rig_put_u16(&buf, 0)
	}
	for _ in 0 ..< 3 {
		rig_put_f32(&buf, 1); rig_put_f32(&buf, 0); rig_put_f32(&buf, 0); rig_put_f32(&buf, 0)
	}
	// IBM identity at offset 108
	for c in 0 ..< 4 do for r in 0 ..< 4 do rig_put_f32(&buf, (1 if c == r else 0))
	// animation times at offset 172
	rig_put_f32(&buf, 0); rig_put_f32(&buf, duration)
	// rotation values at offset 180: identity then 90 deg around z
	for q in ([2][4]f32{{0,0,0,1},{0,0,f32(math.sin(math.PI / 4)),f32(math.cos(math.PI / 4))}}) {
		for v in q do rig_put_f32(&buf, v)
	}
	b64 := rig_base64(buf[:])
	return strings.concatenate({`{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0,1]}],"nodes":[{"mesh":0,"skin":0,"name":"Mesh"},{"name":"Joint"}],"meshes":[{"name":"Tri","primitives":[{"attributes":{"POSITION":0,"JOINTS_0":1,"WEIGHTS_0":2}}]}],"skins":[{"joints":[1],"inverseBindMatrices":3}],"animations":[{"name":"Walk","channels":[{"sampler":0,"target":{"node":1,"path":"rotation"}}],"samplers":[{"input":4,"output":5,"interpolation":"LINEAR"}]}],"accessors":[{"bufferView":0,"componentType":5126,"count":3,"type":"VEC3"},{"bufferView":1,"componentType":5123,"count":3,"type":"VEC4"},{"bufferView":2,"componentType":5126,"count":3,"type":"VEC4"},{"bufferView":3,"componentType":5126,"count":1,"type":"MAT4"},{"bufferView":4,"componentType":5126,"count":2,"type":"SCALAR"},{"bufferView":5,"componentType":5126,"count":2,"type":"VEC4"}],"bufferViews":[{"buffer":0,"byteOffset":0,"byteLength":36},{"buffer":0,"byteOffset":36,"byteLength":24},{"buffer":0,"byteOffset":60,"byteLength":48},{"buffer":0,"byteOffset":108,"byteLength":64},{"buffer":0,"byteOffset":172,"byteLength":8},{"buffer":0,"byteOffset":180,"byteLength":32}],"buffers":[{"byteLength":212,"uri":"data:application/octet-stream;base64,`, b64, `"}]}`}, context.temp_allocator)
}

@(test)
rig_gltf_write_read_keeps_bones_rest_and_skin :: proc(t: ^testing.T) {
	m := rig_gltf_box()
	defer scene.mesh_destroy(&m)
	// A pose must not affect the exported rest shape.
	quarter := linalg.quaternion_angle_axis_f32(0.5, {0, 0, 1})
	m.bones[1].turn = quarter
	scene.mesh_pose_update(&m)
	// An animation frame (baked or kept from a pose) must survive the save.
	kept: [dynamic]scene.Vec3
	for p in m.positions do append(&kept, p + scene.Vec3{0, 0.25, 0})
	append(&m.frames, kept)
	bytes, ok, msg := meshio.write_glb(m)
	defer delete(bytes)
	testing.expectf(t, ok, "rigged glb writes: %s", msg)
	if !ok do return
	back, rok, rmsg := meshio.read_gltf_bytes(bytes, "")
	defer scene.mesh_destroy(&back)
	testing.expectf(t, rok, "rigged glb reads: %s", rmsg)
	if !rok do return
	testing.expectf(t, len(back.bones) == 2, "bone count: %d", len(back.bones))
	testing.expectf(t, len(back.skin) == len(back.positions), "skin per point: %v vs %v", len(back.skin), len(back.positions))
	if len(back.bones) == 2 {
		testing.expect(t, back.bones[0].name == "root" && back.bones[0].parent == -1, "root bone kept")
		testing.expect(t, back.bones[1].name == "tip" && back.bones[1].parent == 0, "child bone kept")
		testing.expect(t, rig_gltf_mat_near(back.bones[0].rest, m.bones[0].rest), "root rest kept")
		testing.expect(t, rig_gltf_mat_near(back.bones[1].rest, m.bones[1].rest), "tip rest kept")
	}
	// Rest points, not the posed ones. Flat faces split points on export, so match by position.
	source_of := make([]int, len(back.positions))
	defer delete(source_of)
	rest_ok := true
	bad := 0
	for p, pi in back.positions {
		found := -1
		for q, qi in m.positions do if linalg.length(p - q) < 1e-4 {
			found = qi
			break
		}
		if found < 0 {
			rest_ok = false
			continue
		}
		source_of[pi] = found
		orig := m.skin[found]
		sk := back.skin[pi]
		total: f32
		for k in 0 ..< 4 do total += sk.weight[k]
		if abs(total - 1) > 1e-3 do bad += 1
		for k in 0 ..< 4 do if abs(sk.weight[k] - orig.weight[k]) > 1e-4 do bad += 1
	}
	testing.expect(t, rest_ok, "rest shape written, not the posed shape")
	testing.expectf(t, bad == 0, "skin weights survive (%d differences)", bad)
	frame_ok := len(back.frames) == 1
	if frame_ok do for p, pi in back.frames[0] do if linalg.length(p - (back.positions[pi] + scene.Vec3{0, 0.25, 0})) > 1e-4 do frame_ok = false
	testing.expect(t, frame_ok, "animation frames are kept on a rigged export, and the pose is not one of them")

	// Turning the imported child bone moves its weighted points as the source did.
	back.bones[1].turn = quarter
	scene.mesh_pose_update(&back)
	moved_ok := len(back.posed) == len(back.positions)
	if moved_ok {
		for p, pi in back.posed {
			si := source_of[pi]
			if si < 0 || linalg.length(p - m.posed[si]) > 1e-3 {
				moved_ok = false
				break
			}
		}
	}
	testing.expect(t, moved_ok, "posed bones move the imported points like the source")
}

@(test)
rig_gltf_save_scene_meshes_writes_side_glb_and_keeps_user_file :: proc(t: ^testing.T) {
	dir := os.temp_directory(context.temp_allocator) or_else ""
	base := strings.concatenate({dir, "/odinray-rig-save"}, context.temp_allocator)
	scene_path := strings.concatenate({base, ".odinray"}, context.temp_allocator)
	user_obj := strings.concatenate({base, "-user.obj"}, context.temp_allocator)
	side_glb := strings.concatenate({base, "-mesh1.glb"}, context.temp_allocator)
	defer os.remove(scene_path); defer os.remove(user_obj); defer os.remove(side_glb)
	user_data := "# a user's model that must not be overwritten\n"
	_ = os.write_entire_file(user_obj, transmute([]u8)string(user_data))
	m := rig_gltf_box()
	m.source = user_obj
	m.saved = m.version - 1
	s: scene.Scene
	defer scene.destroy(&s)
	s.camera = scene.Camera{target = {0, 0, 0}, yaw = 0, pitch = 0, distance = 5, fov_y = 0.7}
	id := scene.add_mesh(&s, m)
	scene.add_node(&s, "Rig", scene.Shape(scene.Mesh_Ref{mesh = id}), {0, 0, 0}, 0)
	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "scene mesh saves")
	testing.expect(t, os.exists(side_glb), "rigged mesh saved as side glb")
	after_user, _ := os.read_entire_file(user_obj, context.temp_allocator)
	testing.expect(t, string(after_user) == user_data, "user's OBJ file untouched")
	mesh := scene.find_mesh(&s, id)
	testing.expectf(t, same_path(mesh.source, side_glb), "mesh source points at side glb: %s", mesh.source)
	back, ok, msg := meshio.load_gltf(side_glb)
	defer scene.mesh_destroy(&back)
	testing.expectf(t, ok && len(back.bones) == 2 && len(back.skin) == len(back.positions), "saved rigged glb loads back rigged: %s", msg)

	// A user's .glb is protected the same way.
	user_glb := strings.concatenate({base, "-user.glb"}, context.temp_allocator)
	side_glb2 := strings.concatenate({base, "-mesh2.glb"}, context.temp_allocator)
	defer os.remove(user_glb); defer os.remove(side_glb2)
	user_glb_data := "not written by odinray"
	_ = os.write_entire_file(user_glb, transmute([]u8)string(user_glb_data))
	m2 := rig_gltf_box()
	m2.source = user_glb
	m2.saved = m2.version - 1
	id2 := scene.add_mesh(&s, m2)
	scene.add_node(&s, "Rig2", scene.Shape(scene.Mesh_Ref{mesh = id2}), {0, 0, 0}, 0)
	testing.expect(t, meshio.save_scene_meshes(&s, scene_path), "second rigged mesh saves")
	after_glb, _ := os.read_entire_file(user_glb, context.temp_allocator)
	testing.expect(t, string(after_glb) == user_glb_data, "user's GLB untouched")
	after_glb2, _ := os.read_entire_file(user_glb, context.temp_allocator)
	_ = after_glb2
	testing.expect(t, os.exists(side_glb2), "second rigged mesh got its own side glb")
	back2, ok2, _ := meshio.load_gltf(side_glb2)
	scene.mesh_destroy(&back2)
	testing.expect(t, ok2, "second side glb loads")
}


@(test)
rig_gltf_rest_agrees_with_baked_node_transforms_and_bone_turn :: proc(t: ^testing.T) {
	json := rig_basic_skinned_json()
	m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)json, "")
	defer scene.mesh_destroy(&m)
	testing.expectf(t, ok, "basic skinned gltf loads: %s", msg)
	if !ok do return
	testing.expectf(t, len(m.bones) == 1 && m.bones[0].name == "Joint" && m.bones[0].parent == -1, "one root bone")
	testing.expect(t, len(m.skin) == 3 && m.skin[0].weight[0] == 1, "one skin entry per point")
	// Mesh node translated by (0,2,0); baked rest point 0 is (0,2,0). Joint world is (1,2,0).
	testing.expectf(t, linalg.length(m.positions[0] - scene.Vec3{0, 2, 0}) < 1e-4, "baked rest point: %v", m.positions[0])
	rest := m.bones[0].rest
	testing.expectf(t, linalg.length(scene.Vec3{rest[3][0], rest[3][1], rest[3][2]} - scene.Vec3{1, 2, 0}) < 1e-4, "bone rest in the mesh's baked space: %v", rest)
	quarter := linalg.quaternion_angle_axis_f32(math.PI / 2, {0, 0, 1})
	m.bones[0].turn = quarter
	scene.mesh_pose_update(&m)
	testing.expectf(t, linalg.length(m.posed[0] - scene.Vec3{1, 1, 0}) < 1e-3, "turning the bone moves the point about the transformed joint: %v", m.posed[0])
	testing.expectf(t, linalg.length(m.posed[1] - scene.Vec3{1, 2, 0}) < 1e-3, "point at the bone origin stays: %v", m.posed[1])
}

@(test)
rig_gltf_skins_keep_four_weights_and_drop_bad_ones :: proc(t: ^testing.T) {
	json := rig_weights_json()
	m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)json, "")
	defer scene.mesh_destroy(&m)
	testing.expectf(t, ok, "multi-set skinned gltf loads: %s", msg)
	if !ok do return
	testing.expect(t, len(m.bones) == 2 && m.bones[0].name == "A" && m.bones[1].name == "B", "joint names kept")
	testing.expect(t, len(m.skin) == 3, "skin per vertex")
	if len(m.skin) != 3 do return
	for sk, si in m.skin {
		total: f32
		for k in 0 ..< 4 do total += sk.weight[k]
		testing.expectf(t, abs(total - 1) < 1e-4, "point %d weights sum to 1: %v", si, total)
	}
	// Vertex 0: 5 influences across two sets; the 0.1 one is dropped and the rest normalised.
	s0 := m.skin[0]
	testing.expectf(t, s0.bone == [4]u16{1, 0, 1, 0}, "top four keep their original order: %v", s0.bone)
	testing.expectf(t, abs(s0.weight[0] - 0.2 / 1.4000076) < 1e-4 && abs(s0.weight[3] - 0.5000076 / 1.4000076) < 1e-4, "top four normalised: %v", s0.weight)
	// Vertex 1: invalid joint index 5 and a NaN weight are dropped; the remaining two are normalised.
	s1 := m.skin[1]
	testing.expectf(t, s1.bone[0] == 0 && s1.bone[1] == 1 && s1.weight[2] == 0 && s1.weight[3] == 0, "bad joint/NaN dropped: %v %v", s1.bone, s1.weight)
	testing.expectf(t, abs(s1.weight[0] - 0.5 / 0.7) < 1e-4 && abs(s1.weight[1] - 0.2 / 0.7) < 1e-4, "remaining weights normalised: %v", s1.weight)
	// Vertex 2: ordinary two-bone weights.
	testing.expectf(t, m.skin[2].bone[0] == 0 && m.skin[2].bone[1] == 1 && abs(m.skin[2].weight[0] - 0.5) < 1e-4, "two weights kept")
}

@(test)
rig_gltf_bakes_skinned_animation_at_15hz_with_cap :: proc(t: ^testing.T) {
	json := rig_anim_json(1.0)
	m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)json, "")
	defer scene.mesh_destroy(&m)
	testing.expectf(t, ok, "animated skinned gltf loads: %s", msg)
	if !ok do return
	testing.expectf(t, len(m.frames) == 16, "1 second at 15 per second gives 16 samples: %d", len(m.frames))
	testing.expectf(t, len(m.frame_names) == len(m.frames) + 1, "base plus one name per sample")
	if len(m.frame_names) == len(m.frames) + 1 {
		testing.expect(t, m.frame_names[0] == "base" && m.frame_names[1] == "Walk 0" && m.frame_names[16] == "Walk 15", "frame names use animation name and index")
	}
	if len(m.frames) == 16 {
		testing.expectf(t, linalg.length(m.frames[0][1] - scene.Vec3{1, 0, 0}) < 1e-3, "first sample is unrotated: %v", m.frames[0][1])
		testing.expectf(t, linalg.length(m.frames[15][1] - scene.Vec3{0, 1, 0}) < 1e-3, "last sample is a quarter turn: %v", m.frames[15][1])
		testing.expectf(t, linalg.length(m.positions[1] - scene.Vec3{1, 0, 0}) < 1e-4, "rest positions stay untouched")
	}

	// A huge duration must cap the number of baked poses.
	big := rig_anim_json(1000.0)
	bm, bok, bmsg := meshio.read_gltf_bytes(transmute([]u8)big, "")
	defer scene.mesh_destroy(&bm)
	testing.expectf(t, bok, "long animation still loads: %s", bmsg)
	if bok {
		testing.expectf(t, len(bm.frames) == 512, "animation frame cap applied: %d", len(bm.frames))
		testing.expectf(t, len(bm.frame_names) == 513, "capped frames still have names")
	}
}

@(test)
rig_gltf_malformed_skins_fail_cleanly :: proc(t: ^testing.T) {
	basic := rig_basic_skinned_json()
	bad_joints, _ := strings.replace_all(basic, `"JOINTS_0":1`, `"JOINTS_0":99`, context.temp_allocator)
	if m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)bad_joints, ""); testing.expectf(t, !ok && msg != "", "bad JOINTS accessor refused: %s", msg) {
		scene.mesh_destroy(&m)
	}
	no_ibm, _ := strings.replace_all(basic, `,"inverseBindMatrices":3`, ``, context.temp_allocator)
	if m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)no_ibm, ""); testing.expectf(t, !ok && msg != "", "missing IBM refused: %s", msg) {
		scene.mesh_destroy(&m)
	}
	cycle_json, _ := strings.replace_all(basic,
		`"nodes":[{"mesh":0,"skin":0,"name":"Mesh","translation":[0,2,0]},{"name":"Joint","translation":[1,2,0]}]`,
		`"nodes":[{"mesh":0,"skin":0,"name":"Mesh"},{"name":"Joint","children":[1]}]`,
		context.temp_allocator)
	cycle_json, _ = strings.replace_all(cycle_json, `"scenes":[{"nodes":[0,1]}]`, `"scenes":[{"nodes":[0]}]`, context.temp_allocator)
	if m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)cycle_json, ""); testing.expectf(t, !ok && msg != "", "joint cycle refused: %s", msg) {
		scene.mesh_destroy(&m)
	}
	big_joints := strings.builder_make(context.temp_allocator)
	strings.write_string(&big_joints, `{"joints":[`)
	for i in 0 ..< 5000 {
		if i > 0 do strings.write_byte(&big_joints, ',')
		strings.write_byte(&big_joints, '1')
	}
	strings.write_string(&big_joints, `],"inverseBindMatrices":3}`)
	huge, _ := strings.replace_all(basic, `{"joints":[1],"inverseBindMatrices":3}`, strings.to_string(big_joints), context.temp_allocator)
	if m, ok, msg := meshio.read_gltf_bytes(transmute([]u8)huge, ""); testing.expectf(t, !ok && msg != "", "huge joint count refused: %s", msg) {
		scene.mesh_destroy(&m)
	}
}
