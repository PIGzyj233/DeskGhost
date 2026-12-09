class_name PetStage
extends Node3D

const InstrumentPerformance := preload("res://scripts/instrument_performance.gd")

const PROP_FILES := {
	"sing": "microphone.glb",
	"keyboard": "keyboard.glb",
	"drums": "drum_kit.glb",
}

const KEYBOARD_SCALE := 0.86
const KEYBOARD_OFFSET := Vector3(0.0, 0.055, 0.325)
const KEYBOARD_YAW_DEG := 145.0
const KEYBOARD_PLAYER_OFFSET := Vector3(0.035, 0.0, 0.440)

const DRUMS_SCALE := 1.16
const DRUMS_OFFSET := Vector3(0.0, 0.075, 0.36)
const DRUMS_YAW_DEG := 0.0

# Sizes inside BoneAttachment3D are in normalized avatar units (~1.0 tall).
const MIC_SCALE := 0.24
const MIC_BAKED_TILT_COMP_DEG := 18.5
const MIC_GRIP_SHIFT := Vector3(0.0, 0.16, 0.0)
const MIC_HAND_POS := Vector3(-0.032, -0.01, 0.028)
const MIC_HAND_EULER_DEG := Vector3(12.0, 12.0, 62.0)

const STICK_LENGTH := 0.25
const STICK_HAND_OFFSET := Vector3(0.052, -0.004, -0.003)
const STICK_GRIP_ANGLE := deg_to_rad(37.0)

var current_mode: String = "idle"

var _skeleton: Skeleton3D = null
var _floor_props: Dictionary = {} # mode -> Node3D wrapper anchored at STAGE_FLOOR_Y
var _floor_bounds: Dictionary = {} # mode -> AABB in PetStage local space
var _prop_load_failed: Dictionary = {}

var _right_attachment: BoneAttachment3D = null
var _left_attachment: BoneAttachment3D = null
var _mic_mount: Node3D = null
var _right_stick: Node3D = null
var _left_stick: Node3D = null
var _stick_material: StandardMaterial3D = null
var _performance := InstrumentPerformance.new()


func _ready() -> void:
	name = "PetStage"
	_stick_material = StandardMaterial3D.new()
	_stick_material.albedo_color = Color(0.93, 0.85, 0.72, 1.0)
	_stick_material.roughness = 0.72
	_stick_material.metallic_specular = 0.18


func rebind_skeleton(skeleton: Skeleton3D) -> void:
	_clear_hand_attachments()
	_skeleton = skeleton
	if _skeleton != null:
		_right_attachment = _create_hand_attachment(_skeleton, "RightHand", "RightHandPropAttachment")
		_left_attachment = _create_hand_attachment(_skeleton, "LeftHand", "LeftHandPropAttachment")
		if current_mode == "sing":
			_ensure_microphone()
		elif current_mode == "drums":
			_ensure_drumsticks()
	_sync_visibility()


func set_mode(mode: String) -> String:
	var target := mode if ClickStore.VALID_STAGE_MODES.has(mode) else "idle"
	current_mode = target
	var error_msg := ""
	if target == "keyboard" or target == "drums":
		error_msg = _ensure_floor_prop(target)
	elif target == "sing":
		error_msg = _ensure_microphone()
	if target == "drums":
		_ensure_drumsticks()
	var sticks: Array[Transform3D] = []
	if _right_stick != null and _left_stick != null:
		var tip := Vector3.UP * (STICK_LENGTH * 0.86 + 0.010)
		sticks.assign([_right_stick.transform.translated_local(tip), _left_stick.transform.translated_local(tip)])
	var performer := _skeleton if target != "drums" or sticks.size() == 2 else null
	_performance.configure(performer, _floor_props.get(target) as Node3D, target, sticks)
	_sync_visibility()
	return error_msg


func trigger_click() -> void:
	_performance.play()


func update(delta: float) -> void:
	_performance.update(delta)


func get_performer_transform() -> Transform3D:
	var keyboard := _floor_props.get("keyboard") as Node3D
	if current_mode != "keyboard" or keyboard == null:
		return Transform3D.IDENTITY
	var position := keyboard.transform * KEYBOARD_PLAYER_OFFSET
	position.y = 0.0
	# The player stands on the key side and faces across the keybed.
	return Transform3D(keyboard.basis.rotated(Vector3.UP, PI), position)


func get_floor_prop_bounds() -> Dictionary:
	if current_mode != "keyboard" and current_mode != "drums":
		return {"valid": false, "aabb": AABB()}
	var prop: Node3D = _floor_props.get(current_mode, null)
	if prop == null or not prop.visible or not _floor_bounds.has(current_mode):
		return {"valid": false, "aabb": AABB()}
	return {"valid": true, "aabb": _floor_bounds[current_mode] as AABB}


func get_hand_prop_margin_px() -> float:
	if current_mode == "sing" or current_mode == "drums":
		return 20.0
	return 0.0


