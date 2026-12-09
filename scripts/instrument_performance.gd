extends RefCounted

const PRESS_TIME := 0.11
const LIFT_TIME := 0.19
const PIANO_RELAXED := Vector3(13.0, 19.0, 7.0) * (PI / 180.0)
const PIANO_PRESSED := Vector3(30.0, 45.0, 14.0) * (PI / 180.0)
const PIANO_SUPPORT := Vector3(11.0, 18.0, 6.0) * (PI / 180.0)


class Part:
	const KEY_TRAVEL := 0.014

	var pivot: Node3D
	var contact: Node3D
	var rest: Transform3D
	var age := -1.0
	var drum_head: MeshInstance3D
	var key_material: StandardMaterial3D
	var key_color: Color

	func _init(node: Node3D, marker: Node3D) -> void:
		pivot = node
		contact = marker
		rest = node.transform
		if node is MeshInstance3D:
			if node.get_blend_shape_count() > 0:
				drum_head = node
			elif str(node.name).begins_with("Key"):
				var surface := node.get_active_material(0) as StandardMaterial3D
				if surface != null:
					key_color = surface.albedo_color
					key_material = surface.duplicate() as StandardMaterial3D
					node.material_override = key_material

	func advance(delta: float) -> void:
		if age < 0.0:
			return
		age += delta
		if age >= 0.46:
			reset()
			return
		var bounce := sin(age * TAU * 9.0) * exp(-17.0 * age)
		if drum_head != null:
			drum_head.set_blend_shape_value(0, bounce)

	func key_contact(depression: float) -> Vector3:
		var lift := rest.origin.y - pivot.position.y - KEY_TRAVEL * depression
		return contact.global_position + pivot.get_parent_node_3d().global_basis.y * lift

	func press_key(depression: float) -> void:
		pivot.position.y = rest.origin.y - KEY_TRAVEL * depression
		if key_material != null:
			key_material.albedo_color = key_color.lerp(Color(1.0, 0.61, 0.46), depression * 0.55)

	func reset() -> void:
		if is_instance_valid(pivot):
			pivot.transform = rest
		if key_material != null:
			key_material.albedo_color = key_color
		if is_instance_valid(drum_head):
			drum_head.set_blend_shape_value(0, 0.0)
		age = -1.0


class Finger:
	var joints: Array[int] = []
	var axes: Array[Vector3] = []
	var rests: Array[Quaternion] = []
	var bend: Vector3
	var base: Vector3
	var first_link: Vector3
	var second_link: Vector3
	var pad_link: Vector3

	func apply(skeleton: Skeleton3D, angles: Vector3) -> void:
		for i in range(joints.size()):
			skeleton.set_bone_pose_rotation(joints[i], rests[i] * Quaternion(axes[i], angles[i]))

	func pad_offset(angles: Vector3) -> Vector3:
		# Rotate each link by all the knuckles between it and the wrist.
		return (base + Quaternion(bend, angles.x) * first_link
			+ Quaternion(bend, angles.x + angles.y) * second_link
			+ Quaternion(bend, angles.x + angles.y + angles.z) * pad_link)


class Arm:
	var side: float
	var upper: int
	var forearm: int
	var hand: int
	var parent: int
	var hand_rest: Basis
	var tip_offset: Vector3
	var grip_alignment := Basis.IDENTITY
	var posed_fingers: Array[int] = []
	var piano_finger: Finger
	var parts: Array[Part] = []
	var target: Part
	var pending: Part
	var wrist: Vector3
	var start: Vector3
	var elapsed := 0.0
	var active := false
	var impacted := false
	var note := 0
	var lift := 1.0
	var start_lift := 1.0


var _skeleton: Skeleton3D
var _arms: Array[Arm] = []
var _drums := false
var _beat := 0


