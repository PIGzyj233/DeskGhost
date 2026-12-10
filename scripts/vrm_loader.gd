class_name VrmLoader
extends RefCounted

const VRM_EXTENSION_SCRIPT := preload("res://addons/vrm/vrm_extension.gd")
const VRM_CONSTANTS := preload("res://addons/vrm/vrm_constants.gd")

# Matches IMPORT_GENERATE_TANGENT_ARRAYS (8) | IMPORT_USE_NAMED_SKIN_BINDS (16).
const IMPORT_FLAGS := 8 | 16
const TARGET_MODEL_HEIGHT := 1.38
const STAGE_FLOOR_Y := 0.16
const BUNDLED_DEFAULT_VRM := "res://models/00_ghost_pet.vrm"
const ANDROID_BUNDLED_VRM := "res://android_models/00_ghost_pet.vrm.bytes"


static func _append_gltf(gltf: GLTFDocument, path: String, state: GLTFState) -> int:
	if path.begins_with("res://") or path.begins_with("user://"):
		var bytes := FileAccess.get_file_as_bytes(path)
		if bytes.is_empty():
			var open_err := FileAccess.get_open_error()
			return open_err if open_err != OK else ERR_FILE_CANT_OPEN
		return gltf.append_from_buffer(bytes, path.get_base_dir(), state, IMPORT_FLAGS)
	return gltf.append_from_file(path, state, IMPORT_FLAGS)


static func load_vrm(raw_path: String) -> Dictionary:
	var path := raw_path.strip_edges()
	if path.is_empty():
		return {"node": null, "error": "模型路径为空"}
	var logical_path := path.trim_suffix(".bytes") if path.ends_with(".vrm.bytes") else path
	if logical_path.get_extension().to_lower() != "vrm":
		return {"node": null, "error": "仅支持 .vrm 格式模型"}

	if not FileAccess.file_exists(path):
		return {"node": null, "error": "找不到模型文件: " + logical_path.get_file()}

	var gltf := GLTFDocument.new()
	var vrm_ext: GLTFDocumentExtension = VRM_EXTENSION_SCRIPT.new()
	gltf.register_gltf_document_extension(vrm_ext, true)

	var state := GLTFState.new()
	state.set_additional_data(&"vrm/head_hiding_method", VRM_CONSTANTS.HeadHidingSetting.IgnoreHeadHiding)
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED

	var err := _append_gltf(gltf, path, state)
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
	wrapper.set_meta(&"is_xiaoyun", logical_path.get_file().to_lower() == "00_ghost_pet.vrm")

	soften_pbr_materials(avatar)
	_fit_to_stage(wrapper, avatar)
	return {"node": wrapper, "error": ""}


static func load_glb_prop(file_name: String) -> Dictionary:
	var prop_path := resolve_bundled_prop(file_name)
	if prop_path.is_empty():
		return {"node": null, "error": "找不到道具文件: " + file_name}

	var gltf := GLTFDocument.new()
	var state := GLTFState.new()
	state.handle_binary_image = GLTFState.HANDLE_BINARY_EMBED_AS_UNCOMPRESSED

	var err := _append_gltf(gltf, prop_path, state)
	if err != OK:
		return {"node": null, "error": "解析道具失败: %s (错误码 %d)" % [file_name, err]}

	var generated := gltf.generate_scene(state)
	if not (generated is Node3D):
		if generated != null:
			generated.free()
		return {"node": null, "error": "道具场景根节点无效: " + file_name}

	return {"node": generated as Node3D, "error": ""}


static func resolve_bundled_prop(file_name: String) -> String:
	var dirs := PackedStringArray()
	if not OS.has_feature("android") and not OS.has_feature("ios"):
		dirs.append(OS.get_executable_path().get_base_dir().path_join("models/props"))
	dirs.append("res://models/props")
	for dir_path in dirs:
		var candidate := dir_path.path_join(file_name)
		if FileAccess.file_exists(candidate):
			return candidate
	var android_candidate := "res://android_models/props/" + file_name + ".bytes"
	if FileAccess.file_exists(android_candidate):
		return android_candidate
	return ""


