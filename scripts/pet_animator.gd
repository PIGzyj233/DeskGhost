class_name PetAnimator
extends RefCounted

# All finger bones are intentionally excluded because 00_ghost_pet.vrm thumb distal weights extend downward.
const CONTROLLED_BONES := [
	"Hips",
	"Spine",
	"Chest",
	"UpperChest",
	"Neck",
	"Head",
	"LeftShoulder",
	"LeftUpperArm",
	"LeftLowerArm",
	"LeftHand",
	"RightShoulder",
	"RightUpperArm",
	"RightLowerArm",
	"RightHand",
]

const ARM_BONES := {
	"LeftShoulder": true,
	"LeftUpperArm": true,
	"LeftLowerArm": true,
	"LeftHand": true,
	"RightShoulder": true,
	"RightUpperArm": true,
	"RightLowerArm": true,
	"RightHand": true,
}

const POSE_SMOOTH_SPEED := 11.0
const LOOK_SMOOTH_SPEED := 8.5

const MAX_YAW_DEG := 24.0
const MAX_PITCH_DEG := 15.0

# Measured eye oval bounds in 00_ghost_pet.vrm skeleton/avatar space (height = 1.0).
const EYE_CENTER_X := 0.0755
const EYE_CENTER_Y := 0.7250
const EYE_HALF_W := 0.0500
const EYE_HALF_H := 0.0475
const EYE_NORMAL_OFFSET := 0.0036
const EYE_GRID_COLS := 14
const EYE_GRID_ROWS := 10
const EYE_TEX_SIZE := 128

# Contiguous rotated face-island rect in 00_ghost_pet.vrm 1024x1024 albedo/normal maps:
# +x goes downward (upper lip -> chin), +y goes right-to-left on screen (+X -> -X).
const MOUTH_UV_RECT := Rect2i(805, 640, 28, 46)

const MOUTH_MIN_HOLD_SEC := 0.65
const SING_MOUTH_MIN_HOLD_SEC := 0.30
const BLINK_MIN_INTERVAL := 3.2
const BLINK_MAX_INTERVAL := 6.0
const BLINK_DURATION := 0.15
const DOUBLE_BLINK_CHANCE := 0.14
const WINK_DURATION := 0.52
const WINK_COOLDOWN := 9.0
const WINK_CHANCE := 0.18
const HAPPY_DURATION := 1.05
const HAPPY_COOLDOWN := 8.0

var mode: String = "idle"
var has_eye_overlay: bool = false
var has_mouth_overlay: bool = false

var _skeleton: Skeleton3D = null
var _head_idx: int = -1
var _bone_info: Dictionary = {} # bone_name -> {idx, rest_rot, g_basis, g_basis_inv}
var _current_deg: Dictionary = {} # bone_name -> Vector3

var _time: float = 0.0
var _smooth_look := Vector2.ZERO
var _click_index: int = 0
var _active_side: float = -1.0 # -1 right hand, +1 left hand
var _left_tap: float = 0.0
var _right_tap: float = 0.0
var _sing_pulse: float = 0.0
var _drum_cymbal_left: float = 0.0
var _drum_cymbal_right: float = 0.0
var _activity: float = 0.0
var _mouth_burst: float = 0.0
var _mouth_hold_left: float = 0.0
var _idle_mouth: String = "smile"
var _idle_mouth_timer: float = 8.0
var _current_mouth: String = "smile"
var _applied_mouth: String = ""

var _rng := RandomNumberGenerator.new()
var _face_attachment: BoneAttachment3D = null
var _left_eye_mat: StandardMaterial3D = null
var _right_eye_mat: StandardMaterial3D = null
var _face_mat: StandardMaterial3D = null
var _albedo_img: Image = null
var _albedo_tex: ImageTexture = null
var _native_normal_tex: Texture2D = null
var _flat_mouth_normal_tex: ImageTexture = null
var _closed_tex: ImageTexture = null
var _wink_tex: ImageTexture = null
var _mouth_patches: Dictionary = {} # state -> Image matching MOUTH_UV_RECT.size
var _blink_timer: float = 3.6
var _blink_elapsed: float = -1.0
var _double_blink_queued: bool = false
var _wink_remaining: float = 0.0
var _wink_left_eye: bool = true
var _wink_cooldown_left: float = 2.5
var _happy_remaining: float = 0.0
var _happy_cooldown_left: float = 3.0
var _left_eye_alpha: float = 0.0
var _right_eye_alpha: float = 0.0


func _init() -> void:
	_rng.randomize()


func bind(wrapper: Node3D, initial_mode: String) -> void:
	_clear_eye_overlay()
	_bone_info.clear()
	_current_deg.clear()
	_skeleton = VrmLoader.find_skeleton(wrapper)
	_head_idx = -1
	mode = initial_mode if ClickStore.VALID_STAGE_MODES.has(initial_mode) else "idle"
	_left_tap = 0.0
	_right_tap = 0.0
	_sing_pulse = 0.0
	_drum_cymbal_left = 0.0
	_drum_cymbal_right = 0.0
	_activity = 0.0
	_mouth_burst = 0.0
	_mouth_hold_left = 0.0
	_idle_mouth = "smile"
	_idle_mouth_timer = _rng.randf_range(7.0, 12.0)
	_current_mouth = "open_small" if mode == "sing" else "smile"
	_applied_mouth = ""
	_smooth_look = Vector2.ZERO
	_blink_elapsed = -1.0
	_double_blink_queued = false
	_wink_remaining = 0.0
	_wink_left_eye = true
	_happy_remaining = 0.0
	_left_eye_alpha = 1.0 if mode == "sing" else 0.0
	_right_eye_alpha = _left_eye_alpha
	_blink_timer = _rng.randf_range(BLINK_MIN_INTERVAL, BLINK_MAX_INTERVAL)

	if _skeleton == null:
		return

	_skeleton.reset_bone_poses()
	for bone_name in CONTROLLED_BONES:
		var idx := _skeleton.find_bone(bone_name)
		if idx < 0:
			continue
		var g_basis := _skeleton.get_bone_global_rest(idx).basis.orthonormalized()
		var rest_rot := _skeleton.get_bone_rest(idx).basis.get_rotation_quaternion()
		_bone_info[bone_name] = {
			"idx": idx,
			"rest_rot": rest_rot,
			"g_basis": g_basis,
			"g_basis_inv": g_basis.inverse(),
		}
		_current_deg[bone_name] = Vector3.ZERO
	_head_idx = _skeleton.find_bone("Head")

	if bool(wrapper.get_meta(&"is_xiaoyun", false)) and _head_idx >= 0:
		var mesh_inst := _find_first_mesh(wrapper)
		if mesh_inst != null and mesh_inst.mesh != null and mesh_inst.mesh.get_blend_shape_count() == 0:
			_setup_eye_overlay(mesh_inst)

	snap_to_current_pose(Vector2.ZERO)


