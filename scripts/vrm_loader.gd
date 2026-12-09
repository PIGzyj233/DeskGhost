class_name VrmLoader
extends RefCounted

const VRM_EXTENSION_SCRIPT := preload("res://addons/vrm/vrm_extension.gd")
const VRM_CONSTANTS := preload("res://addons/vrm/vrm_constants.gd")

# Matches IMPORT_GENERATE_TANGENT_ARRAYS (8) | IMPORT_USE_NAMED_SKIN_BINDS (16).
const IMPORT_FLAGS := 8 | 16
const TARGET_MODEL_HEIGHT := 1.38
const STAGE_FLOOR_Y := 0.16


static func load_vrm(raw_path: String) -> Dictionary:
	var path := raw_path.strip_edges()
	if path.is_empty():
		return {"node": null, "error": "模型路径为空"}
	if path.get_extension().to_lower() != "vrm":
		return {"node": null, "error": "仅支持 .vrm 格式模型"}

	var abs_path := ProjectSettings.globalize_path(path) if path.begins_with("res://") or path.begins_with("user://") else path
	if not FileAccess.file_exists(abs_path):
		return {"node": null, "error": "找不到模型文件: " + abs_path.get_file()}

	var gltf := GLTFDocument.new()
	var vrm_ext: GLTFDocumentExtension = VRM_EXTENSION_SCRIPT.new()
	gltf.register_gltf_document_extension(vrm_ext, true)

	var state := GLTFState.new()
	state.set_additional_data(&"vrm/head_hiding_method", VRM_CONSTANTS.HeadHidingSetting.IgnoreHeadHiding)
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED

	var err := gltf.append_from_file(abs_path, state, IMPORT_FLAGS)
	if err != OK:
		gltf.unregister_gltf_document_extension(vrm_ext)
		return {"node": null, "error": "解析 VRM 失败 (错误码 %d)" % err}

	var generated := gltf.generate_scene(state)
	gltf.unregister_gltf_document_extension(vrm_ext)

	if not (generated is Node3D):
		if generated != null:
			generated.free()
		return {"node": null, "error": "VRM 场景根节点无效"}

	var wrapper := Node3D.new()
	wrapper.name = "VrmModelWrapper"
	var avatar := generated as Node3D
	wrapper.add_child(avatar)

	_fit_to_stage(wrapper, avatar)
	return {"node": wrapper, "error": ""}


static func refresh_skeleton_pose(root: Node) -> void:
	# Must run after entering the scene tree so Godot 4.7 refreshes cached global bone poses.
	var skeleton := _find_skeleton(root)
	if skeleton == null:
		return
	skeleton.reset_bone_poses()
	_apply_relaxed_arms(skeleton)
	skeleton.force_update_all_bone_transforms()


static func find_first_bundled_vrm() -> String:
	var dirs := PackedStringArray([
		OS.get_executable_path().get_base_dir().path_join("models"),
		ProjectSettings.globalize_path("res://models"),
	])
	for dir_path in dirs:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		var files := dir.get_files()
		files.sort()
		for file_name in files:
			if file_name.get_extension().to_lower() == "vrm":
				return dir_path.path_join(file_name)
	return ""


static func compute_local_bounds(root: Node3D) -> AABB:
	var state := {"has_bounds": false, "aabb": AABB()}
	_accumulate_bounds(root, Transform3D.IDENTITY, state)
	if state["has_bounds"]:
		return state["aabb"] as AABB
	return AABB(Vector3(-0.35, 0.0, -0.35), Vector3(0.7, TARGET_MODEL_HEIGHT, 0.7))


static func _accumulate_bounds(node: Node, to_root: Transform3D, state: Dictionary) -> void:
	var current_xform := to_root
	if node is Node3D:
		current_xform = to_root * (node as Node3D).transform

	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.visible and mi.mesh != null:
			var mesh_aabb := mi.mesh.get_aabb()
			if mesh_aabb.size.length_squared() > 0.000001:
				var world_aabb := current_xform * mesh_aabb
				if not state["has_bounds"]:
					state["aabb"] = world_aabb
					state["has_bounds"] = true
				else:
					state["aabb"] = (state["aabb"] as AABB).merge(world_aabb)

	for child in node.get_children():
		_accumulate_bounds(child, current_xform, state)


static func _fit_to_stage(wrapper: Node3D, avatar: Node3D) -> void:
	var bounds := compute_local_bounds(avatar)
	var height := maxf(bounds.size.y, 0.01)
	var scale_factor := TARGET_MODEL_HEIGHT / height
	avatar.scale = Vector3.ONE * scale_factor

	var scaled_min := bounds.position * scale_factor
	var scaled_center := bounds.get_center() * scale_factor
	avatar.position = Vector3(
		-scaled_center.x,
		STAGE_FLOOR_Y - scaled_min.y,
		-scaled_center.z
	)
	wrapper.set_meta(&"local_bounds", compute_local_bounds(wrapper))


static func _apply_relaxed_arms(skeleton: Skeleton3D) -> void:
	_rotate_bone_world_z(skeleton, "LeftUpperArm", deg_to_rad(-65.0))
	_rotate_bone_world_z(skeleton, "RightUpperArm", deg_to_rad(65.0))


static func _rotate_bone_world_z(skeleton: Skeleton3D, bone_name: String, angle_rad: float) -> void:
	var idx := skeleton.find_bone(bone_name)
	if idx < 0:
		return
	var g_basis := skeleton.get_bone_global_rest(idx).basis
	var local_axis := (g_basis.inverse() * Vector3.BACK).normalized()
	var rest_rot := skeleton.get_bone_rest(idx).basis.get_rotation_quaternion()
	skeleton.set_bone_pose_rotation(idx, rest_rot * Quaternion(local_axis, angle_rad))


static func _find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := _find_skeleton(child)
		if found != null:
			return found
	return null