static func soften_pbr_materials(
	root: Node,
	roughness_floor: float = 0.78,
	specular: float = 0.16,
	normal_scale: float = 0.50,
	albedo_target: Color = Color(0.97, 0.97, 0.97, 1.0)
) -> void:
	var lut := PackedByteArray()
	lut.resize(256)
	for i in range(256):
		var lifted := lerpf(roughness_floor, 1.0, float(i) / 255.0)
		lut[i] = clampi(int(roundf(lifted * 255.0)), 0, 255)
	_soften_node_materials(root, lut, specular, normal_scale, albedo_target)


static func _soften_node_materials(
	node: Node,
	rough_lut: PackedByteArray,
	specular: float,
	normal_scale: float,
	albedo_target: Color
) -> void:
	if node is MeshInstance3D:
		var mi := node as MeshInstance3D
		if mi.mesh != null:
			for s in range(mi.mesh.get_surface_count()):
				var active := mi.get_active_material(s)
				if not (active is StandardMaterial3D):
					continue
				var mat := (active as StandardMaterial3D).duplicate() as StandardMaterial3D
				mat.metallic_specular = minf(mat.metallic_specular, specular)
				if mat.normal_enabled:
					mat.normal_scale = minf(mat.normal_scale, normal_scale)
				var c := mat.albedo_color
				if is_equal_approx(c.r, c.g) and is_equal_approx(c.g, c.b) and c.r >= 0.75 and c.r < albedo_target.r:
					mat.albedo_color = Color(albedo_target.r, albedo_target.g, albedo_target.b, c.a)
				if mat.roughness_texture != null:
					var remapped := _remap_roughness_texture(mat.roughness_texture, rough_lut)
					if remapped != null:
						mat.roughness_texture = remapped
				else:
					mat.roughness = maxf(mat.roughness, float(rough_lut[0]) / 255.0)
				mi.set_surface_override_material(s, mat)
	for child in node.get_children():
		_soften_node_materials(child, rough_lut, specular, normal_scale, albedo_target)


static func _remap_roughness_texture(tex: Texture2D, rough_lut: PackedByteArray) -> ImageTexture:
	var src := tex.get_image()
	if src == null or src.is_empty():
		return null
	var img := src.duplicate() as Image
	var had_mipmaps := img.has_mipmaps()
	if img.is_compressed():
		if img.decompress() != OK:
			return null
	if had_mipmaps:
		img.clear_mipmaps()
	var fmt := img.get_format()
	if fmt != Image.FORMAT_RGB8 and fmt != Image.FORMAT_RGBA8:
		img.convert(Image.FORMAT_RGBA8)
		fmt = Image.FORMAT_RGBA8
	var stride := 3 if fmt == Image.FORMAT_RGB8 else 4
	var data := img.get_data()
	var total := data.size()
	var i := 1
	while i < total:
		data[i] = rough_lut[data[i]]
		i += stride
	img.set_data(img.get_width(), img.get_height(), false, fmt, data)
	if had_mipmaps:
		img.generate_mipmaps()
	return ImageTexture.create_from_image(img)


static func refresh_skeleton_pose(root: Node) -> void:
	# Must run after entering the scene tree so Godot 4.7 refreshes cached global bone poses.
	var skeleton := find_skeleton(root)
	if skeleton == null:
		return
	skeleton.reset_bone_poses()
	_apply_relaxed_arms(skeleton)
	skeleton.force_update_all_bone_transforms()


static func find_first_bundled_vrm() -> String:
	var dirs := PackedStringArray()
	if not OS.has_feature("android") and not OS.has_feature("ios"):
		dirs.append(OS.get_executable_path().get_base_dir().path_join("models"))
	dirs.append("res://models")
	for dir_path in dirs:
		var dir := DirAccess.open(dir_path)
		if dir == null:
			continue
		var files := dir.get_files()
		files.sort()
		for file_name in files:
			if file_name.get_extension().to_lower() == "vrm":
				return dir_path.path_join(file_name)
	if FileAccess.file_exists(BUNDLED_DEFAULT_VRM):
		return BUNDLED_DEFAULT_VRM
	if FileAccess.file_exists(ANDROID_BUNDLED_VRM):
		return ANDROID_BUNDLED_VRM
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


static func find_skeleton(node: Node) -> Skeleton3D:
	if node is Skeleton3D:
		return node as Skeleton3D
	for child in node.get_children():
		var found := find_skeleton(child)
		if found != null:
			return found
	return null