func set_mode(new_mode: String) -> void:
	var normalized := new_mode if ClickStore.VALID_STAGE_MODES.has(new_mode) else "idle"
	if mode == normalized:
		return
	mode = normalized
	if mode == "sing":
		_wink_remaining = 0.0
		_blink_elapsed = -1.0
		_double_blink_queued = false
		_current_mouth = "open_small"
		_mouth_hold_left = SING_MOUTH_MIN_HOLD_SEC
	else:
		_happy_remaining = 0.0
		_current_mouth = _idle_mouth
		_mouth_hold_left = 0.4


func trigger_click(button_code: String) -> void:
	_click_index += 1
	_active_side = -_active_side
	_activity = minf(1.8, _activity + 0.22)
	_mouth_burst = 0.78
	if mode == "sing":
		_sing_pulse = 1.0
		if has_eye_overlay and _happy_cooldown_left <= 0.0 and _rng.randf() <= 0.25:
			_happy_remaining = 0.90
			_happy_cooldown_left = 6.5
		return

	var is_cymbal := (mode == "drums") and (button_code == "R" or _click_index % 4 == 0)
	if _active_side < 0.0:
		_right_tap = 1.0
		_drum_cymbal_right = 1.0 if is_cymbal else 0.0
	else:
		_left_tap = 1.0
		_drum_cymbal_left = 1.0 if is_cymbal else 0.0

	if not has_eye_overlay:
		return
	if _activity >= 1.25 and _happy_remaining <= 0.0 and _happy_cooldown_left <= 0.0:
		_happy_remaining = HAPPY_DURATION
		_happy_cooldown_left = HAPPY_COOLDOWN
		_wink_remaining = 0.0
		_blink_elapsed = -1.0
		return
	if _blink_elapsed < 0.0 and _wink_remaining <= 0.0 and _happy_remaining <= 0.0 and _wink_cooldown_left <= 0.0:
		if _rng.randf() <= WINK_CHANCE:
			_wink_remaining = WINK_DURATION
			_wink_left_eye = _rng.randf() <= 0.75
			_wink_cooldown_left = WINK_COOLDOWN


func snap_to_current_pose(raw_look: Vector2) -> void:
	_smooth_look = _soft_clamp_look(raw_look)
	var targets := _compute_target_pose(_smooth_look)
	for bone_name in _bone_info.keys():
		_current_deg[bone_name] = targets.get(bone_name, Vector3.ZERO)
	_apply_current_pose()
	_sync_face_materials()


func set_expression_preview(eye_state: String, mouth_state: String = "") -> void:
	match eye_state:
		"open":
			_left_eye_alpha = 0.0
			_right_eye_alpha = 0.0
			_wink_remaining = 0.0
			_happy_remaining = 0.0
			_blink_elapsed = -1.0
		"closed":
			_left_eye_alpha = 1.0
			_right_eye_alpha = 1.0
			_wink_remaining = 0.0
			_happy_remaining = 0.0
		"wink":
			_left_eye_alpha = 1.0
			_right_eye_alpha = 0.0
			_wink_remaining = WINK_DURATION
			_wink_left_eye = true
			_happy_remaining = 0.0
		"happy":
			_left_eye_alpha = 1.0
			_right_eye_alpha = 1.0
			_wink_remaining = 0.0
			_happy_remaining = HAPPY_DURATION
	if not mouth_state.is_empty():
		_current_mouth = mouth_state
	_sync_face_materials()


func update(delta: float, raw_look: Vector2) -> void:
	if _skeleton == null or not is_instance_valid(_skeleton):
		return
	_time += delta
	_left_tap = maxf(0.0, _left_tap - delta * 6.8)
	_right_tap = maxf(0.0, _right_tap - delta * 6.8)
	_sing_pulse = maxf(0.0, _sing_pulse - delta * 5.2)
	_activity = maxf(0.0, _activity - delta * 0.65)
	_mouth_burst = maxf(0.0, _mouth_burst - delta)
	_mouth_hold_left = maxf(0.0, _mouth_hold_left - delta)

	var clamped_look := _soft_clamp_look(raw_look)
	var look_alpha := 1.0 - exp(-LOOK_SMOOTH_SPEED * delta)
	_smooth_look = _smooth_look.lerp(clamped_look, look_alpha)

	var targets := _compute_target_pose(_smooth_look)
	var pose_alpha := 1.0 - exp(-POSE_SMOOTH_SPEED * delta)
	for bone_name in _bone_info.keys():
		var cur := _current_deg[bone_name] as Vector3
		var dst := targets.get(bone_name, Vector3.ZERO) as Vector3
		_current_deg[bone_name] = cur.lerp(dst, pose_alpha)

	_apply_current_pose()
	_update_face_overlay(delta)


func get_head_world_position() -> Vector3:
	if _skeleton == null or not is_instance_valid(_skeleton) or _head_idx < 0:
		return Vector3(0.0, 1.12, 0.0)
	var head_pose := _skeleton.get_bone_global_pose(_head_idx)
	return _skeleton.global_transform * (head_pose.origin + Vector3(0.0, 0.07, 0.06))