func configure(skeleton: Skeleton3D, prop: Node3D, mode: String, sticks: Array[Transform3D]) -> void:
	for arm in _arms:
		for part in arm.parts:
			part.reset()
		if is_instance_valid(_skeleton):
			for joint in arm.posed_fingers:
				_skeleton.set_bone_pose_rotation(joint, _skeleton.get_bone_rest(joint).basis.get_rotation_quaternion())
	_arms.clear()
	_skeleton = skeleton
	_beat = 0
	_drums = mode == "drums"
	if prop == null or skeleton == null:
		return
	for i in range(2):
		var side_name := "Right" if i == 0 else "Left"
		var names := (["FloorTomHead"] if i == 0 else ["SnareHead"]) if _drums else (
			["Key15", "Key16", "Key17"] if i == 0 else ["Key08", "Key07", "Key06"]
		)
		var arm := Arm.new()
		arm.side = -1.0 if i == 0 else 1.0
		arm.upper = skeleton.find_bone(side_name + "UpperArm")
		arm.forearm = skeleton.find_bone(side_name + "LowerArm")
		arm.hand = skeleton.find_bone(side_name + "Hand")
		if arm.upper < 0 or arm.forearm < 0 or arm.hand < 0:
			continue
		arm.parent = skeleton.get_bone_parent(arm.upper)
		arm.hand_rest = skeleton.get_bone_global_rest(arm.hand).basis.orthonormalized()
		for name in names:
			var node := prop.find_child(name, true, false) as Node3D
			if node != null:
				var marker := node.get_node_or_null(name + "Contact") as Node3D
				if marker != null:
					arm.parts.append(Part.new(node, marker))
		if arm.parts.is_empty():
			continue
		if _drums:
			var shaft := sticks[i].basis.y
			arm.tip_offset = sticks[i].origin
			arm.grip_alignment = Basis(Vector3.UP, arm.side * atan2(shaft.z, absf(shaft.x)))
			_close_grip(side_name, arm)
		else:
			_pose_keyboard_fingers(side_name, arm)
		arm.target = arm.parts[0]
		arm.wrist = _ready_wrist(arm)
		_arms.append(arm)


func play() -> void:
	if _arms.is_empty():
		return
	var arm := _arms[_beat % _arms.size()]
	_beat += 1
	var target := arm.parts[arm.note]
	arm.note = (arm.note + 1) % arm.parts.size()
	if arm.active:
		arm.pending = target
	else:
		_start(arm, target)


func update(delta: float) -> void:
	if _arms.is_empty():
		return
	for arm in _arms:
		if _drums:
			arm.target.advance(delta)
		_advance_hand(arm, delta)
		_pose_hand(arm)
	_skeleton.force_update_all_bone_transforms()


func _pose_keyboard_fingers(side: String, arm: Arm) -> void:
	_pose_thumb(side, arm, Vector3.UP, 24.0)
	arm.tip_offset = Vector3(arm.side * 0.085, 0.0, 0.0)
	for name in ["Index", "Middle", "Ring", "Little"]:
		var finger := _make_finger(side + name, arm.hand)
		if finger == null:
			continue
		arm.posed_fingers.append_array(finger.joints)
		if name == "Middle":
			arm.piano_finger = finger
			arm.tip_offset = finger.pad_offset(PIANO_PRESSED)
			finger.apply(_skeleton, PIANO_RELAXED)
		else:
			finger.apply(_skeleton, PIANO_SUPPORT)


func _make_finger(name: String, wrist: int) -> Finger:
	var first := _skeleton.find_bone(name + "Proximal")
	var second := _skeleton.find_bone(name + "Intermediate")
	var third := _skeleton.find_bone(name + "Distal")
	if first < 0 or second < 0 or third < 0:
		return null
	var first_rest := _skeleton.get_bone_global_rest(first).origin
	var second_rest := _skeleton.get_bone_global_rest(second).origin
	var third_rest := _skeleton.get_bone_global_rest(third).origin
	var finger := Finger.new()
	finger.bend = (second_rest - first_rest).cross(Vector3.DOWN).normalized()
	if finger.bend.is_zero_approx():
		return null
	finger.joints.assign([first, second, third])
	finger.base = first_rest - _skeleton.get_bone_global_rest(wrist).origin
	finger.first_link = second_rest - first_rest
	finger.second_link = third_rest - second_rest
	# Put the contact on the finger pad, slightly below the tip's bone centerline.
	finger.pad_link = finger.second_link * 0.7 + Vector3.DOWN * finger.second_link.length() * 0.60
	for joint in finger.joints:
		finger.axes.append(_skeleton.get_bone_global_rest(joint).basis.orthonormalized().inverse() * finger.bend)
		finger.rests.append(_skeleton.get_bone_rest(joint).basis.get_rotation_quaternion())
	return finger