func _ensure_floor_prop(mode: String) -> String:
	if _floor_props.has(mode):
		return ""
	var file_name := str(PROP_FILES.get(mode, ""))
	var res := VrmLoader.load_glb_prop(file_name)
	if res["node"] == null:
		_prop_load_failed[mode] = true
		return str(res["error"])

	var raw_node := res["node"] as Node3D
	var raw_bounds := VrmLoader.compute_local_bounds(raw_node)
	var prop_scale := KEYBOARD_SCALE if mode == "keyboard" else DRUMS_SCALE
	var prop_offset := KEYBOARD_OFFSET if mode == "keyboard" else DRUMS_OFFSET
	var prop_yaw := KEYBOARD_YAW_DEG if mode == "keyboard" else DRUMS_YAW_DEG

	var anchor := Node3D.new()
	anchor.name = mode.capitalize() + "PropAnchor"
	anchor.position = Vector3(prop_offset.x, VrmLoader.STAGE_FLOOR_Y + prop_offset.y, prop_offset.z)
	anchor.rotation.y = deg_to_rad(prop_yaw)

	raw_node.scale = Vector3.ONE * prop_scale
	var center := raw_bounds.get_center() * prop_scale
	raw_node.position = Vector3(-center.x, -raw_bounds.position.y * prop_scale, -center.z)
	anchor.add_child(raw_node)
	add_child(anchor)

	_floor_props[mode] = anchor
	# compute_local_bounds already incorporates anchor.transform relative to PetStage.
	_floor_bounds[mode] = VrmLoader.compute_local_bounds(anchor)
	return ""


func _ensure_microphone() -> String:
	if _right_attachment == null:
		return ""
	if _mic_mount != null and is_instance_valid(_mic_mount):
		return ""
	var res := VrmLoader.load_glb_prop(str(PROP_FILES["sing"]))
	if res["node"] == null:
		_prop_load_failed["sing"] = true
		return str(res["error"])

	var hand_frame := _right_attachment.get_node("HandFrame") as Node3D
	var mount := Node3D.new()
	mount.name = "MicrophoneMount"
	mount.position = MIC_HAND_POS
	mount.rotation = Vector3(
		deg_to_rad(MIC_HAND_EULER_DEG.x),
		deg_to_rad(MIC_HAND_EULER_DEG.y),
		deg_to_rad(MIC_HAND_EULER_DEG.z)
	)
	mount.scale = Vector3.ONE * MIC_SCALE

	var mic_node := res["node"] as Node3D
	mic_node.rotation.z = deg_to_rad(MIC_BAKED_TILT_COMP_DEG)
	mic_node.position = MIC_GRIP_SHIFT
	mount.add_child(mic_node)
	hand_frame.add_child(mount)
	_mic_mount = mount
	return ""


func _ensure_drumsticks() -> void:
	if _right_attachment != null and (_right_stick == null or not is_instance_valid(_right_stick)):
		var rf := _right_attachment.get_node("HandFrame") as Node3D
		_right_stick = _build_drumstick(-1.0)
		rf.add_child(_right_stick)
	if _left_attachment != null and (_left_stick == null or not is_instance_valid(_left_stick)):
		var lf := _left_attachment.get_node("HandFrame") as Node3D
		_left_stick = _build_drumstick(1.0)
		lf.add_child(_left_stick)


func _build_drumstick(side_sign: float) -> Node3D:
	# side_sign: +1 for LeftHand (+X), -1 for RightHand (-X).
	var root := Node3D.new()
	root.name = "DrumstickLeft" if side_sign > 0.0 else "DrumstickRight"
	root.position = Vector3(side_sign * STICK_HAND_OFFSET.x, STICK_HAND_OFFSET.y, STICK_HAND_OFFSET.z)
	# Lay the handle diagonally across the palm, from the little finger to the index finger.
	root.basis = Basis(Vector3.UP, -side_sign * STICK_GRIP_ANGLE) * Basis(Vector3.BACK, -side_sign * PI * 0.5)

	var shaft_mesh := CylinderMesh.new()
	shaft_mesh.top_radius = 0.0065
	shaft_mesh.bottom_radius = 0.0105
	shaft_mesh.height = STICK_LENGTH
	shaft_mesh.radial_segments = 10

	var shaft := MeshInstance3D.new()
	shaft.mesh = shaft_mesh
	shaft.position.y = STICK_LENGTH * 0.36
	shaft.material_override = _stick_material
	root.add_child(shaft)

	var tip_mesh := SphereMesh.new()
	tip_mesh.radius = 0.0115
	tip_mesh.height = 0.023
	tip_mesh.radial_segments = 10
	tip_mesh.rings = 6

	var tip := MeshInstance3D.new()
	tip.mesh = tip_mesh
	tip.position.y = STICK_LENGTH * 0.86
	tip.material_override = _stick_material
	root.add_child(tip)
	return root


func _create_hand_attachment(skeleton: Skeleton3D, bone_name: String, node_name: String) -> BoneAttachment3D:
	var idx := skeleton.find_bone(bone_name)
	if idx < 0:
		return null
	var attach := BoneAttachment3D.new()
	attach.name = node_name
	attach.bone_name = bone_name
	skeleton.add_child(attach)

	# Align HandFrame basis to T-pose avatar axes so offsets do not depend on joint roll.
	var frame := Node3D.new()
	frame.name = "HandFrame"
	frame.basis = skeleton.get_bone_global_rest(idx).basis.inverse().orthonormalized()
	attach.add_child(frame)
	return attach


func _clear_hand_attachments() -> void:
	for attach in [_right_attachment, _left_attachment]:
		if attach != null and is_instance_valid(attach):
			if attach.get_parent() != null:
				attach.get_parent().remove_child(attach)
			attach.queue_free()
	_right_attachment = null
	_left_attachment = null
	_mic_mount = null
	_right_stick = null
	_left_stick = null


func _sync_visibility() -> void:
	for mode_key in _floor_props.keys():
		var prop := _floor_props[mode_key] as Node3D
		if prop != null and is_instance_valid(prop):
			prop.visible = (mode_key == current_mode)
	if _mic_mount != null and is_instance_valid(_mic_mount):
		_mic_mount.visible = (current_mode == "sing")
	if _right_stick != null and is_instance_valid(_right_stick):
		_right_stick.visible = (current_mode == "drums")
	if _left_stick != null and is_instance_valid(_left_stick):
		_left_stick.visible = (current_mode == "drums")