func _compute_target_pose(look: Vector2) -> Dictionary:
	var targets := {}
	var r_wave := _tap_curve(_right_tap)
	var l_wave := _tap_curve(_left_tap)
	var look_weight := 0.35 if mode == "sing" else 1.0
	var yaw := look.x * MAX_YAW_DEG * look_weight
	var pitch := look.y * MAX_PITCH_DEG * look_weight
	var head_roll_follow := -yaw * 0.14

	match mode:
		"sing":
			var sway := sin(_time * 2.3)
			var beat := sin(_sing_pulse * PI)
			targets["Spine"] = Vector3(-1.5, sway * 1.8, sway * 1.8)
			targets["UpperChest"] = Vector3(
				-2.5 + sin(_time * 4.6) * 1.2 - beat * 2.5 + pitch * (2.0 / MAX_PITCH_DEG),
				sway * 3.2 + yaw * (4.0 / MAX_YAW_DEG),
				sway * 3.4
			)
			targets["Neck"] = Vector3(pitch * (4.0 / MAX_PITCH_DEG), yaw * (6.0 / MAX_YAW_DEG), 1.8)
			targets["Head"] = Vector3(
				-3.5 - beat * 2.6 + pitch * (9.0 / MAX_PITCH_DEG),
				yaw * (14.0 / MAX_YAW_DEG),
				5.5 + sin(_time * 2.3 - 0.55) * 3.8 + head_roll_follow
			)
			# Right arm raises pink mic angled inward toward mouth.
			targets["RightUpperArm"] = Vector3(-12.0 - beat * 6.0, 38.0, 42.0 - beat * 4.0)
			targets["RightLowerArm"] = Vector3(0.0, 78.0, -24.0 - beat * 6.0)
			targets["RightHand"] = Vector3(-4.0, 12.0, -8.0)
			# Left forearm sweeps across the chest beside the necktie.
			targets["LeftUpperArm"] = Vector3(-12.0, -34.0, -56.0)
			targets["LeftLowerArm"] = Vector3(0.0, -108.0, 10.0 + beat * 4.0)
			targets["LeftHand"] = Vector3(0.0, -14.0, 6.0)
		"keyboard":
			var groove := sin(_time * 2.6)
			var tap_sum := maxf(r_wave, l_wave)
			targets["Spine"] = Vector3(2.5, 0.0, groove * 1.4)
			targets["UpperChest"] = Vector3(
				4.0 + tap_sum * 2.0 + pitch * (2.0 / MAX_PITCH_DEG),
				(r_wave - l_wave) * 2.5 + yaw * (4.0 / MAX_YAW_DEG),
				groove * 2.2
			)
			targets["Neck"] = Vector3(2.0 + pitch * (4.0 / MAX_PITCH_DEG), yaw * (6.0 / MAX_YAW_DEG), 0.0)
			targets["Head"] = Vector3(
				3.5 + tap_sum * 4.0 + pitch * (9.0 / MAX_PITCH_DEG),
				yaw * (14.0 / MAX_YAW_DEG),
				groove * 2.6 + head_roll_follow
			)
			# Keep hands flanking the narrow center cat-ear music stand so key taps remain readable.
			var r_lift := sin(_time * 5.2) * 2.0 - l_wave * 5.0
			var l_lift := -sin(_time * 5.2) * 2.0 - r_wave * 5.0
			targets["RightUpperArm"] = Vector3(-12.0 + r_lift + r_wave * 24.0, 40.0 - r_wave * 4.0, 26.0 + r_wave * 10.0)
			targets["RightLowerArm"] = Vector3(0.0, 44.0, -6.0 + r_wave * 14.0)
			targets["RightHand"] = Vector3(r_wave * 16.0, 0.0, 0.0)
			targets["LeftUpperArm"] = Vector3(-12.0 + l_lift + l_wave * 24.0, -40.0 + l_wave * 4.0, -26.0 - l_wave * 10.0)
			targets["LeftLowerArm"] = Vector3(0.0, -44.0, 6.0 - l_wave * 14.0)
			targets["LeftHand"] = Vector3(l_wave * 16.0, 0.0, 0.0)
		"drums":
			var bounce := sin(_time * 3.1)
			var hit_sum := maxf(r_wave, l_wave)
			var r_cym := _drum_cymbal_right * _right_tap
			var l_cym := _drum_cymbal_left * _left_tap
			targets["Spine"] = Vector3(2.5, (l_wave - r_wave) * 2.2, bounce * 1.8)
			targets["UpperChest"] = Vector3(
				4.0 + hit_sum * 3.0 + pitch * (2.0 / MAX_PITCH_DEG),
				(l_wave - r_wave) * 4.2 + yaw * (4.0 / MAX_YAW_DEG),
				bounce * 2.8
			)
			targets["Neck"] = Vector3(1.5 + pitch * (4.0 / MAX_PITCH_DEG), yaw * (6.0 / MAX_YAW_DEG), 0.0)
			targets["Head"] = Vector3(
				2.5 + hit_sum * 5.0 + pitch * (9.0 / MAX_PITCH_DEG),
				yaw * (14.0 / MAX_YAW_DEG),
				bounce * 3.2 + (r_wave - l_wave) * 2.8 + head_roll_follow
			)
			targets["RightUpperArm"] = Vector3(-16.0 - r_cym * 14.0 + r_wave * 32.0, 38.0 - r_cym * 20.0, 26.0 - r_cym * 10.0)
			targets["RightLowerArm"] = Vector3(0.0, 38.0 - r_cym * 16.0, -10.0 + r_wave * 22.0)
			targets["RightHand"] = Vector3(r_wave * 26.0, 0.0, 0.0)
			targets["LeftUpperArm"] = Vector3(-16.0 - l_cym * 14.0 + l_wave * 32.0, -38.0 + l_cym * 20.0, -26.0 + l_cym * 10.0)
			targets["LeftLowerArm"] = Vector3(0.0, -38.0 + l_cym * 16.0, 10.0 - l_wave * 22.0)
			targets["LeftHand"] = Vector3(l_wave * 26.0, 0.0, 0.0)
		_:
			var breath := sin(_time * 2.1)
			var sway_idle := sin(_time * 1.15)
			targets["UpperChest"] = Vector3(
				breath * 1.6 + pitch * (2.0 / MAX_PITCH_DEG),
				yaw * (4.0 / MAX_YAW_DEG),
				sway_idle * 1.4
			)
			targets["Neck"] = Vector3(pitch * (4.0 / MAX_PITCH_DEG), yaw * (6.0 / MAX_YAW_DEG), 0.0)
			targets["Head"] = Vector3(
				-breath * 0.8 + pitch * (9.0 / MAX_PITCH_DEG),
				yaw * (14.0 / MAX_YAW_DEG),
				sway_idle * 1.8 + head_roll_follow
			)
			targets["RightUpperArm"] = Vector3(0.0, 4.0 + r_wave * 14.0, 64.0 - breath * 1.8 - r_wave * 18.0)
			targets["RightLowerArm"] = Vector3(0.0, 8.0 + r_wave * 26.0, -r_wave * 16.0)
			targets["LeftUpperArm"] = Vector3(0.0, -4.0 - l_wave * 14.0, -64.0 + breath * 1.8 + l_wave * 18.0)
			targets["LeftLowerArm"] = Vector3(0.0, -8.0 - l_wave * 26.0, l_wave * 16.0)
	return targets