func _close_grip(side: String, arm: Arm) -> void:
	for finger in ["Index", "Middle", "Ring", "Little"]:
		var prefix: String = side + finger
		var first := _skeleton.find_bone(prefix + "Proximal")
		var second := _skeleton.find_bone(prefix + "Intermediate")
		var third := _skeleton.find_bone(prefix + "Distal")
		if first < 0 or second < 0 or third < 0:
			continue
		var finger_axis := _skeleton.get_bone_global_rest(second).origin - _skeleton.get_bone_global_rest(first).origin
		var bend_axis := finger_axis.cross(Vector3.DOWN).normalized()
		_bend_joint(arm, first, bend_axis, 58.0 if finger == "Index" else 67.0)
		_bend_joint(arm, second, bend_axis, 52.0 if finger == "Index" else 62.0)
		_bend_joint(arm, third, bend_axis, 34.0)
	_pose_thumb(side, arm, Vector3(0.0, 1.0, -0.40), 18.0)


func _pose_thumb(side: String, arm: Arm, toward: Vector3, degrees: float) -> void:
	# Adjust the thumb at its base while leaving the weight-sensitive tip alone.
	var thumb := _skeleton.find_bone(side + "ThumbMetacarpal")
	var thumb_joint := _skeleton.find_bone(side + "ThumbProximal")
	if thumb >= 0 and thumb_joint >= 0:
		var thumb_axis := _skeleton.get_bone_global_rest(thumb_joint).origin - _skeleton.get_bone_global_rest(thumb).origin
		_bend_joint(arm, thumb, thumb_axis.cross(toward).normalized(), degrees)


func _bend_joint(arm: Arm, joint: int, axis: Vector3, degrees: float) -> void:
	if axis.is_zero_approx():
		return
	var rest := _skeleton.get_bone_rest(joint).basis.get_rotation_quaternion()
	var local_axis := _skeleton.get_bone_global_rest(joint).basis.orthonormalized().inverse() * axis
	_skeleton.set_bone_pose_rotation(joint, rest * Quaternion(local_axis, deg_to_rad(degrees)))
	arm.posed_fingers.append(joint)


func _strike_wrist(arm: Arm) -> Vector3:
	var contact := arm.target.contact.global_position if _drums else arm.target.key_contact(1.0)
	return contact - _skeleton.global_basis * (_hand_frame(arm, 0.0) * arm.tip_offset)


func _ready_wrist(arm: Arm) -> Vector3:
	var offset := Vector3(arm.side * 0.038, 0.007, -0.025) if _drums else Vector3.UP * 0.003
	return _strike_wrist(arm) + _skeleton.global_basis * offset


func _start(arm: Arm, target: Part) -> void:
	if not _drums and arm.target != target:
		arm.target.press_key(0.0)
	arm.target = target
	arm.start = arm.wrist
	arm.start_lift = arm.lift
	arm.elapsed = 0.0
	arm.active = true
	arm.impacted = false


func _advance_hand(arm: Arm, delta: float) -> void:
	if not arm.active:
		arm.lift = 1.0
		arm.wrist = _ready_wrist(arm)
		return
	arm.elapsed += delta
	if not arm.impacted:
		if arm.elapsed < PRESS_TIME:
			var t := arm.elapsed / PRESS_TIME
			# A piano hand glides into place before the knuckle brings its finger down.
			var reach := smoothstep(0.0, 1.0 if _drums else 0.56, t)
			var down := t * t if _drums else smoothstep(0.42, 1.0, t)
			arm.wrist = arm.start.lerp(_strike_wrist(arm), reach)
			arm.lift = lerpf(arm.start_lift, 0.0, down)
			return
		arm.impacted = true
		arm.lift = 0.0
		arm.elapsed = 0.0
		if _drums:
			arm.target.age = 0.0
			arm.target.advance(0.0)
		arm.wrist = _strike_wrist(arm)
		return
	var release_delay := 0.0 if _drums else 0.05
	arm.lift = smoothstep(release_delay, LIFT_TIME, arm.elapsed)
	arm.wrist = _strike_wrist(arm).lerp(_ready_wrist(arm), arm.lift)
	if arm.elapsed >= LIFT_TIME:
		arm.active = false
		if arm.pending != null:
			var next := arm.pending
			arm.pending = null
			_start(arm, next)