func _apply_current_pose() -> void:
	for bone_name in _bone_info.keys():
		var info: Dictionary = _bone_info[bone_name]
		var deg := _current_deg[bone_name] as Vector3
		var rad := Vector3(deg_to_rad(deg.x), deg_to_rad(deg.y), deg_to_rad(deg.z))
		var order := EULER_ORDER_XYZ if ARM_BONES.has(bone_name) else EULER_ORDER_YXZ
		var delta_basis := Basis.from_euler(rad, order)
		var g_basis := info["g_basis"] as Basis
		var g_basis_inv := info["g_basis_inv"] as Basis
		var local_delta := (g_basis_inv * delta_basis * g_basis).get_rotation_quaternion()
		var rest_rot := info["rest_rot"] as Quaternion
		_skeleton.set_bone_pose_rotation(int(info["idx"]), rest_rot * local_delta)
	_skeleton.force_update_all_bone_transforms()


static func _soft_clamp_look(raw: Vector2) -> Vector2:
	return Vector2(
		clampf(raw.x / (1.0 + absf(raw.x) * 0.55), -1.0, 1.0),
		clampf(raw.y / (1.0 + absf(raw.y) * 0.55), -1.0, 1.0)
	)


static func _tap_curve(t: float) -> float:
	if t <= 0.0:
		return 0.0
	return sin(t * PI) * (0.65 + 0.35 * t)


func _setup_eye_overlay(mesh_inst: MeshInstance3D) -> void:
	var tris := _collect_face_triangles(mesh_inst)
	if not tris.is_empty():
		if _closed_tex == null:
			_closed_tex = _generate_eyelid_texture(false)
		if _wink_tex == null:
			_wink_tex = _generate_eyelid_texture(true)

		var attach := BoneAttachment3D.new()
		attach.name = "XiaoYunFaceOverlay"
		attach.bone_name = "Head"
		_skeleton.add_child(attach)
		_face_attachment = attach

		var head_inv := _skeleton.get_bone_global_rest(_head_idx).affine_inverse()
		_left_eye_mat = _create_face_material(_closed_tex, 0.0)
		_right_eye_mat = _create_face_material(_closed_tex, 0.0)

		var left_mi := MeshInstance3D.new()
		left_mi.name = "LeftEyelidPatch"
		left_mi.mesh = _build_conformal_patch_mesh(
			EYE_CENTER_X, EYE_CENTER_Y, EYE_HALF_W, EYE_HALF_H, false, 0.144, EYE_NORMAL_OFFSET, EYE_GRID_COLS, EYE_GRID_ROWS, tris, head_inv
		)
		left_mi.material_override = _left_eye_mat
		left_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		attach.add_child(left_mi)

		var right_mi := MeshInstance3D.new()
		right_mi.name = "RightEyelidPatch"
		right_mi.mesh = _build_conformal_patch_mesh(
			-EYE_CENTER_X, EYE_CENTER_Y, EYE_HALF_W, EYE_HALF_H, true, 0.144, EYE_NORMAL_OFFSET, EYE_GRID_COLS, EYE_GRID_ROWS, tris, head_inv
		)
		right_mi.material_override = _right_eye_mat
		right_mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		attach.add_child(right_mi)
		has_eye_overlay = true

	_setup_mouth_uv_swap(mesh_inst)


func _setup_mouth_uv_swap(mesh_inst: MeshInstance3D) -> void:
	var active := mesh_inst.get_active_material(0)
	if not (active is StandardMaterial3D):
		return
	var mat := active as StandardMaterial3D
	if mat.albedo_texture == null:
		return
	var src_albedo := mat.albedo_texture.get_image()
	if src_albedo == null or src_albedo.is_empty():
		return
	var r := MOUTH_UV_RECT
	if src_albedo.get_width() < r.end.x + 3 or src_albedo.get_height() < r.end.y + 3:
		return

	var base_img := src_albedo.duplicate() as Image
	var had_mips := base_img.has_mipmaps()
	if base_img.is_compressed() and base_img.decompress() != OK:
		return
	if had_mips:
		base_img.clear_mipmaps()
	if base_img.get_format() != Image.FORMAT_RGBA8:
		base_img.convert(Image.FORMAT_RGBA8)

	var native_patch := base_img.get_region(r)
	var clean_skin := _inpaint_coons_patch(base_img, r)
	_mouth_patches.clear()
	_mouth_patches["open_wide"] = native_patch
	for kind in ["smile", "cat_w", "open_small", "sing_o"]:
		_mouth_patches[kind] = _render_uv_mouth_patch(clean_skin, kind)

	if had_mips:
		base_img.generate_mipmaps()
	_albedo_img = base_img
	_albedo_tex = ImageTexture.create_from_image(_albedo_img)
	mat.albedo_texture = _albedo_tex
	_face_mat = mat

	# Flatten only the baked 1px D-shaped lip bevel in normal_texture when showing painted mouths.
	_native_normal_tex = mat.normal_texture
	_flat_mouth_normal_tex = _build_flattened_mouth_normal(_native_normal_tex, r.grow(1))
	has_mouth_overlay = true


func _clear_eye_overlay() -> void:
	if _face_attachment != null and is_instance_valid(_face_attachment):
		_face_attachment.queue_free()
	_face_attachment = null
	_left_eye_mat = null
	_right_eye_mat = null
	_face_mat = null
	_albedo_img = null
	_albedo_tex = null
	_native_normal_tex = null
	_flat_mouth_normal_tex = null
	_mouth_patches.clear()
	_applied_mouth = ""
	has_eye_overlay = false
	has_mouth_overlay = false


func _update_face_overlay(delta: float) -> void:
	if not has_eye_overlay and not has_mouth_overlay:
		return
	_wink_cooldown_left = maxf(0.0, _wink_cooldown_left - delta)
	_happy_cooldown_left = maxf(0.0, _happy_cooldown_left - delta)

	var target_left := 0.0
	var target_right := 0.0
	if _happy_remaining > 0.0:
		_happy_remaining = maxf(0.0, _happy_remaining - delta)
		var hp := 1.0 - (_happy_remaining / HAPPY_DURATION)
		var henv := 1.0 if mode == "sing" else _envelope(hp, 0.14, 0.24)
		target_left = henv
		target_right = henv
	elif mode == "sing":
		target_left = 1.0
		target_right = 1.0
	elif _wink_remaining > 0.0:
		_wink_remaining = maxf(0.0, _wink_remaining - delta)
		var wp := 1.0 - (_wink_remaining / WINK_DURATION)
		var wenv := _envelope(wp, 0.14, 0.24)
		if _wink_left_eye:
			target_left = wenv
		else:
			target_right = wenv
	else:
		if _blink_elapsed >= 0.0:
			_blink_elapsed += delta
			if _blink_elapsed >= BLINK_DURATION:
				_blink_elapsed = -1.0
				if _double_blink_queued:
					_double_blink_queued = false
					_blink_timer = 0.12
				else:
					_blink_timer = _rng.randf_range(BLINK_MIN_INTERVAL, BLINK_MAX_INTERVAL)
			else:
				var crisp := clampf(sin((_blink_elapsed / BLINK_DURATION) * PI) * 1.45, 0.0, 1.0)
				target_left = crisp
				target_right = crisp
		else:
			_blink_timer -= delta
			if _blink_timer <= 0.0:
				_blink_elapsed = 0.0
				_double_blink_queued = _rng.randf() <= DOUBLE_BLINK_CHANCE

	var fade := 1.0 - exp(-20.0 * delta)
	_left_eye_alpha = lerpf(_left_eye_alpha, target_left, fade) if mode == "sing" else target_left
	_right_eye_alpha = lerpf(_right_eye_alpha, target_right, fade) if mode == "sing" else target_right

	var desired_mouth := _choose_mouth_state(delta)
	if desired_mouth != _current_mouth and _mouth_hold_left <= 0.0:
		_current_mouth = desired_mouth
		_mouth_hold_left = SING_MOUTH_MIN_HOLD_SEC if mode == "sing" else MOUTH_MIN_HOLD_SEC
	_sync_face_materials()


func _choose_mouth_state(delta: float) -> String:
	if mode == "sing":
		var phrase_phase := fposmod(_time, 5.2)
		if phrase_phase > 4.6 and _sing_pulse < 0.2:
			return "smile"
		var energy := 0.50 + 0.32 * sin(_time * 3.8) + 0.20 * sin(_time * 6.3 + 1.1) + _sing_pulse * 0.28
		if energy < 0.30:
			return "smile"
		if energy < 0.58:
			return "open_small"
		if sin(_time * 2.1 + 0.7) > 0.32:
			return "sing_o"
		return "open_wide"

	_idle_mouth_timer -= delta
	if _idle_mouth_timer <= 0.0:
		if _rng.randf() < 0.72:
			_idle_mouth = "smile"
			_idle_mouth_timer = _rng.randf_range(7.0, 12.0)
		else:
			_idle_mouth = "cat_w"
			_idle_mouth_timer = _rng.randf_range(3.2, 5.2)

	if _happy_remaining > 0.0:
		return "open_wide"
	if _current_mouth == "open_wide":
		if _activity >= 0.80:
			return "open_wide"
		if _activity >= 0.20 or _mouth_burst > 0.0:
			return "open_small"
		return _idle_mouth
	if _activity >= 1.15:
		return "open_wide"
	if _activity >= 0.25 or _mouth_burst > 0.0:
		return "open_small"
	if _current_mouth == "open_small" and _activity >= 0.16:
		return "open_small"
	return _idle_mouth


static func _envelope(progress: float, attack: float, release: float) -> float:
	if progress < attack:
		return clampf(progress / attack, 0.0, 1.0)
	if progress > 1.0 - release:
		return clampf((1.0 - progress) / release, 0.0, 1.0)
	return 1.0


func _sync_face_materials() -> void:
	if has_eye_overlay and _face_attachment != null and is_instance_valid(_face_attachment) and _left_eye_mat != null and _right_eye_mat != null:
		var use_happy := _happy_remaining > 0.0
		var use_wink := not use_happy and mode != "sing" and _wink_remaining > 0.0
		_left_eye_mat.albedo_texture = _wink_tex if (use_happy or (use_wink and _wink_left_eye)) else _closed_tex
		_right_eye_mat.albedo_texture = _wink_tex if (use_happy or (use_wink and not _wink_left_eye)) else _closed_tex
		_left_eye_mat.albedo_color.a = _left_eye_alpha
		_right_eye_mat.albedo_color.a = _right_eye_alpha
		var left_node := _face_attachment.get_node_or_null("LeftEyelidPatch") as MeshInstance3D
		var right_node := _face_attachment.get_node_or_null("RightEyelidPatch") as MeshInstance3D
		if left_node != null:
			left_node.visible = _left_eye_alpha > 0.02
		if right_node != null:
			right_node.visible = _right_eye_alpha > 0.02

	if has_mouth_overlay and _applied_mouth != _current_mouth and _face_mat != null and _albedo_img != null and _albedo_tex != null:
		var patch: Image = _mouth_patches.get(_current_mouth, _mouth_patches.get("open_wide", null))
		if patch != null:
			var had_mips := _albedo_img.has_mipmaps()
			if had_mips:
				_albedo_img.clear_mipmaps()
			_albedo_img.blit_rect(patch, Rect2i(Vector2i.ZERO, patch.get_size()), MOUTH_UV_RECT.position)
			if had_mips:
				_albedo_img.generate_mipmaps()
			_albedo_tex.update(_albedo_img)
			if _native_normal_tex != null and _flat_mouth_normal_tex != null:
				_face_mat.normal_texture = _native_normal_tex if _current_mouth == "open_wide" else _flat_mouth_normal_tex
			_applied_mouth = _current_mouth