func _hand_frame(arm: Arm, lift: float) -> Basis:
	var slope := lerpf(-0.55, 0.24, lift) if _drums else -0.20
	var spread := lerpf(0.17, 0.24, lift) if _drums else 0.08
	var aim := Vector3(arm.side * spread, slope, 1.0).normalized()
	var x_axis := aim * arm.side
	var z_axis := x_axis.cross(Vector3.UP).normalized()
	var frame := Basis(x_axis, z_axis.cross(x_axis), z_axis)
	return frame * (arm.grip_alignment if _drums else Basis(Vector3.RIGHT, deg_to_rad(-10.0)))


func _pose_hand(arm: Arm) -> void:
	var frame := _hand_frame(arm, arm.lift)
	var target := _skeleton.to_local(arm.wrist)
	var upper := _skeleton.get_bone_global_pose(arm.upper)
	var forearm := _skeleton.get_bone_global_pose(arm.forearm)
	var hand := _skeleton.get_bone_global_pose(arm.hand)
	var first := forearm.origin - upper.origin
	var second := hand.origin - forearm.origin
	var ray := target - upper.origin
	var upper_length := first.length()
	var lower_length := second.length()
	if ray.is_zero_approx() or upper_length < 0.001 or lower_length < 0.001:
		return
	var direction := ray.normalized()
	var distance := clampf(ray.length(), absf(upper_length - lower_length) + 0.0001,
		upper_length + lower_length - 0.0001)
	var along := (upper_length * upper_length - lower_length * lower_length + distance * distance) / (2.0 * distance)
	var elbow_out := Vector3(arm.side * 0.72, -1.0, -0.18 if _drums else 0.26)
	var bend := (elbow_out - direction * elbow_out.dot(direction)).normalized()
	var elbow := direction * along + bend * sqrt(maxf(0.0, upper_length * upper_length - along * along))
	var turn := Basis(Quaternion(first.normalized(), elbow.normalized()))
	var upper_basis := turn * upper.basis.orthonormalized()
	var forearm_after := turn * second
	var forearm_goal := direction * distance - elbow
	var forearm_basis := Basis(Quaternion(forearm_after.normalized(), forearm_goal.normalized())) * turn * forearm.basis.orthonormalized()
	var parent_basis := Basis.IDENTITY if arm.parent < 0 else _skeleton.get_bone_global_pose(arm.parent).basis.orthonormalized()
	_skeleton.set_bone_pose_rotation(arm.upper, (parent_basis.inverse() * upper_basis).get_rotation_quaternion())
	_skeleton.set_bone_pose_rotation(arm.forearm, (upper_basis.inverse() * forearm_basis).get_rotation_quaternion())
	_skeleton.set_bone_pose_rotation(arm.hand, (forearm_basis.inverse() * frame * arm.hand_rest).get_rotation_quaternion())
	if not _drums:
		_pose_piano_press(arm, upper.origin + direction * distance, frame)


func _pose_piano_press(arm: Arm, wrist: Vector3, frame: Basis) -> void:
	if arm.piano_finger == null:
		arm.target.press_key(1.0 - arm.lift)
		return
	var angles := PIANO_PRESSED.lerp(PIANO_RELAXED, arm.lift)
	arm.piano_finger.apply(_skeleton, angles)
	var finger_pad := _skeleton.to_global(wrist + frame * arm.piano_finger.pad_offset(angles))
	var contact := arm.target.key_contact(0.0)
	var travel := contact.y - arm.target.key_contact(1.0).y
	arm.target.press_key(clampf((contact.y - finger_pad.y) / travel, 0.0, 1.0))