func _collect_face_triangles(mesh_inst: MeshInstance3D) -> Array:
	var arrays := mesh_inst.mesh.surface_get_arrays(0)
	if arrays.is_empty():
		return []
	var verts := arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array
	var indices := arrays[Mesh.ARRAY_INDEX] as PackedInt32Array
	var to_skel := _skeleton.global_transform.affine_inverse() * mesh_inst.global_transform
	var out: Array = []
	var tri_count := indices.size() / 3
	for t in range(tri_count):
		var a := to_skel * verts[indices[t * 3]]
		var b := to_skel * verts[indices[t * 3 + 1]]
		var c := to_skel * verts[indices[t * 3 + 2]]
		if maxf(a.z, maxf(b.z, c.z)) < 0.070:
			continue
		if maxf(a.y, maxf(b.y, c.y)) < 0.668 or minf(a.y, minf(b.y, c.y)) > 0.782:
			continue
		if minf(a.x, minf(b.x, c.x)) > 0.136 or maxf(a.x, maxf(b.x, c.x)) < -0.136:
			continue
		var n := (c - a).cross(b - a)
		if n.length_squared() < 1e-10:
			continue
		n = n.normalized()
		if n.z < 0.0:
			n = -n
		if n.z < 0.20:
			continue
		out.append([a, b, c, n])
	return out


func _build_conformal_patch_mesh(
	cx: float,
	cy: float,
	half_w: float,
	half_h: float,
	flip_u: bool,
	z_cap: float,
	normal_offset: float,
	cols: int,
	rows: int,
	tris: Array,
	head_inv: Transform3D
) -> ArrayMesh:
	var stride := cols + 1
	var sample_pos: Array[Vector3] = []
	var sample_norm: Array[Vector3] = []
	var sample_ok: Array[bool] = []
	sample_pos.resize((cols + 1) * (rows + 1))
	sample_norm.resize((cols + 1) * (rows + 1))
	sample_ok.resize((cols + 1) * (rows + 1))

	for iy in range(rows + 1):
		var fy := float(iy) / float(rows)
		var y := lerpf(cy + half_h, cy - half_h, fy)
		for ix in range(cols + 1):
			var fx := float(ix) / float(cols)
			var x := lerpf(cx - half_w, cx + half_w, fx)
			var origin := Vector3(x, y, 0.24)
			var best_z := -1e9
			var best_hit := Vector3(x, y, 0.116)
			var best_n := Vector3.BACK
			var found := false
			for tri in tris:
				var hit: Variant = Geometry3D.ray_intersects_triangle(origin, Vector3.FORWARD, tri[0], tri[1], tri[2])
				if hit != null:
					var hp := hit as Vector3
					if hp.z <= z_cap and hp.z > best_z:
						best_z = hp.z
						best_hit = hp
						best_n = tri[3] as Vector3
						found = true
			var idx := iy * stride + ix
			sample_pos[idx] = best_hit
			sample_norm[idx] = best_n
			sample_ok[idx] = found

	for iy in range(rows + 1):
		for ix in range(cols + 1):
			var idx := iy * stride + ix
			if sample_ok[idx]:
				continue
			var best_d2 := 1e9
			var fallback_z := 0.115
			var fallback_n := Vector3.BACK
			for jy in range(rows + 1):
				for jx in range(cols + 1):
					var jdx := jy * stride + jx
					if not sample_ok[jdx]:
						continue
					var d2 := float((ix - jx) * (ix - jx) + (iy - jy) * (iy - jy))
					if d2 < best_d2:
						best_d2 = d2
						fallback_z = sample_pos[jdx].z
						fallback_n = sample_norm[jdx]
			sample_pos[idx].z = fallback_z
			sample_norm[idx] = fallback_n

	var smooth_norm: Array[Vector3] = []
	smooth_norm.resize(sample_norm.size())
	for iy in range(rows + 1):
		for ix in range(cols + 1):
			var acc := Vector3.ZERO
			for dy in range(-1, 2):
				var ny := clampi(iy + dy, 0, rows)
				for dx in range(-1, 2):
					var nx := clampi(ix + dx, 0, cols)
					acc += sample_norm[ny * stride + nx]
			smooth_norm[iy * stride + ix] = acc.normalized() if acc.length_squared() > 1e-6 else Vector3.BACK

	var skel_pts := PackedVector3Array()
	var local_pts := PackedVector3Array()
	var local_norms := PackedVector3Array()
	var uvs := PackedVector2Array()
	for iy in range(rows + 1):
		var fy := float(iy) / float(rows)
		for ix in range(cols + 1):
			var fx := float(ix) / float(cols)
			var idx := iy * stride + ix
			var n := smooth_norm[idx]
			var sp := sample_pos[idx] + n * normal_offset
			skel_pts.append(sp)
			local_pts.append(head_inv * sp)
			local_norms.append((head_inv.basis * n).normalized())
			uvs.append(Vector2(1.0 - fx if flip_u else fx, fy))

	var indices := PackedInt32Array()
	for iy in range(rows):
		for ix in range(cols):
			var i00 := iy * stride + ix
			var i10 := i00 + 1
			var i01 := i00 + stride
			var i11 := i01 + 1
			_append_front_tri(indices, skel_pts, i00, i10, i01)
			_append_front_tri(indices, skel_pts, i10, i11, i01)

	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = local_pts
	arrays[Mesh.ARRAY_NORMAL] = local_norms
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices

	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return mesh


static func _inpaint_coons_patch(img: Image, rect: Rect2i) -> Image:
	# Transfinite Coons interpolation guarantees exact color continuity on all 4 rect edges.
	var w := rect.size.x
	var h := rect.size.y
	var x0 := rect.position.x - 1
	var x1 := rect.end.x
	var y0 := rect.position.y - 1
	var y1 := rect.end.y
	var c00 := img.get_pixel(x0, y0)
	var c10 := img.get_pixel(x1, y0)
	var c01 := img.get_pixel(x0, y1)
	var c11 := img.get_pixel(x1, y1)
	var out := Image.create(w, h, false, Image.FORMAT_RGBA8)
	for py in range(h):
		var t := float(py + 1) / float(h + 1)
		var cl := (img.get_pixel(x0, rect.position.y + py) + img.get_pixel(x0 - 1, rect.position.y + py)) * 0.5
		var cr := (img.get_pixel(x1, rect.position.y + py) + img.get_pixel(x1 + 1, rect.position.y + py)) * 0.5
		for px in range(w):
			var s := float(px + 1) / float(w + 1)
			var ct := (img.get_pixel(rect.position.x + px, y0) + img.get_pixel(rect.position.x + px, y0 - 1)) * 0.5
			var cb := (img.get_pixel(rect.position.x + px, y1) + img.get_pixel(rect.position.x + px, y1 + 1)) * 0.5
			var lin_x := cl.lerp(cr, s)
			var lin_y := ct.lerp(cb, t)
			var bilin := c00.lerp(c10, s).lerp(c01.lerp(c11, s), t)
			var blended := Color(
				clampf(lin_x.r + lin_y.r - bilin.r, 0.0, 1.0),
				clampf(lin_x.g + lin_y.g - bilin.g, 0.0, 1.0),
				clampf(lin_x.b + lin_y.b - bilin.b, 0.0, 1.0),
				1.0
			)
			var dx := (float(px) + 0.5) / float(w) * 2.0 - 1.0
			var dy := (float(py) + 0.5) / float(h) * 2.0 - 1.0
			var mask := 1.0 - smoothstep(0.76, 1.04, sqrt(dx * dx + dy * dy))
			var orig := img.get_pixel(rect.position.x + px, rect.position.y + py)
			out.set_pixel(px, py, orig.lerp(blended, mask))
	return out


static func _build_flattened_mouth_normal(tex: Texture2D, rect: Rect2i) -> ImageTexture:
	if tex == null:
		return null
	var src := tex.get_image()
	if src == null or src.is_empty():
		return null
	var img := src.duplicate() as Image
	var had_mips := img.has_mipmaps()
	if img.is_compressed() and img.decompress() != OK:
		return null
	if had_mips:
		img.clear_mipmaps()
	var flat := Color(0.5, 0.5, 1.0, 1.0)
	for py in range(rect.size.y):
		var dy := (float(py) + 0.5) / float(rect.size.y) * 2.0 - 1.0
		for px in range(rect.size.x):
			var dx := (float(px) + 0.5) / float(rect.size.x) * 2.0 - 1.0
			var mask := 1.0 - smoothstep(0.70, 1.02, sqrt(dx * dx + dy * dy))
			if mask <= 0.0:
				continue
			var ix := rect.position.x + px
			var iy := rect.position.y + py
			img.set_pixel(ix, iy, img.get_pixel(ix, iy).lerp(flat, mask))
	if had_mips:
		img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _render_uv_mouth_patch(clean_skin: Image, kind: String) -> Image:
	var w := clean_skin.get_width()
	var h := clean_skin.get_height()
	var out := clean_skin.duplicate() as Image
	# Match 00_ghost_pet.vrm's lineless warm coral palette (no dark outer lipstick outline).
	var line_col := Color(0.66, 0.34, 0.28)
	var shadow_col := Color(0.84, 0.55, 0.46)
	var cavity_top := Color(0.62, 0.26, 0.23)
	var coral_fill := Color(0.81, 0.40, 0.35)
	var teeth_col := Color(0.99, 0.97, 0.96)

	var curve := PackedVector2Array()
	var radii := PackedFloat32Array()
	if kind == "smile":
		for i in range(21):
			var t := float(i) / 20.0
			curve.append(Vector2(lerpf(0.27, 0.73, t), 0.38 + 0.145 * sin(t * PI)))
			radii.append(lerpf(0.015, 0.029, sin(t * PI)))
	elif kind == "cat_w":
		for i in range(29):
			var t := float(i) / 28.0
			var ht := 1.0 if i == 28 else fposmod(t * 2.0, 1.0)
			curve.append(Vector2(lerpf(0.24, 0.76, t), 0.40 + 0.135 * sin(ht * PI) - 0.025 * absf(t - 0.5)))
			radii.append(lerpf(0.014, 0.026, sin(ht * PI)))

	for py in range(h):
		for px in range(w):
			var base := clean_skin.get_pixel(px, py)
			var acc := Color(0.0, 0.0, 0.0, 0.0)
			for sy in range(4):
				var v_norm := (float(py) + (float(sy) + 0.5) * 0.25) / float(h)
				var fx := 1.0 - v_norm # viewer left (0) -> right (1)
				for sx in range(4):
					var fy := (float(px) + (float(sx) + 0.5) * 0.25) / float(w) # upper lip (0) -> chin (1)
					var pt := Vector2(fx, fy)
					var sample := base
					if kind == "smile" or kind == "cat_w":
						var best_sd := 1e9
						for i in range(curve.size() - 1):
							best_sd = minf(best_sd, _segment_sd(pt, curve[i], curve[i + 1], radii[i], radii[i + 1]))
						if best_sd < 0.0:
							sample = line_col
						elif fy > 0.50:
							var sh_x := (fx - 0.5) / 0.16
							var sh_y := (fy - 0.62) / 0.08
							var sh := maxf(0.0, 1.0 - (sh_x * sh_x + sh_y * sh_y))
							sample = base.lerp(shadow_col, sh * 0.14)
					elif kind == "open_small":
						var mx := (fx - 0.5) / 0.27
						if absf(mx) < 1.0:
							var top_y := 0.26 + 0.042 * mx * mx
							var bot_y := 0.26 + 0.37 * sqrt(maxf(0.0, 1.0 - mx * mx))
							if fy >= top_y and fy <= bot_y:
								sample = coral_fill
								var tooth_h := 0.078 * sqrt(maxf(0.0, 1.0 - mx * mx * 1.15))
								if tooth_h > 0.015 and fy < top_y + tooth_h:
									sample = teeth_col
								elif fy < top_y + tooth_h + 0.05:
									sample = coral_fill.lerp(cavity_top, 0.25)
					elif kind == "sing_o":
						var ox := (fx - 0.5) / 0.18
						var oy := (fy - 0.49) / 0.28
						if ox * ox + oy * oy < 1.0:
							var grad := smoothstep(0.32, 0.72, fy)
							sample = cavity_top.lerp(coral_fill, grad)
					acc += sample
			acc /= 16.0
			acc.a = 1.0
			out.set_pixel(px, py, acc)
	return out


static func _append_front_tri(indices: PackedInt32Array, pts: PackedVector3Array, a: int, b: int, c: int) -> void:
	# Godot front-face winding is clockwise when viewed from outside (+Z).
	var cross_z := (pts[b] - pts[a]).cross(pts[c] - pts[a]).z
	if cross_z > 0.0:
		indices.append(a)
		indices.append(c)
		indices.append(b)
	else:
		indices.append(a)
		indices.append(b)
		indices.append(c)


static func _create_face_material(tex: ImageTexture, initial_alpha: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.albedo_color = Color(0.97, 0.97, 0.97, initial_alpha)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.depth_draw_mode = BaseMaterial3D.DEPTH_DRAW_DISABLED
	mat.cull_mode = BaseMaterial3D.CULL_BACK
	mat.roughness = 0.88
	mat.metallic = 0.0
	mat.metallic_specular = 0.12
	return mat


static func _generate_eyelid_texture(is_wink: bool) -> ImageTexture:
	var sz := EYE_TEX_SIZE
	var img := Image.create(sz, sz, false, Image.FORMAT_RGBA8)

	var main_pts := PackedVector2Array()
	var main_rad := PackedFloat32Array()
	var segs := 28
	for i in range(segs + 1):
		var t := float(i) / float(segs)
		var u := lerpf(0.16, 0.86, t)
		var v: float
		var r: float
		if is_wink:
			# Playful upward crescent matching expr_wink.png.
			v = 0.585 - 0.148 * sin(t * PI) + 0.020 * t
			r = lerpf(0.013, 0.044, sin(pow(t, 0.80) * PI))
			if t > 0.70:
				r = maxf(r, lerpf(0.039, 0.010, (t - 0.70) / 0.30))
		else:
			# Gentle resting smile-closed arc matching pose_singing_eyes_closed.png.
			v = 0.535 + 0.098 * sin(t * PI) - 0.056 * pow(t, 2.7)
			r = lerpf(0.012, 0.041, sin(pow(t, 0.78) * PI))
			if t > 0.72:
				r = maxf(r, lerpf(0.036, 0.009, (t - 0.72) / 0.28))
		main_pts.append(Vector2(u, v))
		main_rad.append(r)

	var crease_pts := PackedVector2Array()
	for i in range(17):
		var t := float(i) / 16.0
		var u := lerpf(0.24, 0.76, t)
		var v := (0.355 - 0.050 * sin(t * PI)) if is_wink else (0.415 - 0.044 * sin(t * PI))
		crease_pts.append(Vector2(u, v))

	var flicks := [
		[Vector2(0.75, 0.562), Vector2(0.905, 0.488), 0.022, 0.006],
		[Vector2(0.795, 0.576), Vector2(0.922, 0.548), 0.016, 0.005],
	] if is_wink else [
		[Vector2(0.75, 0.562), Vector2(0.905, 0.488), 0.021, 0.0055],
		[Vector2(0.80, 0.552), Vector2(0.924, 0.538), 0.015, 0.0045],
	]

	var top_skin := Color(0.960, 0.772, 0.642)
	var mid_skin := Color(0.950, 0.742, 0.606)
	var bot_blush := Color(0.922, 0.642, 0.556)
	var crease_col := Color(0.77, 0.50, 0.41)
	var lash_col := Color(0.22, 0.118, 0.098)
	var aa := 1.6 / float(sz)

	for py in range(sz):
		var v := (float(py) + 0.5) / float(sz)
		var skin := top_skin.lerp(mid_skin, clampf(v / 0.56, 0.0, 1.0))
		if v > 0.56:
			skin = mid_skin.lerp(bot_blush, clampf((v - 0.56) / 0.44, 0.0, 1.0))
		for px in range(sz):
			var u := (float(px) + 0.5) / float(sz)
			var dx := (u - 0.5) / 0.49
			var dy := (v - 0.5) / 0.485
			var oval_d := sqrt(dx * dx + dy * dy)
			if oval_d >= 1.0:
				img.set_pixel(px, py, Color(skin.r, skin.g, skin.b, 0.0))
				continue

			var base_alpha := 1.0 - smoothstep(0.83, 1.0, oval_d)
			var pt := Vector2(u, v)
			var col := skin

			# Soft upper eyelid crease.
			var c_dist := _polyline_dist(pt, crease_pts)
			var c_cov := (1.0 - smoothstep(0.004, 0.012, c_dist)) * 0.12
			col = col.lerp(crease_col, c_cov)

			# Main tapered lash stroke.
			var lash_cov := 0.0
			for i in range(segs):
				var res := _segment_sd(pt, main_pts[i], main_pts[i + 1], main_rad[i], main_rad[i + 1])
				lash_cov = maxf(lash_cov, 1.0 - smoothstep(-aa, aa, res))

			# Outer winged lash ticks.
			for f in flicks:
				var sd := _segment_sd(pt, f[0], f[1], f[2], f[3])
				lash_cov = maxf(lash_cov, 1.0 - smoothstep(-aa, aa, sd))

			col = col.lerp(lash_col, lash_cov)
			img.set_pixel(px, py, Color(col.r, col.g, col.b, clampf(maxf(base_alpha, lash_cov * base_alpha), 0.0, 1.0)))

	img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func _segment_sd(p: Vector2, a: Vector2, b: Vector2, ra: float, rb: float) -> float:
	var ab := b - a
	var denom := ab.length_squared()
	var h := clampf((p - a).dot(ab) / denom, 0.0, 1.0) if denom > 1e-8 else 0.0
	return p.distance_to(a + ab * h) - lerpf(ra, rb, h)


static func _polyline_dist(p: Vector2, pts: PackedVector2Array) -> float:
	var best := 1e9
	for i in range(pts.size() - 1):
		var ab := pts[i + 1] - pts[i]
		var denom := ab.length_squared()
		var h := clampf((p - pts[i]).dot(ab) / denom, 0.0, 1.0) if denom > 1e-8 else 0.0
		best = minf(best, p.distance_to(pts[i] + ab * h))
	return best


static func _find_first_mesh(node: Node) -> MeshInstance3D:
	if node is MeshInstance3D:
		return node as MeshInstance3D
	for child in node.get_children():
		var found := _find_first_mesh(child)
		if found != null:
			return found
	return null
